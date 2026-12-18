import AppKit
import Combine
import Foundation
import SwiftUI

final class DirectoryWatcher {
    private var fd: CInt = -1
    private var source: DispatchSourceFileSystemObject?
    private var debounceWork: DispatchWorkItem?

    func watch(url: URL, onChange: @escaping () -> Void) {
        stop()
        fd = open(url.path, O_EVTONLY)
        guard fd >= 0 else { return }

        let src = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .rename, .delete, .attrib, .extend],
            queue: DispatchQueue.global(qos: .utility)
        )
        src.setEventHandler { [weak self] in
            guard let self else { return }
            self.debounceWork?.cancel()
            let work = DispatchWorkItem {
                DispatchQueue.main.async { onChange() }
            }
            self.debounceWork = work
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.3, execute: work)
        }
        let descriptor = fd
        src.setCancelHandler {
            close(descriptor)
        }
        source = src
        src.resume()
    }

    func stop() {
        debounceWork?.cancel()
        debounceWork = nil
        source?.cancel()
        source = nil
        fd = -1
    }

    deinit {
        stop()
    }
}

@MainActor
final class PaneTabState: ObservableObject, Identifiable {
    let id = UUID()
    @Published var currentURL: URL
    @Published var backStack: [URL] = []
    @Published var forwardStack: [URL] = []
    @Published private(set) var items: [FileItem] = []
    @Published private(set) var displayedItems: [FileItem] = []
    @Published private(set) var dataVersion: Int = 0
    @Published var selection: Set<URL> = []
    @Published var lastSelectedURL: URL?
    @Published var sortKey: SortKey = .name {
        didSet { rebuildDisplayedItems() }
    }
    @Published var sortAscending: Bool = true {
        didSet { rebuildDisplayedItems() }
    }
    @Published var searchScope: SearchScope = .current {
        didSet {
            if searchScope == .current {
                recursiveResults = nil
                searchTask?.cancel()
                isSearching = false
                rebuildDisplayedItems()
            } else if !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                runRecursiveSearch()
            }
        }
    }
    @Published var searchQuery: String = "" {
        didSet {
            if searchScope == .current {
                rebuildDisplayedItems()
            } else if searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                recursiveResults = nil
                searchTask?.cancel()
                isSearching = false
                rebuildDisplayedItems()
            }
        }
    }
    @Published var isSearching: Bool = false
    @Published var isCalculatingSizes: Bool = false
    @Published var activeTagFilter: FinderTagColor? = nil
    @Published var viewMode: ViewMode = .list
    @Published var showHidden: Bool = false
    @Published var isLoading: Bool = false
    @Published var errorMessage: String?
    @Published var inlineRenameTrigger: Int = 0

    private var recursiveResults: [FileItem]? = nil
    private var folderSizes: [URL: Int64] = [:]
    private let watcher = DirectoryWatcher()
    private var loadTask: Task<Void, Never>?
    private var searchTask: Task<Void, Never>?
    private var sizeTask: Task<Void, Never>?
    private var packageSizeTask: Task<Void, Never>?

    init(url: URL) {
        self.currentURL = url.standardizedFileURL
        loadDirectory()
    }

    var title: String {
        let name = currentURL.lastPathComponent
        return name.isEmpty ? "/" : name
    }

    var isShowingRecursiveResults: Bool {
        (searchScope != .current && recursiveResults != nil) || activeTagFilter != nil
    }

    var canGoBack: Bool { !backStack.isEmpty }
    var canGoForward: Bool { !forwardStack.isEmpty }
    var canGoUp: Bool { currentURL.path != "/" }

    var selectedItems: [FileItem] {
        guard !selection.isEmpty else { return [] }
        return displayedItems.filter { selection.contains($0.url) }
    }

    var primarySelectedItem: FileItem? {
        if let last = lastSelectedURL, let match = displayedItems.first(where: { $0.url == last }) {
            return match
        }
        return selectedItems.first
    }

    func rebuildDisplayedItems() {
        let sourceList: [FileItem]
        if let rec = recursiveResults, (searchScope != .current || activeTagFilter != nil) {
            sourceList = rec
        } else {
            let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let filtered = query.isEmpty ? items : items.filter {
                $0.name.lowercased().contains(query) ||
                (FileAnnotationStore.shared.note(for: $0.url)?.lowercased().contains(query) ?? false)
            }
            sourceList = filtered.map { item in
                if item.isDirectoryBacked, let computed = folderSizes[item.url] {
                    var copy = item
                    copy.computedFolderSize = computed
                    return copy
                }
                return item
            }
        }

        let key = sortKey
        let asc = sortAscending
        let sortByComputedSize = (key == .size && !folderSizes.isEmpty)
        let store = FileAnnotationStore.shared

        displayedItems = sourceList.sorted { lhs, rhs in
            // Pinned items (e.g. core config files) always float to the top of the directory.
            let lPinned = store.isPinned(lhs.url)
            let rPinned = store.isPinned(rhs.url)
            if lPinned != rPinned {
                return lPinned && !rPinned
            }
            // Keep folders first unless user explicitly sorted by size after computing folder sizes.
            if !sortByComputedSize && lhs.isNavigableFolder != rhs.isNavigableFolder {
                return lhs.isNavigableFolder && !rhs.isNavigableFolder
            }
            let cmp: ComparisonResult
            switch key {
            case .name:
                cmp = lhs.name.localizedStandardCompare(rhs.name)
            case .modifiedDate:
                cmp = lhs.modifiedDate.compare(rhs.modifiedDate)
            case .kind:
                cmp = lhs.displayKind.localizedStandardCompare(rhs.displayKind)
            case .size:
                let ls = lhs.effectiveSize
                let rs = rhs.effectiveSize
                if ls == rs { cmp = .orderedSame }
                else { cmp = ls < rs ? .orderedAscending : .orderedDescending }
            }
            if cmp == .orderedSame {
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
            return asc ? (cmp == .orderedAscending) : (cmp == .orderedDescending)
        }
        dataVersion &+= 1
    }

    func runRecursiveSearch() {
        searchTask?.cancel()
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else {
            recursiveResults = nil
            isSearching = false
            rebuildDisplayedItems()
            return
        }
        let dir = currentURL
        let scope = searchScope
        let hidden = showHidden
        isSearching = true

        searchTask = Task {
            let found = await ArchiveAndSearchService.searchRecursive(
                query: q,
                in: dir,
                mode: scope,
                includeHidden: hidden
            )
            guard !Task.isCancelled, self.currentURL == dir else { return }
            self.recursiveResults = found
            self.isSearching = false
            self.rebuildDisplayedItems()
        }
    }

    func showTaggedFiles(_ tag: FinderTagColor) {
        searchTask?.cancel()
        activeTagFilter = tag
        searchScope = .current
        searchQuery = ""
        isSearching = true
        searchTask = Task {
            let found = await ArchiveAndSearchService.searchByFinderTag(tag)
            guard !Task.isCancelled else { return }
            self.recursiveResults = found
            self.isSearching = false
            self.rebuildDisplayedItems()
        }
    }

    func clearSearch() {
        searchTask?.cancel()
        isSearching = false
        activeTagFilter = nil
        searchQuery = ""
        searchScope = .current
        recursiveResults = nil
        rebuildDisplayedItems()
    }

    private func applyAutoComputedSize(_ bytes: Int64, for url: URL, in dir: URL) -> Bool {
        guard currentURL == dir else { return false }
        folderSizes[url] = bytes
        rebuildDisplayedItems()
        return true
    }

    private func fillMissingPackageSizesSilently(in dir: URL, items: [FileItem]) {
        // Avoid auto-walking system root or virtual mount trees unless user explicitly invokes ⌘⇧S.
        let skipAutoRoots: Set<String> = ["/", "/Volumes", "/System", "/dev", "/Network", "/private"]
        if skipAutoRoots.contains(dir.standardizedFileURL.path) {
            return
        }
        let missing = items.filter {
            $0.isDirectoryBacked && !$0.isSymbolicLink && $0.computedFolderSize == nil && folderSizes[$0.url] == nil
        }
        guard !missing.isEmpty else { return }
        packageSizeTask?.cancel()
        packageSizeTask = Task {
            let maxConcurrency = 4
            var nextIdx = 0
            await withTaskGroup(of: (URL, Date, Int64).self) { group in
                while nextIdx < min(maxConcurrency, missing.count) {
                    let target = missing[nextIdx]
                    nextIdx += 1
                    group.addTask {
                        let bytes = await ArchiveAndSearchService.computeDirectorySize(at: target.url)
                        return (target.url, target.modifiedDate, bytes)
                    }
                }
                for await (finishedURL, modDate, bytes) in group {
                    if Task.isCancelled {
                        group.cancelAll()
                        return
                    }
                    if bytes >= 0 {
                        PackageSizeCache.shared.set(bytes, url: finishedURL, modifiedDate: modDate)
                        let ok = await MainActor.run {
                            self.applyAutoComputedSize(bytes, for: finishedURL, in: dir)
                        }
                        if !ok {
                            group.cancelAll()
                            return
                        }
                    }
                    if nextIdx < missing.count {
                        let target = missing[nextIdx]
                        nextIdx += 1
                        group.addTask {
                            let b = await ArchiveAndSearchService.computeDirectorySize(at: target.url)
                            return (target.url, target.modifiedDate, b)
                        }
                    }
                }
            }
        }
    }

    func calculateFolderSizes(sortBySizeDescending: Bool = true) {
        sizeTask?.cancel()
        let dir = currentURL
        let folders = items.filter(\.isDirectoryBacked)
        guard !folders.isEmpty else { return }

        isCalculatingSizes = true
        sizeTask = Task {
            for folder in folders {
                if Task.isCancelled || self.currentURL != dir { break }
                let bytes = await ArchiveAndSearchService.computeDirectorySize(at: folder.url)
                if Task.isCancelled || self.currentURL != dir { break }
                self.folderSizes[folder.url] = bytes
                self.rebuildDisplayedItems()
            }
            guard !Task.isCancelled, self.currentURL == dir else { return }
            self.isCalculatingSizes = false
            if sortBySizeDescending {
                self.sortKey = .size
                self.sortAscending = false
            }
        }
    }

    func navigate(to url: URL, recordHistory: Bool = true) {
        let target = url.standardizedFileURL
        guard target != currentURL else {
            clearSearch()
            loadDirectory()
            return
        }
        if recordHistory {
            backStack.append(currentURL)
            forwardStack.removeAll()
        }
        currentURL = target
        selection.removeAll()
        lastSelectedURL = nil
        folderSizes.removeAll()
        sizeTask?.cancel()
        isCalculatingSizes = false
        searchTask?.cancel()
        isSearching = false
        recursiveResults = nil
        activeTagFilter = nil
        searchQuery = ""
        searchScope = .current
        loadDirectory()
    }

    func goBack() {
        guard let prev = backStack.popLast() else { return }
        forwardStack.append(currentURL)
        currentURL = prev
        selection.removeAll()
        lastSelectedURL = nil
        folderSizes.removeAll()
        sizeTask?.cancel()
        isCalculatingSizes = false
        recursiveResults = nil
        activeTagFilter = nil
        searchQuery = ""
        searchScope = .current
        loadDirectory()
    }

    func goForward() {
        guard let next = forwardStack.popLast() else { return }
        backStack.append(currentURL)
        currentURL = next
        selection.removeAll()
        lastSelectedURL = nil
        folderSizes.removeAll()
        sizeTask?.cancel()
        isCalculatingSizes = false
        recursiveResults = nil
        activeTagFilter = nil
        searchQuery = ""
        searchScope = .current
        loadDirectory()
    }

    func goUp() {
        guard canGoUp else { return }
        let previous = currentURL
        let parent = currentURL.deletingLastPathComponent()
        navigate(to: parent)
        lastSelectedURL = previous
    }

    func toggleSort(by key: SortKey) {
        if sortKey == key {
            sortAscending.toggle()
        } else {
            sortKey = key
            sortAscending = (key == .name || key == .kind)
        }
    }

    func toggleHidden() {
        showHidden.toggle()
        loadDirectory()
    }

    func loadDirectory() {
        loadTask?.cancel()
        packageSizeTask?.cancel()
        let url = currentURL
        let includeHidden = showHidden
        isLoading = true
        errorMessage = nil

        watcher.watch(url: url) { [weak self] in
            self?.refreshSilently()
        }

        loadTask = Task {
            do {
                var loaded = try await FileService.listDirectory(at: url, includeHidden: includeHidden)
                guard !Task.isCancelled, self.currentURL == url else { return }
                if !includeHidden {
                    let existingPaths = Set(loaded.map { $0.url.standardizedFileURL.path })
                    let extraPinned = FileAnnotationStore.shared.pinnedURLs(in: url)
                        .filter { !existingPaths.contains($0.standardizedFileURL.path) }
                    if !extraPinned.isEmpty {
                        loaded.append(contentsOf: FileService.buildFileItems(from: extraPinned, relativeTo: nil))
                    }
                }
                self.items = loaded
                self.rebuildDisplayedItems()
                let existing = Set(loaded.map(\.url))
                self.selection = self.selection.intersection(existing)
                self.isLoading = false
                self.fillMissingPackageSizesSilently(in: url, items: loaded)
            } catch {
                guard !Task.isCancelled else { return }
                self.items = []
                self.displayedItems = []
                self.dataVersion &+= 1
                self.errorMessage = error.localizedDescription
                self.isLoading = false
            }
        }
    }

    func refreshSilently() {
        let url = currentURL
        let includeHidden = showHidden
        Task {
            if var loaded = try? await FileService.listDirectory(at: url, includeHidden: includeHidden),
               self.currentURL == url {
                if !includeHidden {
                    let existingPaths = Set(loaded.map { $0.url.standardizedFileURL.path })
                    let extraPinned = FileAnnotationStore.shared.pinnedURLs(in: url)
                        .filter { !existingPaths.contains($0.standardizedFileURL.path) }
                    if !extraPinned.isEmpty {
                        loaded.append(contentsOf: FileService.buildFileItems(from: extraPinned, relativeTo: nil))
                    }
                }
                if loaded != self.items {
                    self.items = loaded
                    self.rebuildDisplayedItems()
                    let existing = Set(self.displayedItems.map(\.url))
                    self.selection = self.selection.intersection(existing)
                }
            }
        }
    }

    func selectItem(_ item: FileItem, extend: Bool, range: Bool) {
        if range, let anchor = lastSelectedURL {
            let list = displayedItems
            if let startIdx = list.firstIndex(where: { $0.url == anchor }),
               let endIdx = list.firstIndex(where: { $0.url == item.url }) {
                let lo = min(startIdx, endIdx)
                let hi = max(startIdx, endIdx)
                let rangeURLs = list[lo...hi].map(\.url)
                if extend {
                    selection.formUnion(rangeURLs)
                } else {
                    selection = Set(rangeURLs)
                }
                return
            }
        }
        if extend {
            if selection.contains(item.url) {
                selection.remove(item.url)
            } else {
                selection.insert(item.url)
                lastSelectedURL = item.url
            }
        } else {
            selection = [item.url]
            lastSelectedURL = item.url
        }
    }

    func selectAll() {
        selection = Set(displayedItems.map(\.url))
    }

    func moveSelection(offset: Int) {
        let list = displayedItems
        guard !list.isEmpty else { return }
        if let current = lastSelectedURL ?? selection.first,
           let idx = list.firstIndex(where: { $0.url == current }) {
            let nextIdx = max(0, min(list.count - 1, idx + offset))
            let target = list[nextIdx]
            selection = [target.url]
            lastSelectedURL = target.url
        } else {
            let target = offset >= 0 ? list[0] : list[list.count - 1]
            selection = [target.url]
            lastSelectedURL = target.url
        }
        QuickLookCoordinator.shared.updateSelectionIfVisible(Array(selection))
    }
}

