# 推し箱 · Oshibako

<p align="center">
  <img src="AppStore/web/icon.png" width="128" alt="推し箱 icon">
</p>

<p align="center">
  <a href="#-中文">中文</a> ·
  <a href="#-日本語">日本語</a> ·
  <a href="#-english">English</a>
</p>

<p align="center">
  <a href="https://akisui.github.io/anime-album/">技术支持 / Support</a> ·
  <a href="https://akisui.github.io/anime-album/privacy.html">隐私政策 / Privacy</a>
</p>

---

## 🇨🇳 中文

### 概述

推し箱是一个私密相册，适合存放不想放进系统相册的照片、视频和 PDF。内容可以隐藏、可以用面容 ID 上锁，只保存在你的设备和你自己的 iCloud 里。交互尽量对齐 iOS 原生「照片」App。

iOS / iPadOS 18+，SwiftUI + SwiftData，零第三方依赖。无账号、无广告、无统计，除可选的 iCloud 同步外不联网。

### 功能

- **隐藏与上锁** — 照片和相簿都能单独隐藏；打开 App、查看隐藏内容时可要求面容 ID / 触控 ID；离开 App 后隐藏内容自动收起。每页可选「不显示隐藏的 / 只显示隐藏的 / 全部显示」。
- **导入** — 从照片图库（含实况照片、视频）、「文件」、iPad 拖入导入，按内容 SHA-256 去重。从文件多选导入按文件名自然排序（2 在 10 前）。从照片图库导入后，可选择从系统相册删除原图（只删确认已保存的项目）。
- **图片合成 PDF** — 选几张图片，按顺序一页一张合成一份 PDF：照片图库按点选先后；文件可按文件名，或自己依次点选定页序。图片无损：JPEG、PNG 的数据原样嵌入、不重新编码，其他格式（如 HEIC）按原像素无损保存（体积会变大）。
- **照片、视频、动图、实况照片、PDF** — 视频双击播放 / 暂停，单击呼出进度条；动图循环播放；实况照片按住播放；PDF 在查看器里逐页当图片翻看，矢量页放大后分块重绘、扫描页取原图。
- **相簿** — 新建、重命名、隐藏、设封面；长按浮起、一震动即可拖动排序（间隙排序，拖动一张只写一条记录）。
- **网格** — 捏合换列（一行 1～15 张），交互式过渡可停在中途、可退回；滑动连选；长按菜单。
- **查看器** — 自绘的打开 / 关闭过渡（从网格格子原位放大）、捏合 / 双击缩放、下拉关闭、底部胶片条；查看顺序可选从左到右 / 从上到下 / 连续长条；非破坏裁剪（随时复原）。
- **iPad** — 侧栏列出各相簿，把照片拖到侧栏的相簿上即加入；⌘N 新建相簿；外接键盘方向键移动焦点。
- **iCloud 同步（可选）** — 记录走 CloudKit 私有数据库，原图放 iCloud 云盘的 App 容器；开关在下次打开 App 时生效。尚未在真机 + iCloud 账号下完整验证。

### 技术要点

- **SwiftUI 为主，关键处桥接 UIKit**：图库与相簿共用的照片网格（`UICollectionView` + 自定义布局，承担捏合换列、拖动排序、滑动连选）、可缩放图片视图、查看器胶片条、连续长条模式。
- **查看器不走系统呈现**：挂在根视图顶层的浮层，过渡全部自绘，避免系统 zoom 过渡的背景框与重影。
- **数据**：SwiftData，模型从第一天遵守 CloudKit 约束（属性带默认值、关系可选、无 unique）；图片二进制不进数据库，原图与缩略图都在文件系统里，缩略图可随时重建。
- **PDF**：导入时逐页分析，矢量页保持矢量，整页只有图片的扫描页取出无损图片（JPEG 原样取字节，其他取原始采样值）。图片合成 PDF 的写入器（`LosslessImagePDF.swift`）自己生成 PDF 结构，保证图片数据不被转码。

