import AppKit
import QuickLookUI
import SwiftUI

struct NativeFileTableView: NSViewRepresentable {
    @ObservedObject var pane: PaneController
    @ObservedObject var tab: PaneTabState
    @ObservedObject var appState: AppState
    @ObservedObject private var l10n = L10nStore.shared
    let isActive: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(pane: pane, tab: tab, appState: appState)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = ResponsiveTableScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = true
        scrollView.backgroundColor = .textBackgroundColor

        let tableView = PaneTableView()
        tableView.style = .inset
        tableView.usesAlternatingRowBackgroundColors = false
        tableView.allowsMultipleSelection = true
        tableView.allowsEmptySelection = true
        tableView.allowsColumnReordering = false
        tableView.allowsColumnResizing = true
        tableView.columnAutoresizingStyle = .noColumnAutoresizing
        tableView.rowHeight = 30
        tableView.intercellSpacing = NSSize(width: 8, height: 1)
        tableView.gridStyleMask = []
        tableView.focusRingType = .none

        let nameCol = NSTableColumn(identifier: .colName)
        nameCol.title = L("名称", "Name")
        nameCol.width = 220
        nameCol.minWidth = 140
        nameCol.resizingMask = [.autoresizingMask, .userResizingMask]
        nameCol.sortDescriptorPrototype = NSSortDescriptor(key: SortKey.name.rawValue, ascending: true)

        let dateCol = NSTableColumn(identifier: .colDate)
        dateCol.title = L("修改日期", "Date Modified")
        dateCol.width = 128
        dateCol.minWidth = 110
        dateCol.maxWidth = 165
        dateCol.resizingMask = .userResizingMask
        dateCol.sortDescriptorPrototype = NSSortDescriptor(key: SortKey.modifiedDate.rawValue, ascending: false)

        let kindCol = NSTableColumn(identifier: .colKind)
        kindCol.title = L("类型", "Kind")
        kindCol.width = 92
        kindCol.minWidth = 64
        kindCol.maxWidth = 150
        kindCol.resizingMask = .userResizingMask
        kindCol.sortDescriptorPrototype = NSSortDescriptor(key: SortKey.kind.rawValue, ascending: true)

        let sizeCol = NSTableColumn(identifier: .colSize)
        sizeCol.title = L("大小", "Size")
        sizeCol.width = 76
        sizeCol.minWidth = 58
        sizeCol.maxWidth = 110
        sizeCol.resizingMask = .userResizingMask
        sizeCol.headerCell.alignment = .right
        sizeCol.sortDescriptorPrototype = NSSortDescriptor(key: SortKey.size.rawValue, ascending: false)

        tableView.addTableColumn(nameCol)
        tableView.addTableColumn(dateCol)
        tableView.addTableColumn(kindCol)
        tableView.addTableColumn(sizeCol)

        tableView.delegate = context.coordinator
        tableView.dataSource = context.coordinator
        tableView.target = context.coordinator
        tableView.doubleAction = #selector(Coordinator.handleDoubleClick(_:))
        tableView.registerForDraggedTypes([.fileURL])
        tableView.setDraggingSourceOperationMask([.move, .copy], forLocal: true)
        tableView.setDraggingSourceOperationMask([.copy], forLocal: false)

        let menu = NSMenu()
        menu.delegate = context.coordinator
        tableView.menu = menu

        tableView.onActivatePane = { [weak coordinator = context.coordinator] in
            coordinator?.activatePaneDeferred()
        }

