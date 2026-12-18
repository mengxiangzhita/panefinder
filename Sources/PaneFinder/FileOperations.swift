import AppKit
import CoreServices
import Foundation
import QuickLookThumbnailing
import QuickLookUI
import UniformTypeIdentifiers

final class PackageSizeCache: @unchecked Sendable {
    static let shared = PackageSizeCache()
    private let lock = NSLock()
    private var map: [String: Int64] = [:]

    private func cacheKey(url: URL, modifiedDate: Date) -> String {
        "\(url.standardizedFileURL.path)#\(Int(modifiedDate.timeIntervalSince1970))"
    }

    func get(url: URL, modifiedDate: Date) -> Int64? {
        let k = cacheKey(url: url, modifiedDate: modifiedDate)
        lock.lock()
        defer { lock.unlock() }
        return map[k]
    }

    func set(_ bytes: Int64, url: URL, modifiedDate: Date) {
        let k = cacheKey(url: url, modifiedDate: modifiedDate)
        lock.lock()
        map[k] = bytes
        lock.unlock()
    }
}

enum FileService {
    private static let resourceKeys: Set<URLResourceKey> = [
        .nameKey,
        .isDirectoryKey,
        .isPackageKey,
        .isHiddenKey,
        .isSymbolicLinkKey,
        .fileSizeKey,
        .totalFileSizeKey,
        .contentModificationDateKey,
        .creationDateKey,
        .localizedTypeDescriptionKey,
        .tagNamesKey
    ]

