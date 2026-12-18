import AppKit
import SwiftUI

struct QuickJumpEntry: Identifiable {
    let id = UUID()
    let title: String
    let subtitle: String
    let icon: String
    let tint: Color
    let category: String
    let action: () -> Void
}

struct QuickJumpSheet: View {
    @ObservedObject var appState: AppState
    let onDismiss: () -> Void

    @State private var query: String = ""
    @State private var selectedIndex: Int = 0
    @FocusState private var searchFocused: Bool

    private var allEntries: [QuickJumpEntry] {
        var entries: [QuickJumpEntry] = []
        let home = FileManager.default.homeDirectoryForCurrentUser

        // 1. Named Workspaces
        for ws in appState.workspaces {
            entries.append(QuickJumpEntry(
                title: L("工作区：\(ws.name)", "Workspace: \(ws.name)"),
                subtitle: "\(ws.layout.label) · \(ws.panePaths.prefix(ws.layout.paneCount).map { shortenPath($0, home: home.path) }.joined(separator: " | "))",
                icon: "square.stack.fill",
                tint: .indigo,
                category: L("工作区", "Workspace"),
                action: { appState.applyWorkspace(ws) }
            ))
        }

        // 1.5 Pinned / Annotated Core Files
        for item in FileAnnotationStore.shared.allExistingEntries() {
            let notePrefix = item.annotation.note.isEmpty ? "" : "[\(item.annotation.note)] "
            entries.append(QuickJumpEntry(
                title: "\(notePrefix)\(item.url.lastPathComponent)",
                subtitle: shortenPath(item.url.path, home: home.path),
                icon: item.annotation.isPinned ? "pin.fill" : "note.text",
                tint: .orange,
                category: L("置顶标注", "Pinned"),
                action: {
                    let parent = item.url.deletingLastPathComponent()
                    appState.activeTab.navigate(to: parent)
                    appState.activeTab.selection = [item.url]
                    appState.activeTab.lastSelectedURL = item.url
                    appState.persistState()
                }
            ))
        }

        // 2. Pinned Favorites
        for fav in appState.favorites {
            entries.append(QuickJumpEntry(
                title: fav.name,
                subtitle: shortenPath(fav.path, home: home.path),
                icon: "star.fill",
                tint: .orange,
                category: L("已固定", "Favorite"),
                action: {
                    appState.activeTab.navigate(to: fav.url)
                    appState.persistState()
                }
            ))
        }

        // 3. Recent Directories
        var seenPaths = Set(appState.favorites.map(\.path))
        for path in appState.recentDirectories where !seenPaths.contains(path) {
            seenPaths.insert(path)
            let url = URL(fileURLWithPath: path)
            guard FileManager.default.fileExists(atPath: path) else { continue }
            let name = url.lastPathComponent.isEmpty ? "/" : url.lastPathComponent
            entries.append(QuickJumpEntry(
                title: name,
                subtitle: shortenPath(path, home: home.path),
                icon: "clock",
                tint: .secondary,
                category: L("最近访问", "Recent"),
                action: {
                    appState.activeTab.navigate(to: url)
                    appState.persistState()
                }
            ))
        }

        // 4. Quick Access Defaults
        let defaults: [(String, String, URL)] = [
            (L("主目录", "Home"), "house", home),
            (L("桌面", "Desktop"), "menubar.dock.rectangle", home.appendingPathComponent("Desktop")),
            (L("下载", "Downloads"), "arrow.down.circle", home.appendingPathComponent("Downloads")),
            (L("文稿", "Documents"), "doc", home.appendingPathComponent("Documents")),
            (L("应用程序", "Applications"), "square.grid.2x2", URL(fileURLWithPath: "/Applications"))
        ]
        for (name, icon, url) in defaults where !seenPaths.contains(url.path) {
            entries.append(QuickJumpEntry(
                title: name,
                subtitle: shortenPath(url.path, home: home.path),
                icon: icon,
                tint: Color.accentColor,
                category: L("常用", "Places"),
                action: {
                    appState.activeTab.navigate(to: url)
                    appState.persistState()
                }
            ))
        }

        // 5. Built-in Commands
        let cmdCat = L("命令", "Command")
        entries.append(contentsOf: [
            QuickJumpEntry(title: L("保存当前为命名工作区...", "Save Current Layout as Workspace..."), subtitle: L("保存当前窗格布局与目录组合", "Save pane layout & folders"), icon: "square.stack.badge.plus", tint: .indigo, category: cmdCat) {
                DispatchQueue.main.async { appState.showSaveWorkspace = true }
            },
            QuickJumpEntry(title: L("切换到单栏视图", "Switch to Single Pane"), subtitle: "⌘1", icon: "rectangle", tint: .accentColor, category: cmdCat) {
                appState.layout = .single; appState.activePaneIndex = 0
            },
            QuickJumpEntry(title: L("切换到左右双栏", "Switch to Dual Horizontal"), subtitle: "⌘2", icon: "rectangle.split.2x1", tint: .accentColor, category: cmdCat) {
                appState.layout = .dualHorizontal
            },
            QuickJumpEntry(title: L("切换到四窗格", "Switch to Quad Panes"), subtitle: "⌘4", icon: "rectangle.split.2x2", tint: .accentColor, category: cmdCat) {
                appState.layout = .quad
            },
            QuickJumpEntry(title: L("批量重命名选中文件", "Batch Rename Selected Items"), subtitle: "⌘⇧R", icon: "character.cursor.ibeam", tint: .accentColor, category: cmdCat) {
                DispatchQueue.main.async { appState.beginBatchRename() }
            },
            QuickJumpEntry(title: L("计算当前目录所有子文件夹大小", "Calculate All Folder Sizes"), subtitle: "⌘⇧S", icon: "chart.bar.xaxis", tint: .accentColor, category: cmdCat) {
                appState.activeTab.calculateFolderSizes(sortBySizeDescending: true)
            },
            QuickJumpEntry(title: L("打开/收起文件暂存架", "Toggle File Stash Shelf"), subtitle: "⌘B", icon: "tray.full", tint: .accentColor, category: cmdCat) {
                appState.showStashShelf.toggle()
            },
            QuickJumpEntry(title: L("在终端打开当前目录", "Open Current Folder in Terminal"), subtitle: "Terminal.app", icon: "terminal", tint: .accentColor, category: cmdCat) {
                appState.openTerminal()
            },
            QuickJumpEntry(title: L("切换显示/隐藏隐藏文件", "Toggle Hidden Files"), subtitle: "⌘⇧.", icon: "eye", tint: .accentColor, category: cmdCat) {
                appState.activeTab.toggleHidden()
            },
            QuickJumpEntry(title: "Switch Language: English", subtitle: "Interface language / 切换为英文界面", icon: "globe", tint: .accentColor, category: cmdCat) {
                L10nStore.shared.language = .english
                appState.statusText = "Ready"
            },
            QuickJumpEntry(title: "切换界面语言：简体中文", subtitle: "Interface language / Switch to Simplified Chinese", icon: "globe", tint: .accentColor, category: cmdCat) {
                L10nStore.shared.language = .chinese
                appState.statusText = "就绪"
            }
        ])

        return entries
    }

