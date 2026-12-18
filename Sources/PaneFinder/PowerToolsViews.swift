import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Batch Rename Sheet

enum BatchRenameMode: String, CaseIterable, Identifiable {
    case replace
    case affix
    case template

    var id: String { rawValue }

    var label: String {
        switch self {
        case .replace: return L("查找替换", "Find & Replace")
        case .affix: return L("添加前后缀", "Prefix / Suffix")
        case .template: return L("模板自动编号", "Numbered Template")
        }
    }
}

struct BatchRenameSheet: View {
    let context: BatchRenameContext
    let onCommit: ([(item: FileItem, newName: String)]) -> Void
    let onCancel: () -> Void

    @State private var mode: BatchRenameMode = .replace
    @State private var findText: String = ""
    @State private var replaceText: String = ""
    @State private var useRegex: Bool = false
    @State private var caseInsensitive: Bool = true
    @State private var prefixText: String = ""
    @State private var suffixText: String = ""
    @State private var templatePattern: String = L("文件_{n}", "File_{n}")
    @State private var startNumber: Int = 1
    @State private var paddingDigits: Int = 3
    @State private var preserveExtension: Bool = true

    private var previewPlan: [(item: FileItem, newName: String, hasConflict: Bool)] {
        var rawNames: [(FileItem, String)] = []
        for (idx, item) in context.items.enumerated() {
            let ext = item.isNavigableFolder ? "" : item.pathExtension
            let stem: String
            if preserveExtension && !ext.isEmpty {
                stem = String(item.name.dropLast(ext.count + 1))
            } else {
                stem = item.name
            }

            let transformedStem: String
            switch mode {
            case .replace:
                if findText.isEmpty {
                    transformedStem = stem
                } else if useRegex {
                    let opts: NSRegularExpression.Options = caseInsensitive ? [.caseInsensitive] : []
                    if let regex = try? NSRegularExpression(pattern: findText, options: opts) {
                        let range = NSRange(stem.startIndex..<stem.endIndex, in: stem)
                        transformedStem = regex.stringByReplacingMatches(in: stem, options: [], range: range, withTemplate: replaceText)
                    } else {
                        transformedStem = stem
                    }
                } else {
                    let opts: String.CompareOptions = caseInsensitive ? [.caseInsensitive] : []
                    transformedStem = stem.replacingOccurrences(of: findText, with: replaceText, options: opts)
                }

            case .affix:
                transformedStem = prefixText + stem + suffixText

            case .template:
                let numStr = String(format: "%0\(paddingDigits)d", startNumber + idx)
                if templatePattern.contains("{n}") {
                    transformedStem = templatePattern.replacingOccurrences(of: "{n}", with: numStr)
                } else {
                    transformedStem = "\(templatePattern)_\(numStr)"
                }
            }

            let cleanStem = transformedStem.replacingOccurrences(of: "/", with: "_")
            let finalName: String
            if preserveExtension && !ext.isEmpty {
                finalName = "\(cleanStem).\(ext)"
            } else {
                finalName = cleanStem
            }
            rawNames.append((item, finalName))
        }

        // Detect duplicates inside the same parent directory.
        var seen: [String: Int] = [:]
        for (item, newName) in rawNames {
            let key = "\(item.url.deletingLastPathComponent().path)/\(newName.lowercased())"
            seen[key, default: 0] += 1
        }

        return rawNames.map { item, newName in
            let key = "\(item.url.deletingLastPathComponent().path)/\(newName.lowercased())"
            let emptyOrInvalid = newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            let conflict = emptyOrInvalid || (seen[key] ?? 0) > 1
            return (item, newName, conflict)
        }
    }

    private var hasAnyConflict: Bool {
        previewPlan.contains(where: \.hasConflict)
    }