    static func listDirectory(at url: URL, includeHidden: Bool) async throws -> [FileItem] {
        try await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            var options: FileManager.DirectoryEnumerationOptions = [.skipsPackageDescendants]
            if !includeHidden {
                options.insert(.skipsHiddenFiles)
            }
            let urls = try fm.contentsOfDirectory(
                at: url,
                includingPropertiesForKeys: Array(resourceKeys),
                options: options
            )
            return buildFileItems(from: urls, relativeTo: nil)
        }.value
    }

    static func buildFileItems(from urls: [URL], relativeTo baseDir: URL?) -> [FileItem] {
        let basePrefix = baseDir.map { $0.standardizedFileURL.path + "/" }
        var result: [FileItem] = []
        result.reserveCapacity(urls.count)

        for itemURL in urls {
            let values = try? itemURL.resourceValues(forKeys: resourceKeys)
            let isDir = values?.isDirectory ?? false
            let isPkg = values?.isPackage ?? false
            let size = Int64(values?.fileSize ?? values?.totalFileSize ?? 0)
            let mod = values?.contentModificationDate ?? Date.distantPast
            let created = values?.creationDate ?? mod
            let kind = values?.localizedTypeDescription ?? (isDir ? L("文件夹", "Folder") : L("文件", "File"))
            let name = values?.name ?? itemURL.lastPathComponent

            var precomputedSize: Int64? = nil
            if isDir || isPkg {
                if let cached = PackageSizeCache.shared.get(url: itemURL, modifiedDate: mod) {
                    precomputedSize = cached
                } else if isPkg, let mdBytes = spotlightPackageSize(for: itemURL) {
                    PackageSizeCache.shared.set(mdBytes, url: itemURL, modifiedDate: mod)
                    precomputedSize = mdBytes
                }
            }

            var relFolder: String? = nil
            if let prefix = basePrefix {
                let parentPath = itemURL.deletingLastPathComponent().standardizedFileURL.path
                if parentPath == baseDir?.standardizedFileURL.path {
                    relFolder = "."
                } else if parentPath.hasPrefix(prefix) {
                    relFolder = String(parentPath.dropFirst(prefix.count))
                } else {
                    relFolder = parentPath
                }
            }

            result.append(FileItem(
                url: itemURL,
                name: name,
                pathExtension: itemURL.pathExtension.lowercased(),
                isDirectory: isDir,
                isPackage: isPkg,
                isHidden: values?.isHidden ?? name.hasPrefix("."),
                isSymbolicLink: values?.isSymbolicLink ?? false,
                size: size,
                modifiedDate: mod,
                createdDate: created,
                kind: kind,
                relativeFolder: relFolder,
                computedFolderSize: precomputedSize,
                tags: values?.tagNames ?? []
            ))
        }
        return result
    }

    /// Reads Spotlight's pre-indexed bundle size (kMDItemFSSize / kMDItemPhysicalSize) in <1ms without disk traversal.
    private static func spotlightPackageSize(for url: URL) -> Int64? {
        guard let mdItem = MDItemCreateWithURL(kCFAllocatorDefault, url as CFURL) else {
            return nil
        }
        if let fsSize = MDItemCopyAttribute(mdItem, kMDItemFSSize) as? NSNumber, fsSize.int64Value > 0 {
            return fsSize.int64Value
        }
        if let physSize = MDItemCopyAttribute(mdItem, "kMDItemPhysicalSize" as CFString) as? NSNumber, physSize.int64Value > 0 {
            return physSize.int64Value
        }
        return nil
    }

    static func posixPermissions(for url: URL) -> String {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let perms = (attrs[.posixPermissions] as? NSNumber)?.intValue else {
            return "--"
        }
        return String(format: "%03o", perms & 0o777)
    }

    static func textPreviewSnippet(for url: URL, maxBytes: Int = 6_000) -> String? {
        let textExts: Set<String> = [
            "txt", "md", "markdown", "json", "yaml", "yml", "toml", "xml", "csv", "tsv",
            "swift", "py", "js", "ts", "tsx", "jsx", "rs", "go", "java", "kt", "c", "h", "cpp",
            "sh", "zsh", "bash", "sql", "html", "css", "scss", "ini", "conf", "env", "log", "gitignore"
        ]
        let ext = url.pathExtension.lowercased()
        let baseName = url.lastPathComponent.lowercased()
        guard textExts.contains(ext) || baseName == "dockerfile" || baseName == "makefile" || baseName == "readme" else {
            return nil
        }
        guard let fh = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? fh.close() }
        let data = (try? fh.read(upToCount: maxBytes)) ?? Data()
        guard !data.isEmpty, let str = String(data: data, encoding: .utf8) else { return nil }
        return str
    }

    static func mountedVolumes() -> [VolumeInfo] {
        let keys: Set<URLResourceKey> = [.volumeNameKey, .volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey]
        let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: Array(keys), options: [.skipHiddenVolumes]) ?? []
        return urls.compactMap { url in
            let v = try? url.resourceValues(forKeys: keys)
            let name = v?.volumeName ?? url.lastPathComponent
            let total = Int64(v?.volumeTotalCapacity ?? 0)
            let avail = v?.volumeAvailableCapacityForImportantUsage ?? Int64(v?.volumeAvailableCapacity ?? 0)
            return VolumeInfo(url: url, name: name.isEmpty ? "Macintosh HD" : name, totalCapacity: total, availableCapacity: avail)
        }
    }

    static func uniqueDestinationURL(in directory: URL, preferredName: String) -> URL {
        let fm = FileManager.default
        var candidate = directory.appendingPathComponent(preferredName)
        if !fm.fileExists(atPath: candidate.path) {
            return candidate
        }
        let ext = candidate.pathExtension
        let stem = ext.isEmpty ? preferredName : String(preferredName.dropLast(ext.count + 1))
        var index = 1
        while fm.fileExists(atPath: candidate.path) {
            let suffix = index == 1 ? " 副本" : " 副本 \(index)"
            let nextName = ext.isEmpty ? "\(stem)\(suffix)" : "\(stem)\(suffix).\(ext)"
            candidate = directory.appendingPathComponent(nextName)
            index += 1
        }
        return candidate
    }

    static func findConflicts(sources: [URL], in destinationDir: URL, isMove: Bool) -> [String] {
        let fm = FileManager.default
        let dstStd = destinationDir.standardizedFileURL
        var conflicts: [String] = []
        for src in sources {
            let srcParent = src.deletingLastPathComponent().standardizedFileURL
            if isMove && srcParent == dstStd { continue }
            let candidate = destinationDir.appendingPathComponent(src.lastPathComponent)
            if fm.fileExists(atPath: candidate.path) {
                conflicts.append(src.lastPathComponent)
            }
        }
        return conflicts
    }

    static func copyItems(_ sources: [URL], to destinationDir: URL, resolution: ConflictResolution = .keepBoth) throws -> [URL] {
        let fm = FileManager.default
        var created: [URL] = []
        for src in sources {
            let direct = destinationDir.appendingPathComponent(src.lastPathComponent)
            let dest: URL
            if fm.fileExists(atPath: direct.path) {
                switch resolution {
                case .skip:
                    continue
                case .replace:
                    if direct.standardizedFileURL == src.standardizedFileURL { continue }
                    var trashed: NSURL?
                    try fm.trashItem(at: direct, resultingItemURL: &trashed)
                    dest = direct
                case .keepBoth:
                    dest = uniqueDestinationURL(in: destinationDir, preferredName: src.lastPathComponent)
                }
            } else {
                dest = direct
            }
            try fm.copyItem(at: src, to: dest)
            created.append(dest)
        }
        return created
    }

    static func moveItems(_ sources: [URL], to destinationDir: URL, resolution: ConflictResolution = .keepBoth) throws -> [(from: URL, to: URL)] {
        let fm = FileManager.default
        var moved: [(from: URL, to: URL)] = []
        let dstStd = destinationDir.standardizedFileURL
        for src in sources {
            let srcParent = src.deletingLastPathComponent().standardizedFileURL
            if srcParent == dstStd { continue }
            if dstStd.path.hasPrefix(src.standardizedFileURL.path + "/") || dstStd == src.standardizedFileURL {
                throw NSError(
                    domain: "PaneFinder",
                    code: 1001,
                    userInfo: [NSLocalizedDescriptionKey: "不能将文件夹移动到自身或其子目录中: \(src.lastPathComponent)"]
                )
            }
            let direct = destinationDir.appendingPathComponent(src.lastPathComponent)
            let dest: URL
            if fm.fileExists(atPath: direct.path) {
                switch resolution {
                case .skip:
                    continue
                case .replace:
                    var trashed: NSURL?
                    try fm.trashItem(at: direct, resultingItemURL: &trashed)
                    dest = direct
                case .keepBoth:
                    dest = uniqueDestinationURL(in: destinationDir, preferredName: src.lastPathComponent)
                }
            } else {
                dest = direct
            }
            try fm.moveItem(at: src, to: dest)
            moved.append((from: src, to: dest))
        }
        return moved
    }

    static func trashItems(_ urls: [URL]) throws -> Int {
        let fm = FileManager.default
        var count = 0
        for url in urls {
            var trashedURL: NSURL?
            try fm.trashItem(at: url, resultingItemURL: &trashedURL)
            count += 1
        }
        return count
    }

    /// Interactive Trash via NSWorkspace.shared.recycle (native macOS Trash sound, Finder "Put Back" support, proper .app handling).
    static func recycleItemsViaWorkspace(_ urls: [URL]) async throws -> Int {
        guard !urls.isEmpty else { return 0 }
        return try await withCheckedThrowingContinuation { continuation in
            NSWorkspace.shared.recycle(urls) { newURLs, error in
                if let error = error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: max(newURLs.count, urls.count))
                }
            }
        }
    }

    /// Invokes macOS's native SecurityAgent Touch ID / administrator password prompt (`with administrator privileges`)
    /// to safely move root-owned apps/files into the user's ~/.Trash without requiring Finder Automation TCC permission.
    static func recycleItemsWithAdminAuth(_ urls: [URL]) async throws {
        guard !urls.isEmpty else { return }
        let trashDir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash").path

        func shQuote(_ s: String) -> String {
            "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
        }

        var commands: [String] = []
        let stamp = Int(Date().timeIntervalSince1970)
        for (idx, url) in urls.enumerated() {
            let src = url.standardizedFileURL.path
            let base = url.lastPathComponent
            let destPrimary = (trashDir as NSString).appendingPathComponent(base)
            let ext = url.pathExtension
            let stem = ext.isEmpty ? base : url.deletingPathExtension().lastPathComponent
            let altName = ext.isEmpty ? "\(stem) \(stamp)-\(idx)" : "\(stem) \(stamp)-\(idx).\(ext)"
            let destAlt = (trashDir as NSString).appendingPathComponent(altName)
            commands.append(
                "if [ -e \(shQuote(destPrimary)) ]; then /bin/mv -n \(shQuote(src)) \(shQuote(destAlt)); else /bin/mv -n \(shQuote(src)) \(shQuote(destPrimary)); fi"
            )
        }
        let shellCmd = commands.joined(separator: " && ")
        let escapedForAppleScript = shellCmd
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let script = "do shell script \"\(escapedForAppleScript)\" with administrator privileges"

        try await Task.detached(priority: .userInitiated) {
            var errDict: NSDictionary?
            guard let appleScript = NSAppleScript(source: script) else {
                throw NSError(domain: "PaneFinder", code: 1010, userInfo: [NSLocalizedDescriptionKey: "无法构建系统授权脚本"])
            }
            appleScript.executeAndReturnError(&errDict)
            if let err = errDict {
                let code = (err[NSAppleScript.errorNumber] as? Int) ?? -1
                if code == -128 {
                    throw NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError, userInfo: [NSLocalizedDescriptionKey: "已取消授权"])
                }
                let msg = (err[NSAppleScript.errorMessage] as? String) ?? "管理员授权移入废纸篓失败 (错误码 \(code))"
                throw NSError(domain: "PaneFinder", code: code, userInfo: [NSLocalizedDescriptionKey: msg])
            }
        }.value
    }

    static func renameItem(at url: URL, to newName: String) throws -> URL {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("/") else {
            throw NSError(
                domain: "PaneFinder",
                code: 1002,
                userInfo: [NSLocalizedDescriptionKey: "文件名不能为空且不能包含 /"]
            )
        }
        let dest = url.deletingLastPathComponent().appendingPathComponent(trimmed)
        if dest.standardizedFileURL == url.standardizedFileURL {
            return url
        }
        if FileManager.default.fileExists(atPath: dest.path) {
            throw NSError(
                domain: "PaneFinder",
                code: 1003,
                userInfo: [NSLocalizedDescriptionKey: "目标名称已存在: \(trimmed)"]
            )
        }
        try FileManager.default.moveItem(at: url, to: dest)
        return dest
    }

    static func createItem(template: NewFileTemplate, in directory: URL, customName: String? = nil) throws -> URL {
        let fm = FileManager.default
        let preferred: String
        if let custom = customName?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty {
            preferred = custom
        } else if template.fileExtension.isEmpty {
            preferred = template.defaultBaseName
        } else {
            preferred = "\(template.defaultBaseName).\(template.fileExtension)"
        }

        let target = uniqueDestinationURL(in: directory, preferredName: preferred)
        if template == .folder {
            try fm.createDirectory(at: target, withIntermediateDirectories: false)
        } else {
            let data = Data(template.defaultContent.utf8)
            fm.createFile(atPath: target.path, contents: data)
            if template == .sh {
                try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: target.path)
            }
        }
        return target
    }

    static func openInTerminal(directory: URL) {
        let escaped = directory.path.replacingOccurrences(of: "\"", with: "\\\"")
        let script = """
        tell application "Terminal"
            activate
            do script "cd \\"\(escaped)\\""
        end tell
        """
        if let appleScript = NSAppleScript(source: script) {
            var err: NSDictionary?
            appleScript.executeAndReturnError(&err)
            if err != nil {
                NSWorkspace.shared.open(
                    [directory],
                    withApplicationAt: URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app"),
                    configuration: NSWorkspace.OpenConfiguration()
                )
            }
        }
    }

    static func revealInFinder(_ urls: [URL]) {
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }

    static func writeURLsToSystemPasteboard(_ urls: [URL]) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects(urls as [NSURL])
    }

    static func readURLsFromSystemPasteboard() -> [URL] {
        let pb = NSPasteboard.general
        let classes = [NSURL.self]
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        return (pb.readObjects(forClasses: classes, options: options) as? [URL]) ?? []
    }

    static func copyTextToPasteboard(_ text: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
    }

    static func getTags(for url: URL) -> [String] {
        (try? url.resourceValues(forKeys: [.tagNamesKey]).tagNames) ?? []
    }

    static func setTags(_ tags: [String], for url: URL) throws {
        try (url as NSURL).setResourceValue(tags, forKey: .tagNamesKey)
    }

    static func toggleTag(_ tag: FinderTagColor, for urls: [URL]) throws -> Bool {
        guard !urls.isEmpty else { return false }
        let allHaveTag = urls.allSatisfy { url in
            getTags(for: url).contains { FinderTagColor.matches(tagName: $0, preset: tag) }
        }
        for url in urls {
            var current = getTags(for: url)
            if allHaveTag {
                current.removeAll { FinderTagColor.matches(tagName: $0, preset: tag) }
            } else if !current.contains(where: { FinderTagColor.matches(tagName: $0, preset: tag) }) {
                current.append(tag.rawValue)
            }
            try setTags(current, for: url)
        }
        return !allHaveTag
    }

    static func clearTags(for urls: [URL]) throws {
        for url in urls {
            try setTags([], for: url)
        }
    }

    static func completeDirectoryPath(_ raw: String) -> (completed: String, suggestions: [String]) {
        let expanded = (raw as NSString).expandingTildeInPath
        let fm = FileManager.default
        let isTildePrefix = raw.hasPrefix("~")
        let homePath = fm.homeDirectoryForCurrentUser.path

        let parentPath: String
        let prefix: String
        if expanded.hasSuffix("/") {
            parentPath = expanded
            prefix = ""
        } else {
            let ns = expanded as NSString
            parentPath = ns.deletingLastPathComponent
            prefix = ns.lastPathComponent.lowercased()
        }

        guard let entries = try? fm.contentsOfDirectory(atPath: parentPath) else {
            return (raw, [])
        }
        let matchingDirs = entries.filter { name in
            if !prefix.hasPrefix(".") && name.hasPrefix(".") { return false }
            guard prefix.isEmpty || name.lowercased().hasPrefix(prefix) else { return false }
            let full = (parentPath as NSString).appendingPathComponent(name)
            var isDir: ObjCBool = false
            return fm.fileExists(atPath: full, isDirectory: &isDir) && isDir.boolValue
        }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }

        guard !matchingDirs.isEmpty else { return (raw, []) }

        func formatDisplay(_ fullPath: String) -> String {
            if isTildePrefix && fullPath.hasPrefix(homePath) {
                return "~" + fullPath.dropFirst(homePath.count)
            }
            return fullPath
        }

        let suggestions = matchingDirs.prefix(6).map { name -> String in
            let full = (parentPath as NSString).appendingPathComponent(name)
            return formatDisplay(full)
        }

        if matchingDirs.count == 1 {
            let full = (parentPath as NSString).appendingPathComponent(matchingDirs[0])
            return (formatDisplay(full) + "/", suggestions)
        }

        // Compute longest common prefix across matches
        var common = matchingDirs[0]
        for next in matchingDirs.dropFirst() {
            common = commonPrefix(common, next)
            if common.isEmpty { break }
        }
        let completedFull = (parentPath as NSString).appendingPathComponent(common)
        return (formatDisplay(completedFull), suggestions)
    }

    private static func commonPrefix(_ a: String, _ b: String) -> String {
        var idx = a.startIndex
        var bIdx = b.startIndex
        while idx < a.endIndex && bIdx < b.endIndex && a[idx].lowercased() == b[bIdx].lowercased() {
            idx = a.index(after: idx)
            bIdx = b.index(after: bIdx)
        }
        return String(a[..<idx])
    }

    static func expandPath(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let expanded = (trimmed as NSString).expandingTildeInPath
        let url = URL(fileURLWithPath: expanded).standardizedFileURL
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
            return url
        }
        return nil
    }
}