### 构建与运行

需要 Xcode 26+（代码里有 iOS 26 Liquid Glass API，用 `#available` 隔开，iOS 18 照常运行）。

```bash
open AnimeAlbum.xcodeproj   # 然后按 ⌘R
```

命令行构建（模拟器，不签名）：

```bash
xcodebuild -project AnimeAlbum.xcodeproj -scheme AnimeAlbum \
  -destination 'platform=iOS Simulator,name=iPhone 16 Pro' build CODE_SIGNING_ALLOWED=NO
```

调试版支持一组环境变量用于自动化验证，例如 `SEED_DEMO=1` 在空图库生成示例图与示例相簿，`SEED_PDF=1` 追加一份示例 PDF（只在 DEBUG 下生效）。

### 目录

| 路径 | 内容 |
|---|---|
| `AnimeAlbum/App` | 入口、根视图（Tab / iPad 侧栏）、调试种子数据 |
| `AnimeAlbum/Models` | SwiftData 模型：`Photo`、`Album`、`AlbumEntry` |
| `AnimeAlbum/Services` | 导入管线、文件与缩略图存储、PDF 拆页与生成、隐私锁、iCloud |
| `AnimeAlbum/Features` | 图库、相簿、查看器、设置、首次介绍页、共用组件 |
| `AnimeAlbum/UIKitBridge` | UIKit 桥接：照片网格与布局、长按菜单、胶片条、媒体播放、侧栏拖放 |
| `AppStore` | 上架资料、截图、技术支持 / 法律网页（由 `tools/make_legal_pages.py` 从 App 内文本生成，经 GitHub Pages 发布） |
| `tools` | 图标、示例内容、商店截图、法律网页的生成脚本 |

### 路线图

- ✅ iCloud 同步（待真机验证）
- ✅ PDF 导入与逐页浏览、图片合成 PDF
- ✅ 视频、动图、实况照片
- ✅ 隐藏照片 / 相簿与面容 ID
- ⏳ 自动分类（端上 Vision / Core ML）

---

## 🇯🇵 日本語

### 概要

推し箱（Oshibako）は、システムの写真ライブラリに置きたくない写真・動画・PDF をしまっておくためのプライベートアルバムです。非表示にしたり Face ID でロックしたりでき、データはお使いの端末とご自身の iCloud にだけ保存されます。操作感は iOS 標準の「写真」アプリに合わせています。

iOS / iPadOS 18 以上、SwiftUI + SwiftData、サードパーティ依存なし。アカウント・広告・解析なし。iCloud 同期（任意）以外は通信しません。

### 機能

- **非表示とロック** — 写真・アルバムを個別に非表示。アプリを開くとき・非表示の項目を見るときに Face ID / Touch ID を要求可能。アプリを離れると非表示の項目は自動で隠れます。
- **インポート** — 写真ライブラリ（Live Photos・動画を含む）、「ファイル」、iPad のドラッグ＆ドロップから。内容の SHA-256 で重複を排除。ファイルを複数選択した場合はファイル名の自然順（2 は 10 より前）。写真ライブラリから取り込んだ後、元の写真を削除することもできます（保存を確認できた項目のみ）。
- **画像から PDF を作成** — 選んだ画像を 1 ページ 1 枚で順番どおり PDF にまとめます。写真ライブラリはタップした順、ファイルはファイル名順か自分でタップした順。画像は無劣化：JPEG・PNG はデータをそのまま埋め込み、それ以外（HEIC など）は元のピクセルを可逆で保存します（サイズは大きくなります）。
- **写真・動画・GIF・Live Photos・PDF** — 動画はダブルタップで再生 / 一時停止、PDF はビューアで 1 ページずつ画像のようにめくれます（ベクターページは拡大時に再描画）。
- **アルバム** — 作成・名前変更・非表示・カバー設定。長押しで持ち上げ、触覚フィードバックの瞬間からドラッグで並べ替え（すきま順序で 1 レコードだけ書き込み）。
- **グリッド** — ピンチで列数を切り替え（1 行 1〜15 枚、途中で止めたり戻したりできる対話的な遷移）、スワイプで連続選択。
- **ビューア** — セルから拡大する自作の遷移、ピンチ / ダブルタップでズーム、下スワイプで閉じる、フィルムストリップ。左から右 / 上から下 / 縦に連続の 3 つの表示方法。非破壊のトリミング。
- **iPad** — サイドバーに各アルバムを表示し、写真をサイドバーのアルバムへドラッグして追加。⌘N で新規アルバム。
- **iCloud 同期（任意）** — レコードは CloudKit プライベートデータベース、元画像は iCloud Drive のアプリコンテナへ。実機 + iCloud アカウントでの検証はまだです。

