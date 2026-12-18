import AppKit
import Foundation

struct FileItem: Identifiable, Hashable {
    let url: URL
    let name: String
    let pathExtension: String
    let isDirectory: Bool
    let isPackage: Bool
    let isHidden: Bool
    let isSymbolicLink: Bool
    let size: Int64
    let modifiedDate: Date
    let createdDate: Date
    let kind: String
    /// Relative folder path when shown in recursive search results (nil in normal directory view).
    var relativeFolder: String? = nil
    /// On-demand computed directory size (nil until folder size calculation is triggered).
    var computedFolderSize: Int64? = nil
    /// Native macOS Finder tags (URLResourceKey.tagNamesKey).
    var tags: [String] = []

    var id: URL { url }

    var isNavigableFolder: Bool {
        isDirectory && !isPackage
    }

    var isDirectoryBacked: Bool {
        isDirectory || isPackage
    }

    var effectiveSize: Int64 {
        isDirectoryBacked ? (computedFolderSize ?? -1) : size
    }

    var formattedSize: String {
        if isDirectoryBacked {
            if let computed = computedFolderSize {
                return ByteCountFormatter.string(fromByteCount: computed, countStyle: .file)
            }
            return "--"
        }
        return ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
    }

    var displayKind: String {
        if let rel = relativeFolder, !rel.isEmpty {
            return rel
        }
        return kind
    }

    var formattedDate: String {
        Self.dateFormatter.string(from: modifiedDate)
    }

    var formattedCreatedDate: String {
        Self.dateFormatter.string(from: createdDate)
    }

    private static let dateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd HH:mm"
        return df
    }()

    static func == (lhs: FileItem, rhs: FileItem) -> Bool {
        lhs.url == rhs.url &&
        lhs.size == rhs.size &&
        lhs.modifiedDate == rhs.modifiedDate &&
        lhs.isDirectory == rhs.isDirectory &&
        lhs.computedFolderSize == rhs.computedFolderSize &&
        lhs.relativeFolder == rhs.relativeFolder &&
        lhs.tags == rhs.tags
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(url)
    }
}

enum ConflictResolution {
    case replace
    case skip
    case keepBoth
}

struct PendingFileTransfer: Identifiable {
    let id = UUID()
    let sources: [URL]
    let destination: URL
    let isMove: Bool
    let conflictingNames: [String]
}

enum UndoAction {
    case rename(pairs: [(from: URL, to: URL)])
    case move(pairs: [(from: URL, to: URL)])
    case copy(created: [URL])

    var description: String {
        switch self {
        case .rename(let pairs):
            return pairs.count == 1
                ? L("重命名 \(pairs[0].to.lastPathComponent)", "Rename \(pairs[0].to.lastPathComponent)")
                : L("批量重命名 \(pairs.count) 项", "Batch rename \(pairs.count) items")
        case .move(let pairs):
            return L("移动 \(pairs.count) 项", "Move \(pairs.count) items")
        case .copy(let created):
            return L("复制 \(created.count) 项", "Copy \(created.count) items")
        }
    }
}

enum SortKey: String, CaseIterable, Codable {
    case name
    case modifiedDate
    case kind
    case size

    var label: String {
        switch self {
        case .name: return L("名称", "Name")
        case .modifiedDate: return L("修改日期", "Date Modified")
        case .kind: return L("类型", "Kind")
        case .size: return L("大小", "Size")
        }
    }
}

enum ViewMode: String, CaseIterable, Codable {
    case list
    case grid

    var iconName: String {
        switch self {
        case .list: return "list.bullet"
        case .grid: return "square.grid.2x2"
        }
    }

    var label: String {
        switch self {
        case .list: return L("列表", "List")
        case .grid: return L("缩略图", "Grid")
        }
    }
}

enum PaneLayout: String, CaseIterable, Codable {
    case single
    case dualHorizontal
    case dualVertical
    case quad

    var paneCount: Int {
        switch self {
        case .single: return 1
        case .dualHorizontal, .dualVertical: return 2
        case .quad: return 4
        }
    }

    var label: String {
        switch self {
        case .single: return L("单栏 (⌘1)", "Single Pane (⌘1)")
        case .dualHorizontal: return L("左右双栏 (⌘2)", "Dual Horizontal (⌘2)")
        case .dualVertical: return L("上下双栏 (⌘3)", "Dual Vertical (⌘3)")
        case .quad: return L("四窗格 (⌘4)", "Quad Panes (⌘4)")
        }
    }