        context.coordinator.tableView = tableView
        scrollView.documentView = tableView
        scrollView.onResize = { [weak tableView] in
            tableView?.fitColumnsToVisibleWidth()
        }
        context.coordinator.syncFromState(
            tab: tab,
            cutSet: appState.clipboard.cutSet,
            annotationVersion: appState.annotationVersion,
            languageVersion: l10n.version,
            forceReload: true
        )
        DispatchQueue.main.async {
            tableView.fitColumnsToVisibleWidth()
        }
        return scrollView
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {
        let coord = context.coordinator
        coord.pane = pane
        coord.tab = tab
        coord.appState = appState
        coord.syncFromState(
            tab: tab,
            cutSet: appState.clipboard.cutSet,
            annotationVersion: appState.annotationVersion,
            languageVersion: l10n.version,
            forceReload: false
        )

        if coord.lastRenameTrigger != tab.inlineRenameTrigger {
            coord.lastRenameTrigger = tab.inlineRenameTrigger
            coord.beginInlineRenameForSelectedRow()
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate, NSTextFieldDelegate {
        var pane: PaneController
        var tab: PaneTabState
        var appState: AppState
        weak var tableView: PaneTableView?

        private var items: [FileItem] = []
        private var lastDataVersion: Int = -1
        private var lastAnnotationVersion: Int = -1
        private var lastLanguageVersion: Int = -1
        private var lastCutSet: Set<URL> = []
        private var lastSortKey: SortKey = .name
        private var lastSortAscending: Bool = true
        private var lastSelection: Set<URL> = []
        private var isSyncingSelection = false
        private var renamingItem: FileItem?
        var lastRenameTrigger: Int = 0

        init(pane: PaneController, tab: PaneTabState, appState: AppState) {
            self.pane = pane
            self.tab = tab
            self.appState = appState
            self.lastRenameTrigger = tab.inlineRenameTrigger
        }

        /// Activate pane asynchronously so SwiftUI never mutates mid-mouseDown.
        func activatePaneDeferred() {
            let paneId = pane.id
            if appState.activePaneIndex != paneId {
                DispatchQueue.main.async { [weak appState] in
                    appState?.setActivePane(paneId)
                }
            }
        }

        func syncFromState(tab: PaneTabState, cutSet: Set<URL>, annotationVersion: Int, languageVersion: Int, forceReload: Bool) {
            guard let tv = tableView else { return }

            if forceReload || lastLanguageVersion != languageVersion {
                lastLanguageVersion = languageVersion
                tv.tableColumn(withIdentifier: .colName)?.title = L("名称", "Name")
                tv.tableColumn(withIdentifier: .colDate)?.title = L("修改日期", "Date Modified")
                tv.tableColumn(withIdentifier: .colKind)?.title = L("类型", "Kind")
                tv.tableColumn(withIdentifier: .colSize)?.title = L("大小", "Size")
                tv.headerView?.needsDisplay = true
            }

            let dataChanged = forceReload || lastDataVersion != tab.dataVersion || lastAnnotationVersion != annotationVersion
            let cutChanged = lastCutSet != cutSet
            let sortChanged = forceReload || lastSortKey != tab.sortKey || lastSortAscending != tab.sortAscending

            if dataChanged || cutChanged {
                items = tab.displayedItems
                lastDataVersion = tab.dataVersion
                lastAnnotationVersion = annotationVersion
                lastCutSet = cutSet
                tv.clearHover()
                tv.reloadData()
            }

            if sortChanged {
                lastSortKey = tab.sortKey
                lastSortAscending = tab.sortAscending
                tv.sortDescriptors = [NSSortDescriptor(key: tab.sortKey.rawValue, ascending: tab.sortAscending)]
            }

            if dataChanged || lastSelection != tab.selection {
                lastSelection = tab.selection
                isSyncingSelection = true
                let indexes = NSMutableIndexSet()
                var firstRow: Int?
                for (idx, item) in items.enumerated() where tab.selection.contains(item.url) {
                    indexes.add(idx)
                    if firstRow == nil || item.url == tab.lastSelectedURL {
                        firstRow = idx
                    }
                }
                if tv.selectedRowIndexes != (indexes as IndexSet) {
                    tv.selectRowIndexes(indexes as IndexSet, byExtendingSelection: false)
                }
                if let row = firstRow {
                    tv.scrollRowToVisible(row)
                }
                isSyncingSelection = false
            }
        }

        // MARK: - DataSource & Custom Row View

        func numberOfRows(in tableView: NSTableView) -> Int {
            items.count
        }

        func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
            HoverTableRowView()
        }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard row >= 0 && row < items.count, let colId = tableColumn?.identifier else { return nil }
            let item = items[row]
            let isCut = lastCutSet.contains(item.url)
            let isPinned = FileAnnotationStore.shared.isPinned(item.url)
            let alpha: CGFloat = isCut ? 0.42 : ((item.isHidden && !isPinned) ? 0.62 : 1.0)

            if colId == .colName {
                let cell = (tableView.makeView(withIdentifier: .cellName, owner: self) as? NameTableCellView)
                    ?? NameTableCellView(identifier: .cellName)
                let note = FileAnnotationStore.shared.note(for: item.url)
                cell.iconView.image = ThumbnailCache.shared.fastListIcon(for: item)
                cell.nameField.stringValue = item.name
                cell.nameField.font = (item.isNavigableFolder || isPinned)
                    ? .systemFont(ofSize: 13, weight: .medium)
                    : .systemFont(ofSize: 13, weight: .regular)
                cell.nameField.isEditable = false
                cell.nameField.delegate = self
                cell.setPinned(isPinned, note: note)
                cell.setTags(item.tags)
                cell.alphaValue = alpha
                return cell
            }

            let cell = (tableView.makeView(withIdentifier: .cellText, owner: self) as? NSTableCellView)
                ?? makeTextCell(identifier: .cellText)
            if let tf = cell.textField {
                switch colId {
                case .colDate:
                    tf.stringValue = item.formattedDate
                    tf.alignment = .left
                    tf.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)
                    tf.textColor = .secondaryLabelColor
                case .colKind:
                    tf.stringValue = item.displayKind
                    tf.alignment = .left
                    tf.font = .systemFont(ofSize: 11.5)
                    tf.textColor = .secondaryLabelColor
                case .colSize:
                    tf.stringValue = item.formattedSize
                    tf.alignment = .right
                    tf.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)
                    tf.textColor = .secondaryLabelColor
                default:
                    break
                }
            }
            cell.alphaValue = alpha
            return cell
        }

        private func makeTextCell(identifier: NSUserInterfaceItemIdentifier) -> NSTableCellView {
            let cell = NSTableCellView()
            cell.identifier = identifier
            let tf = NSTextField(labelWithString: "")
            tf.lineBreakMode = .byTruncatingTail
            tf.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(tf)
            cell.textField = tf
            NSLayoutConstraint.activate([
                tf.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                tf.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -2),
                tf.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
            ])
            return cell
        }

        // MARK: - Selection & Sorting

        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !isSyncingSelection, let tv = tableView else { return }
            let selectedURLs = Set(tv.selectedRowIndexes.compactMap { idx -> URL? in
                guard idx >= 0 && idx < items.count else { return nil }
                return items[idx].url
            })
            lastSelection = selectedURLs
            let lastURL: URL? = (tv.selectedRow >= 0 && tv.selectedRow < items.count)
                ? items[tv.selectedRow].url
                : selectedURLs.first

            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.appState.setActivePane(self.pane.id)
                self.tab.selection = selectedURLs
                self.tab.lastSelectedURL = lastURL
                QuickLookCoordinator.shared.updateSelectionIfVisible(Array(selectedURLs))
            }
        }

        func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
            guard let desc = tableView.sortDescriptors.first,
                  let keyStr = desc.key,
                  let key = SortKey(rawValue: keyStr) else { return }
            if tab.sortKey != key || tab.sortAscending != desc.ascending {
                tab.sortKey = key
                tab.sortAscending = desc.ascending
            }
        }

        @objc func handleDoubleClick(_ sender: Any?) {
            guard let tv = tableView else { return }
            let row = tv.clickedRow >= 0 ? tv.clickedRow : tv.selectedRow
            guard row >= 0 && row < items.count else { return }
            appState.openItem(items[row], in: pane)
        }

        // MARK: - Inline F2 Rename

        func beginInlineRenameForSelectedRow() {
            guard let tv = tableView else { return }
            let targetURL = tab.lastSelectedURL ?? tab.selection.first
            guard let url = targetURL,
                  let row = items.firstIndex(where: { $0.url == url }) else { return }
            tv.scrollRowToVisible(row)
            guard let cell = tv.view(atColumn: 0, row: row, makeIfNecessary: true) as? NameTableCellView else { return }

            let item = items[row]
            renamingItem = item
            let tf = cell.nameField
            tf.isEditable = true
            tf.isBezeled = true
            tf.bezelStyle = .roundedBezel
            tf.drawsBackground = true
            tf.backgroundColor = .textBackgroundColor
            tv.window?.makeFirstResponder(tf)

            if let editor = tv.window?.fieldEditor(true, for: tf) {
                let fullName = item.name as NSString
                if !item.isNavigableFolder && !item.pathExtension.isEmpty {
                    let stemLen = max(0, fullName.length - item.pathExtension.count - 1)
                    editor.selectedRange = NSRange(location: 0, length: stemLen)
                } else {
                    editor.selectedRange = NSRange(location: 0, length: fullName.length)
                }
            }
        }

        func controlTextDidEndEditing(_ obj: Notification) {
            guard let tf = obj.object as? NSTextField else { return }
            tf.isEditable = false
            tf.isBezeled = false
            tf.drawsBackground = false
            guard let item = renamingItem else { return }
            renamingItem = nil

            let newName = tf.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if !newName.isEmpty && newName != item.name {
                appState.commitRename(item: item, newName: newName)
            } else {
                tf.stringValue = item.name
            }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                if let item = renamingItem, let tf = control as? NSTextField {
                    renamingItem = nil
                    tf.stringValue = item.name
                    tf.isEditable = false
                    tf.isBezeled = false
                    tf.drawsBackground = false
                    tableView?.window?.makeFirstResponder(tableView)
                }
                return true
            }
            return false
        }

        // MARK: - Drag & Drop

        func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
            guard row >= 0 && row < items.count else { return nil }
            return items[row].url as NSURL
        }

        func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int, proposedDropOperation dropOperation: NSTableView.DropOperation) -> NSDragOperation {
            if dropOperation == .on, row >= 0 && row < items.count, items[row].isNavigableFolder {
                return NSEvent.modifierFlags.contains(.option) ? .copy : .move
            }
            tableView.setDropRow(-1, dropOperation: .on)
            return NSEvent.modifierFlags.contains(.option) ? .copy : .move
        }

        func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int, dropOperation: NSTableView.DropOperation) -> Bool {
            let pb = info.draggingPasteboard
            let urls = (pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
            guard !urls.isEmpty else { return false }

            let destination: URL
            if dropOperation == .on, row >= 0 && row < items.count, items[row].isNavigableFolder {
                destination = items[row].url
            } else {
                destination = tab.currentURL
            }
            let copy = NSEvent.modifierFlags.contains(.option)
            appState.dropItems(urls, into: destination, copy: copy)
            return true
        }

        // MARK: - Context Menu

        func menuNeedsUpdate(_ menu: NSMenu) {
            menu.removeAllItems()
            guard let tv = tableView else { return }
            appState.setActivePane(pane.id)

            let clicked = tv.clickedRow
            if clicked >= 0 && clicked < items.count {
                let item = items[clicked]
                if !tv.selectedRowIndexes.contains(clicked) {
                    isSyncingSelection = true
                    tv.selectRowIndexes(IndexSet(integer: clicked), byExtendingSelection: false)
                    isSyncingSelection = false
                    lastSelection = [item.url]
                    tab.selection = [item.url]
                    tab.lastSelectedURL = item.url
                }
                let menuTargets: [URL] = {
                    let selected = tv.selectedRowIndexes.compactMap { idx -> URL? in
                        guard idx >= 0 && idx < items.count else { return nil }
                        return items[idx].url
                    }
                    return selected.isEmpty ? [item.url] : selected
                }()

                menu.addItem(makeAction(L("打开 (Enter)", "Open (Enter)")) { [weak self] in
                    guard let self else { return }
                    self.appState.openItem(item, in: self.pane)
                })
                menu.addItem(makeAction(L("快速预览 (Space)", "Quick Look (Space)")) { [weak self] in
                    self?.appState.previewSelected()
                })
                menu.addItem(.separator())
                menu.addItem(makeAction(L("剪切 (⌘X)", "Cut (⌘X)")) { [weak self] in
                    guard let self else { return }
                    self.appState.cutSelected(from: self.pane)
                })
                menu.addItem(makeAction(L("复制 (⌘C)", "Copy (⌘C)")) { [weak self] in
                    guard let self else { return }
                    self.appState.copySelected(from: self.pane)
                })
                menu.addItem(makeAction(L("粘贴到此目录 (⌘V)", "Paste Here (⌘V)")) { [weak self] in
                    guard let self else { return }
                    self.appState.pasteInto(pane: self.pane)
                })
                menu.addItem(.separator())
                menu.addItem(makeAction(L("重命名 (F2)", "Rename (F2)")) { [weak self] in
                    self?.appState.beginRename(for: item)
                })
                if tv.selectedRowIndexes.count > 1 {
                    menu.addItem(makeAction(L("批量重命名...", "Batch Rename...")) { [weak self] in
                        guard let self else { return }
                        self.appState.beginBatchRename(from: self.pane)
                    })
                }
                menu.addItem(makeAction(L("加入暂存架", "Add to Stash Shelf")) { [weak self] in
                    guard let self else { return }
                    self.appState.addSelectedToStash(from: self.pane)
                })
                let isPinnedItem = FileAnnotationStore.shared.isPinned(item.url)
                let hasNote = FileAnnotationStore.shared.note(for: item.url) != nil
                menu.addItem(makeAction(isPinnedItem ? L("取消置顶", "Unpin from Top") : L("置顶到顶部", "Pin to Top")) { [weak self] in
                    guard let self else { return }
                    let targets = self.tab.selection.contains(item.url) ? Array(self.tab.selection) : [item.url]
                    self.appState.togglePinFiles(targets)
                })
                menu.addItem(makeAction(hasNote ? L("编辑置顶与标注...", "Edit Pin & Note...") : L("添加标注...", "Add Note...")) { [weak self] in
                    self?.appState.annotationTarget = item
                })
                menu.addItem(makeTagsSubmenu(for: item))
                let compressItem = NSMenuItem(title: L("压缩", "Compress"), action: nil, keyEquivalent: "")
                let compressSub = NSMenu()
                compressSub.addItem(makeAction(L("压缩为 ZIP", "Compress as ZIP")) { [weak self] in
                    guard let self else { return }
                    self.appState.compressSelected(asTarGz: false, from: self.pane)
                })
                compressSub.addItem(makeAction(L("压缩为 tar.gz", "Compress as tar.gz")) { [weak self] in
                    guard let self else { return }
                    self.appState.compressSelected(asTarGz: true, from: self.pane)
                })
                compressItem.submenu = compressSub
                menu.addItem(compressItem)
                if ArchiveAndSearchService.isSupportedArchive(item.url) {
                    let extractItem = NSMenuItem(title: L("解压", "Extract"), action: nil, keyEquivalent: "")
                    let extractSub = NSMenu()
                    extractSub.addItem(makeAction(L("解压到同名目录", "Extract to Subfolder")) { [weak self] in
                        guard let self else { return }
                        self.appState.extractArchive(item.url, intoSubfolder: true, in: self.pane)
                    })
                    extractSub.addItem(makeAction(L("解压到当前目录", "Extract Here")) { [weak self] in
                        guard let self else { return }
                        self.appState.extractArchive(item.url, intoSubfolder: false, in: self.pane)
                    })
                    extractItem.submenu = extractSub
                    menu.addItem(extractItem)
                }
                if tab.isShowingRecursiveResults {
                    menu.addItem(makeAction(L("定位到所在目录", "Reveal Parent Folder")) { [weak self] in
                        guard let self else { return }
                        self.appState.revealParentDirectory(of: item, in: self.pane)
                    })
                }
                menu.addItem(makeAction(L("复制完整路径", "Copy Full Path")) { [weak self] in
                    guard let self else { return }
                    self.appState.copySelectedPaths(from: self.pane)
                })
                menu.addItem(makeAction(L("在终端中打开", "Open in Terminal")) { [weak self] in
                    guard let self else { return }
                    FileService.openInTerminal(directory: item.isNavigableFolder ? item.url : self.tab.currentURL)
                })
                menu.addItem(makeAction(L("在访达中显示", "Reveal in Finder")) {
                    FileService.revealInFinder([item.url])
                })
                menu.addItem(makeAction(L("属性 / 详细信息", "Get Info")) { [weak self] in
                    self?.appState.infoTarget = item
                })
                menu.addItem(.separator())
                menu.addItem(makeNewSubmenu())
                menu.addItem(.separator())
                menu.addItem(makeAction(L("移入废纸篓 (Delete)", "Move to Trash (Delete)")) { [weak self] in
                    guard let self else { return }
                    self.appState.trashURLs(menuTargets, from: self.pane)
                })
            } else {
                menu.addItem(makeNewSubmenu())
                menu.addItem(makeAction(L("粘贴 (⌘V)", "Paste (⌘V)")) { [weak self] in
                    guard let self else { return }
                    self.appState.pasteInto(pane: self.pane)
                })
                menu.addItem(.separator())
                menu.addItem(makeAction(L("在此目录打开终端", "Open Terminal Here")) { [weak self] in
                    guard let self else { return }
                    FileService.openInTerminal(directory: self.tab.currentURL)
                })
                menu.addItem(makeAction(L("复制当前目录路径", "Copy Folder Path")) { [weak self] in
                    guard let self else { return }
                    FileService.copyTextToPasteboard(self.tab.currentURL.path)
                    self.appState.showStatus(L("已复制路径: \(self.tab.currentURL.path)", "Copied path: \(self.tab.currentURL.path)"))
                })
                menu.addItem(makeAction(L("收藏此目录", "Pin This Folder")) { [weak self] in
                    guard let self else { return }
                    self.appState.pinCurrentFolder(of: self.pane)
                })
                menu.addItem(makeAction(L("在访达中打开此目录", "Open in Finder")) { [weak self] in
                    guard let self else { return }
                    NSWorkspace.shared.open(self.tab.currentURL)
                })
                menu.addItem(.separator())
                menu.addItem(makeAction(L("计算所有文件夹大小", "Calculate Folder Sizes")) { [weak self] in
                    self?.tab.calculateFolderSizes(sortBySizeDescending: true)
                })
                menu.addItem(makeAction(tab.showHidden ? L("隐藏隐藏文件", "Hide Hidden Files") : L("显示隐藏文件", "Show Hidden Files")) { [weak self] in
                    self?.tab.toggleHidden()
                })
                menu.addItem(makeAction(L("刷新 (F5)", "Refresh (F5)")) { [weak self] in
                    self?.tab.loadDirectory()
                })
            }
        }

        private func makeTagsSubmenu(for item: FileItem) -> NSMenuItem {
            let parent = NSMenuItem(title: L("标签", "Tags"), action: nil, keyEquivalent: "")
            let sub = NSMenu()
            let currentTags = item.tags
            for preset in FinderTagColor.allCases {
                let mi = makeAction(preset.displayName) { [weak self] in
                    guard let self else { return }
                    self.appState.toggleTag(preset)
                }
                mi.image = Self.tagDotImage(color: preset.nsColor)
                if currentTags.contains(where: { FinderTagColor.matches(tagName: $0, preset: preset) }) {
                    mi.state = .on
                }
                sub.addItem(mi)
            }
            sub.addItem(.separator())
            sub.addItem(makeAction(L("清除所有标签", "Clear All Tags")) { [weak self] in
                self?.appState.clearTags()
            })
            parent.submenu = sub
            return parent
        }

        private static func tagDotImage(color: NSColor) -> NSImage {
            let size = NSSize(width: 10, height: 10)
            let img = NSImage(size: size)
            img.lockFocus()
            color.setFill()
            NSBezierPath(ovalIn: NSRect(x: 1, y: 1, width: 8, height: 8)).fill()
            img.unlockFocus()
            return img
        }

        private func makeNewSubmenu() -> NSMenuItem {
            let parent = NSMenuItem(title: L("新建", "New"), action: nil, keyEquivalent: "")
            let sub = NSMenu()
            for tpl in NewFileTemplate.allCases {
                sub.addItem(makeAction(tpl.label) { [weak self] in
                    guard let self else { return }
                    self.appState.createQuickItem(tpl, in: self.pane)
                })
            }
            parent.submenu = sub
            return parent
        }

        private func makeAction(_ title: String, handler: @escaping () -> Void) -> NSMenuItem {
            ClosureMenuItem(title: title, handler: handler)
        }
    }
}

