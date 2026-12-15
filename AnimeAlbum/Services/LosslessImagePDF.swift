import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// 把图片按顺序合成一份 PDF：一页一张、图片铺满整页，图片数据不做任何有损处理（用户要求「PDF 需要是图片无损的」）。
/// - JPEG：文件字节原样嵌入（DCTDecode），与原文件逐字节相同、不重新编码
/// - PNG（非隔行、无透明）：压缩数据（IDAT）原样嵌入 —— PNG 的 IDAT 就是带 PNG 预测器的 zlib 流，
///   与 PDF 的 FlateDecode + /Predictor 15 是同一种格式；调色板图用 /Indexed
/// - 其他（HEIC、WebP、带透明 / 隔行的 PNG 等）：解码后按原尺寸、原颜色空间无损存（先编成 PNG 再取 IDAT，
///   像素逐个相同）。PDF 页面不透明，透明部分铺白底。HEIC 这类有损格式解出来的像素比原文件大得多
///
/// 自己写 PDF 而不用 CGPDFContext：系统怎样存图（要不要转码、压成什么）没有文档保证；这里每个字节都由我们决定。
/// 页面内容只有一张图 → 导入后被 PDFPageStore 识别成扫描页（JPEG 页原样取出字节，其他按原生分辨率转 PNG）。
/// 输出不含日期等可变内容：同样的图片、同样的顺序生成的 PDF 逐字节相同（再导入时按内容哈希查重）
/// 不是并发安全的：一次只在一个线程上用（导入时一张接一张地加页）
final class LosslessImagePDFWriter: @unchecked Sendable {
    enum WriteError: Error {
        case unreadableImage
    }

    private let handle: FileHandle
    private var position: UInt64 = 0
    /// 对象号 → 文件偏移（交叉引用表）。1 = Catalog，2 = Pages，在 finish 里写
    private var offsets: [Int: UInt64] = [:]
    private var nextObject = 3
    private var pageObjects: [Int] = []
    /// ICC 特性文件按内容去重（多数图片是同一个 sRGB）
    private var profileObjects: [Data: Int] = [:]

    var pageCount: Int { pageObjects.count }

    init(url: URL) throws {
        FileManager.default.createFile(atPath: url.path, contents: nil)
        handle = try FileHandle(forWritingTo: url)
        // 第二行的高位字节：告诉传输工具这是二进制文件
        try write(Data("%PDF-1.7\n%".utf8) + Data([0xE2, 0xE3, 0xCF, 0xD3, 0x0A]))
    }

    // MARK: - 写一页