    private var changedCount: Int {
        previewPlan.filter { $0.item.name != $0.newName }.count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(L("批量重命名（共 \(context.items.count) 项）", "Batch Rename (\(context.items.count) items)"))
                    .font(.headline)
                Spacer()
                Toggle(L("保留扩展名", "Preserve extension"), isOn: $preserveExtension)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 12))
            }

            Picker(L("模式", "Mode"), selection: $mode) {
                ForEach(BatchRenameMode.allCases) { m in
                    Text(m.label).tag(m)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            Group {
                switch mode {
                case .replace:
                    HStack(spacing: 10) {
                        TextField(L("查找内容", "Find"), text: $findText)
                            .textFieldStyle(.roundedBorder)
                        Image(systemName: "arrow.right")
                            .foregroundStyle(.secondary)
                        TextField(L("替换为（留空即删除）", "Replace with (empty to remove)"), text: $replaceText)
                            .textFieldStyle(.roundedBorder)
                    }
                    HStack(spacing: 16) {
                        Toggle(L("使用正则表达式 (Regex)", "Regular Expression (Regex)"), isOn: $useRegex)
                        Toggle(L("忽略大小写", "Case Insensitive"), isOn: $caseInsensitive)
                    }
                    .toggleStyle(.checkbox)
                    .font(.system(size: 12))

                case .affix:
                    HStack(spacing: 10) {
                        TextField(L("前缀（如 2026_）", "Prefix (e.g., 2026_)"), text: $prefixText)
                            .textFieldStyle(.roundedBorder)
                        TextField(L("后缀（如 _终稿）", "Suffix (e.g., _final)"), text: $suffixText)
                            .textFieldStyle(.roundedBorder)
                    }

                case .template:
                    HStack(spacing: 12) {
                        TextField(L("模板（用 {n} 代表序号）", "Template ({n} for sequence)"), text: $templatePattern)
                            .textFieldStyle(.roundedBorder)
                        HStack(spacing: 4) {
                            Text(L("起始", "Start"))
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                            Stepper("\(startNumber)", value: $startNumber, in: 0...9999)
                                .frame(width: 78)
                        }
                        HStack(spacing: 4) {
                            Text(L("位数", "Digits"))
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                            Stepper("\(paddingDigits)", value: $paddingDigits, in: 1...5)
                                .frame(width: 66)
                        }
                    }
                }
            }

            // Live Before -> After Preview Table
            VStack(spacing: 0) {
                HStack {
                    Text(L("原名称", "Original"))
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "arrow.right")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                        .frame(width: 22)
                    Text(L("新名称预览", "New Name Preview"))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color(nsColor: .controlBackgroundColor))

                Divider()

                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(previewPlan, id: \.item.id) { row in
                            HStack {
                                Text(row.item.name)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                    .foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity, alignment: .leading)

                                Image(systemName: "arrow.right")
                                    .font(.system(size: 9))
                                    .foregroundStyle(.tertiary)
                                    .frame(width: 22)

                                Text(row.newName)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                    .foregroundStyle(
                                        row.hasConflict ? .red :
                                        (row.newName != row.item.name ? Color.accentColor : .primary)
                                    )
                                    .fontWeight(row.newName != row.item.name ? .medium : .regular)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .font(.system(size: 12, design: .monospaced))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            Divider()
                        }
                    }
                }
                .frame(height: 220)
                .background(Color(nsColor: .textBackgroundColor))
            }
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(Color.primary.opacity(0.12), lineWidth: 1)
            )

            HStack {
                if hasAnyConflict {
                    Label(L("存在重名或空名称冲突，请调整规则", "Duplicate or empty filenames detected"), systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.red)
                } else {
                    Text(L("将修改 \(changedCount) 个项目（支持 ⌘Z 一键撤销）", "Will rename \(changedCount) items (Undoable via ⌘Z)"))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(L("取消", "Cancel")) { onCancel() }
                    .keyboardShortcut(.cancelAction)
                Button(L("执行重命名", "Rename")) {
                    onCommit(previewPlan.map { ($0.item, $0.newName) })
                }
                .keyboardShortcut(.defaultAction)
                .disabled(hasAnyConflict || changedCount == 0)
            }
        }
        .padding(20)
        .frame(width: 620)
    }
}

// MARK: - Conflict Resolution Sheet