private final class ResponsiveTableScrollView: NSScrollView {
    var onResize: (() -> Void)?

    override func layout() {
        super.layout()
        onResize?()
    }
}

final class PaneTableView: NSTableView {
    var onActivatePane: (() -> Void)?
    private var hoveredRow: Int = -1
    private var trackingAreaRef: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let row = self.row(at: pt)
        updateHover(to: row)
    }

    override func mouseExited(with event: NSEvent) {
        clearHover()
    }

    func clearHover() {
        updateHover(to: -1)
    }

    private func updateHover(to newRow: Int) {
        guard newRow != hoveredRow else { return }
        let oldRow = hoveredRow
        hoveredRow = newRow
        if oldRow >= 0 && oldRow < numberOfRows, let rv = rowView(atRow: oldRow, makeIfNecessary: false) as? HoverTableRowView {
            rv.isHovered = false
        }
        if newRow >= 0 && newRow < numberOfRows, let rv = rowView(atRow: newRow, makeIfNecessary: false) as? HoverTableRowView {
            rv.isHovered = true
        }
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let point = convert(event.locationInWindow, from: nil)
        let row = self.row(at: point)
        if row < 0 {
            deselectAll(nil)
        }
        // Let AppKit process click / double-click / drag immediately with zero latency.
        super.mouseDown(with: event)
        onActivatePane?()
    }

    override func rightMouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        onActivatePane?()
        super.rightMouseDown(with: event)
    }

    // Proper macOS responder chain integration so Spacebar QLPreviewPanel always renders cleanly.
    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool {
        true
    }

    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        panel.dataSource = QuickLookCoordinator.shared
        panel.delegate = QuickLookCoordinator.shared
    }

    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        panel.dataSource = nil
        panel.delegate = nil
    }

    /// Dynamically fit columns inside visible pane width so Date / Kind / Size are never clipped.
    func fitColumnsToVisibleWidth() {
        guard let scrollView = enclosingScrollView else { return }
        let visibleWidth = scrollView.contentView.bounds.width
        guard visibleWidth > 180 else { return }

        guard let nameCol = tableColumn(withIdentifier: .colName),
              let dateCol = tableColumn(withIdentifier: .colDate),
              let kindCol = tableColumn(withIdentifier: .colKind),
              let sizeCol = tableColumn(withIdentifier: .colSize) else { return }

        // Responsive column visibility for narrow dual/quad panes.
        let showKind = visibleWidth >= 470
        let showDate = visibleWidth >= 340
        kindCol.isHidden = !showKind
        dateCol.isHidden = !showDate
        sizeCol.isHidden = false

        let dateW: CGFloat = showDate ? 124 : 0
        let kindW: CGFloat = showKind ? 86 : 0
        let sizeW: CGFloat = 70
        if showDate { dateCol.width = dateW }
        if showKind { kindCol.width = kindW }
        sizeCol.width = sizeW

        // Account for inset padding + intercell spacing.
        let visibleCols = 1 + (showDate ? 1 : 0) + (showKind ? 1 : 0) + 1
        let chrome: CGFloat = 34 + CGFloat(visibleCols) * intercellSpacing.width
        let targetNameW = max(140, visibleWidth - dateW - kindW - sizeW - chrome)
        if abs(nameCol.width - targetNameW) > 1 {
            nameCol.width = targetNameW
        }
    }
}

