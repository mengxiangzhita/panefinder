import AppKit
import PDFKit
import QuickLookUI
import SwiftUI

enum PreviewContent {
    case loading
    case folder(childCount: Int, subFolders: Int)
    case pdf(PDFDocument, pageCount: Int)
    case image(NSImage, pixelSize: CGSize)
    case text(String, lineCount: Int, truncated: Bool)
    case archive([ArchiveEntry])
    case quickLook(URL)
}

struct FilePreviewPanel: View {
    @ObservedObject var tab: PaneTabState
    @ObservedObject var appState: AppState
    @ObservedObject private var l10n = L10nStore.shared

    @State private var content: PreviewContent = .loading
    @State private var permissions: String = "--"
    @State private var loadedURL: URL?
    @State private var wrapText: Bool = true
    @State private var showMetadata: Bool = true

    var body: some View {
        VStack(spacing: 0) {
            if let item = tab.primarySelectedItem {
                previewHeader(for: item)
                Divider()
                previewCanvas(for: item)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                Divider()
                metadataFooter(for: item)
            } else {
                emptyPlaceholder
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
        .task(id: tab.primarySelectedItem?.url) {
            if let item = tab.primarySelectedItem {
                await loadContent(for: item)
            } else {
                loadedURL = nil
                content = .loading
            }
        }
    }

    private func previewHeader(for item: FileItem) -> some View {
        HStack(spacing: 8) {
            Image(nsImage: ThumbnailCache.shared.fastListIcon(for: item))
                .resizable()
                .frame(width: 18, height: 18)

            VStack(alignment: .leading, spacing: 1) {
                Text(item.name)
                    .font(.system(size: 12.5, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(subtitle(for: item))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            if case .text(let str, _, _) = content {
                Button {
                    wrapText.toggle()
                } label: {
                    Image(systemName: wrapText ? "text.word.spacing" : "arrow.right.to.line")
                        .font(.system(size: 11))
                        .foregroundStyle(wrapText ? Color.accentColor : .secondary)
                        .frame(width: 24, height: 22)
                }
                .buttonStyle(.plain)
                .help(wrapText ? L("取消自动换行", "Disable Word Wrap") : L("开启自动换行", "Enable Word Wrap"))

                Button {
                    FileService.copyTextToPasteboard(str)
                    appState.showStatus(L("已复制预览文本内容", "Copied preview text"))
                } label: {
                    Image(systemName: "doc.on.doc")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 22)
                }
                .buttonStyle(.plain)
                .help(L("复制文件内容", "Copy File Content"))
            }

            let isPinned = FileAnnotationStore.shared.isPinned(item.url)
            Button {
                appState.togglePinFiles([item.url])
            } label: {
                Image(systemName: isPinned ? "pin.fill" : "pin")
                    .font(.system(size: 11))
                    .foregroundStyle(isPinned ? Color.orange : .secondary)
                    .frame(width: 24, height: 22)
            }
            .buttonStyle(.plain)
            .help(isPinned ? L("取消置顶", "Unpin from Top") : L("置顶到目录列表顶部", "Pin to Top"))

            Button {
                appState.annotationTarget = item
            } label: {
                let hasNote = FileAnnotationStore.shared.note(for: item.url) != nil
                Image(systemName: hasNote ? "tag.square.fill" : "note.text.badge.plus")
                    .font(.system(size: 11))
                    .foregroundStyle(hasNote ? Color.orange : .secondary)
                    .frame(width: 24, height: 22)
            }
            .buttonStyle(.plain)
            .help(L("置顶与添加标注（核心配置说明）", "Pin & Annotate"))

            Button {
                appState.previewSelected()
            } label: {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 22)
            }
            .buttonStyle(.plain)
            .help(L("弹窗大图预览 (Space)", "Quick Look (Space)"))

            Button {
                appState.openItem(item, in: appState.activePane)
            } label: {
                Image(systemName: "arrow.up.forward.square")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 22)
            }
            .buttonStyle(.plain)
            .help(L("用默认应用打开 (Enter)", "Open in Default App (Enter)"))

            Button {
                appState.togglePreviewPanel()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(.plain)
            .help(L("收起预览面板 (⌘I)", "Hide Preview Panel (⌘I)"))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color(nsColor: .textBackgroundColor).opacity(0.8))
    }

    private func subtitle(for item: FileItem) -> String {
        switch content {
        case .pdf(_, let pages):
            return L("PDF · \(pages) 页 · \(item.formattedSize)", "PDF · \(pages) pages · \(item.formattedSize)")
        case .image(_, let px):
            return "\(item.kind) · \(Int(px.width)) × \(Int(px.height)) · \(item.formattedSize)"
        case .text(_, let lines, let truncated):
            return L("\(item.kind) · \(lines) 行\(truncated ? "（前 64KB）" : "") · \(item.formattedSize)",
                     "\(item.kind) · \(lines) lines\(truncated ? " (first 64KB)" : "") · \(item.formattedSize)")
        case .archive(let entries):
            return L("压缩包 · 含 \(entries.count) 项 · \(item.formattedSize)",
                     "Archive · \(entries.count) entries · \(item.formattedSize)")
        case .folder(let total, let dirs):
            return L("文件夹 · 共 \(total) 项（\(dirs) 个子目录）",
                     "Folder · \(total) items (\(dirs) folders)")
        default:
            return item.isNavigableFolder ? L("文件夹", "Folder") : "\(item.kind) · \(item.formattedSize)"
        }
    }

    @ViewBuilder
    private func previewCanvas(for item: FileItem) -> some View {
        switch content {
        case .loading:
            VStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(L("正在加载预览...", "Loading preview..."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

        case .pdf(let doc, _):
            NativePDFPreview(document: doc)
                .background(Color(nsColor: .textBackgroundColor))

        case .image(let img, _):
            GeometryReader { geo in
                ScrollView([.horizontal, .vertical], showsIndicators: false) {
                    Image(nsImage: img)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(
                            maxWidth: max(160, geo.size.width - 24),
                            maxHeight: max(160, geo.size.height - 24)
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .shadow(color: .black.opacity(0.14), radius: 6, y: 2)
                        .frame(width: geo.size.width, height: geo.size.height)
                }
            }
            .background(Color(nsColor: .textBackgroundColor).opacity(0.5))

        case .text(let text, _, _):
            if wrapText {
                ScrollView(.vertical) {
                    Text(text)
                        .font(.system(size: 11.5, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .textSelection(.enabled)
                }
                .background(Color(nsColor: .textBackgroundColor))
            } else {
                ScrollView([.horizontal, .vertical]) {
                    Text(text)
                        .font(.system(size: 11.5, design: .monospaced))
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(12)
                        .textSelection(.enabled)
                }
                .background(Color(nsColor: .textBackgroundColor))
            }

        case .archive(let entries):
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Button(L("解压到同名目录", "Extract to Subfolder")) {
                        appState.extractArchive(item.url, intoSubfolder: true)
                    }
                    Button(L("解压到当前目录", "Extract Here")) {
                        appState.extractArchive(item.url, intoSubfolder: false)
                    }
                    Spacer()
                }
                .controlSize(.small)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Color(nsColor: .controlBackgroundColor).opacity(0.4))

                Divider()

                if entries.isEmpty {
                    Text(L("压缩包为空或无法列出内容", "Archive is empty or unreadable"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(entries) { entry in
                                HStack(spacing: 6) {
                                    Image(systemName: entry.isDirectory ? "folder.fill" : "doc")
                                        .font(.system(size: 11))
                                        .foregroundStyle(entry.isDirectory ? Color.accentColor : .secondary)
                                        .frame(width: 14)
                                    Text(entry.path)
                                        .font(.system(size: 11.5, design: .monospaced))
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    Spacer()
                                    Text(entry.sizeText)
                                        .font(.system(size: 10.5, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 4)
                                Divider().opacity(0.4)
                            }
                        }
                    }
                    .background(Color(nsColor: .textBackgroundColor))
                }
            }

        case .quickLook(let url):
            EmbeddedQuickLookView(url: url)
                .background(Color(nsColor: .textBackgroundColor))

        case .folder(let total, let dirs):
            VStack(spacing: 12) {
                Image(nsImage: ThumbnailCache.shared.fullIcon(for: item.url, size: 96))
                    .resizable()
                    .frame(width: 84, height: 84)
                Text(item.name)
                    .font(.system(size: 14, weight: .semibold))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16)
                Text(L("包含 \(total) 个项目（\(dirs) 个文件夹，\(max(0, total - dirs)) 个文件）",
                       "\(total) items (\(dirs) folders, \(max(0, total - dirs)) files)"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                if let computed = item.computedFolderSize {
                    Text(L("总占用: \(ByteCountFormatter.string(fromByteCount: computed, countStyle: .file))",
                           "Total size: \(ByteCountFormatter.string(fromByteCount: computed, countStyle: .file))"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.accentColor)
                }
                HStack(spacing: 8) {
                    Button(L("进入文件夹", "Open Folder")) {
                        appState.openItem(item, in: appState.activePane)
                    }
                    .controlSize(.small)
                    Button(L("打开终端", "Open Terminal")) {
                        FileService.openInTerminal(directory: item.url)
                    }
                    .controlSize(.small)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func metadataFooter(for item: FileItem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Button {
                    withAnimation(.easeInOut(duration: 0.14)) {
                        showMetadata.toggle()
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: showMetadata ? "chevron.down" : "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                        Text(L("文件属性", "File Info"))
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)

                Spacer()

                Button(L("复制路径", "Copy Path")) {
                    FileService.copyTextToPasteboard(item.url.path)
                    appState.showStatus(L("已复制路径", "Path copied"))
                }
                .font(.system(size: 10.5))
                .buttonStyle(.link)
            }

            if showMetadata {
                VStack(alignment: .leading, spacing: 4) {
                    metaLine(L("修改时间", "Modified"), item.formattedDate)
                    metaLine(L("创建时间", "Created"), item.formattedCreatedDate)
                    metaLine(L("权限", "Permissions"), permissions, mono: true)
                    HStack(spacing: 6) {
                        Text(L("标注", "Note"))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        Spacer()
                        if let note = FileAnnotationStore.shared.note(for: item.url) {
                            Button {
                                appState.annotationTarget = item
                            } label: {
                                Text(note)
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(Color.orange)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Capsule().fill(Color.orange.opacity(0.14)))
                            }
                            .buttonStyle(.plain)
                            .help(L("点击修改标注", "Click to edit note"))
                        } else {
                            Button(L("添加标注...", "Add Note...")) {
                                appState.annotationTarget = item
                            }
                            .font(.system(size: 10.5))
                            .buttonStyle(.link)
                        }
                    }
                    HStack(spacing: 6) {
                        Text(L("标签", "Tags"))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        Spacer()
                        ForEach(FinderTagColor.allCases) { preset in
                            let active = item.tags.contains { FinderTagColor.matches(tagName: $0, preset: preset) }
                            Button {
                                appState.toggleTag(preset, on: [item.url])
                            } label: {
                                Circle()
                                    .fill(Color(nsColor: preset.nsColor).opacity(active ? 1.0 : 0.25))
                                    .frame(width: 11, height: 11)
                                    .overlay(
                                        Circle().stroke(active ? Color.primary.opacity(0.5) : Color.clear, lineWidth: 1)
                                    )
                            }
                            .buttonStyle(.plain)
                            .help(active ? L("移除「\(preset.displayName)」标签", "Remove \(preset.displayName) tag")
                                         : L("添加「\(preset.displayName)」标签", "Add \(preset.displayName) tag"))
                        }
                    }
                    .padding(.vertical, 2)
                    Text(item.url.path)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                        .padding(.top, 2)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(Color(nsColor: .textBackgroundColor).opacity(0.8))
    }

    private func metaLine(_ label: String, _ value: String, mono: Bool = false) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(mono ? .system(size: 11, design: .monospaced) : .system(size: 11))
                .foregroundStyle(.primary)
        }
    }

    private var emptyPlaceholder: some View {
        ZStack(alignment: .topTrailing) {
            VStack(spacing: 14) {
                ZStack {
                    Circle()
                        .fill(Color.primary.opacity(0.045))
                        .frame(width: 56, height: 56)
                        .overlay(
                            Circle()
                                .stroke(Color.primary.opacity(0.07), lineWidth: 0.6)
                        )
                    Image(systemName: "doc.text.magnifyingglass")
                        .font(.system(size: 22, weight: .light))
                        .foregroundStyle(.secondary.opacity(0.85))
                }

                VStack(spacing: 4) {
                    Text(L("文件预览", "File Preview"))
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(.primary.opacity(0.82))
                    Text(L("选中任意 PDF、图片、代码、压缩包或文档即时预览",
                           "Select any PDF, image, code, archive, or document to preview"))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary.opacity(0.85))
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 24)
                }

                HStack(spacing: 6) {
                    shortcutChip("Space", L("大图", "QuickLook"))
                    shortcutChip("⌘I", L("收起", "Toggle"))
                    shortcutChip("⌘K", L("跳转", "Jump"))
                }
                .padding(.top, 2)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Button {
                appState.togglePreviewPanel()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(Color.primary.opacity(0.05)))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .padding(10)
            .help(L("收起预览面板 (⌘I)", "Hide Preview Panel (⌘I)"))
        }
    }

    private func shortcutChip(_ key: String, _ label: String) -> some View {
        HStack(spacing: 3.5) {
            Text(key)
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundStyle(.secondary)
            Text(label)
                .font(.system(size: 10.5))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3.5)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(Color.primary.opacity(0.04))
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(Color.primary.opacity(0.07), lineWidth: 0.5)
                )
        )
    }

    private func loadContent(for item: FileItem) async {
        let url = item.url
        loadedURL = url
        content = .loading
        permissions = "--"

        async let permsTask: String = Task.detached(priority: .utility) {
            FileService.posixPermissions(for: url)
        }.value

        if item.isNavigableFolder {
            let counts: (Int, Int) = await Task.detached(priority: .userInitiated) {
                let contents = (try? FileManager.default.contentsOfDirectory(
                    at: url,
                    includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey],
                    options: [.skipsHiddenFiles]
                )) ?? []
                var dirs = 0
                for child in contents {
                    let v = try? child.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
                    if (v?.isDirectory ?? false) && !(v?.isPackage ?? false) {
                        dirs += 1
                    }
                }
                return (contents.count, dirs)
            }.value
            let p = await permsTask
            guard loadedURL == url else { return }
            permissions = p
            content = .folder(childCount: counts.0, subFolders: counts.1)
            return
        }

        // 1. Archive inspection (.zip / .tar.gz / .tgz / .tar)
        if ArchiveAndSearchService.isSupportedArchive(url) {
            let entries = await ArchiveAndSearchService.listArchiveEntries(at: url)
            let p = await permsTask
            guard loadedURL == url else { return }
            permissions = p
            content = .archive(entries)
            return
        }

        let ext = item.pathExtension

        // 2. Native PDFKit multi-page interactive PDF preview
        if ext == "pdf" {
            let doc: PDFDocument? = await Task.detached(priority: .userInitiated) {
                PDFDocument(url: url)
            }.value
            let p = await permsTask
            guard loadedURL == url else { return }
            permissions = p
            if let doc {
                content = .pdf(doc, pageCount: doc.pageCount)
            } else {
                content = .quickLook(url)
            }
            return
        }

        // 3. Native high-res Image preview (read Data off-main, build NSImage on MainActor -> zero Sendable warnings)
        let imageExts: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "bmp", "tiff", "tif", "ico"]
        if imageExts.contains(ext) {
            let rawData: Data? = await Task.detached(priority: .userInitiated) {
                try? Data(contentsOf: url)
            }.value
            let p = await permsTask
            guard loadedURL == url else { return }
            permissions = p
            if let rawData, let img = NSImage(data: rawData) {
                var pxSize = img.size
                if let rep = img.representations.first, rep.pixelsWide > 0 && rep.pixelsHigh > 0 {
                    pxSize = CGSize(width: rep.pixelsWide, height: rep.pixelsHigh)
                }
                content = .image(img, pixelSize: pxSize)
            } else {
                content = .quickLook(url)
            }
            return
        }

        // 4. Rich scrollable Text / Code / Log preview (up to 64 KB)
        let textPreview: (String, Int, Bool)? = await Task.detached(priority: .userInitiated) {
            guard let snippet = FileService.textPreviewSnippet(for: url, maxBytes: 65_536) else { return nil }
            let lines = snippet.split(separator: "\n", omittingEmptySubsequences: false).count
            let truncated = item.size > 65_536
            return (snippet, lines, truncated)
        }.value

        let p = await permsTask
        guard loadedURL == url else { return }
        permissions = p

        if let (str, lines, truncated) = textPreview {
            content = .text(str, lineCount: lines, truncated: truncated)
        } else {
            // 5. Universal embedded macOS QuickLook
            content = .quickLook(url)
        }
    }
}

private struct NativePDFPreview: NSViewRepresentable {
    let document: PDFDocument

    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        view.displaysPageBreaks = true
        view.backgroundColor = .textBackgroundColor
        view.document = document
        return view
    }

    func updateNSView(_ nsView: PDFView, context: Context) {
        if nsView.document !== document {
            nsView.document = document
            nsView.autoScales = true
        }
    }
}

private struct EmbeddedQuickLookView: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> NSView {
        let container = NSView()
        if let qlView = QLPreviewView(frame: .zero, style: .normal) {
            qlView.autostarts = true
            qlView.shouldCloseWithWindow = false
            qlView.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(qlView)
            NSLayoutConstraint.activate([
                qlView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                qlView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                qlView.topAnchor.constraint(equalTo: container.topAnchor),
                qlView.bottomAnchor.constraint(equalTo: container.bottomAnchor)
            ])
            qlView.previewItem = url as NSURL
        }
        return container
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        if let qlView = nsView.subviews.first as? QLPreviewView {
            if (qlView.previewItem as? URL) != url {
                qlView.previewItem = url as NSURL
            }
        }
    }
}
