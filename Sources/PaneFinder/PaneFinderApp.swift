import AppKit
import SwiftUI

struct ContentView: View {
    @ObservedObject var appState: AppState
    @ObservedObject private var l10n = L10nStore.shared
    @State private var showHelp = false
    @State private var previewWidth: CGFloat = 320
    @State private var dragStartWidth: CGFloat? = nil

    var body: some View {
        HStack(spacing: 0) {
            if appState.showSidebar {
                SidebarView(appState: appState)
                    .layoutPriority(1)
                Divider()
            }

            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    paneWorkspace
                        .frame(minWidth: 360, maxWidth: .infinity, maxHeight: .infinity)

                    if appState.showPreviewPanel {
                        PreviewResizeHandle(
                            width: $previewWidth,
                            dragStartWidth: $dragStartWidth,
                            onCollapse: { appState.togglePreviewPanel() }
                        )
                        FilePreviewPanel(tab: appState.activeTab, appState: appState)
                            .frame(width: previewWidth)
                            .frame(maxHeight: .infinity)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                if appState.showStashShelf {
                    Divider()
                    StashShelfBar(appState: appState)
                }

                Divider()
                StatusBarView(tab: appState.activeTab, appState: appState)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 860, minHeight: 560)
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        appState.showSidebar.toggle()
                    }
                } label: {
                    Image(systemName: "sidebar.left")
                }
                .help(L("显示/隐藏侧边栏", "Toggle Sidebar"))
            }

            ToolbarItem(placement: .principal) {
                HStack(spacing: 2) {
                    ForEach(PaneLayout.allCases, id: \.self) { mode in
                        let active = appState.layout == mode
                        Button {
                            appState.layout = mode
                            if appState.activePaneIndex >= mode.paneCount {
                                appState.activePaneIndex = 0
                            }
                        } label: {
                            Image(systemName: mode.iconName)
                                .font(.system(size: 12.5, weight: active ? .medium : .regular))
                                .foregroundStyle(active ? Color.accentColor : Color.secondary)
                                .frame(width: 28, height: 22)
                                .background(
                                    RoundedRectangle(cornerRadius: 5)
                                        .fill(active ? Color(nsColor: .textBackgroundColor) : Color.clear)
                                        .shadow(color: active ? .black.opacity(0.08) : .clear, radius: 1, y: 0.5)
                                )
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(mode.label)
                    }
                }
                .padding(2)
                .background(
                    RoundedRectangle(cornerRadius: 7)
                        .fill(Color.primary.opacity(0.06))
                )
                .fixedSize()
            }

            ToolbarItemGroup(placement: .primaryAction) {
                Menu {
                    if !appState.workspaces.isEmpty {
                        ForEach(appState.workspaces) { ws in
                            Button {
                                appState.applyWorkspace(ws)
                            } label: {
                                HStack {
                                    Text(ws.name)
                                    if appState.activeWorkspaceName == ws.name {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                        Divider()
                    }
                    Button {
                        appState.showSaveWorkspace = true
                    } label: {
                        Label(L("保存当前为工作区...", "Save Current Workspace..."), systemImage: "plus")
                    }
                    if !appState.workspaces.isEmpty {
                        Menu(L("删除工作区", "Delete Workspace")) {
                            ForEach(appState.workspaces) { ws in
                                Button(ws.name, role: .destructive) {
                                    appState.deleteWorkspace(ws)
                                }
                            }
                        }
                    }
                } label: {
                    Image(systemName: "square.stack")
                }
                .help(appState.activeWorkspaceName.map { L("工作区：\($0)", "Workspace: \($0)") } ?? L("命名工作区（保存/一键切换整套布局和目录）", "Workspaces (Save & switch layout presets)"))

                Button {
                    appState.showQuickJump = true
                } label: {
                    Image(systemName: "command")
                }
                .help(L("快速跳转与命令面板 (⌘K)", "Quick Jump & Command Palette (⌘K)"))

                Menu {
                    ForEach(NewFileTemplate.allCases) { tpl in
                        Button {
                            appState.createQuickItem(tpl)
                        } label: {
                            Label(tpl.label, systemImage: tpl.icon)
                        }
                    }
                } label: {
                    Label(L("新建", "New"), systemImage: "plus")
                }
                .help(L("新建文件或文件夹", "New File or Folder"))

                Button {
                    appState.undoLastAction()
                } label: {
                    Image(systemName: "arrow.uturn.backward")
                }
                .disabled(!appState.canUndo)
                .help(appState.lastUndoTitle.map { L("撤销: \($0) (⌘Z)", "Undo: \($0) (⌘Z)") } ?? L("撤销 (⌘Z)", "Undo (⌘Z)"))

                Menu {
                    Button { appState.cutSelected() } label: { Label(L("剪切 (⌘X)", "Cut (⌘X)"), systemImage: "scissors") }
                    Button { appState.copySelected() } label: { Label(L("复制 (⌘C)", "Copy (⌘C)"), systemImage: "doc.on.doc") }
                    Button { appState.pasteInto() } label: { Label(L("粘贴 (⌘V)", "Paste (⌘V)"), systemImage: "doc.on.clipboard") }
                    Divider()
                    Button { appState.beginRename() } label: { Label(L("重命名 (F2)", "Rename (F2)"), systemImage: "pencil") }
                    Button { appState.beginBatchRename() } label: { Label(L("批量重命名 (⌘⇧R)", "Batch Rename (⌘⇧R)"), systemImage: "character.cursor.ibeam") }
                    Divider()
                    Button { appState.compressSelected(asTarGz: false) } label: { Label(L("压缩为 ZIP", "Compress as ZIP"), systemImage: "archivebox") }
                    Button { appState.compressSelected(asTarGz: true) } label: { Label(L("压缩为 tar.gz", "Compress as tar.gz"), systemImage: "archivebox") }
                    Divider()
                    Button { appState.activeTab.calculateFolderSizes(sortBySizeDescending: true) } label: { Label(L("计算文件夹大小 (⌘⇧S)", "Calculate Folder Sizes (⌘⇧S)"), systemImage: "chart.bar.xaxis") }
                    Button { appState.openTerminal() } label: { Label(L("在终端打开当前目录", "Open in Terminal"), systemImage: "terminal") }
                    Divider()
                    Menu {
                        ForEach(AppLanguage.allCases) { lang in
                            Button {
                                l10n.language = lang
                                appState.statusText = L("就绪", "Ready")
                            } label: {
                                HStack {
                                    Text(lang.displayName)
                                    if l10n.language == lang {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    } label: {
                        Label(L("界面语言 / Language", "Language / 界面语言"), systemImage: "globe")
                    }
                    Divider()
                    Button(role: .destructive) { appState.trashSelected() } label: { Label(L("移入废纸篓 (Delete)", "Move to Trash (Delete)"), systemImage: "trash") }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .help(L("更多操作与语言设置", "More Actions & Language"))
            }

            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    withAnimation(.easeInOut(duration: 0.14)) {
                        appState.showStashShelf.toggle()
                    }
                } label: {
                    Image(systemName: appState.stashURLs.isEmpty ? "tray" : "tray.full.fill")
                        .foregroundStyle(appState.showStashShelf || !appState.stashURLs.isEmpty ? Color.accentColor : Color.secondary)
                }
                .help(appState.stashURLs.isEmpty
                      ? L("文件暂存架 / 中转站 (⌘B)", "File Stash Shelf (⌘B)")
                      : L("文件暂存架 (\(appState.stashURLs.count) 项) (⌘B)", "File Stash Shelf (\(appState.stashURLs.count) items) (⌘B)"))

                let pinned = appState.isPinned(appState.activeTab.currentURL)
                Button {
                    appState.togglePinCurrentFolder()
                } label: {
                    Image(systemName: pinned ? "star.fill" : "star")
                        .foregroundStyle(pinned ? Color.orange : Color.secondary)
                }
                .help(pinned ? L("取消收藏当前目录", "Unpin Current Folder") : L("收藏当前目录", "Pin Current Folder"))

                Button {
                    showHelp.toggle()
                } label: {
                    Image(systemName: "keyboard")
                }
                .help(L("快捷键说明", "Keyboard Shortcuts"))
                .popover(isPresented: $showHelp) {
                    ShortcutsHelpPopover()
                }

                Button {
                    appState.togglePreviewPanel()
                } label: {
                    Image(systemName: "sidebar.right")
                        .foregroundStyle(appState.showPreviewPanel ? Color.accentColor : Color.secondary)
                }
                .help(appState.showPreviewPanel ? L("收起右侧预览面板 (⌘I)", "Hide Preview Panel (⌘I)") : L("展开右侧预览面板 (⌘I)", "Show Preview Panel (⌘I)"))
            }
        }
        .sheet(item: $appState.renameTarget) { item in
            RenameSheet(
                item: item,
                onCommit: { newName in
                    appState.commitRename(item: item, newName: newName)
                },
                onCancel: {
                    appState.renameTarget = nil
                }
            )
        }
        .sheet(item: $appState.infoTarget) { item in
            FileInfoSheet(item: item) {
                appState.infoTarget = nil
            }
        }
        .sheet(item: $appState.annotationTarget) { item in
            FileAnnotationSheet(
                item: item,
                onSave: { isPinned, note in
                    appState.saveFileAnnotation(for: item, isPinned: isPinned, note: note)
                    appState.annotationTarget = nil
                },
                onClear: {
                    appState.removeFileAnnotation(for: item)
                    appState.annotationTarget = nil
                },
                onCancel: {
                    appState.annotationTarget = nil
                }
            )
        }
        .sheet(item: $appState.pendingTransfer) { transfer in
            ConflictResolutionSheet(
                transfer: transfer,
                onResolve: { res in
                    appState.resolvePendingTransfer(res)
                },
                onCancel: {
                    appState.pendingTransfer = nil
                    appState.showStatus(L("已取消操作", "Operation cancelled"))
                }
            )
        }
        .sheet(item: $appState.batchRenameTarget) { ctx in
            BatchRenameSheet(
                context: ctx,
                onCommit: { plan in
                    appState.commitBatchRename(plan)
                },
                onCancel: {
                    appState.batchRenameTarget = nil
                }
            )
        }
        .sheet(isPresented: $appState.showQuickJump) {
            QuickJumpSheet(appState: appState) {
                appState.showQuickJump = false
            }
        }
        .sheet(isPresented: $appState.showSaveWorkspace) {
            SaveWorkspaceSheet(appState: appState) {
                appState.showSaveWorkspace = false
            }
        }
    }

    @ViewBuilder
    private var paneWorkspace: some View {
        switch appState.layout {
        case .single:
            FilePaneView(pane: appState.panes[0], appState: appState, isActive: true)

        case .dualHorizontal:
            HSplitView {
                FilePaneView(pane: appState.panes[0], appState: appState, isActive: appState.activePaneIndex == 0)
                FilePaneView(pane: appState.panes[1], appState: appState, isActive: appState.activePaneIndex == 1)
            }

        case .dualVertical:
            VSplitView {
                FilePaneView(pane: appState.panes[0], appState: appState, isActive: appState.activePaneIndex == 0)
                FilePaneView(pane: appState.panes[1], appState: appState, isActive: appState.activePaneIndex == 1)
            }

        case .quad:
            VSplitView {
                HSplitView {
                    FilePaneView(pane: appState.panes[0], appState: appState, isActive: appState.activePaneIndex == 0)
                    FilePaneView(pane: appState.panes[1], appState: appState, isActive: appState.activePaneIndex == 1)
                }
                HSplitView {
                    FilePaneView(pane: appState.panes[2], appState: appState, isActive: appState.activePaneIndex == 2)
                    FilePaneView(pane: appState.panes[3], appState: appState, isActive: appState.activePaneIndex == 3)
                }
            }
        }
    }
}

private struct PreviewResizeHandle: View {
    @Binding var width: CGFloat
    @Binding var dragStartWidth: CGFloat?
    let onCollapse: () -> Void
    @State private var isHovering = false

    var body: some View {
        ZStack {
            Rectangle()
                .fill(isHovering ? Color.accentColor.opacity(0.45) : Color(nsColor: .separatorColor))
                .frame(width: isHovering ? 2 : 1)
        }
        .frame(width: 6)
        .frame(maxHeight: .infinity)
        .contentShape(Rectangle())
        .onHover { hovering in
            isHovering = hovering
            if hovering {
                NSCursor.resizeLeftRight.push()
            } else {
                NSCursor.pop()
            }
        }
        .gesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { value in
                    if dragStartWidth == nil { dragStartWidth = width }
                    let proposed = (dragStartWidth ?? width) - value.translation.width
                    if proposed < 140 {
                        dragStartWidth = nil
                        onCollapse()
                    } else {
                        width = min(640, max(220, proposed))
                    }
                }
                .onEnded { _ in
                    dragStartWidth = nil
                }
        )
    }
}

private struct StatusBarView: View {
    @ObservedObject var tab: PaneTabState
    @ObservedObject var appState: AppState
    @ObservedObject private var l10n = L10nStore.shared

    private var selectedTotalSize: String {
        let total = tab.selectedItems.reduce(Int64(0)) { $0 + ($1.isDirectoryBacked ? ($1.computedFolderSize ?? 0) : $1.size) }
        return total > 0 ? ByteCountFormatter.string(fromByteCount: total, countStyle: .file) : ""
    }

    var body: some View {
        HStack(spacing: 14) {
            Text(L("\(tab.displayedItems.count) 个项目", "\(tab.displayedItems.count) items"))
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)

            if !tab.selection.isEmpty {
                let selText = L("已选 \(tab.selection.count) 项", "\(tab.selection.count) selected")
                Text(selText + (selectedTotalSize.isEmpty ? "" : " · \(selectedTotalSize)"))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.primary)
            }

            if !appState.clipboard.isEmpty {
                HStack(spacing: 4) {
                    Image(systemName: appState.clipboard.operation == .cut ? "scissors" : "doc.on.doc")
                        .font(.system(size: 10))
                    Text(appState.clipboard.operation == .cut
                         ? L("待移动: \(appState.clipboard.urls.count) 项", "To move: \(appState.clipboard.urls.count)")
                         : L("待复制: \(appState.clipboard.urls.count) 项", "To copy: \(appState.clipboard.urls.count)"))
                        .font(.system(size: 11.5))
                }
                .foregroundStyle(Color.accentColor)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(
                    Capsule().fill(Color.accentColor.opacity(0.1))
                )
            }

            Spacer()

            if appState.isBusyArchive {
                ProgressView().controlSize(.mini)
            }

            if tab.viewMode == .grid {
                HStack(spacing: 6) {
                    Image(systemName: "photo")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                    Slider(value: $appState.gridItemSize, in: 64...148)
                        .controlSize(.mini)
                        .frame(width: 84)
                }
            }

            Text(appState.statusText)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(Color(nsColor: .textBackgroundColor))
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}

@main
struct PaneFinderApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var appState = AppState()
    private let keyMonitor = KeyboardMonitor()

    init() {
        let args = CommandLine.arguments
        if args.contains("--self-test") {
            SelfTestRunner.runAndExit()
        }
    }

    var body: some Scene {
        WindowGroup("PaneFinder") {
            ContentView(appState: appState)
                .onAppear {
                    keyMonitor.start(appState: appState)
                    // Prevent SwiftUI from auto-focusing the search TextField on initial launch.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                        NSApp.keyWindow?.makeFirstResponder(nil)
                    }
                    if let idx = CommandLine.arguments.firstIndex(of: "--snapshot"),
                       idx + 1 < CommandLine.arguments.count {
                        let args = CommandLine.arguments
                        let outPath = args[idx + 1]
                        let useDual = args.contains("--dual")
                        let hidePreview = args.contains("--no-preview")
                        let useDark = args.contains("--dark")
                        if let langIdx = args.firstIndex(of: "--lang"), langIdx + 1 < args.count {
                            let val = args[langIdx + 1].lowercased()
                            L10nStore.shared.overrideForSession(val.hasPrefix("en") ? .english : .chinese)
                            appState.statusText = L("就绪", "Ready")
                        }
                        appState.layout = useDual ? .dualHorizontal : .single
                        appState.showPreviewPanel = !hidePreview
                        NSApp.appearance = NSAppearance(named: useDark ? .darkAqua : .aqua)
                        if let win = NSApp.windows.first(where: { $0.isVisible }) {
                            win.setContentSize(NSSize(width: 1280, height: 800))
                        }
                        if let p1Idx = args.firstIndex(of: "--path"), p1Idx + 1 < args.count {
                            let u1 = URL(fileURLWithPath: args[p1Idx + 1]).resolvingSymlinksInPath()
                            appState.panes[0].activeTab.navigate(to: u1, recordHistory: false)
                        }
                        if let p2Idx = args.firstIndex(of: "--path2"), p2Idx + 1 < args.count {
                            let u2 = URL(fileURLWithPath: args[p2Idx + 1]).resolvingSymlinksInPath()
                            appState.panes[1].activeTab.navigate(to: u2, recordHistory: false)
                        }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                            if let selIdx = args.firstIndex(of: "--select"), selIdx + 1 < args.count {
                                let target = URL(fileURLWithPath: args[selIdx + 1]).resolvingSymlinksInPath().standardizedFileURL
                                appState.panes[0].activeTab.selection = [target]
                                appState.panes[0].activeTab.lastSelectedURL = target
                            }
                        }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                            Self.captureWindowSnapshot(to: outPath)
                            NSApp.terminate(nil)
                        }
                    }
                }
        }
        .windowToolbarStyle(.unified(showsTitle: false))
        .defaultSize(width: 1280, height: 800)
        .commands {
            CommandGroup(replacing: .newItem) {}
        }
    }

    @MainActor
    private static func captureWindowSnapshot(to path: String) {
        guard let window = NSApp.windows.first(where: { $0.isVisible }),
              let themeFrame = window.contentView?.superview else {
            fputs("SNAPSHOT_ERROR: no visible window\n", stderr)
            return
        }
        themeFrame.layoutSubtreeIfNeeded()
        let bounds = themeFrame.bounds
        guard let rep = themeFrame.bitmapImageRepForCachingDisplay(in: bounds) else {
            fputs("SNAPSHOT_ERROR: failed to create bitmap rep\n", stderr)
            return
        }
        themeFrame.cacheDisplay(in: bounds, to: rep)
        if let png = rep.representation(using: .png, properties: [:]) {
            do {
                try png.write(to: URL(fileURLWithPath: path))
                print("SNAPSHOT_SAVED: \(path) (\(Int(bounds.width))x\(Int(bounds.height)))")
            } catch {
                fputs("SNAPSHOT_ERROR: \(error)\n", stderr)
            }
        }
    }
}
