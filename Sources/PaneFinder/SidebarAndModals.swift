import AppKit
import SwiftUI

struct VisualEffectBackground: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    let blendingMode: NSVisualEffectView.BlendingMode

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .followsWindowActiveState
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
    }
}

struct SidebarView: View {
    @ObservedObject var appState: AppState
    @ObservedObject private var l10n = L10nStore.shared
    @State private var showTagsSection: Bool = false

    private var quickPlaces: [(name: String, icon: String, url: URL)] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return [
            (L("主目录", "Home"), "house", home),
            (L("桌面", "Desktop"), "menubar.dock.rectangle", home.appendingPathComponent("Desktop")),
            (L("下载", "Downloads"), "arrow.down.circle", home.appendingPathComponent("Downloads")),
            (L("文稿", "Documents"), "doc", home.appendingPathComponent("Documents")),
            (L("应用程序", "Applications"), "square.grid.2x2", URL(fileURLWithPath: "/Applications")),
            (L("根目录", "Root"), "internaldrive", URL(fileURLWithPath: "/"))
        ]
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 1) {
                    sectionHeader(L("个人收藏", "Favorites"))
                    ForEach(quickPlaces, id: \.url) { place in
                        SidebarPlaceRow(
                            name: place.name,
                            icon: place.icon,
                            iconTint: Color.accentColor,
                            isCurrent: appState.activeTab.currentURL.standardizedFileURL == place.url.standardizedFileURL,
                            onTap: {
                                appState.activeTab.navigate(to: place.url)
                                appState.persistState()
                            }
                        )
                    }
                }

                if !appState.favorites.isEmpty {
                    VStack(alignment: .leading, spacing: 1) {
                        sectionHeader(L("已固定", "Pinned"))
                        ForEach(appState.favorites) { fav in
                            FavoriteSidebarRow(
                                fav: fav,
                                isCurrent: appState.activeTab.currentURL.standardizedFileURL == fav.url.standardizedFileURL,
                                onNavigate: {
                                    appState.activeTab.navigate(to: fav.url)
                                    appState.persistState()
                                },
                                onRemove: {
                                    appState.removeFavorite(fav)
                                    appState.showStatus(L("已取消收藏 \(fav.name)", "Unpinned \(fav.name)"))
                                }
                            )
                        }
                    }
                }

                if !appState.volumes.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            sectionHeader(L("位置", "Locations"))
                            Spacer()
                            Button {
                                appState.refreshVolumes()
                            } label: {
                                Image(systemName: "arrow.clockwise")
                                    .font(.system(size: 10))
                                    .foregroundStyle(.tertiary)
                            }
                            .buttonStyle(.plain)
                            .padding(.trailing, 8)
                            .help(L("刷新磁盘列表", "Refresh Volumes"))
                        }
                        ForEach(appState.volumes) { vol in
                            volumeRow(vol)
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 2) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.14)) {
                            showTagsSection.toggle()
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: showTagsSection ? "chevron.down" : "chevron.right")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(.tertiary)
                                .frame(width: 10)
                            Text(L("标签", "Tags"))
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.secondary.opacity(0.85))
                            Spacer()
                            if !showTagsSection {
                                if let activeTag = appState.activeTab.activeTagFilter {
                                    Circle()
                                        .fill(Color(nsColor: activeTag.nsColor))
                                        .frame(width: 7, height: 7)
                                } else {
                                    HStack(spacing: 2.5) {
                                        ForEach([FinderTagColor.red, .orange, .blue], id: \.self) { t in
                                            Circle()
                                                .fill(Color(nsColor: t.nsColor).opacity(0.65))
                                                .frame(width: 5.5, height: 5.5)
                                        }
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(showTagsSection ? L("收起标签列表", "Collapse Tags") : L("展开 Finder 彩色标签", "Expand Finder Tags"))

                    if showTagsSection {
                        ForEach(FinderTagColor.allCases) { tag in
                            let active = appState.activeTab.activeTagFilter == tag
                            Button {
                                if active {
                                    appState.activeTab.clearSearch()
                                } else {
                                    appState.activeTab.showTaggedFiles(tag)
                                }
                            } label: {
                                HStack(spacing: 8) {
                                    Circle()
                                        .fill(Color(nsColor: tag.nsColor))
                                        .frame(width: 9, height: 9)
                                        .padding(.leading, 4)
                                    Text(tag.displayName)
                                        .font(.system(size: 12.5, weight: active ? .medium : .regular))
                                        .foregroundStyle(.primary)
                                    Spacer()
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4.5)
                                .background(
                                    RoundedRectangle(cornerRadius: 6)
                                        .fill(active ? Color.primary.opacity(0.09) : Color.clear)
                                )
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.top, 8)
            .padding(.bottom, 14)
        }
        .frame(width: 184)
        .frame(maxHeight: .infinity)
        .background(VisualEffectBackground(material: .sidebar, blendingMode: .behindWindow))
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.secondary.opacity(0.85))
            .padding(.horizontal, 8)
            .padding(.bottom, 3)
    }

    private func volumeRow(_ vol: VolumeInfo) -> some View {
        let current = appState.activeTab.currentURL.standardizedFileURL == vol.url.standardizedFileURL
        return Button {
            appState.activeTab.navigate(to: vol.url)
            appState.persistState()
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 7) {
                    Image(systemName: vol.url.path == "/" ? "internaldrive" : "externaldrive")
                        .font(.system(size: 12.5, weight: .regular))
                        .foregroundStyle(current ? Color.accentColor : .secondary)
                        .frame(width: 16)
                    Text(vol.name)
                        .font(.system(size: 12.5, weight: current ? .medium : .regular))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Spacer()
                }
                if vol.totalCapacity > 0 {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.primary.opacity(0.08))
                            Capsule()
                                .fill(vol.usedFraction > 0.88 ? Color.orange.opacity(0.85) : Color.accentColor.opacity(0.75))
                                .frame(width: max(4, geo.size.width * vol.usedFraction))
                        }
                    }
                    .frame(height: 3.5)
                    Text(L("可用 \(vol.availableText)", "\(vol.availableText) free"))
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 7)
                    .fill(current ? Color.accentColor.opacity(0.13) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct SidebarPlaceRow: View {
    let name: String
    let icon: String
    let iconTint: Color
    let isCurrent: Bool
    let onTap: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: isCurrent ? .medium : .regular))
                    .foregroundStyle(isCurrent ? Color.accentColor : iconTint.opacity(0.9))
                    .frame(width: 18)
                Text(name)
                    .font(.system(size: 13, weight: isCurrent ? .medium : .regular))
                    .foregroundStyle(isCurrent ? Color.accentColor : .primary)
                    .lineLimit(1)
                Spacer()
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5.5)
            .background(
                RoundedRectangle(cornerRadius: 7)
                    .fill(isCurrent ? Color.accentColor.opacity(0.13) : (isHovered ? Color.primary.opacity(0.045) : Color.clear))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

struct FavoriteSidebarRow: View {
    let fav: FavoritePlace
    let isCurrent: Bool
    let onNavigate: () -> Void
    let onRemove: () -> Void

    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 6) {
            Button(action: onNavigate) {
                HStack(spacing: 8) {
                    Image(systemName: "star.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.orange.opacity(0.9))
                        .frame(width: 18)
                    Text(fav.name)
                        .font(.system(size: 13, weight: isCurrent ? .medium : .regular))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Spacer(minLength: 2)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isHovered {
                Button(action: onRemove) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 16, height: 16)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(L("取消收藏", "Unpin"))
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5.5)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(isCurrent ? Color.primary.opacity(0.09) : (isHovered ? Color.primary.opacity(0.045) : Color.clear))
        )
        .onHover { isHovered = $0 }
        .contextMenu {
            Button(L("取消收藏", "Unpin"), role: .destructive, action: onRemove)
        }
    }
}

struct RenameSheet: View {
    let item: FileItem
    let onCommit: (String) -> Void
    let onCancel: () -> Void

    @State private var name: String
    @FocusState private var focused: Bool

    init(item: FileItem, onCommit: @escaping (String) -> Void, onCancel: @escaping () -> Void) {
        self.item = item
        self.onCommit = onCommit
        self.onCancel = onCancel
        _name = State(initialValue: item.name)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L("重命名", "Rename"))
                .font(.headline)
            TextField(L("新名称", "New Name"), text: $name)
                .textFieldStyle(.roundedBorder)
                .focused($focused)
                .onSubmit { onCommit(name) }
            HStack {
                Spacer()
                Button(L("取消", "Cancel")) { onCancel() }
                    .keyboardShortcut(.cancelAction)
                Button(L("确定", "OK")) { onCommit(name) }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 360)
        .onAppear {
            DispatchQueue.main.async { focused = true }
        }
    }
}