final class QuickLookCoordinator: NSObject, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    static let shared = QuickLookCoordinator()

    private var previewURLs: [URL] = []

    func togglePreview(for urls: [URL]) {
        guard let panel = QLPreviewPanel.shared() else { return }
        if QLPreviewPanel.sharedPreviewPanelExists() && panel.isVisible {
            panel.orderOut(nil)
            return
        }
        guard !urls.isEmpty else { return }
        previewURLs = urls
        panel.dataSource = self
        panel.delegate = self
        panel.reloadData()
        panel.makeKeyAndOrderFront(nil)
    }

    func updateSelectionIfVisible(_ urls: [URL]) {
        guard QLPreviewPanel.sharedPreviewPanelExists(),
              let panel = QLPreviewPanel.shared(),
              panel.isVisible else { return }
        previewURLs = urls
        panel.reloadData()
    }

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        previewURLs.count
    }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! {
        previewURLs[index] as NSURL
    }
}

@MainActor
final class ThumbnailCache {
    static let shared = ThumbnailCache()
    private let thumbCache = NSCache<NSString, NSImage>()
    private let extIconCache = NSCache<NSString, NSImage>()
    private let fileIconCache = NSCache<NSURL, NSImage>()
    private let folderIcon: NSImage

    init() {
        thumbCache.countLimit = 600
        extIconCache.countLimit = 300
        fileIconCache.countLimit = 600
        let fIcon = NSWorkspace.shared.icon(for: .folder)
        fIcon.size = NSSize(width: 20, height: 20)
        folderIcon = fIcon
    }

