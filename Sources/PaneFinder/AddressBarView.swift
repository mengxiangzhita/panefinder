import SwiftUI

struct AddressBarView: View {
    let url: URL
    let focusTrigger: Int
    let onNavigate: (URL) -> Void
    let onCopyPath: () -> Void
    let onError: (String) -> Void

    @State private var isEditing = false
    @State private var draftPath = ""
    @State private var completions: [String] = []
    @State private var hoveredIndex: Int?
    @FocusState private var textFocused: Bool

    private var pathSegments: [(name: String, url: URL)] {
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL
        let std = url.standardizedFileURL

        if std.path == "/" {
            return [("/", URL(fileURLWithPath: "/"))]
        }
        if std.path == home.path {
            return [("~", home)]
        }
        if std.path.hasPrefix(home.path + "/") {
            var result: [(String, URL)] = [("~", home)]
            let rel = String(std.path.dropFirst(home.path.count + 1))
            var cursor = home
            for part in rel.split(separator: "/").map(String.init) {
                cursor = cursor.appendingPathComponent(part)
                result.append((part, cursor))
            }
            return result
        }

        var result: [(String, URL)] = [("/", URL(fileURLWithPath: "/"))]
        var cursor = URL(fileURLWithPath: "/")
        for component in std.pathComponents where component != "/" {
            cursor = cursor.appendingPathComponent(component)
            result.append((component, cursor))
        }
        return result
    }

    var body: some View {
        Group {
            if isEditing {
                HStack(spacing: 6) {
                    Image(systemName: "folder")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.accentColor)
                    TextField(L("输入或粘贴路径，Tab 补全，回车跳转（支持 ~）", "Type or paste path, Tab to complete, Enter to go (~ supported)"), text: $draftPath)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12, design: .monospaced))
                        .focused($textFocused)
                        .onSubmit { commitPath() }
                        .onExitCommand {
                            completions = []
                            isEditing = false
                        }
                        .onKeyPress(.tab) {
                            let res = FileService.completeDirectoryPath(draftPath)
                            draftPath = res.completed
                            completions = res.suggestions.count > 1 ? res.suggestions : []
                            return .handled
                        }
                        .onChange(of: draftPath) { _, newVal in
                            if !completions.isEmpty {
                                let res = FileService.completeDirectoryPath(newVal)
                                completions = res.suggestions.count > 1 ? res.suggestions : []
                            }
                        }
                    Button { commitPath() } label: {
                        Image(systemName: "return")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 4.5)
                .background(
                    RoundedRectangle(cornerRadius: 7)
                        .fill(Color(nsColor: .textBackgroundColor))
                        .overlay(
                            RoundedRectangle(cornerRadius: 7)
                                .stroke(Color.accentColor.opacity(0.8), lineWidth: 1.5)
                        )
                )
                .popover(isPresented: Binding(
                    get: { isEditing && !completions.isEmpty },
                    set: { if !$0 { completions = [] } }
                ), arrowEdge: .bottom) {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(completions, id: \.self) { suggestion in
                            Button {
                                draftPath = suggestion + "/"
                                completions = []
                                commitPath()
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "folder")
                                        .font(.system(size: 11))
                                        .foregroundStyle(Color.accentColor)
                                    Text(suggestion)
                                        .font(.system(size: 11.5, design: .monospaced))
                                        .lineLimit(1)
                                    Spacer()
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(6)
                    .frame(minWidth: 260)
                }
            } else {
                HStack(spacing: 2) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 1) {
                            ForEach(Array(pathSegments.enumerated()), id: \.offset) { idx, seg in
                                if idx > 0 {
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 8.5, weight: .medium))
                                        .foregroundStyle(.quaternary)
                                }
                                let isLast = idx == pathSegments.count - 1
                                Button {
                                    onNavigate(seg.url)
                                } label: {
                                    Text(seg.name)
                                        .font(.system(size: 12, weight: isLast ? .medium : .regular))
                                        .lineLimit(1)
                                        .fixedSize(horizontal: true, vertical: false)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 2)
                                        .background(
                                            RoundedRectangle(cornerRadius: 4.5)
                                                .fill(hoveredIndex == idx ? Color.primary.opacity(0.07) : Color.clear)
                                        )
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(isLast ? .primary : .secondary)
                                .onHover { inside in
                                    hoveredIndex = inside ? idx : (hoveredIndex == idx ? nil : hoveredIndex)
                                }
                            }
                        }
                    }
                    .frame(minWidth: 60, maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) { beginEditing() }

                    Button { onCopyPath() } label: {
                        Image(systemName: "doc.on.doc")
                            .font(.system(size: 10))
                            .foregroundStyle(.tertiary)
                            .padding(3)
                    }
                    .buttonStyle(.plain)
                    .help(L("复制当前目录路径", "Copy Current Path"))

                    Button { beginEditing() } label: {
                        Image(systemName: "pencil")
                            .font(.system(size: 10))
                            .foregroundStyle(.tertiary)
                            .padding(3)
                    }
                    .buttonStyle(.plain)
                    .help(L("编辑/粘贴路径 (⌘L)", "Edit Path (⌘L)"))
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 7)
                        .fill(Color(nsColor: .controlBackgroundColor))
                        .overlay(
                            RoundedRectangle(cornerRadius: 7)
                                .stroke(Color.primary.opacity(0.11), lineWidth: 0.6)
                        )
                )
            }
        }
        .onChange(of: focusTrigger) { _, _ in beginEditing() }
        .onChange(of: textFocused) { _, focused in
            if !focused && isEditing { isEditing = false }
        }
    }

    private func beginEditing() {
        draftPath = url.path
        completions = []
        isEditing = true
        DispatchQueue.main.async { textFocused = true }
    }

    private func commitPath() {
        completions = []
        isEditing = false
        if let target = FileService.expandPath(draftPath) {
            onNavigate(target)
        } else {
            onError(L("目录不存在: \(draftPath)", "Folder not found: \(draftPath)"))
        }
    }
}