struct FileInfoSheet: View {
    let item: FileItem
    let onClose: () -> Void

    @State private var permissions: String = "--"

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(nsImage: ThumbnailCache.shared.fullIcon(for: item.url, size: 42))
                    .resizable()
                    .frame(width: 42, height: 42)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name)
                        .font(.headline)
                        .lineLimit(2)
                    Text(item.kind)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            Divider()

            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 8) {
                GridRow {
                    Text(L("路径", "Path")).foregroundStyle(.secondary)
                    Text(item.url.path)
                        .font(.system(size: 12, design: .monospaced))
                        .textSelection(.enabled)
                }
                GridRow {
                    Text(L("大小", "Size")).foregroundStyle(.secondary)
                    Text(item.isDirectoryBacked
                         ? (item.computedFolderSize != nil ? item.formattedSize : L("文件夹", "Folder"))
                         : L("\(item.formattedSize) (\(item.size) 字节)", "\(item.formattedSize) (\(item.size) bytes)"))
                }
                GridRow {
                    Text(L("创建时间", "Created")).foregroundStyle(.secondary)
                    Text(item.formattedCreatedDate)
                }
                GridRow {
                    Text(L("修改时间", "Modified")).foregroundStyle(.secondary)
                    Text(item.formattedDate)
                }
                GridRow {
                    Text(L("POSIX 权限", "Permissions")).foregroundStyle(.secondary)
                    Text(permissions)
                        .font(.system(size: 12, design: .monospaced))
                }
            }
            .font(.system(size: 12.5))

            HStack {
                Button(L("复制路径", "Copy Path")) {
                    FileService.copyTextToPasteboard(item.url.path)
                }
                Spacer()
                Button(L("关闭", "Close")) { onClose() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 440)
        .onAppear {
            permissions = FileService.posixPermissions(for: item.url)
        }
    }
}