@MainActor
final class PaneController: ObservableObject, Identifiable {
    let id: Int
    @Published var tabs: [PaneTabState]
    @Published var activeTabId: UUID
    @Published var focusAddressTrigger: Int = 0
    @Published var focusSearchTrigger: Int = 0

    init(id: Int, initialURL: URL) {
        self.id = id
        let first = PaneTabState(url: initialURL)
        self.tabs = [first]
        self.activeTabId = first.id
    }

    var activeTab: PaneTabState {
        tabs.first(where: { $0.id == activeTabId }) ?? tabs[0]
    }

    func addTab(url: URL? = nil) {
        let target = url ?? activeTab.currentURL
        let tab = PaneTabState(url: target)
        tabs.append(tab)
        activeTabId = tab.id
    }

    func closeTab(id: UUID) {
        guard tabs.count > 1, let idx = tabs.firstIndex(where: { $0.id == id }) else { return }
        tabs.remove(at: idx)
        if activeTabId == id {
            activeTabId = tabs[max(0, idx - 1)].id
        }
    }
}

@MainActor
final class AppState: ObservableObject {
    @Published var panes: [PaneController]
    @Published var layout: PaneLayout {
        didSet { persistState() }
    }
    @Published var activePaneIndex: Int = 0
    @Published var clipboard = FileClipboard()
    @Published var favorites: [FavoritePlace] = [] {
        didSet { saveFavorites() }
    }
    @Published var workspaces: [SavedWorkspace] = [] {
        didSet { saveWorkspaces() }
    }
    @Published var activeWorkspaceName: String? = nil
    @Published var recentDirectories: [String] = []
    @Published var volumes: [VolumeInfo] = []
    @Published var showSidebar: Bool = true
    @Published var showPreviewPanel: Bool = true
    @Published var showStashShelf: Bool = false
    @Published var showQuickJump: Bool = false
    @Published var showSaveWorkspace: Bool = false
    @Published var stashURLs: [URL] = []
    @Published var gridItemSize: Double = 96
    @Published var statusText: String = L("就绪", "Ready")
    @Published var isBusyArchive: Bool = false