    var iconName: String {
        switch self {
        case .single: return "rectangle"
        case .dualHorizontal: return "rectangle.split.2x1"
        case .dualVertical: return "rectangle.split.1x2"
        case .quad: return "rectangle.split.2x2"
        }
    }
}

enum ClipboardOperation: Equatable {
    case copy
    case cut
}

struct FileClipboard: Equatable {
    var urls: [URL] = []
    var operation: ClipboardOperation = .copy

    var isEmpty: Bool { urls.isEmpty }
    var cutSet: Set<URL> {
        operation == .cut ? Set(urls) : []
    }
}

struct FavoritePlace: Identifiable, Codable, Hashable {
    let id: UUID
    var name: String
    var path: String
    var icon: String

    init(id: UUID = UUID(), name: String, path: String, icon: String = "folder") {
        self.id = id
        self.name = name
        self.path = path
        self.icon = icon
    }

    var url: URL { URL(fileURLWithPath: path) }
}

enum NewFileTemplate: String, CaseIterable, Identifiable {
    case folder
    case txt
    case md
    case sh
    case json

    var id: String { rawValue }

    var label: String {
        switch self {
        case .folder: return L("新建文件夹", "New Folder")
        case .txt: return L("文本文档 (.txt)", "Text File (.txt)")
        case .md: return L("Markdown (.md)", "Markdown (.md)")
        case .sh: return L("Shell 脚本 (.sh)", "Shell Script (.sh)")
        case .json: return L("JSON 文件 (.json)", "JSON File (.json)")
        }
    }

    var icon: String {
        switch self {
        case .folder: return "folder.badge.plus"
        case .txt: return "doc.text"
        case .md: return "doc.richtext"
        case .sh: return "terminal"
        case .json: return "curlybraces"
        }
    }

    var defaultBaseName: String {
        switch self {
        case .folder: return L("新建文件夹", "Untitled Folder")
        case .txt: return L("新建文本文档", "Untitled")
        case .md: return L("新建笔记", "Note")
        case .sh: return "script"
        case .json: return "data"
        }
    }

    var fileExtension: String {
        switch self {
        case .folder: return ""
        case .txt: return "txt"
        case .md: return "md"
        case .sh: return "sh"
        case .json: return "json"
        }
    }

    var defaultContent: String {
        switch self {
        case .folder, .txt: return ""
        case .md: return "# 标题\n\n"
        case .sh: return "#!/bin/zsh\nset -euo pipefail\n\n"
        case .json: return "{\n  \n}\n"
        }
    }
}

struct SavedWorkspace: Identifiable, Codable, Hashable {
    let id: UUID
    var name: String
    var layout: PaneLayout
    var panePaths: [String]
    var showPreviewPanel: Bool

    init(id: UUID = UUID(), name: String, layout: PaneLayout, panePaths: [String], showPreviewPanel: Bool) {
        self.id = id
        self.name = name
        self.layout = layout
        self.panePaths = panePaths
        self.showPreviewPanel = showPreviewPanel
    }
}

enum FinderTagColor: String, CaseIterable, Identifiable {
    case red = "红色"
    case orange = "橙色"
    case yellow = "黄色"
    case green = "绿色"
    case blue = "蓝色"
    case purple = "紫色"
    case gray = "灰色"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .red: return L("红色", "Red")
        case .orange: return L("橙色", "Orange")
        case .yellow: return L("黄色", "Yellow")
        case .green: return L("绿色", "Green")
        case .blue: return L("蓝色", "Blue")
        case .purple: return L("紫色", "Purple")
        case .gray: return L("灰色", "Gray")
        }
    }

    var preferredTagValue: String {
        displayName
    }

    var nsColor: NSColor {
        switch self {
        case .red: return .systemRed
        case .orange: return .systemOrange
        case .yellow: return .systemYellow
        case .green: return .systemGreen
        case .blue: return .systemBlue
        case .purple: return .systemPurple
        case .gray: return .systemGray
        }
    }

    var aliases: [String] {
        switch self {
        case .red: return ["红色", "Red"]
        case .orange: return ["橙色", "Orange"]
        case .yellow: return ["黄色", "Yellow"]
        case .green: return ["绿色", "Green"]
        case .blue: return ["蓝色", "Blue"]
        case .purple: return ["紫色", "Purple"]
        case .gray: return ["灰色", "Gray", "Grey"]
        }
    }

    static func color(forTagName name: String) -> NSColor {
        let lower = name.lowercased()
        for preset in Self.allCases {
            if preset.aliases.contains(where: { $0.lowercased() == lower }) {
                return preset.nsColor
            }
        }
        return .systemGray
    }

    static func matches(tagName: String, preset: FinderTagColor) -> Bool {
        let lower = tagName.lowercased()
        return preset.aliases.contains(where: { $0.lowercased() == lower })
    }
}