private final class HoverTableRowView: NSTableRowView {
    var isHovered: Bool = false {
        didSet {
            if oldValue != isHovered {
                needsDisplay = true
            }
        }
    }

    override func drawBackground(in dirtyRect: NSRect) {
        super.drawBackground(in: dirtyRect)
        if isHovered && !isSelected {
            let insetRect = bounds.insetBy(dx: 8, dy: 1)
            let path = NSBezierPath(roundedRect: insetRect, xRadius: 7, yRadius: 7)
            NSColor.labelColor.withAlphaComponent(0.045).setFill()
            path.fill()
        }
    }
}

private final class NameTableCellView: NSTableCellView {
    let iconView = NSImageView()
    let pinView = NSImageView()
    let nameField = NSTextField(labelWithString: "")
    let notePill = NotePillNSView()
    let tagsView = TagDotsNSView()
    private var pinWidthConstraint: NSLayoutConstraint!
    private var pinTrailingConstraint: NSLayoutConstraint!
    private var noteWidthConstraint: NSLayoutConstraint!
    private var noteTrailingConstraint: NSLayoutConstraint!
    private var tagsWidthConstraint: NSLayoutConstraint!

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier

        iconView.imageScaling = .scaleProportionallyDown
        iconView.translatesAutoresizingMaskIntoConstraints = false

