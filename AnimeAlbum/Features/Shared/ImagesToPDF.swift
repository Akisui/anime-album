import ImageIO
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// 图片合成 PDF（用户要求）：选几张图片，按顺序一页一张合成一份 PDF 再导入（图片无损，见 LosslessImagePDFWriter）。
/// - 照片图库：系统选择器的「有序选择」，点选的先后就是页序（选中的图上标着序号）
/// - 文件：系统文件选择器多选返回的顺序不保证，选完后在排序页里定 —— 按文件名，或自己依次点选
enum PDFImageSource {
    case photoLibrary
    case files
}

/// 「…」菜单里的一项（子菜单：两个来源）
struct PDFComposeMenu: View {
    @Binding var source: PDFImageSource?

    var body: some View {
        Menu("图片合成 PDF", systemImage: "doc.badge.plus") {
            Button("从照片图库选图", systemImage: "photo.on.rectangle") {
                source = .photoLibrary
            }
            Button("从文件选图", systemImage: "folder") {
                source = .files
            }
        }
    }
}

extension View {
    /// 图片合成 PDF 的选图、排序与导入。source 由菜单置位；导入结束回调结果（相簿页据此把 PDF 加入相簿）
    func composesPDF(from source: Binding<PDFImageSource?>, importer: PhotoImporter,
                     onImported: @escaping (PhotoImporter.ImportResult) -> Void = { _ in }) -> some View {
        modifier(PDFComposeModifier(source: source, importer: importer, onImported: onImported))
    }
}

private struct PDFComposeModifier: ViewModifier {
    @Binding var source: PDFImageSource?
    let importer: PhotoImporter
    let onImported: (PhotoImporter.ImportResult) -> Void

    @Environment(\.modelContext) private var modelContext
    @Environment(\.isPrewarmCopy) private var isPrewarmCopy
    @State private var showingPhotosPicker = false
    @State private var showingFileImporter = false
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var pickedFiles: PickedImageFiles?

    func body(content: Content) -> some View {
        content
            // 两个选择器各挂在自己的背景视图上：页面本身已有一套 photosPicker / fileImporter（普通导入），
            // 同一个视图上挂两个 fileImporter 只有一个生效
            .background {
                Color.clear
                    // .ordered：按点选先后返回，选中的图上显示序号；.current：拿照片现在的原始数据、不让系统转码
                    .photosPicker(isPresented: $showingPhotosPicker, selection: $pickerItems,
                                  selectionBehavior: .ordered, matching: .images, preferredItemEncoding: .current)
            }
            .background {
                Color.clear
                    .fileImporter(isPresented: $showingFileImporter, allowedContentTypes: [.image],
                                  allowsMultipleSelection: true) { result in
                        if case .success(let urls) = result, !urls.isEmpty {
                            pickedFiles = PickedImageFiles(urls: urls)
                        }
                    }
            }
            .sheet(item: $pickedFiles) { files in
                PDFOrderSheet(files: files) { ordered in
                    Task {
                        // files 一直留到导入结束：它管着这些文件的访问权限
                        let result = await importer.importFilesAsPDF(at: ordered, context: modelContext)
                        withExtendedLifetime(files) { onImported(result) }
                    }
                }
            }
            .onChange(of: source) { _, requested in
                switch requested {
                case .photoLibrary: showingPhotosPicker = true
                case .files: showingFileImporter = true
                case nil: return
                }
                source = nil
            }
            .onChange(of: pickerItems) { _, items in
                guard !items.isEmpty else { return }
                pickerItems = []
                Task { onImported(await importer.importPickerItemsAsPDF(items, context: modelContext)) }
            }
            .task {
                guard !isPrewarmCopy else { return }
                #if DEBUG
                let env = ProcessInfo.processInfo.environment
                // PDF_FROM_FILES=路径1,路径2：按给出的顺序把这些图片合成 PDF 导入（不经排序页）
                if let raw = env["PDF_FROM_FILES"] {
                    try? await Task.sleep(for: .seconds(0.8))
                    let urls = raw.split(separator: ",").map { URL(fileURLWithPath: String($0)) }
                    onImported(await importer.importFilesAsPDF(at: urls, context: modelContext))
                }
                // PDF_ORDER_SHEET=路径1,路径2：直接弹出排序页（当作刚从文件选择器选了这些）
                if let raw = env["PDF_ORDER_SHEET"] {
                    try? await Task.sleep(for: .seconds(0.8))
                    pickedFiles = PickedImageFiles(urls: raw.split(separator: ",").map { URL(fileURLWithPath: String($0)) })
                }
                #endif
            }
    }
}