struct FilePinAnnotation: Codable, Equatable {
    var isPinned: Bool
    var note: String
}

@MainActor
final class FileAnnotationStore: ObservableObject {
    static let shared = FileAnnotationStore()

    @Published private(set) var entries: [String: FilePinAnnotation] = [:]
    @Published private(set) var version: Int = 0

    private static let storageKey = "panefinder.fileAnnotations"

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.storageKey),
           let decoded = try? JSONDecoder().decode([String: FilePinAnnotation].self, from: data) {
            self.entries = decoded
        }
    }

    func key(for url: URL) -> String {
        url.standardizedFileURL.path
    }

    func annotation(for url: URL) -> FilePinAnnotation? {
        entries[key(for: url)]
    }

    func isPinned(_ url: URL) -> Bool {
        entries[key(for: url)]?.isPinned == true
    }

    func note(for url: URL) -> String? {
        guard let text = entries[key(for: url)]?.note.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty else {
            return nil
        }
        return text
    }

    @discardableResult
    func togglePin(for urls: [URL]) -> Bool {
        guard !urls.isEmpty else { return false }
        let allPinned = urls.allSatisfy { isPinned($0) }
        for url in urls {
            let k = key(for: url)
            if allPinned {
                if var existing = entries[k] {
                    existing.isPinned = false
                    if existing.note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        entries.removeValue(forKey: k)
                    } else {
                        entries[k] = existing
                    }
                }
            } else {
                var existing = entries[k] ?? FilePinAnnotation(isPinned: true, note: "")
                existing.isPinned = true
                entries[k] = existing
            }
        }
        save()
        return !allPinned
    }

    func setAnnotation(for url: URL, isPinned: Bool, note: String) {
        let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
        let k = key(for: url)
        if !isPinned && trimmed.isEmpty {
            entries.removeValue(forKey: k)
        } else {
            entries[k] = FilePinAnnotation(isPinned: isPinned, note: trimmed)
        }
        save()
    }

    func removeAnnotation(for url: URL) {
        let k = key(for: url)
        if entries.removeValue(forKey: k) != nil {
            save()
        }
    }

    func migrate(from oldURL: URL, to newURL: URL) {
        let oldK = key(for: oldURL)
        let newK = key(for: newURL)
        guard oldK != newK, let val = entries.removeValue(forKey: oldK) else { return }
        entries[newK] = val
        save()
    }

    /// Returns pinned files located directly inside `directory` that currently exist on disk.
    func pinnedURLs(in directory: URL) -> [URL] {
        let dirPath = directory.standardizedFileURL.path
        let fm = FileManager.default
        return entries.compactMap { path, ann -> URL? in
            guard ann.isPinned else { return nil }
            let u = URL(fileURLWithPath: path).standardizedFileURL
            guard u.deletingLastPathComponent().path == dirPath else { return nil }
            return fm.fileExists(atPath: path) ? u : nil
        }
    }

    /// Returns all existing pinned or annotated files for Quick Jump indexing.
    func allExistingEntries() -> [(url: URL, annotation: FilePinAnnotation)] {
        let fm = FileManager.default
        return entries.compactMap { path, ann in
            guard ann.isPinned || !ann.note.isEmpty else { return nil }
            guard fm.fileExists(atPath: path) else { return nil }
            return (URL(fileURLWithPath: path), ann)
        }.sorted { lhs, rhs in
            if lhs.annotation.isPinned != rhs.annotation.isPinned {
                return lhs.annotation.isPinned && !rhs.annotation.isPinned
            }
            return lhs.url.lastPathComponent.localizedStandardCompare(rhs.url.lastPathComponent) == .orderedAscending
        }
    }

    private func save() {
        version &+= 1
        if let data = try? JSONEncoder().encode(entries) {
            UserDefaults.standard.set(data, forKey: Self.storageKey)
        }
    }
}

struct VolumeInfo: Identifiable, Hashable {
    let url: URL
    let name: String
    let totalCapacity: Int64
    let availableCapacity: Int64

    var id: URL { url }

    var usedFraction: Double {
        guard totalCapacity > 0 else { return 0 }
        return min(1.0, max(0.0, Double(totalCapacity - availableCapacity) / Double(totalCapacity)))
    }

    var availableText: String {
        ByteCountFormatter.string(fromByteCount: availableCapacity, countStyle: .file)
    }
}
