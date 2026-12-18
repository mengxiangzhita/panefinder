import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct FilePaneView: View {
    @ObservedObject var pane: PaneController
    @ObservedObject var appState: AppState
    let isActive: Bool

    var body: some View {
        let multiPane = appState.layout.paneCount > 1
        VStack(spacing: 0) {
            if pane.tabs.count > 1 {
                tabBar
                Divider()
            }

            PaneTabContentView(
                pane: pane,
                tab: pane.activeTab,
                appState: appState,
                isActive: isActive,
                showActiveAccent: multiPane && isActive
            )
        }
        .background(Color(nsColor: .textBackgroundColor))
        .frame(minWidth: 240, maxWidth: .infinity, maxHeight: .infinity)
    }

    private var tabBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(pane.tabs) { tab in
                    let selected = tab.id == pane.activeTabId
                    HStack(spacing: 6) {
                        Image(systemName: "folder.fill")
                            .font(.system(size: 10.5))
                            .foregroundStyle(selected ? Color.accentColor : .secondary)
                        Text(tab.title)
                            .font(.system(size: 11.5, weight: selected ? .medium : .regular))
                            .lineLimit(1)
                        Button {
                            pane.closeTab(id: tab.id)
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 8.5, weight: .bold))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(
                        RoundedRectangle(cornerRadius: 5)
                            .fill(selected ? Color(nsColor: .textBackgroundColor) : Color.clear)
                            .shadow(color: selected ? .black.opacity(0.06) : .clear, radius: 1, y: 0.5)
                    )
                    .onTapGesture {
                        appState.setActivePane(pane.id)
                        pane.activeTabId = tab.id
                    }
                }
                Button {
                    appState.setActivePane(pane.id)
                    pane.addTab()
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(.plain)
                .help(L("新建标签页 (⌘T)", "New Tab (⌘T)"))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
        }
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.75))
    }
}

private struct PaneTabContentView: View {
    @ObservedObject var pane: PaneController
    @ObservedObject var tab: PaneTabState
    @ObservedObject var appState: AppState
    @ObservedObject private var l10n = L10nStore.shared
    let isActive: Bool
    let showActiveAccent: Bool