        let pinImg = NSImage(systemSymbolName: "pin.fill", accessibilityDescription: "置顶")
        let pinConfig = NSImage.SymbolConfiguration(pointSize: 10, weight: .semibold)
        pinView.image = pinImg?.withSymbolConfiguration(pinConfig)
        pinView.contentTintColor = .systemOrange
        pinView.imageScaling = .scaleProportionallyDown
        pinView.translatesAutoresizingMaskIntoConstraints = false
        pinView.isHidden = true

        nameField.lineBreakMode = .byTruncatingMiddle
        nameField.isEditable = false
        nameField.isBezeled = false
        nameField.drawsBackground = false
        nameField.translatesAutoresizingMaskIntoConstraints = false
        nameField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        nameField.setContentHuggingPriority(.defaultHigh, for: .horizontal)

        notePill.translatesAutoresizingMaskIntoConstraints = false
        notePill.isHidden = true

        tagsView.translatesAutoresizingMaskIntoConstraints = false

        addSubview(iconView)
        addSubview(pinView)
        addSubview(nameField)
        addSubview(notePill)
        addSubview(tagsView)
        self.imageView = iconView
        self.textField = nameField

        pinWidthConstraint = pinView.widthAnchor.constraint(equalToConstant: 0)
        pinTrailingConstraint = nameField.leadingAnchor.constraint(equalTo: pinView.trailingAnchor, constant: 7)
        noteWidthConstraint = notePill.widthAnchor.constraint(equalToConstant: 0)
        noteTrailingConstraint = notePill.trailingAnchor.constraint(equalTo: tagsView.leadingAnchor, constant: 0)
        tagsWidthConstraint = tagsView.widthAnchor.constraint(equalToConstant: 0)

        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 19),
            iconView.heightAnchor.constraint(equalToConstant: 19),

            pinView.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 4),
            pinView.centerYAnchor.constraint(equalTo: centerYAnchor),
            pinView.heightAnchor.constraint(equalToConstant: 12),
            pinWidthConstraint,

            pinTrailingConstraint,
            nameField.trailingAnchor.constraint(lessThanOrEqualTo: notePill.leadingAnchor, constant: -6),
            nameField.centerYAnchor.constraint(equalTo: centerYAnchor),

            notePill.centerYAnchor.constraint(equalTo: centerYAnchor),
            notePill.heightAnchor.constraint(equalToConstant: 16),
            noteWidthConstraint,
            noteTrailingConstraint,

            tagsView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            tagsView.centerYAnchor.constraint(equalTo: centerYAnchor),
            tagsView.heightAnchor.constraint(equalToConstant: 12),
            tagsWidthConstraint
        ])
    }

    func setPinned(_ pinned: Bool, note: String?) {
        pinView.isHidden = !pinned
        pinWidthConstraint.constant = pinned ? 11 : 0
        pinTrailingConstraint.constant = pinned ? 4 : 3

        if let text = note, !text.isEmpty {
            notePill.isHidden = false
            notePill.isPinned = pinned
            notePill.text = text
            let w = min(136, max(36, notePill.intrinsicTextWidth + 12))
            noteWidthConstraint.constant = w
            noteTrailingConstraint.constant = -5
        } else {
            notePill.isHidden = true
            notePill.text = ""
            noteWidthConstraint.constant = 0
            noteTrailingConstraint.constant = 0
        }
    }

    func setTags(_ tags: [String]) {
        let colors = tags.prefix(4).map { FinderTagColor.color(forTagName: $0) }
        tagsView.colors = colors
        tagsWidthConstraint.constant = colors.isEmpty ? 0 : CGFloat(10 + (colors.count - 1) * 7)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

private final class NotePillNSView: NSView {
    var text: String = "" {
        didSet { needsDisplay = true }
    }
    var isPinned: Bool = false {
        didSet { needsDisplay = true }
    }

    private let font = NSFont.systemFont(ofSize: 10, weight: .medium)

    var intrinsicTextWidth: CGFloat {
        (text as NSString).size(withAttributes: [.font: font]).width
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard !text.isEmpty, bounds.width > 8 else { return }
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 4.5, yRadius: 4.5)
        let bgColor: NSColor = isPinned
            ? NSColor.systemOrange.withAlphaComponent(0.14)
            : NSColor.controlAccentColor.withAlphaComponent(0.12)
        let fgColor: NSColor = isPinned
            ? NSColor.systemOrange
            : NSColor.controlAccentColor
        bgColor.setFill()
        path.fill()

        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        style.alignment = .center
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: fgColor,
            .paragraphStyle: style
        ]
        let textRect = NSRect(x: 5, y: (bounds.height - 13) / 2, width: bounds.width - 10, height: 13)
        (text as NSString).draw(in: textRect, withAttributes: attrs)
    }
}