struct ShortcutsHelpPopover: View {
    @ObservedObject private var l10n = L10nStore.shared

    private var shortcuts: [(String, String)] {
        [
            ("⌘K / ⌘⇧P", L("快速跳转（最近目录 / 工作区 / 命令面板）", "Quick Jump (Recent / Workspaces / Commands)")),
            ("⌘L + Tab", L("编辑地址栏 + Tab 自动补全目录名", "Edit path bar + Tab directory completion")),
            ("Enter", L("打开文件夹 / 默认应用打开文件", "Open folder / Open file in default app")),
            ("F2", L("原地重命名（多选时自动进批量重命名）", "Inline rename (Batch rename on multi-select)")),
            ("⌘⇧R", L("批量重命名（正则 / 前后缀 / 自动编号）", "Batch rename (Regex / Affix / Numbering)")),
            ("⌘Z", L("撤销上一步重命名 / 移动 / 复制", "Undo last rename / move / copy")),
            ("Backspace", L("返回上一级目录", "Go to parent folder")),
            ("⌘X / ⌘C / ⌘V", L("真正剪切 / 复制 / 粘贴（含冲突确认）", "Cut / Copy / Paste (with conflict dialog)")),
            ("Delete / ⌘⌫", L("安全移入废纸篓", "Move to Trash")),
            ("Space / ⌘I", L("QuickLook 大图预览 / 右侧预览面板", "QuickLook / Toggle right preview panel")),
            ("⌘F / ⌘⇧F", L("当前目录筛选 / 递归子目录深度搜索", "Filter current folder / Recursive search")),
            ("⌘B", L("显示 / 隐藏文件暂存架", "Toggle File Stash Shelf")),
            ("⌘⇧S", L("计算当前目录所有子文件夹大小", "Calculate all folder sizes")),
            ("Tab", L("切换活动窗格", "Switch active pane")),
            ("⌘L", L("编辑 / 粘贴路径地址栏", "Edit / paste address bar")),
            ("⌘T / ⌘W", L("新建 / 关闭窗格标签页", "New / Close tab")),
            ("⌘1 / 2 / 3 / 4", L("切单栏 / 左右 / 上下 / 四窗格", "Single / Dual H / Dual V / Quad layout")),
            ("⌘⇧.", L("显示 / 隐藏隐藏文件", "Show / hide hidden files")),
            ("F5 / ⌘R", L("刷新当前目录", "Refresh current directory"))
        ]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("Windows 风格快捷键", "Keyboard Shortcuts"))
                .font(.headline)
            Divider()
            ForEach(shortcuts, id: \.0) { key, desc in
                HStack {
                    Text(key)
                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                        .frame(width: 118, alignment: .leading)
                    Text(desc)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    Spacer()
                }
            }
        }
        .padding(14)
        .frame(width: 365)
    }
}