    @FocusState private var searchFocused: Bool
    @State private var isDropTargeted = false

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            if tab.isShowingRecursiveResults || tab.isCalculatingSizes {
                Divider()
                HStack(spacing: 8) {
                    if let activeTag = tab.activeTagFilter {
                        Circle()
                            .fill(Color(nsColor: activeTag.nsColor))
                            .frame(width: 9, height: 9)
                        Text(L("标签「\(activeTag.displayName)」：找到 \(tab.displayedItems.count) 项（右键可定位到所在目录）",
                               "Tag \"\(activeTag.displayName)\": \(tab.displayedItems.count) items (right-click to reveal folder)"))
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button(L("退出标签", "Exit Tag")) {
                            tab.clearSearch()
                        }
                        .controlSize(.mini)
                    } else if tab.isShowingRecursiveResults {
                        Image(systemName: tab.searchScope == .recursiveContent ? "doc.text.magnifyingglass" : "magnifyingglass")
                            .font(.system(size: 11))
                            .foregroundStyle(Color.accentColor)
                        Text(L("\(tab.searchScope.label)搜索“\(tab.searchQuery)”：找到 \(tab.displayedItems.count) 项（右键可定位到所在目录）",
                               "\(tab.searchScope.label) search \"\(tab.searchQuery)\": \(tab.displayedItems.count) hits (right-click to reveal)"))
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button(L("退出搜索", "Exit Search")) {
                            tab.clearSearch()
                        }
                        .controlSize(.mini)
                    } else if tab.isCalculatingSizes {
                        ProgressView().controlSize(.mini)
                        Text(L("正在统计子文件夹占用空间...", "Calculating folder sizes..."))
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color.accentColor.opacity(0.08))
            }
            Divider()
            contentArea
        }
        .onChange(of: pane.focusSearchTrigger) { _, _ in
            if isActive {
                searchFocused = true
            }
        }
    }

    private var headerBar: some View {
        HStack(spacing: 6) {
            HStack(spacing: 0) {
                navIconButton("chevron.left", disabled: !tab.canGoBack, help: L("后退 (⌘[)", "Back (⌘[)")) {
                    appState.setActivePane(pane.id)
                    tab.goBack()
                    appState.persistState()
                }
                navIconButton("chevron.right", disabled: !tab.canGoForward, help: L("前进 (⌘])", "Forward (⌘])")) {
                    appState.setActivePane(pane.id)
                    tab.goForward()
                    appState.persistState()
                }
                navIconButton("arrow.up", disabled: !tab.canGoUp, help: L("上一级 (Backspace)", "Parent Folder (Backspace)")) {
                    appState.setActivePane(pane.id)
                    tab.goUp()
                    appState.persistState()
                }
            }

            AddressBarView(
                url: tab.currentURL,
                focusTrigger: isActive ? pane.focusAddressTrigger : 0,
                onNavigate: { target in
                    appState.setActivePane(pane.id)
                    tab.navigate(to: target)
                    appState.persistState()
                },
                onCopyPath: {
                    FileService.copyTextToPasteboard(tab.currentURL.path)
                    appState.showStatus(L("已复制路径: \(tab.currentURL.path)", "Copied path: \(tab.currentURL.path)"))
                },
                onError: { msg in
                    appState.showStatus(msg)
                }
            )
            .frame(minWidth: 72, maxWidth: .infinity)
            .layoutPriority(1)

            // Compact Search bar with scope selector (Current / Subfolders / File Content via fd & rg)
            HStack(spacing: 3) {
                Menu {
                    ForEach(SearchScope.allCases) { scope in
                        Button {
                            appState.setActivePane(pane.id)
                            tab.searchScope = scope
                        } label: {
                            HStack {
                                Text(scope.label)
                                if tab.searchScope == scope {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    Image(systemName: tab.searchScope == .current ? "magnifyingglass" : (tab.searchScope == .recursiveName ? "folder.badge.questionmark" : "doc.text.magnifyingglass"))
                        .font(.system(size: 10))
                        .foregroundStyle(tab.searchScope == .current ? .secondary : Color.accentColor)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help(L("搜索范围（当前：\(tab.searchScope.label)）— 点击切换当前目录 / 子目录文件名 / 文件内容",
                        "Search scope (\(tab.searchScope.label)) — Current folder / Subfolder names / File content"))

                TextField(tab.searchScope == .current ? L("筛选", "Filter") : tab.searchScope.label, text: $tab.searchQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11.5))
                    .frame(width: (searchFocused || tab.searchScope != .current || !tab.searchQuery.isEmpty) ? 76 : 46)
                    .focused($searchFocused)
                    .onSubmit {
                        if tab.searchScope != .current {
                            tab.runRecursiveSearch()
                        }
                    }

                if tab.isSearching {
                    ProgressView().controlSize(.mini)
                } else if !tab.searchQuery.isEmpty || tab.isShowingRecursiveResults {
                    Button {
                        tab.clearSearch()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 7)
                    .fill(Color(nsColor: .controlBackgroundColor))
                    .overlay(
                        RoundedRectangle(cornerRadius: 7)
                            .stroke(
                                (searchFocused || tab.searchScope != .current)
                                    ? Color.accentColor.opacity(0.65)
                                    : Color.primary.opacity(0.11),
                                lineWidth: (searchFocused || tab.searchScope != .current) ? 1.2 : 0.6
                            )
                    )
            )

            // View & tab controls
            HStack(spacing: 1) {
                navIconButton(
                    tab.viewMode == .list ? "square.grid.2x2" : "list.bullet",
                    disabled: false,
                    help: tab.viewMode == .list ? L("切换到缩略图视图", "Switch to Grid View") : L("切换到列表视图", "Switch to List View")
                ) {
                    appState.setActivePane(pane.id)
                    tab.viewMode = (tab.viewMode == .list) ? .grid : .list
                }

                Button {
                    appState.setActivePane(pane.id)
                    tab.toggleHidden()
                } label: {
                    Image(systemName: tab.showHidden ? "eye" : "eye.slash")
                        .font(.system(size: 11))
                        .foregroundStyle(tab.showHidden ? Color.accentColor : .secondary)
                        .frame(width: 21, height: 22)
                }
                .buttonStyle(.plain)
                .help(L("显示/隐藏隐藏文件 (⌘⇧.)", "Toggle Hidden Files (⌘⇧.)"))

                navIconButton("plus.rectangle.on.rectangle", disabled: false, help: L("新建标签页 (⌘T)", "New Tab (⌘T)")) {
                    appState.setActivePane(pane.id)
                    pane.addTab()
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            ZStack(alignment: .top) {
                Color(nsColor: .textBackgroundColor)
                if showActiveAccent {
                    Color.accentColor.opacity(0.035)
                    Capsule()
                        .fill(Color.accentColor.opacity(0.75))
                        .frame(width: 44, height: 2.5)
                        .padding(.top, 1)
                }
            }
        )
        .opacity(isActive ? 1.0 : 0.84)
    }

    private func navIconButton(_ icon: String, disabled: Bool, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(disabled ? .quaternary : .secondary)
                .frame(width: 21, height: 22)
                .contentShape(Rectangle())
        }
        .disabled(disabled)
        .buttonStyle(.plain)
        .help(help)
    }

    @ViewBuilder
    private var contentArea: some View {
        ZStack {
            if let err = tab.errorMessage {
                VStack(spacing: 10) {
                    Image(systemName: "lock.shield")
                        .font(.system(size: 30))
                        .foregroundStyle(.secondary)
                    Text(L("无法访问目录", "Cannot Access Folder"))
                        .font(.headline)
                    Text(err)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 28)
                    Button(L("返回上一级", "Go Up")) {
                        tab.goUp()
                    }
                    .controlSize(.small)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if tab.displayedItems.isEmpty && !tab.isLoading {
                VStack(spacing: 8) {
                    Image(systemName: tab.searchQuery.isEmpty ? "folder" : "magnifyingglass")
                        .font(.system(size: 28))
                        .foregroundStyle(.tertiary)
                    Text(tab.searchQuery.isEmpty
                         ? L("此文件夹为空", "This folder is empty")
                         : L("没有匹配“\(tab.searchQuery)”的项目", "No items matching \"\(tab.searchQuery)\""))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .contextMenu { emptyAreaMenu }
            } else {
                if tab.viewMode == .list {
                    NativeFileTableView(
                        pane: pane,
                        tab: tab,
                        appState: appState,
                        isActive: isActive
                    )
                } else {
                    gridView
                }
            }

            if isDropTargeted {
                RoundedRectangle(cornerRadius: 6)
                    .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [6]))
                    .padding(6)
                    .allowsHitTesting(false)
            }
        }
        .onDrop(of: [UTType.fileURL], isTargeted: $isDropTargeted) { providers in
            guard tab.viewMode == .grid || tab.displayedItems.isEmpty else { return false }
            return handleDrop(providers: providers, destination: tab.currentURL)
        }
    }

    private var gridView: some View {
        let cellMin = max(84, CGFloat(appState.gridItemSize) + 28)
        let columns = [GridItem(.adaptive(minimum: cellMin, maximum: cellMin + 28), spacing: 14)]
        return ScrollView {
            LazyVGrid(columns: columns, spacing: 14) {
                ForEach(tab.displayedItems) { item in
                    FileGridCellView(
                        item: item,
                        iconDimension: CGFloat(appState.gridItemSize),
                        isSelected: tab.selection.contains(item.url),
                        isCut: appState.clipboard.cutSet.contains(item.url),
                        isPaneActive: isActive,
                        onSelect: { extend, range in
                            appState.setActivePane(pane.id)
                            tab.selectItem(item, extend: extend, range: range)
                            QuickLookCoordinator.shared.updateSelectionIfVisible(Array(tab.selection))
                        },
                        onOpen: {
                            appState.openItem(item, in: pane)
                        }
                    )
                    .contextMenu { itemContextMenu(for: item) }
                }
            }
            .padding(16)
        }
        .background(Color(nsColor: .textBackgroundColor))
        .contentShape(Rectangle())
        .onTapGesture {
            appState.setActivePane(pane.id)
            tab.selection.removeAll()
        }
        .contextMenu { emptyAreaMenu }
    }

    @ViewBuilder
    private func itemContextMenu(for item: FileItem) -> some View {
        Button(L("打开 (Enter)", "Open (Enter)")) { appState.openItem(item, in: pane) }
        Button(L("快速预览 (Space)", "Quick Look (Space)")) {
            if !tab.selection.contains(item.url) { tab.selection = [item.url] }
            appState.previewSelected()
        }
        Divider()
        Button(L("剪切 (⌘X)", "Cut (⌘X)")) {
            if !tab.selection.contains(item.url) { tab.selection = [item.url] }
            appState.cutSelected(from: pane)
        }
        Button(L("复制 (⌘C)", "Copy (⌘C)")) {
            if !tab.selection.contains(item.url) { tab.selection = [item.url] }
            appState.copySelected(from: pane)
        }
        Button(L("粘贴到此目录 (⌘V)", "Paste Here (⌘V)")) { appState.pasteInto(pane: pane) }
        Divider()
        Button(L("重命名 (F2)", "Rename (F2)")) {
            appState.setActivePane(pane.id)
            appState.beginRename(for: item)
        }
        if tab.selection.count > 1 {
            Button(L("批量重命名...", "Batch Rename...")) {
                appState.beginBatchRename(from: pane)
            }
        }
        Button(L("加入暂存架", "Add to Stash Shelf")) {
            if !tab.selection.contains(item.url) { tab.selection = [item.url] }
            appState.addSelectedToStash(from: pane)
        }
        Button(FileAnnotationStore.shared.isPinned(item.url) ? L("取消置顶", "Unpin from Top") : L("置顶到顶部", "Pin to Top")) {
            let targets = tab.selection.contains(item.url) ? Array(tab.selection) : [item.url]
            appState.togglePinFiles(targets)
        }
        Button(FileAnnotationStore.shared.note(for: item.url) != nil ? L("编辑置顶与标注...", "Edit Pin & Note...") : L("添加标注...", "Add Note...")) {
            appState.annotationTarget = item
        }
        Menu(L("压缩", "Compress")) {
            Button(L("压缩为 ZIP", "Compress as ZIP")) {
                if !tab.selection.contains(item.url) { tab.selection = [item.url] }
                appState.compressSelected(asTarGz: false, from: pane)
            }
            Button(L("压缩为 tar.gz", "Compress as tar.gz")) {
                if !tab.selection.contains(item.url) { tab.selection = [item.url] }
                appState.compressSelected(asTarGz: true, from: pane)
            }
        }
        if ArchiveAndSearchService.isSupportedArchive(item.url) {
            Menu(L("解压", "Extract")) {
                Button(L("解压到同名目录", "Extract to Subfolder")) { appState.extractArchive(item.url, intoSubfolder: true, in: pane) }
                Button(L("解压到当前目录", "Extract Here")) { appState.extractArchive(item.url, intoSubfolder: false, in: pane) }
            }
        }
        if tab.isShowingRecursiveResults {
            Button(L("定位到所在目录", "Reveal Parent Folder")) {
                appState.revealParentDirectory(of: item, in: pane)
            }
        }
        Button(L("复制完整路径", "Copy Full Path")) {
            if !tab.selection.contains(item.url) { tab.selection = [item.url] }
            appState.copySelectedPaths(from: pane)
        }
        Button(L("在终端中打开", "Open in Terminal")) {
            FileService.openInTerminal(directory: item.isNavigableFolder ? item.url : tab.currentURL)
        }
        Button(L("在访达中显示", "Reveal in Finder")) { FileService.revealInFinder([item.url]) }
        Button(L("属性 / 详细信息", "Get Info")) { appState.infoTarget = item }
        Divider()
        Menu(L("新建", "New")) {
            ForEach(NewFileTemplate.allCases) { tpl in
                Button(tpl.label) { appState.createQuickItem(tpl, in: pane) }
            }
        }
        Divider()
        Button(L("移入废纸篓 (Delete)", "Move to Trash (Delete)"), role: .destructive) {
            let targets = tab.selection.contains(item.url) ? Array(tab.selection) : [item.url]
            appState.trashURLs(targets, from: pane)
        }
    }

    @ViewBuilder
    private var emptyAreaMenu: some View {
        Menu(L("新建", "New")) {
            ForEach(NewFileTemplate.allCases) { tpl in
                Button(tpl.label) {
                    appState.setActivePane(pane.id)
                    appState.createQuickItem(tpl, in: pane)
                }
            }
        }
        Button(L("粘贴 (⌘V)", "Paste (⌘V)")) {
            appState.setActivePane(pane.id)
            appState.pasteInto(pane: pane)
        }
        Divider()
        Button(L("在此目录打开终端", "Open Terminal Here")) { FileService.openInTerminal(directory: tab.currentURL) }
        Button(L("复制当前目录路径", "Copy Folder Path")) {
            FileService.copyTextToPasteboard(tab.currentURL.path)
            appState.showStatus(L("已复制路径: \(tab.currentURL.path)", "Copied path: \(tab.currentURL.path)"))
        }
        Button(L("收藏此目录", "Pin This Folder")) { appState.pinCurrentFolder(of: pane) }
        Button(L("在访达中打开此目录", "Open in Finder")) { NSWorkspace.shared.open(tab.currentURL) }
        Divider()
        Button(L("计算所有文件夹大小", "Calculate Folder Sizes")) {
            tab.calculateFolderSizes(sortBySizeDescending: true)
        }
        Button(tab.showHidden ? L("隐藏隐藏文件", "Hide Hidden Files") : L("显示隐藏文件", "Show Hidden Files")) { tab.toggleHidden() }
        Button(L("刷新 (F5)", "Refresh (F5)")) { tab.loadDirectory() }
    }

    private func handleDrop(providers: [NSItemProvider], destination: URL) -> Bool {
        let shouldCopy = NSEvent.modifierFlags.contains(.option)
        let group = DispatchGroup()
        var urls: [URL] = []
        let lock = NSLock()

        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                group.enter()
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { data, _ in
                    defer { group.leave() }
                    if let urlData = data as? Data,
                       let url = URL(dataRepresentation: urlData, relativeTo: nil) {
                        lock.lock()
                        urls.append(url)
                        lock.unlock()
                    } else if let url = data as? URL {
                        lock.lock()
                        urls.append(url)
                        lock.unlock()
                    }
                }
            }
        }

        group.notify(queue: .main) {
            appState.dropItems(urls, into: destination, copy: shouldCopy)
        }
        return !providers.isEmpty
    }
}

private struct FileGridCellView: View {
    let item: FileItem
    let iconDimension: CGFloat
    let isSelected: Bool
    let isCut: Bool
    let isPaneActive: Bool
    let onSelect: (_ extend: Bool, _ range: Bool) -> Void
    let onOpen: () -> Void

    @State private var thumbnail: NSImage?
    @State private var isHovered = false
    @State private var lastClickTime: Date = .distantPast

    var body: some View {
        VStack(spacing: 7) {
            ZStack {
                RoundedRectangle(cornerRadius: 8)
                    .fill(isSelected ? Color.accentColor.opacity(isPaneActive ? 0.14 : 0.08) : (isHovered ? Color.primary.opacity(0.05) : Color.clear))
                    .frame(width: iconDimension + 16, height: iconDimension + 12)

                Image(nsImage: thumbnail ?? ThumbnailCache.shared.fastListIcon(for: item))
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: iconDimension, height: iconDimension)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .shadow(color: thumbnail != nil ? .black.opacity(0.14) : .clear, radius: 3, y: 1.5)
                    .overlay(alignment: .topTrailing) {
                        if FileAnnotationStore.shared.isPinned(item.url) {
                            Image(systemName: "pin.fill")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(.white)
                                .padding(3.5)
                                .background(Circle().fill(Color.orange))
                                .offset(x: 4, y: -4)
                        }
                    }
            }

            Text(item.name)
                .font(.system(size: 11.5, weight: isSelected ? .medium : .regular))
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .foregroundStyle(isSelected && isPaneActive ? .white : .primary)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(
                    RoundedRectangle(cornerRadius: 4)
                        .fill(isSelected ? (isPaneActive ? Color.accentColor : Color.secondary.opacity(0.3)) : Color.clear)
                )

            if let note = FileAnnotationStore.shared.note(for: item.url) {
                Text(note)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Color.orange)
                    .lineLimit(1)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(Color.orange.opacity(0.14)))
            }
        }
        .padding(4)
        .frame(maxWidth: .infinity)
        .opacity(isCut ? 0.42 : ((item.isHidden && !FileAnnotationStore.shared.isPinned(item.url)) ? 0.62 : 1.0))
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .onTapGesture {
            let now = Date()
            let flags = NSEvent.modifierFlags
            if !flags.contains(.command) && !flags.contains(.shift) && now.timeIntervalSince(lastClickTime) < 0.35 {
                lastClickTime = .distantPast
                onOpen()
            } else {
                lastClickTime = now
                onSelect(flags.contains(.command), flags.contains(.shift))
            }
        }
        .onDrag {
            NSItemProvider(object: item.url as NSURL)
        }
        .task(id: "\(item.url.path)-\(Int(iconDimension))") {
            if !item.isNavigableFolder {
                let px = max(128, iconDimension * 2)
                thumbnail = await ThumbnailCache.shared.thumbnail(for: item.url, size: CGSize(width: px, height: px))
            }
        }
    }
}