    // Undo & Modals
    @Published private(set) var undoStack: [UndoAction] = []
    @Published var pendingTransfer: PendingFileTransfer?
    @Published var batchRenameTarget: BatchRenameContext?
    @Published var renameTarget: FileItem?
    @Published var infoTarget: FileItem?
    @Published var annotationTarget: FileItem?
    @Published private(set) var annotationVersion: Int = 0

    private static let layoutKey = "panefinder.layout"
    private static let pathsKey = "panefinder.panePaths"
    private static let favoritesKey = "panefinder.favorites"
    private static let workspacesKey = "panefinder.workspaces"
    private static let recentDirsKey = "panefinder.recentDirs"
    private static let previewKey = "panefinder.showPreview"

    init() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let defaultPaths = [
            home,
            home.appendingPathComponent("Desktop"),
            home.appendingPathComponent("Downloads"),
            home.appendingPathComponent("Documents")
        ]
        let savedPaths = (UserDefaults.standard.stringArray(forKey: Self.pathsKey) ?? [])
            .map { URL(fileURLWithPath: $0) }
        let resolved: [URL] = (0..<4).map { idx in
            if idx < savedPaths.count, FileManager.default.fileExists(atPath: savedPaths[idx].path) {
                return savedPaths[idx]
            }
            let fallback = defaultPaths[idx]
            return FileManager.default.fileExists(atPath: fallback.path) ? fallback : home
        }