private final class TagDotsNSView: NSView {
    var colors: [NSColor] = [] {
        didSet { needsDisplay = true }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard !colors.isEmpty else { return }
        let d: CGFloat = 9
        let step: CGFloat = 7
        for (idx, color) in colors.enumerated() {
            let x = CGFloat(idx) * step + 0.5
            let y = (bounds.height - d) / 2
            let rect = NSRect(x: x, y: y, width: d, height: d)
            let path = NSBezierPath(ovalIn: rect)
            color.setFill()
            path.fill()
            NSColor.windowBackgroundColor.withAlphaComponent(0.75).setStroke()
            path.lineWidth = 1
            path.stroke()
        }
    }
}

private final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(title: String, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(invoke), keyEquivalent: "")
        self.target = self
    }

    @available(*, unavailable)
    required init(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func invoke() {
        handler()
    }
}

private extension NSUserInterfaceItemIdentifier {
    static let colName = NSUserInterfaceItemIdentifier("name")
    static let colDate = NSUserInterfaceItemIdentifier("date")
    static let colKind = NSUserInterfaceItemIdentifier("kind")
    static let colSize = NSUserInterfaceItemIdentifier("size")
    static let cellName = NSUserInterfaceItemIdentifier("cellName")
    static let cellText = NSUserInterfaceItemIdentifier("cellText")
}