    /// 加一页。读不了的图片抛错，不影响已写的页
    func addPage(imageData data: Data) throws {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0,
              let image = CGImageSourceCreateImageAtIndex(
                  source, 0, [kCGImageSourceShouldCache: false] as CFDictionary)
        else {
            throw WriteError.unreadableImage
        }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let orientation = (properties?[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        let type = CGImageSourceGetType(source) as String?

        var encoded: EncodedImage?
        if type == UTType.jpeg.identifier {
            encoded = Self.jpegPassthrough(data, image: image)
        } else if type == UTType.png.identifier {
            encoded = Self.pngPassthrough(data, image: image)
        }
        let picture = try encoded ?? Self.reencoded(image)

        // 颜色空间：有 ICC 特性文件就带上（广色域图片在别的阅读器里颜色才对）
        var colorSpace = picture.components == 1 ? "/DeviceGray" : "/DeviceRGB"
        if let profile = picture.profile {
            let number: Int
            if let existing = profileObjects[profile] {
                number = existing
            } else {
                number = try beginObject()
                let alternate = picture.components == 1 ? "/DeviceGray" : "/DeviceRGB"
                try writeStream(dictionary: "/N \(picture.components) /Alternate \(alternate)", data: profile)
                profileObjects[profile] = number
            }
            colorSpace = "[/ICCBased \(number) 0 R]"
        }
        if let palette = picture.palette {
            let hex = palette.map { String(format: "%02x", $0) }.joined()
            colorSpace = "[/Indexed \(colorSpace) \(palette.count / 3 - 1) <\(hex)>]"
        }

        let imageObject = try beginObject()
        var dictionary = "/Type /XObject /Subtype /Image /Width \(picture.width) /Height \(picture.height)"
            + " /ColorSpace \(colorSpace) /BitsPerComponent \(picture.bitsPerComponent)"
        if picture.isJPEG {
            dictionary += " /Filter /DCTDecode"
        } else {
            // 调色板图一个像素一个索引值
            let colors = picture.palette == nil ? picture.components : 1
            dictionary += " /Filter /FlateDecode /DecodeParms << /Predictor 15 /Colors \(colors)"
                + " /BitsPerComponent \(picture.bitsPerComponent) /Columns \(picture.width) >>"
        }
        try writeStream(dictionary: dictionary, data: picture.data)

        // 页面 = 图片摆正后的大小，1 像素 1 点；超过 PDF 的页面上限（14400 点）时整页等比缩小（图片数据不变）
        let turned = orientation >= 5 && orientation <= 8
        let pixelWidth = CGFloat(turned ? picture.height : picture.width)
        let pixelHeight = CGFloat(turned ? picture.width : picture.height)
        let scale = min(1, 14400 / max(pixelWidth, pixelHeight))
        let width = pixelWidth * scale
        let height = pixelHeight * scale

        let contentObject = try beginObject()
        let matrix = Self.placement(orientation: orientation, width: width, height: height)
            .map(Self.number).joined(separator: " ")
        try writeStream(dictionary: "", data: Data("q \(matrix) cm /Im0 Do Q\n".utf8))

        let pageObject = try beginObject()
        try write("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 \(Self.number(width)) \(Self.number(height))]"
            + " /Resources << /XObject << /Im0 \(imageObject) 0 R >> >> /Contents \(contentObject) 0 R >>\nendobj\n")
        pageObjects.append(pageObject)
    }

    /// 写目录、交叉引用表和文件尾
    func finish() throws {
        offsets[1] = position
        try write("1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n")
        offsets[2] = position
        let kids = pageObjects.map { "\($0) 0 R" }.joined(separator: " ")
        try write("2 0 obj\n<< /Type /Pages /Kids [\(kids)] /Count \(pageObjects.count) >>\nendobj\n")
        let start = position
        // 每条固定 20 字节
        var table = "xref\n0 \(nextObject)\n0000000000 65535 f \n"
        for number in 1..<nextObject {
            table += String(format: "%010llu 00000 n \n", offsets[number] ?? 0)
        }
        try write(table + "trailer\n<< /Size \(nextObject) /Root 1 0 R >>\nstartxref\n\(start)\n%%EOF\n")
        try handle.close()
    }

    // MARK: - 底层写入

    private func write(_ data: Data) throws {
        try handle.write(contentsOf: data)
        position += UInt64(data.count)
    }

    private func write(_ string: String) throws {
        try write(Data(string.utf8))
    }

    private func beginObject() throws -> Int {
        let number = nextObject
        nextObject += 1
        offsets[number] = position
        try write("\(number) 0 obj\n")
        return number
    }

    /// 流对象的字典 + 数据 + 结尾（接在 beginObject 之后）
    private func writeStream(dictionary: String, data: Data) throws {
        try write("<< \(dictionary) /Length \(data.count) >>\nstream\n")
        try write(data)
        try write("\nendstream\nendobj\n")
    }

    private static func number(_ value: CGFloat) -> String {
        value == value.rounded() ? String(Int(value)) : String(format: "%.4f", value)
    }

    /// 把图片（单位正方形，存储的第一行在上）按 EXIF 方向摆正、铺满 width × height 页面的矩阵 [a b c d e f]
    private static func placement(orientation: Int, width: CGFloat, height: CGFloat) -> [CGFloat] {
        switch orientation {
        case 2: [-width, 0, 0, height, width, 0]       // 左右镜像
        case 3: [-width, 0, 0, -height, width, height]  // 转 180°
        case 4: [width, 0, 0, -height, 0, height]       // 上下镜像
        case 5: [0, -height, -width, 0, width, height]  // 沿主对角线翻转
        case 6: [0, -height, width, 0, 0, height]       // 顺时针转 90° 才是正的
        case 7: [0, height, width, 0, 0, 0]             // 沿副对角线翻转
        case 8: [0, height, -width, 0, width, 0]        // 逆时针转 90° 才是正的
        default: [width, 0, 0, height, 0, 0]
        }
    }

    // MARK: - 图片数据

    private struct EncodedImage {
        var width: Int
        var height: Int
        var bitsPerComponent: Int
        /// 颜色通道数（调色板图指调色板里的颜色）：1 = 灰度，3 = RGB
        var components: Int
        /// 调色板（RGB 三字节一项）；非调色板图为 nil
        var palette: Data?
        var isJPEG: Bool
        var data: Data
        var profile: Data?
    }

    /// 图片颜色空间的 ICC 特性文件（通道数对得上才用）
    private static func profile(of image: CGImage, components: Int) -> Data? {
        var space = image.colorSpace
        if space?.model == .indexed {
            space = space?.baseColorSpace
        }
        guard let space, space.numberOfComponents == components,
              space.model == (components == 1 ? .monochrome : .rgb)
        else {
            return nil
        }
        return space.copyICCData() as Data?
    }

    /// JPEG 原样嵌入。只收 8 位的基线 / 扩展 / 渐进式、灰度或三通道；CMYK、12 位、无损 JPEG 等走解码那条路
    private static func jpegPassthrough(_ data: Data, image: CGImage) -> EncodedImage? {
        guard let info = jpegFrame(data), info.width == image.width, info.height == image.height else { return nil }
        return EncodedImage(width: info.width, height: info.height, bitsPerComponent: 8, components: info.components,
                            palette: nil, isJPEG: true, data: data,
                            profile: profile(of: image, components: info.components))
    }

    /// 读 JPEG 的帧头（SOF）：尺寸与通道数
    private static func jpegFrame(_ data: Data) -> (width: Int, height: Int, components: Int)? {
        data.withUnsafeBytes { raw -> (Int, Int, Int)? in
            let bytes = raw.bindMemory(to: UInt8.self)
            let count = bytes.count
            guard count > 4, bytes[0] == 0xFF, bytes[1] == 0xD8 else { return nil }
            var index = 2
            while index + 3 < count {
                guard bytes[index] == 0xFF else { return nil }
                let marker = bytes[index + 1]
                if marker == 0xFF {
                    index += 1
                    continue
                }
                // 不带长度的标记
                if marker == 0xD8 || marker == 0x01 || (0xD0...0xD7).contains(marker) {
                    index += 2
                    continue
                }
                let length = Int(bytes[index + 2]) << 8 | Int(bytes[index + 3])
                if marker == 0xC0 || marker == 0xC1 || marker == 0xC2 {
                    guard index + 9 < count, bytes[index + 4] == 8 else { return nil }
                    let height = Int(bytes[index + 5]) << 8 | Int(bytes[index + 6])
                    let width = Int(bytes[index + 7]) << 8 | Int(bytes[index + 8])
                    let components = Int(bytes[index + 9])
                    guard width > 0, height > 0, components == 1 || components == 3 else { return nil }
                    return (width, height, components)
                }
                // 其他帧类型（无损、算术编码等），或还没见到帧头就开始扫描数据
                if (0xC0...0xCF).contains(marker), marker != 0xC4, marker != 0xC8, marker != 0xCC { return nil }
                if marker == 0xDA || marker == 0xD9 { return nil }
                index += 2 + length
            }
            return nil
        }
    }

    private struct PNGParts {
        var width = 0
        var height = 0
        var bitDepth = 0
        var colorType = 0
        var interlaced = false
        var hasTransparency = false
        var palette: Data?
        var idat = Data()
    }

    /// 拆 PNG：文件头信息、调色板、是否有透明、压缩数据（所有 IDAT 块接起来）
    private static func pngParts(_ data: Data) -> PNGParts? {
        let signature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        guard data.count > 8, data.prefix(8).elementsEqual(signature) else { return nil }
        let bytes = [UInt8](data)
        var parts = PNGParts()
        var sawHeader = false
        var index = 8
        while index + 8 <= bytes.count {
            let length = Int(bytes[index]) << 24 | Int(bytes[index + 1]) << 16
                | Int(bytes[index + 2]) << 8 | Int(bytes[index + 3])
            let type = String(decoding: bytes[(index + 4)..<(index + 8)], as: UTF8.self)
            let start = index + 8
            guard length >= 0, start + length + 4 <= bytes.count else { return nil }
            switch type {
            case "IHDR":
                guard length == 13 else { return nil }
                func value(_ at: Int) -> Int {
                    Int(bytes[at]) << 24 | Int(bytes[at + 1]) << 16 | Int(bytes[at + 2]) << 8 | Int(bytes[at + 3])
                }
                parts.width = value(start)
                parts.height = value(start + 4)
                parts.bitDepth = Int(bytes[start + 8])
                parts.colorType = Int(bytes[start + 9])
                parts.interlaced = bytes[start + 12] != 0
                sawHeader = true
            case "PLTE":
                parts.palette = Data(bytes[start..<(start + length)])
            case "tRNS":
                parts.hasTransparency = true
            case "IDAT":
                parts.idat.append(contentsOf: bytes[start..<(start + length)])
            case "IEND":
                return sawHeader && !parts.idat.isEmpty ? parts : nil
            default:
                break
            }
            index = start + length + 4
        }
        return nil
    }

    /// PNG 的压缩数据原样嵌入：非隔行、无透明的灰度（0）/ RGB（2）/ 调色板（3）图
    private static func pngPassthrough(_ data: Data, image: CGImage?) -> EncodedImage? {
        guard let parts = pngParts(data), !parts.interlaced, !parts.hasTransparency,
              parts.width > 0, parts.height > 0
        else {
            return nil
        }
        if let image, image.width != parts.width || image.height != parts.height { return nil }
        let components: Int
        var palette: Data?
        switch parts.colorType {
        case 0:
            components = 1
        case 2:
            components = 3
        case 3:
            guard let table = parts.palette, !table.isEmpty, table.count % 3 == 0 else { return nil }
            components = 3
            palette = table
        default:
            // 带透明通道的（4、6）：走解码那条路，铺白底
            return nil
        }
        return EncodedImage(width: parts.width, height: parts.height, bitsPerComponent: parts.bitDepth,
                            components: components, palette: palette, isJPEG: false, data: parts.idat,
                            profile: image.flatMap { profile(of: $0, components: components) })
    }

    /// 解码后无损存：画进同尺寸、同颜色空间、不带透明的位图（透明处白底），编成 PNG 后取压缩数据。
    /// 同一个颜色空间里 1:1 绘制、不插值，像素值不变（实测逐像素相同）
    private static func reencoded(_ image: CGImage) throws -> EncodedImage {
        var space = image.colorSpace
        if space?.model == .indexed {
            space = space?.baseColorSpace
        }
        // CMYK 等其他模型、或不能当绘制目标的颜色空间：转 sRGB
        if let current = space, current.model != .rgb && current.model != .monochrome || !current.supportsOutput {
            space = nil
        }
        guard let space = space ?? CGColorSpace(name: CGColorSpace.sRGB) else { throw WriteError.unreadableImage }
        let gray = space.model == .monochrome

        func makeContext(bits: Int) -> CGContext? {
            var info = (gray ? CGImageAlphaInfo.none : .noneSkipLast).rawValue
            if bits == 16 {
                info |= CGBitmapInfo.byteOrder16Little.rawValue
            }
            return CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: bits,
                             bytesPerRow: 0, space: space, bitmapInfo: info)
        }
        // 每通道超过 8 位的图片存 16 位（建不出 16 位位图的环境退回 8 位）
        guard let context = (image.bitsPerComponent > 8 ? makeContext(bits: 16) : nil) ?? makeContext(bits: 8) else {
            throw WriteError.unreadableImage
        }
        let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(rect)
        context.interpolationQuality = .none
        context.draw(image, in: rect)

        let png = NSMutableData()
        guard let flattened = context.makeImage(),
              let destination = CGImageDestinationCreateWithData(png, UTType.png.identifier as CFString, 1, nil)
        else {
            throw WriteError.unreadableImage
        }
        CGImageDestinationAddImage(destination, flattened, nil)
        guard CGImageDestinationFinalize(destination),
              var encoded = pngPassthrough(png as Data, image: nil)
        else {
            throw WriteError.unreadableImage
        }
        encoded.profile = profile(of: flattened, components: encoded.components)
        return encoded
    }
}