        self.panes = (0..<4).map { PaneController(id: $0, initialURL: resolved[$0]) }
        if let raw = UserDefaults.standard.string(forKey: Self.layoutKey),
           let savedLayout = PaneLayout(rawValue: raw) {
            self.layout = savedLayout
        } else {
            self.layout = .single
        }
        if UserDefaults.standard.object(forKey: Self.previewKey) != nil {
            self.showPreviewPanel = UserDefaults.standard.bool(forKey: Self.previewKey)
        }
        self.favorites = Self.loadFavorites()
        self.workspaces = Self.loadWorkspaces()
        self.recentDirectories = UserDefaults.standard.stringArray(forKey: Self.recentDirsKey) ?? []
        self.volumes = FileService.mountedVolumes()
    }

    var activePane: PaneController {
        let clamped = min(activePaneIndex, layout.paneCount - 1)
        return panes[max(0, clamped)]
    }

    var activeTab: PaneTabState {
        activePane.activeTab
    }

    var canUndo: Bool { !undoStack.isEmpty }
    var lastUndoTitle: String? { undoStack.last?.description }

    func setActivePane(_ index: Int) {
        guard index >= 0 && index < layout.paneCount else { return }
        if activePaneIndex != index {
            activePaneIndex = index
        }
    }

    func cycleActivePane() {
        guard layout.paneCount > 1 else { return }
        activePaneIndex = (activePaneIndex + 1) % layout.paneCount
    }

    func togglePreviewPanel() {
        showPreviewPanel.toggle()
        UserDefaults.standard.set(showPreviewPanel, forKey: Self.previewKey)
    }

    func refreshVolumes() {
        volumes = FileService.mountedVolumes()
    }

    func persistState() {
        UserDefaults.standard.set(layout.rawValue, forKey: Self.layoutKey)
        let paths = panes.map { $0.activeTab.currentURL.path }
        UserDefaults.standard.set(paths, forKey: Self.pathsKey)
        recordRecentDirectory(activeTab.currentURL)
    }

    func recordRecentDirectory(_ url: URL) {
        let path = url.standardizedFileURL.path
        recentDirectories.removeAll { $0 == path }
        recentDirectories.insert(path, at: 0)
        if recentDirectories.count > 25 {
            recentDirectories = Array(recentDirectories.prefix(25))
        }
        UserDefaults.standard.set(recentDirectories, forKey: Self.recentDirsKey)
    }

    // MARK: - Named Workspaces

    func saveCurrentWorkspace(named rawName: String) {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        let paths = panes.map { $0.activeTab.currentURL.path }
        if let idx = workspaces.firstIndex(where: { $0.name == name }) {
            workspaces[idx].layout = layout
            workspaces[idx].panePaths = paths
            workspaces[idx].showPreviewPanel = showPreviewPanel
        } else {
            workspaces.append(SavedWorkspace(
                name: name,
                layout: layout,
                panePaths: paths,
                showPreviewPanel: showPreviewPanel
            ))
        }
        activeWorkspaceName = name
        showSaveWorkspace = false
        showStatus("已保存工作区「\(name)」")
    }

    func applyWorkspace(_ ws: SavedWorkspace) {
        layout = ws.layout
        showPreviewPanel = ws.showPreviewPanel
        UserDefaults.standard.set(showPreviewPanel, forKey: Self.previewKey)
        for idx in 0..<min(panes.count, ws.panePaths.count) {
            let url = URL(fileURLWithPath: ws.panePaths[idx])
            if FileManager.default.fileExists(atPath: url.path) {
                panes[idx].activeTab.navigate(to: url)
            }
        }
        if activePaneIndex >= layout.paneCount {
            activePaneIndex = 0
        }
        activeWorkspaceName = ws.name
        persistState()
        showStatus("已切换到工作区「\(ws.name)」")
    }

    func deleteWorkspace(_ ws: SavedWorkspace) {
        workspaces.removeAll { $0.id == ws.id }
        if activeWorkspaceName == ws.name {
            activeWorkspaceName = nil
        }
        showStatus("已删除工作区「\(ws.name)」")
    }

    // MARK: - Finder Tags

    func toggleTag(_ tag: FinderTagColor, on urls: [URL]? = nil) {
        let targets = urls ?? Array(activeTab.selection)
        guard !targets.isEmpty else {
            showStatus("请先选中文件或文件夹")
            return
        }
        do {
            let added = try FileService.toggleTag(tag, for: targets)
            refreshAllPanes()
            showStatus(added ? "已添加「\(tag.rawValue)」标签 (\(targets.count) 项)" : "已移除「\(tag.rawValue)」标签 (\(targets.count) 项)")
        } catch {
            showStatus("标签更新失败: \(error.localizedDescription)")
        }
    }

    func clearTags(on urls: [URL]? = nil) {
        let targets = urls ?? Array(activeTab.selection)
        guard !targets.isEmpty else { return }
        do {
            try FileService.clearTags(for: targets)
            refreshAllPanes()
            showStatus("已清除标签 (\(targets.count) 项)")
        } catch {
            showStatus("清除标签失败: \(error.localizedDescription)")
        }
    }

    func showStatus(_ message: String) {
        statusText = message
    }

    private func pushUndo(_ action: UndoAction) {
        undoStack.append(action)
        if undoStack.count > 30 {
            undoStack.removeFirst()
        }
    }

    // MARK: - Core Actions

    func openSelected(in pane: PaneController? = nil) {
        let p = pane ?? activePane
        let tab = p.activeTab
        let items = tab.selectedItems
        guard !items.isEmpty else { return }
        if items.count == 1, let first = items.first {
            openItem(first, in: p)
        } else {
            for item in items where !item.isNavigableFolder {
                NSWorkspace.shared.open(item.url)
            }
        }
    }

    func openItem(_ item: FileItem, in pane: PaneController) {
        setActivePane(pane.id)
        if item.isNavigableFolder {
            pane.activeTab.navigate(to: item.url)
            persistState()
        } else {
            NSWorkspace.shared.open(item.url)
        }
    }

    func revealParentDirectory(of item: FileItem, in pane: PaneController) {
        let parent = item.url.deletingLastPathComponent()
        pane.activeTab.navigate(to: parent)
        pane.activeTab.selection = [item.url]
        pane.activeTab.lastSelectedURL = item.url
        persistState()
    }

    func copySelected(from pane: PaneController? = nil) {
        let tab = (pane ?? activePane).activeTab
        let urls = Array(tab.selection)
        guard !urls.isEmpty else { return }
        clipboard = FileClipboard(urls: urls, operation: .copy)
        FileService.writeURLsToSystemPasteboard(urls)
        showStatus("已复制 \(urls.count) 个项目")
    }

    func cutSelected(from pane: PaneController? = nil) {
        let tab = (pane ?? activePane).activeTab
        let urls = Array(tab.selection)
        guard !urls.isEmpty else { return }
        clipboard = FileClipboard(urls: urls, operation: .cut)
        FileService.writeURLsToSystemPasteboard(urls)
        showStatus("已剪切 \(urls.count) 个项目（粘贴后移动）")
    }

    func pasteInto(pane: PaneController? = nil) {
        let targetPane = pane ?? activePane
        let dest = targetPane.activeTab.currentURL

        var sources = clipboard.urls
        var isMove = (clipboard.operation == .cut)
        if sources.isEmpty {
            let pbURLs = FileService.readURLsFromSystemPasteboard()
            guard !pbURLs.isEmpty else {
                showStatus("剪贴板中没有文件")
                return
            }
            sources = pbURLs
            isMove = false
        }

        performTransfer(sources: sources, to: dest, isMove: isMove, targetPane: targetPane, clearClipboardOnMove: true)
    }

    func dropItems(_ urls: [URL], into directory: URL, copy: Bool) {
        guard !urls.isEmpty else { return }
        performTransfer(sources: urls, to: directory, isMove: !copy, targetPane: activePane, clearClipboardOnMove: false)
    }

    private func performTransfer(sources: [URL], to dest: URL, isMove: Bool, targetPane: PaneController?, clearClipboardOnMove: Bool) {
        let conflicts = FileService.findConflicts(sources: sources, in: dest, isMove: isMove)
        if !conflicts.isEmpty {
            pendingTransfer = PendingFileTransfer(
                sources: sources,
                destination: dest,
                isMove: isMove,
                conflictingNames: conflicts
            )
            return
        }
        executeTransfer(sources: sources, to: dest, isMove: isMove, resolution: .keepBoth, targetPane: targetPane, clearClipboardOnMove: clearClipboardOnMove)
    }

    func resolvePendingTransfer(_ resolution: ConflictResolution) {
        guard let pending = pendingTransfer else { return }
        pendingTransfer = nil
        executeTransfer(
            sources: pending.sources,
            to: pending.destination,
            isMove: pending.isMove,
            resolution: resolution,
            targetPane: activePane,
            clearClipboardOnMove: pending.isMove && !clipboard.isEmpty
        )
    }

    private func executeTransfer(sources: [URL], to dest: URL, isMove: Bool, resolution: ConflictResolution, targetPane: PaneController?, clearClipboardOnMove: Bool) {
        do {
            if isMove {
                let pairs = try FileService.moveItems(sources, to: dest, resolution: resolution)
                if clearClipboardOnMove { clipboard = FileClipboard() }
                if !pairs.isEmpty {
                    pushUndo(.move(pairs: pairs))
                }
                refreshAllPanes()
                let newURLs = pairs.map(\.to)
                if let p = targetPane, p.activeTab.currentURL.standardizedFileURL == dest.standardizedFileURL, !newURLs.isEmpty {
                    p.activeTab.selection = Set(newURLs)
                    p.activeTab.lastSelectedURL = newURLs.first
                }
                showStatus("已移动 \(pairs.count) 个项目（⌘Z 可撤销）")
            } else {
                let created = try FileService.copyItems(sources, to: dest, resolution: resolution)
                if !created.isEmpty {
                    pushUndo(.copy(created: created))
                }
                refreshAllPanes()
                if let p = targetPane, p.activeTab.currentURL.standardizedFileURL == dest.standardizedFileURL, !created.isEmpty {
                    p.activeTab.selection = Set(created)
                    p.activeTab.lastSelectedURL = created.first
                }
                showStatus("已复制 \(created.count) 个项目（⌘Z 可撤销）")
            }
        } catch {
            showStatus("操作失败: \(error.localizedDescription)")
        }
    }

    func undoLastAction() {
        guard let action = undoStack.popLast() else {
            showStatus("没有可撤销的操作")
            return
        }
        let fm = FileManager.default
        do {
            switch action {
            case .rename(let pairs):
                // Undo via temp names to safely handle cyclic swaps
                var temps: [(tmp: URL, orig: URL)] = []
                for pair in pairs.reversed() where fm.fileExists(atPath: pair.to.path) {
                    let tmp = pair.to.deletingLastPathComponent().appendingPathComponent(".pf-undo-\(UUID().uuidString)")
                    try fm.moveItem(at: pair.to, to: tmp)
                    temps.append((tmp: tmp, orig: pair.from))
                }
                for item in temps {
                    try fm.moveItem(at: item.tmp, to: item.orig)
                }
                showStatus("已撤销: \(action.description)")

            case .move(let pairs):
                var restored = 0
                for pair in pairs.reversed() where fm.fileExists(atPath: pair.to.path) {
                    let dest = fm.fileExists(atPath: pair.from.path)
                        ? FileService.uniqueDestinationURL(in: pair.from.deletingLastPathComponent(), preferredName: pair.from.lastPathComponent)
                        : pair.from
                    try fm.moveItem(at: pair.to, to: dest)
                    restored += 1
                }
                showStatus("已撤销移动，还原 \(restored) 个项目")

            case .copy(let created):
                let existing = created.filter { fm.fileExists(atPath: $0.path) }
                let n = try FileService.trashItems(existing)
                showStatus("已撤销复制（\(n) 个副本已移入废纸篓）")
            }
            refreshAllPanes()
        } catch {
            showStatus("撤销失败: \(error.localizedDescription)")
        }
    }

    func trashSelected(from pane: PaneController? = nil) {
        let targetPane = pane ?? activePane
        let urls = Array(targetPane.activeTab.selection)
        trashURLs(urls, from: targetPane)
    }

    func trashURLs(_ urls: [URL], from pane: PaneController? = nil) {
        let targetPane = pane ?? activePane
        let tab = targetPane.activeTab
        guard !urls.isEmpty else { return }

        Task {
            do {
                let n = try await FileService.recycleItemsViaWorkspace(urls)
                finishTrashSuccess(urls: urls, count: n, in: tab)
            } catch let nsErr as NSError {
                let isPermissionError =
                    (nsErr.domain == NSCocoaErrorDomain && (nsErr.code == NSFileWriteNoPermissionError || nsErr.code == NSFileReadNoPermissionError || nsErr.code == 513)) ||
                    (nsErr.domain == NSPOSIXErrorDomain && (nsErr.code == Int(EACCES) || nsErr.code == Int(EPERM))) ||
                    nsErr.localizedDescription.contains("权限") ||
                    nsErr.localizedDescription.lowercased().contains("permission")

                let hasSystemUtilities = urls.contains { $0.standardizedFileURL.path == "/Applications/Utilities" }

                if isPermissionError && !hasSystemUtilities {
                    // Directly invoke macOS native Touch ID / admin password Trash authorization (no Finder Automation TCC needed).
                    showStatus(L("正在请求管理员授权移入废纸篓...", "Requesting administrator authorization to move to Trash..."))
                    do {
                        try await FileService.recycleItemsWithAdminAuth(urls)
                        finishTrashSuccess(urls: urls, count: urls.count, in: tab)
                        return
                    } catch let authErr as NSError {
                        if authErr.code == NSUserCancelledError {
                            showStatus(L("已取消移入废纸篓", "Cancelled moving to Trash"))
                            return
                        }
                        presentTrashErrorAlert(
                            urls: urls,
                            message: authErr.localizedDescription,
                            hint: L("如该项属于 macOS SIP 系统保护文件或正在运行占用中，请先退出对应程序后再试。",
                                    "This item may be protected by macOS SIP or currently in use. Quit any running app and try again.")
                        )
                        return
                    }
                }

                // For system-reserved directories (e.g. /Applications/Utilities) or non-permission errors, confirm/notify clearly.
                showStatus(L("删除失败: \(nsErr.localizedDescription)", "Trash failed: \(nsErr.localizedDescription)"))
                let hint = hasSystemUtilities
                    ? L("注意：/Applications/Utilities 是 macOS 系统预留目录，通常不建议删除。",
                        "Note: /Applications/Utilities is a macOS system-reserved folder and should not be deleted.")
                    : L("该文件可能正在使用或受系统保护。", "This item may be in use or protected by macOS.")
                presentTrashErrorAlert(urls: urls, message: nsErr.localizedDescription, hint: hint)
            }
        }
    }

    private func finishTrashSuccess(urls: [URL], count: Int, in tab: PaneTabState) {
        tab.selection.subtract(urls)
        if let last = tab.lastSelectedURL, urls.contains(last) {
            tab.lastSelectedURL = nil
        }
        stashURLs.removeAll { urls.contains($0) }
        for u in urls {
            FileAnnotationStore.shared.removeAnnotation(for: u)
        }
        refreshAllPanes()
        showStatus(L("已将 \(count) 个项目移入废纸篓", "Moved \(count) item(s) to Trash"))
    }

    private func presentTrashErrorAlert(urls: [URL], message: String, hint: String) {
        let names = urls.prefix(3).map(\.lastPathComponent).joined(separator: ", ")
        let suffix = urls.count > 3 ? L(" 等 \(urls.count) 项", " and \(urls.count - 3) more") : ""
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L("无法将「\(names)\(suffix)」移入废纸篓", "Cannot move \"\(names)\(suffix)\" to Trash")
        alert.informativeText = "\(message)\n\n\(hint)"
        alert.addButton(withTitle: L("在访达中显示", "Reveal in Finder"))
        alert.addButton(withTitle: L("好", "OK"))
        if alert.runModal() == .alertFirstButtonReturn {
            FileService.revealInFinder(urls)
        }
    }

    func beginRename(for item: FileItem? = nil) {
        if item == nil && activeTab.selectedItems.count > 1 {
            beginBatchRename()
            return
        }
        let target = item ?? activeTab.primarySelectedItem
        guard let target else { return }
        if activeTab.viewMode == .list {
            activeTab.selection = [target.url]
            activeTab.lastSelectedURL = target.url
            activeTab.inlineRenameTrigger &+= 1
        } else {
            renameTarget = target
        }
    }

    func commitRename(item: FileItem, newName: String) {
        do {
            let newURL = try FileService.renameItem(at: item.url, to: newName)
            renameTarget = nil
            if newURL != item.url {
                FileAnnotationStore.shared.migrate(from: item.url, to: newURL)
                pushUndo(.rename(pairs: [(from: item.url, to: newURL)]))
            }
            refreshAllPanes()
            activeTab.selection = [newURL]
            activeTab.lastSelectedURL = newURL
            showStatus("已重命名为 \(newURL.lastPathComponent)（⌘Z 可撤销）")
        } catch {
            showStatus("重命名失败: \(error.localizedDescription)")
        }
    }

    func beginBatchRename(from pane: PaneController? = nil) {
        let items = (pane ?? activePane).activeTab.selectedItems
        guard !items.isEmpty else {
            showStatus("请先选中要批量重命名的文件")
            return
        }
        batchRenameTarget = BatchRenameContext(items: items)
    }

    func commitBatchRename(_ plan: [(item: FileItem, newName: String)]) {
        let fm = FileManager.default
        let changes = plan.filter { $0.newName != $0.item.name && !$0.newName.isEmpty }
        guard !changes.isEmpty else {
            batchRenameTarget = nil
            return
        }
        do {
            // Two-phase rename via unique temporary names prevents name swap collisions.
            var staged: [(tmp: URL, orig: URL, finalURL: URL)] = []
            for entry in changes {
                let parent = entry.item.url.deletingLastPathComponent()
                let tmp = parent.appendingPathComponent(".pf-batch-\(UUID().uuidString)")
                let finalURL = parent.appendingPathComponent(entry.newName)
                try fm.moveItem(at: entry.item.url, to: tmp)
                staged.append((tmp: tmp, orig: entry.item.url, finalURL: finalURL))
            }
            var undoPairs: [(from: URL, to: URL)] = []
            for s in staged {
                try fm.moveItem(at: s.tmp, to: s.finalURL)
                undoPairs.append((from: s.orig, to: s.finalURL))
            }
            pushUndo(.rename(pairs: undoPairs))
            batchRenameTarget = nil
            refreshAllPanes()
            activeTab.selection = Set(undoPairs.map(\.to))
            activeTab.lastSelectedURL = undoPairs.first?.to
            showStatus("已批量重命名 \(undoPairs.count) 个项目（⌘Z 可撤销）")
        } catch {
            showStatus("批量重命名失败: \(error.localizedDescription)")
        }
    }

    func createQuickItem(_ template: NewFileTemplate, in pane: PaneController? = nil, customName: String? = nil) {
        let p = pane ?? activePane
        do {
            let created = try FileService.createItem(template: template, in: p.activeTab.currentURL, customName: customName)
            refreshAllPanes()
            p.activeTab.selection = [created]
            p.activeTab.lastSelectedURL = created
            showStatus("已创建 \(created.lastPathComponent)")
            if p.activeTab.viewMode == .list {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                    p.activeTab.inlineRenameTrigger &+= 1
                }
            }
        } catch {
            showStatus("创建失败: \(error.localizedDescription)")
        }
    }

    // MARK: - Archives

    func compressSelected(asTarGz: Bool, from pane: PaneController? = nil) {
        let p = pane ?? activePane
        let urls = Array(p.activeTab.selection)
        guard !urls.isEmpty else {
            showStatus("请先选中要压缩的文件或文件夹")
            return
        }
        let dest = p.activeTab.currentURL
        isBusyArchive = true
        showStatus("正在压缩 \(urls.count) 个项目...")

        Task {
            do {
                let archive = asTarGz
                    ? try await ArchiveAndSearchService.compressToTarGz(urls: urls, destinationDir: dest)
                    : try await ArchiveAndSearchService.compressToZip(urls: urls, destinationDir: dest)
                self.isBusyArchive = false
                self.refreshAllPanes()
                p.activeTab.selection = [archive]
                p.activeTab.lastSelectedURL = archive
                self.showStatus("已生成压缩包: \(archive.lastPathComponent)")
            } catch {
                self.isBusyArchive = false
                self.showStatus("压缩失败: \(error.localizedDescription)")
            }
        }
    }

    func extractArchive(_ archiveURL: URL, intoSubfolder: Bool, in pane: PaneController? = nil) {
        let p = pane ?? activePane
        let dest = p.activeTab.currentURL
        isBusyArchive = true
        showStatus("正在解压 \(archiveURL.lastPathComponent)...")

        Task {
            do {
                let outDir = try await ArchiveAndSearchService.extractArchive(archiveURL, to: dest, intoSubfolder: intoSubfolder)
                self.isBusyArchive = false
                self.refreshAllPanes()
                if intoSubfolder {
                    p.activeTab.selection = [outDir]
                    p.activeTab.lastSelectedURL = outDir
                }
                self.showStatus("解压完成: \(outDir.lastPathComponent)")
            } catch {
                self.isBusyArchive = false
                self.showStatus("解压失败: \(error.localizedDescription)")
            }
        }
    }

    // MARK: - Stash Shelf

    func addSelectedToStash(from pane: PaneController? = nil) {
        let urls = Array((pane ?? activePane).activeTab.selection)
        addURLsToStash(urls)
    }

    func addURLsToStash(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        var added = 0
        for u in urls {
            let std = u.standardizedFileURL
            if !stashURLs.contains(std) {
                stashURLs.append(std)
                added += 1
            }
        }
        showStashShelf = true
        if added > 0 {
            showStatus("已加入暂存架 \(added) 项（共 \(stashURLs.count) 项）")
        }
    }

    func removeFromStash(_ url: URL) {
        stashURLs.removeAll { $0 == url }
    }

    func clearStash() {
        stashURLs.removeAll()
        showStatus("已清空暂存架")
    }

    func moveStashToActivePane() {
        let valid = stashURLs.filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !valid.isEmpty else { return }
        let dest = activeTab.currentURL
        performTransfer(sources: valid, to: dest, isMove: true, targetPane: activePane, clearClipboardOnMove: false)
        stashURLs.removeAll()
    }

    func copyStashToActivePane() {
        let valid = stashURLs.filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !valid.isEmpty else { return }
        let dest = activeTab.currentURL
        performTransfer(sources: valid, to: dest, isMove: false, targetPane: activePane, clearClipboardOnMove: false)
    }

    func zipStashToActivePane() {
        let valid = stashURLs.filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !valid.isEmpty else { return }
        let dest = activeTab.currentURL
        isBusyArchive = true
        showStatus("正在将暂存架 \(valid.count) 个项目打包为 ZIP...")
        Task {
            do {
                let zipURL = try await ArchiveAndSearchService.compressToZip(urls: valid, destinationDir: dest, archiveBaseName: "暂存架打包")
                self.isBusyArchive = false
                self.refreshAllPanes()
                self.activeTab.selection = [zipURL]
                self.activeTab.lastSelectedURL = zipURL
                self.showStatus("已打包: \(zipURL.lastPathComponent)")
            } catch {
                self.isBusyArchive = false
                self.showStatus("打包失败: \(error.localizedDescription)")
            }
        }
    }

    // MARK: - Other Helpers

    func previewSelected() {
        let urls = Array(activeTab.selection)
        QuickLookCoordinator.shared.togglePreview(for: urls)
    }

    func copySelectedPaths(from pane: PaneController? = nil) {
        let tab = (pane ?? activePane).activeTab
        let targets = tab.selection.isEmpty ? [tab.currentURL] : Array(tab.selection)
        let joined = targets.map(\.path).joined(separator: "\n")
        FileService.copyTextToPasteboard(joined)
        showStatus("已复制路径: \(targets.count == 1 ? targets[0].path : "\(targets.count) 条")")
    }

    func openTerminal(for pane: PaneController? = nil) {
        let tab = (pane ?? activePane).activeTab
        if let first = tab.selectedItems.first, first.isNavigableFolder {
            FileService.openInTerminal(directory: first.url)
        } else {
            FileService.openInTerminal(directory: tab.currentURL)
        }
    }

    func isPinned(_ url: URL) -> Bool {
        let std = url.standardizedFileURL.path
        return favorites.contains { URL(fileURLWithPath: $0.path).standardizedFileURL.path == std }
    }

    func togglePinCurrentFolder(of pane: PaneController? = nil) {
        let url = (pane ?? activePane).activeTab.currentURL.standardizedFileURL
        if let existing = favorites.first(where: { URL(fileURLWithPath: $0.path).standardizedFileURL.path == url.path }) {
            removeFavorite(existing)
            showStatus("已取消收藏 \(existing.name)")
        } else {
            let name = url.lastPathComponent.isEmpty ? "/" : url.lastPathComponent
            favorites.append(FavoritePlace(name: name, path: url.path, icon: "star.fill"))
            showStatus("已收藏 \(name)")
        }
    }

    func pinCurrentFolder(of pane: PaneController? = nil) {
        togglePinCurrentFolder(of: pane)
    }

    func removeFavorite(_ place: FavoritePlace) {
        favorites.removeAll { $0.id == place.id }
    }

    func refreshAllPanes() {
        for i in 0..<layout.paneCount {
            panes[i].activeTab.refreshSilently()
        }
    }

    func rebuildAllDisplayedItems() {
        annotationVersion &+= 1
        for pane in panes {
            for tab in pane.tabs {
                tab.rebuildDisplayedItems()
            }
        }
    }

    func togglePinFiles(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        let added = FileAnnotationStore.shared.togglePin(for: urls)
        rebuildAllDisplayedItems()
        let name = urls.count == 1 ? urls[0].lastPathComponent : "\(urls.count) 个项目"
        showStatus(added ? "已置顶: \(name)" : "已取消置顶: \(name)")
    }

    func saveFileAnnotation(for item: FileItem, isPinned: Bool, note: String) {
        FileAnnotationStore.shared.setAnnotation(for: item.url, isPinned: isPinned, note: note)
        rebuildAllDisplayedItems()
        if !isPinned && note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            showStatus("已清除置顶与标注: \(item.name)")
        } else {
            let prefix = isPinned ? "已置顶并标注" : "已保存标注"
            showStatus("\(prefix): \(item.name)")
        }
    }

    func removeFileAnnotation(for item: FileItem) {
        FileAnnotationStore.shared.removeAnnotation(for: item.url)
        rebuildAllDisplayedItems()
        showStatus("已清除置顶与标注: \(item.name)")
    }

    private static func loadFavorites() -> [FavoritePlace] {
        if let data = UserDefaults.standard.data(forKey: Self.favoritesKey),
           let decoded = try? JSONDecoder().decode([FavoritePlace].self, from: data) {
            return decoded
        }
        return []
    }

    private func saveFavorites() {
        if let data = try? JSONEncoder().encode(favorites) {
            UserDefaults.standard.set(data, forKey: Self.favoritesKey)
        }
    }

    private static func loadWorkspaces() -> [SavedWorkspace] {
        if let data = UserDefaults.standard.data(forKey: Self.workspacesKey),
           let decoded = try? JSONDecoder().decode([SavedWorkspace].self, from: data) {
            return decoded
        }
        return []
    }

    private func saveWorkspaces() {
        if let data = try? JSONEncoder().encode(workspaces) {
            UserDefaults.standard.set(data, forKey: Self.workspacesKey)
        }
    }
}

struct BatchRenameContext: Identifiable {
    let id = UUID()
    let items: [FileItem]
}