struct FileAnnotationSheet: View {
    let item: FileItem
    let onSave: (Bool, String) -> Void
    let onClear: () -> Void
    let onCancel: () -> Void

    @State private var isPinned: Bool = true
    @State private var noteText: String = ""
    @FocusState private var noteFocused: Bool

    private var presets: [String] {
        L10nStateLock.shared.isEnglish
            ? ["Core Config", "Env", "Entry", "Docs", "Prod", "TODO"]
            : ["核心配置", "环境变量", "入口文件", "重要文档", "生产配置", "待核对"]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(nsImage: ThumbnailCache.shared.fullIcon(for: item.url, size: 32))
                    .resizable()
                    .frame(width: 30, height: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("置顶与标注", "Pin & Annotate"))
                        .font(.headline)
                    Text(item.name)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }

            Toggle(L("置顶到目录列表顶部（隐藏文件置顶后也会保持可见）", "Pin to top of folder (pinned dotfiles stay visible)"), isOn: $isPinned)
                .font(.system(size: 12.5))

            VStack(alignment: .leading, spacing: 6) {
                Text(L("自定义标注（将在文件名旁以徽标显示，并支持 ⌘K 搜索）", "Custom note (shown as badge next to filename & searchable via ⌘K)"))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                TextField(L("例如：核心配置 / 生产库连接 / 路由入口", "e.g., Core Config / Prod DB / Entrypoint"), text: $noteText)
                    .textFieldStyle(.roundedBorder)
                    .focused($noteFocused)
                    .onSubmit { onSave(isPinned, noteText) }

                HStack(spacing: 6) {
                    ForEach(presets, id: \.self) { preset in
                        Button(preset) {
                            noteText = preset
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background(
                            Capsule().fill(noteText == preset ? Color.orange.opacity(0.2) : Color.primary.opacity(0.06))
                        )
                        .foregroundStyle(noteText == preset ? Color.orange : .secondary)
                    }
                }
            }

            HStack {
                if FileAnnotationStore.shared.annotation(for: item.url) != nil {
                    Button(L("清除标注", "Clear"), role: .destructive) {
                        onClear()
                    }
                }
                Spacer()
                Button(L("取消", "Cancel")) { onCancel() }
                    .keyboardShortcut(.cancelAction)
                Button(L("保存", "Save")) { onSave(isPinned, noteText) }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 440)
        .onAppear {
            if let existing = FileAnnotationStore.shared.annotation(for: item.url) {
                isPinned = existing.isPinned
                noteText = existing.note
            } else {
                isPinned = true
                noteText = ""
            }
            DispatchQueue.main.async { noteFocused = true }
        }
    }
}