/// 文件选择器选回来的一批图片。持有期间保持对这些文件的访问权限（安全作用域），释放时归还
private final class PickedImageFiles: Identifiable {
    /// 按文件名排好（数字按数值比，与「文件」App 按名称排序一致）
    let urls: [URL]
    private let scoped: [URL]

    init(urls: [URL]) {
        self.urls = urls.sorted {
            $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
        }
        scoped = urls.filter { $0.startAccessingSecurityScopedResource() }
    }

    deinit {
        scoped.forEach { $0.stopAccessingSecurityScopedResource() }
    }
}

/// 定页序：按文件名，或自己依次点选（点到的先后就是页序，右上角标号；没标号的不放进 PDF）
private struct PDFOrderSheet: View {
    let files: PickedImageFiles
    var onConfirm: ([URL]) -> Void

    private enum Order: Hashable {
        case byName
        case byTap
    }

    @Environment(\.dismiss) private var dismiss
    @State private var order = Order.byName
    /// 自己点选的顺序
    @State private var tapped: [URL] = []

    private var ordered: [URL] {
        order == .byName ? files.urls : tapped
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 12)], spacing: 14) {
                    // 格子位置始终按文件名排、不随点选挪动；页序看右上角的标号
                    ForEach(files.urls, id: \.self) { url in
                        cell(url)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .safeAreaInset(edge: .top, spacing: 0) { orderBar }
            .navigationTitle("合成 PDF")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("生成") {
                        onConfirm(ordered)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .disabled(ordered.isEmpty)
                }
            }
        }
        .task {
            #if DEBUG
            // PDF_ORDER_TAP=3,1,2：切到「自己点选」并依次点第 3、1、2 张（按文件名排的序号，从 1 起）
            if let raw = ProcessInfo.processInfo.environment["PDF_ORDER_TAP"] {
                order = .byTap
                tapped = raw.split(separator: ",").compactMap { Int($0) }
                    .filter { files.urls.indices.contains($0 - 1) }.map { files.urls[$0 - 1] }
            }
            #endif
        }
    }

    private var orderBar: some View {
        VStack(spacing: 8) {
            Picker("顺序", selection: $order) {
                Text("按文件名").tag(Order.byName)
                Text("自己点选").tag(Order.byTap)
            }
            .pickerStyle(.segmented)
            Text(hint)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
    }

    private var hint: String {
        switch order {
        case .byName:
            "按文件名排列，共 \(files.urls.count) 页"
        case .byTap where tapped.isEmpty:
            "按想要的顺序依次点选图片"
        case .byTap:
            "已选 \(tapped.count) / \(files.urls.count) 张，没标号的不会放进 PDF"
        }
    }

    private func cell(_ url: URL) -> some View {
        let number = ordered.firstIndex(of: url).map { $0 + 1 }
        return Button {
            toggle(url)
        } label: {
            VStack(spacing: 5) {
                PDFOrderThumbnail(url: url)
                    .opacity(number == nil ? 0.45 : 1)
                    .overlay(alignment: .topTrailing) {
                        OrderBadge(number: number)
                            .padding(SelectionStyle.badgeInset)
                    }
                Text(url.lastPathComponent)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .buttonStyle(.plain)
        // 按文件名时点了没反应：顺序不由点选定
        .allowsHitTesting(order == .byTap)
        .accessibilityLabel(number.map { "\(url.lastPathComponent)，第 \($0) 页" } ?? url.lastPathComponent)
    }

    private func toggle(_ url: URL) {
        if let index = tapped.firstIndex(of: url) {
            tapped.remove(at: index)
        } else {
            tapped.append(url)
        }
    }
}

/// 右上角的页序标号：有序号 = 强调色实心 + 数字；没点选 = 空心圈
private struct OrderBadge: View {
    let number: Int?

    var body: some View {
        let diameter = SelectionStyle.badgeDiameter
        Group {
            if let number {
                Text("\(number)")
                    .font(.system(size: diameter * 0.55, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .padding(.horizontal, 5)
                    .frame(minWidth: diameter, minHeight: diameter)
                    .background(Capsule().fill(.tint))
            } else {
                Color.black.opacity(0.15)
                    .frame(width: diameter, height: diameter)
                    .clipShape(Circle())
            }
        }
        .overlay(Capsule().strokeBorder(.white, lineWidth: SelectionStyle.badgeRingWidth))
        .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
    }
}

/// 排序页里的缩略图：从文件直接缩小解码（不读整张）
private struct PDFOrderThumbnail: View {
    let url: URL
    @State private var image: UIImage?

    var body: some View {
        Color(.secondarySystemBackground)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .task {
                image = await Self.load(url)
            }
    }

    private nonisolated static func load(_ url: URL) async -> UIImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 360,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary).map { UIImage(cgImage: $0) }
    }
}