### ビルドと実行

Xcode 26 以上が必要です（iOS 26 の Liquid Glass API を `#available` で分けて使用。iOS 18 でも動作します）。

```bash
open AnimeAlbum.xcodeproj   # その後 ⌘R
```

### ロードマップ

- ✅ iCloud 同期（実機検証待ち）
- ✅ PDF のインポートとページ閲覧、画像から PDF を作成
- ✅ 動画・GIF・Live Photos
- ✅ 写真 / アルバムの非表示と Face ID
- ⏳ 自動分類（オンデバイスの Vision / Core ML）

---

## 🇬🇧 English

### Overview

Oshibako (推し箱) is a private album for the photos, videos and PDFs you'd rather keep out of your photo library. Hide them, lock them with Face ID — everything stays on your device and in your own iCloud. Interactions are tuned to match Apple's native Photos app.

iOS / iPadOS 18+, SwiftUI + SwiftData, no third-party dependencies. No account, no ads, no analytics; no network access except optional iCloud sync.

### Features

- **Hide & lock** — hide individual photos and albums; optionally require Face ID / Touch ID to open the app or to reveal hidden items; hidden items are tucked away again when you leave the app.
- **Import** — from the Photos picker (including Live Photos and videos), from Files, or by drag & drop on iPad, de-duplicated by SHA-256. Multi-file imports are ordered by file name, numbers compared numerically (2 before 10). After importing from Photos you can delete the originals from the system library (only items confirmed saved).
- **Images to PDF** — combine selected images into one PDF, one image per page, in order: the tap order in the Photos picker, or for files either file-name order or your own tap order. Lossless: JPEG and PNG data are embedded as-is without re-encoding; other formats (e.g. HEIC) are stored as their original pixels, losslessly (so the file gets larger).
- **Photos, videos, GIFs, Live Photos, PDFs** — double-tap to play / pause videos; PDFs page through the viewer like images, with vector pages re-rendered sharply when zoomed.
- **Albums** — create, rename, hide, set a cover; long-press lifts a photo and you can drag it the moment the haptic fires (gap-based ordering: moving one photo writes one record).
- **Grid** — pinch to change columns (1–15 per row) with an interactive transition you can pause or reverse; swipe to multi-select.
- **Viewer** — hand-built open / close transitions from the grid cell, pinch / double-tap zoom, pull to dismiss, filmstrip; left-to-right, top-to-bottom or continuous vertical reading; non-destructive crop.
- **iPad** — albums in the sidebar; drag a photo onto a sidebar album to add it; ⌘N for a new album.
- **iCloud sync (optional)** — records in the private CloudKit database, originals in the app's iCloud Drive container. Not yet fully verified on a device with an iCloud account.

### Build & run

Requires Xcode 26+ (iOS 26 Liquid Glass APIs are used behind `#available`; the app still runs on iOS 18).

```bash
open AnimeAlbum.xcodeproj   # then press ⌘R
```

### Roadmap

- ✅ iCloud sync (pending on-device verification)
- ✅ PDF import and page-by-page viewing; images to PDF
- ✅ Videos, GIFs, Live Photos
- ✅ Hidden photos / albums with Face ID
- ⏳ Automatic classification (on-device Vision / Core ML)