struct ConflictResolutionSheet: View {
    let transfer: PendingFileTransfer
    let onResolve: (ConflictResolution) -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 24))
                    .foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("目标目录已存在同名文件", "Items Already Exist"))
                        .font(.headline)
                    Text(L("\(transfer.isMove ? "移动" : "复制")到 \(transfer.destination.lastPathComponent) 时发现 \(transfer.conflictingNames.count) 个冲突项",
                           "\(transfer.conflictingNames.count) conflicts while \(transfer.isMove ? "moving" : "copying") to \(transfer.destination.lastPathComponent)"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(transfer.conflictingNames, id: \.self) { name in
                        HStack(spacing: 6) {
                            Image(systemName: "doc")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                            Text(name)
                                .font(.system(size: 12, design: .monospaced))
                                .lineLimit(1)
                        }
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 120)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(Color(nsColor: .textBackgroundColor))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.primary.opacity(0.1), lineWidth: 1))
            )

            HStack(spacing: 8) {
                Button(L("取消", "Cancel")) { onCancel() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button(L("跳过冲突", "Skip")) { onResolve(.skip) }
                Button(L("保留两者", "Keep Both")) { onResolve(.keepBoth) }
                    .keyboardShortcut(.defaultAction)
                Button(L("覆盖旧文件", "Replace"), role: .destructive) { onResolve(.replace) }
            }
        }
        .padding(20)
        .frame(width: 470)
    }
}

// MARK: - Stash Shelf Bar

struct StashShelfBar: View {
    @ObservedObject var appState: AppState
    @ObservedObject private var l10n = L10nStore.shared
    @State private var isDropTarget = false

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 5) {
                Image(systemName: "tray.full.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.accentColor)
                Text(L("暂存架 (\(appState.stashURLs.count))", "Stash (\(appState.stashURLs.count))"))
                    .font(.system(size: 11.5, weight: .semibold))
            }

            if appState.stashURLs.isEmpty {
                Text(L("拖放文件到这里，或右键「加入暂存架」进行跨目录中转", "Drop files here or right-click → Add to Stash Shelf"))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                Spacer()
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(appState.stashURLs, id: \.self) { url in
                            HStack(spacing: 5) {
                                Image(nsImage: ThumbnailCache.shared.fullIcon(for: url, size: 14))
                                    .resizable()
                                    .frame(width: 14, height: 14)
                                Text(url.lastPathComponent)
                                    .font(.system(size: 11.5))
                                    .lineLimit(1)
                                    .frame(maxWidth: 150, alignment: .leading)
                                Button {
                                    appState.removeFromStash(url)
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 8.5, weight: .bold))
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(
                                RoundedRectangle(cornerRadius: 6)
                                    .fill(Color(nsColor: .textBackgroundColor))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 6)
                                            .stroke(Color.primary.opacity(0.12), lineWidth: 1)
                                    )
                            )
                        }
                    }
                }

                HStack(spacing: 6) {
                    Button(L("移动到此", "Move Here")) { appState.moveStashToActivePane() }
                    Button(L("复制到此", "Copy Here")) { appState.copyStashToActivePane() }
                    Button(L("打包 ZIP", "Zip Here")) { appState.zipStashToActivePane() }
                    Button(L("清空", "Clear")) { appState.clearStash() }
                }
                .controlSize(.small)
            }

            Button {
                appState.showStashShelf = false
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 18, height: 18)
            }
            .buttonStyle(.plain)
            .help(L("收起暂存架 (⌘B)", "Hide Stash Shelf (⌘B)"))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(
            isDropTarget
                ? Color.accentColor.opacity(0.14)
                : Color(nsColor: .controlBackgroundColor).opacity(0.85)
        )
        .overlay(
            Rectangle()
                .stroke(isDropTarget ? Color.accentColor : Color.clear, style: StrokeStyle(lineWidth: 1.5, dash: [5]))
        )
        .onDrop(of: [UTType.fileURL], isTargeted: $isDropTarget) { providers in
            let group = DispatchGroup()
            var urls: [URL] = []
            let lock = NSLock()
            for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                group.enter()
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { data, _ in
                    defer { group.leave() }
                    if let urlData = data as? Data, let url = URL(dataRepresentation: urlData, relativeTo: nil) {
                        lock.lock(); urls.append(url); lock.unlock()
                    } else if let url = data as? URL {
                        lock.lock(); urls.append(url); lock.unlock()
                    }
                }
            }
            group.notify(queue: .main) {
                appState.addURLsToStash(urls)
            }
            return !providers.isEmpty
        }
    }
}