    private var filteredEntries: [QuickJumpEntry] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return Array(allEntries.prefix(14)) }
        let tokens = q.split(separator: " ").map(String.init)
        return allEntries.filter { entry in
            let haystack = "\(entry.title) \(entry.subtitle) \(entry.category)".lowercased()
            return tokens.allSatisfy { haystack.contains($0) }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.secondary)
                TextField(L("搜索最近目录、工作区或命令（支持模糊搜索）...", "Search folders, workspaces, pinned files, or commands..."), text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 15))
                    .focused($searchFocused)
                    .onSubmit { executeSelected() }
                    .onKeyPress(.upArrow) {
                        selectedIndex = max(0, selectedIndex - 1)
                        return .handled
                    }
                    .onKeyPress(.downArrow) {
                        selectedIndex = min(max(0, filteredEntries.count - 1), selectedIndex + 1)
                        return .handled
                    }
                    .onExitCommand { onDismiss() }

                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13)

            Divider()

            if filteredEntries.isEmpty {
                VStack(spacing: 6) {
                    Text(L("没有匹配项", "No matches"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    if let direct = FileService.expandPath(query) {
                        Button(L("直接跳转到 \(direct.path)", "Go to \(direct.path)")) {
                            appState.activeTab.navigate(to: direct)
                            appState.persistState()
                            onDismiss()
                        }
                        .controlSize(.small)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 160)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(Array(filteredEntries.enumerated()), id: \.element.id) { idx, entry in
                                quickJumpRow(entry: entry, isSelected: idx == selectedIndex)
                                    .id(idx)
                            }
                        }
                        .padding(8)
                    }
                    .onChange(of: selectedIndex) { _, newIdx in
                        proxy.scrollTo(newIdx, anchor: .center)
                    }
                }
                .frame(maxHeight: 340)
            }

            Divider()

            HStack {
                Text(L("↑↓ 选择 · Enter 执行 · Esc 关闭", "↑↓ Select · Enter Run · Esc Close"))
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(Color(nsColor: .controlBackgroundColor).opacity(0.6))
        }
        .frame(width: 560)
        .onAppear {
            selectedIndex = 0
            DispatchQueue.main.async { searchFocused = true }
        }
        .onChange(of: query) { _, _ in
            selectedIndex = 0
        }
    }

    @ViewBuilder
    private func quickJumpRow(entry: QuickJumpEntry, isSelected: Bool) -> some View {
        let iconColor: Color = isSelected ? .white : entry.tint
        let titleColor: Color = isSelected ? .white : .primary
        let subColor: Color = isSelected ? Color.white.opacity(0.85) : .secondary
        let catColor: Color = isSelected ? Color.white.opacity(0.85) : Color(nsColor: .tertiaryLabelColor)
        let catBg: Color = isSelected ? Color.white.opacity(0.2) : Color.primary.opacity(0.05)

        Button {
            entry.action()
            onDismiss()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: entry.icon)
                    .font(.system(size: 13))
                    .foregroundStyle(iconColor)
                    .frame(width: 20)
                VStack(alignment: .leading, spacing: 1) {
                    Text(entry.title)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(titleColor)
                        .lineLimit(1)
                    Text(entry.subtitle)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(subColor)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer()
                Text(entry.category)
                    .font(.system(size: 10.5))
                    .foregroundStyle(catColor)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(catBg))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 7)
                    .fill(isSelected ? Color.accentColor : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func executeSelected() {
        let list = filteredEntries
        if list.indices.contains(selectedIndex) {
            list[selectedIndex].action()
            onDismiss()
        } else if let direct = FileService.expandPath(query) {
            appState.activeTab.navigate(to: direct)
            appState.persistState()
            onDismiss()
        }
    }

    private func shortenPath(_ path: String, home: String) -> String {
        if path == home { return "~" }
        if path.hasPrefix(home + "/") {
            return "~" + path.dropFirst(home.count)
        }
        return path
    }
}

struct SaveWorkspaceSheet: View {
    @ObservedObject var appState: AppState
    let onDismiss: () -> Void

    @State private var name: String = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L("保存当前为命名工作区", "Save Current Workspace"))
                .font(.headline)

            Text(L("将保存当前布局（\(appState.layout.label)）、预览开关以及所有窗格的当前目录，方便一键切换。",
                   "Saves current layout (\(appState.layout.label)), preview panel state, and all pane folders for one-click switching."))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            TextField(L("例如：日常、开发、归档", "e.g., Daily, Dev, Docs"), text: $name)
                .textFieldStyle(.roundedBorder)
                .focused($focused)
                .onSubmit { commit() }

            HStack {
                Spacer()
                Button(L("取消", "Cancel")) { onDismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(L("保存", "Save")) { commit() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 390)
        .onAppear {
            name = appState.activeWorkspaceName ?? ""
            DispatchQueue.main.async { focused = true }
        }
    }

    private func commit() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        appState.saveCurrentWorkspace(named: trimmed)
    }
}