    /// Ultra-fast cached icon lookup for 120Hz scrolling in NSTableView.
    func fastListIcon(for item: FileItem) -> NSImage {
        if item.isNavigableFolder && !item.isSymbolicLink {
            // Special system folders keep their custom macOS icons
            let special: Set<String> = ["Desktop", "Documents", "Downloads", "Applications", "Movies", "Music", "Pictures", "Public"]
            if !special.contains(item.name) {
                return folderIcon
            }
        }
        if item.isPackage || item.pathExtension == "app" || item.isNavigableFolder {
            let key = item.url as NSURL
            if let cached = fileIconCache.object(forKey: key) {
                return cached
            }
            let img = NSWorkspace.shared.icon(forFile: item.url.path)
            img.size = NSSize(width: 20, height: 20)
            fileIconCache.setObject(img, forKey: key)
            return img
        }
        let extKey = (item.pathExtension.isEmpty ? "__noext__" : item.pathExtension) as NSString
        if let cached = extIconCache.object(forKey: extKey) {
            return cached
        }
        let img: NSImage
        if !item.pathExtension.isEmpty, let utType = UTType(filenameExtension: item.pathExtension) {
            img = NSWorkspace.shared.icon(for: utType)
        } else {
            img = NSWorkspace.shared.icon(forFile: item.url.path)
        }
        img.size = NSSize(width: 20, height: 20)
        extIconCache.setObject(img, forKey: extKey)
        return img
    }

    func fullIcon(for url: URL, size: CGFloat) -> NSImage {
        let img = NSWorkspace.shared.icon(forFile: url.path)
        img.size = NSSize(width: size, height: size)
        return img
    }

    func thumbnail(for url: URL, size: CGSize) async -> NSImage {
        let cacheKey = "\(url.path)#\(Int(size.width))x\(Int(size.height))" as NSString
        if let cached = thumbCache.object(forKey: cacheKey) {
            return cached
        }
        let scale = NSScreen.main?.backingScaleFactor ?? 2.0
        let request = QLThumbnailGenerator.Request(
            fileAt: url,
            size: size,
            scale: scale,
            representationTypes: .all
        )
        do {
            let rep = try await QLThumbnailGenerator.shared.generateBestRepresentation(for: request)
            let image = rep.nsImage
            thumbCache.setObject(image, forKey: cacheKey)
            return image
        } catch {
            return fullIcon(for: url, size: max(size.width, size.height))
        }
    }
}
