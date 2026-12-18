import Foundation

struct ArchiveEntry: Identifiable, Hashable {
    let id = UUID()
    let path: String
    let sizeText: String
    let isDirectory: Bool
}

enum SearchScope: String, CaseIterable, Identifiable {
    case current
    case recursiveName
    case recursiveContent

    var id: String { rawValue }

    var label: String {
        switch self {
        case .current: return L("当前", "Current")
        case .recursiveName: return L("子目录", "Subfolders")
        case .recursiveContent: return L("搜内容", "Content")
        }
    }

    var placeholder: String {
        switch self {
        case .current: return L("筛选当前目录", "Filter folder")
        case .recursiveName: return L("递归搜文件名 (回车)", "Search filenames (Enter)")
        case .recursiveContent: return L("递归搜文件内容 (回车)", "Search file content (Enter)")
        }
    }
}

enum ArchiveAndSearchService {
    static let archiveExtensions: Set<String> = ["zip", "tar", "tgz", "gz"]

    static func isSupportedArchive(_ url: URL) -> Bool {
        let lower = url.lastPathComponent.lowercased()
        return lower.hasSuffix(".zip") || lower.hasSuffix(".tar.gz") || lower.hasSuffix(".tgz") || lower.hasSuffix(".tar")
    }

    static func listArchiveEntries(at url: URL) async -> [ArchiveEntry] {
        await Task.detached(priority: .userInitiated) {
            let lower = url.lastPathComponent.lowercased()
            let output: String
            if lower.hasSuffix(".zip") {
                output = runProcess("/usr/bin/unzip", ["-l", url.path]) ?? ""
                return parseUnzipList(output)
            } else if lower.hasSuffix(".tar.gz") || lower.hasSuffix(".tgz") {
                output = runProcess("/usr/bin/tar", ["-tzvf", url.path]) ?? ""
                return parseTarList(output)
            } else if lower.hasSuffix(".tar") {
                output = runProcess("/usr/bin/tar", ["-tvf", url.path]) ?? ""
                return parseTarList(output)
            }
            return []
        }.value
    }

    static func compressToZip(urls: [URL], destinationDir: URL, archiveBaseName: String? = nil) async throws -> URL {
        try await Task.detached(priority: .userInitiated) {
            guard !urls.isEmpty else {
                throw NSError(domain: "PaneFinder", code: 2001, userInfo: [NSLocalizedDescriptionKey: "没有选中要压缩的文件"])
            }
            let base = archiveBaseName ?? (urls.count == 1 ? urls[0].deletingPathExtension().lastPathComponent : "归档")
            let dest = FileService.uniqueDestinationURL(in: destinationDir, preferredName: "\(base).zip")

            if urls.count == 1 {
                let status = runProcessStatus("/usr/bin/ditto", ["-c", "-k", "--sequesterRsrc", "--keepParent", urls[0].path, dest.path])
                guard status == 0 else {
                    throw NSError(domain: "PaneFinder", code: 2002, userInfo: [NSLocalizedDescriptionKey: "ZIP 压缩失败"])
                }
            } else {
                // Stage symlinks/copies in a temp dir so ditto bundles multiple items cleanly into one zip.
                let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("panefinder-zip-\(UUID().uuidString)")
                try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
                defer { try? FileManager.default.removeItem(at: tmpDir) }

                for src in urls {
                    let target = FileService.uniqueDestinationURL(in: tmpDir, preferredName: src.lastPathComponent)
                    try FileManager.default.copyItem(at: src, to: target)
                }
                let status = runProcessStatus("/usr/bin/ditto", ["-c", "-k", "--sequesterRsrc", tmpDir.path, dest.path])
                guard status == 0 else {
                    throw NSError(domain: "PaneFinder", code: 2003, userInfo: [NSLocalizedDescriptionKey: "多文件 ZIP 压缩失败"])
                }
            }
            return dest
        }.value
    }

    static func compressToTarGz(urls: [URL], destinationDir: URL) async throws -> URL {
        try await Task.detached(priority: .userInitiated) {
            guard !urls.isEmpty else {
                throw NSError(domain: "PaneFinder", code: 2004, userInfo: [NSLocalizedDescriptionKey: "没有选中要压缩的文件"])
            }
            let base = urls.count == 1 ? urls[0].deletingPathExtension().lastPathComponent : "归档"
            let dest = FileService.uniqueDestinationURL(in: destinationDir, preferredName: "\(base).tar.gz")
            let parent = urls[0].deletingLastPathComponent()
            let sameParent = urls.allSatisfy { $0.deletingLastPathComponent().standardizedFileURL == parent.standardizedFileURL }

            if sameParent {
                let args = ["-czf", dest.path, "-C", parent.path] + urls.map(\.lastPathComponent)
                let status = runProcessStatus("/usr/bin/tar", args)
                guard status == 0 else {
                    throw NSError(domain: "PaneFinder", code: 2005, userInfo: [NSLocalizedDescriptionKey: "tar.gz 压缩失败"])
                }
            } else {
                let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("panefinder-tar-\(UUID().uuidString)")
                try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
                defer { try? FileManager.default.removeItem(at: tmpDir) }
                for src in urls {
                    let target = FileService.uniqueDestinationURL(in: tmpDir, preferredName: src.lastPathComponent)
                    try FileManager.default.copyItem(at: src, to: target)
                }
                let status = runProcessStatus("/usr/bin/tar", ["-czf", dest.path, "-C", tmpDir.path, "."])
                guard status == 0 else {
                    throw NSError(domain: "PaneFinder", code: 2006, userInfo: [NSLocalizedDescriptionKey: "tar.gz 压缩失败"])
                }
            }
            return dest
        }.value
    }

    static func extractArchive(_ archiveURL: URL, to destinationDir: URL, intoSubfolder: Bool) async throws -> URL {
        try await Task.detached(priority: .userInitiated) {
            let lower = archiveURL.lastPathComponent.lowercased()
            let targetDir: URL
            if intoSubfolder {
                var folderName = archiveURL.lastPathComponent
                if lower.hasSuffix(".tar.gz") {
                    folderName = String(folderName.dropLast(7))
                } else {
                    folderName = archiveURL.deletingPathExtension().lastPathComponent
                }
                targetDir = FileService.uniqueDestinationURL(in: destinationDir, preferredName: folderName)
                try FileManager.default.createDirectory(at: targetDir, withIntermediateDirectories: true)
            } else {
                targetDir = destinationDir
            }

            let status: Int32
            if lower.hasSuffix(".zip") {
                status = runProcessStatus("/usr/bin/ditto", ["-x", "-k", archiveURL.path, targetDir.path])
            } else if lower.hasSuffix(".tar.gz") || lower.hasSuffix(".tgz") {
                status = runProcessStatus("/usr/bin/tar", ["-xzf", archiveURL.path, "-C", targetDir.path])
            } else if lower.hasSuffix(".tar") {
                status = runProcessStatus("/usr/bin/tar", ["-xf", archiveURL.path, "-C", targetDir.path])
            } else {
                throw NSError(domain: "PaneFinder", code: 2007, userInfo: [NSLocalizedDescriptionKey: "不支持的压缩格式"])
            }
            guard status == 0 else {
                throw NSError(domain: "PaneFinder", code: 2008, userInfo: [NSLocalizedDescriptionKey: "解压失败（可能已损坏或需要密码）"])
            }
            return targetDir
        }.value
    }

    // MARK: - Recursive Search (fd / rg with native Swift fallback)

    static func searchRecursive(query: String, in directory: URL, mode: SearchScope, includeHidden: Bool, limit: Int = 300) async -> [FileItem] {
        await Task.detached(priority: .userInitiated) {
            let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return [] }

            var matchedURLs: [URL] = []

            if mode == .recursiveContent {
                if let rgPath = resolveExecutable("rg") {
                    var args = ["--files-with-matches", "--ignore-case", "--max-count", "1", "--no-messages"]
                    if includeHidden { args.append("--hidden") }
                    args.append(contentsOf: ["--", trimmed, directory.path])
                    if let out = runProcess(rgPath, args) {
                        for line in out.split(separator: "\n").prefix(limit) {
                            matchedURLs.append(URL(fileURLWithPath: String(line)))
                        }
                    }
                } else {
                    matchedURLs = fallbackSearch(query: trimmed, in: directory, content: true, includeHidden: includeHidden, limit: limit)
                }
            } else {
                if let fdPath = resolveExecutable("fd") {
                    var args = ["--ignore-case", "--fixed-strings", "--max-results", "\(limit)"]
                    if includeHidden { args.append("--hidden") }
                    args.append(contentsOf: [trimmed, directory.path])
                    if let out = runProcess(fdPath, args) {
                        for line in out.split(separator: "\n") {
                            matchedURLs.append(URL(fileURLWithPath: String(line)))
                        }
                    }
                } else {
                    matchedURLs = fallbackSearch(query: trimmed, in: directory, content: false, includeHidden: includeHidden, limit: limit)
                }
            }

            return FileService.buildFileItems(from: matchedURLs, relativeTo: directory)
        }.value
    }

    static func searchByFinderTag(_ tag: FinderTagColor, limit: Int = 200) async -> [FileItem] {
        await Task.detached(priority: .userInitiated) {
            let predicates = tag.aliases.map { "kMDItemUserTags == '\($0)'" }.joined(separator: " || ")
            guard let out = runProcess("/usr/bin/mdfind", [predicates]) else { return [] }
            let fm = FileManager.default
            var urls: [URL] = []
            for line in out.split(separator: "\n") {
                if urls.count >= limit { break }
                let path = String(line)
                if fm.fileExists(atPath: path) {
                    urls.append(URL(fileURLWithPath: path))
                }
            }
            return FileService.buildFileItems(from: urls, relativeTo: FileManager.default.homeDirectoryForCurrentUser)
        }.value
    }

    // MARK: - Async Folder Size Calculation

    static func computeDirectorySize(at url: URL) async -> Int64 {
        await Task.detached(priority: .utility) {
            let fm = FileManager.default
            let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .fileSizeKey]
            guard let enumerator = fm.enumerator(
                at: url,
                includingPropertiesForKeys: Array(keys),
                options: [],
                errorHandler: { _, _ in true }
            ) else {
                return Int64(0)
            }
            var total: Int64 = 0
            var step = 0
            while let obj = enumerator.nextObject() as? URL {
                step &+= 1
                if (step & 0xFF) == 0 && Task.isCancelled { return -1 }
                guard let v = try? obj.resourceValues(forKeys: keys) else { continue }
                if v.isSymbolicLink == true { continue }
                if v.isRegularFile == true {
                    total += Int64(v.totalFileAllocatedSize ?? v.fileAllocatedSize ?? v.fileSize ?? 0)
                }
            }
            return Task.isCancelled ? -1 : total
        }.value
    }

    // MARK: - Helpers

    private static func resolveExecutable(_ name: String) -> String? {
        let candidates = ["/opt/homebrew/bin/\(name)", "/usr/local/bin/\(name)", "/usr/bin/\(name)"]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    private static func fallbackSearch(query: String, in directory: URL, content: Bool, includeHidden: Bool, limit: Int) -> [URL] {
        let fm = FileManager.default
        let lowerQuery = query.lowercased()
        var options: FileManager.DirectoryEnumerationOptions = [.skipsPackageDescendants]
        if !includeHidden { options.insert(.skipsHiddenFiles) }
        guard let enumerator = fm.enumerator(at: directory, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey], options: options) else {
            return []
        }
        var results: [URL] = []
        while let url = enumerator.nextObject() as? URL {
            if Task.isCancelled || results.count >= limit { break }
            if !content {
                if url.lastPathComponent.lowercased().contains(lowerQuery) {
                    results.append(url)
                }
            } else {
                let v = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
                guard v?.isRegularFile == true, (v?.fileSize ?? 0) < 2_000_000 else { continue }
                if let text = try? String(contentsOf: url, encoding: .utf8),
                   text.lowercased().contains(lowerQuery) {
                    results.append(url)
                }
            }
        }
        return results
    }

    private static func runProcess(_ path: String, _ args: [String]) -> String? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: path)
        proc.arguments = args
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = Pipe()
        do {
            try proc.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            return String(data: data, encoding: .utf8)
        } catch {
            return nil
        }
    }

    private static func runProcessStatus(_ path: String, _ args: [String]) -> Int32 {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: path)
        proc.arguments = args
        proc.standardOutput = Pipe()
        proc.standardError = Pipe()
        do {
            try proc.run()
            proc.waitUntilExit()
            return proc.terminationStatus
        } catch {
            return -1
        }
    }

    private static func parseUnzipList(_ output: String) -> [ArchiveEntry] {
        var entries: [ArchiveEntry] = []
        var inBody = false
        for rawLine in output.split(separator: "\n") {
            let line = String(rawLine)
            if line.contains("---------") {
                inBody.toggle()
                continue
            }
            guard inBody else { continue }
            let parts = line.split(maxSplits: 3, omittingEmptySubsequences: true, whereSeparator: { $0.isWhitespace })
            guard parts.count >= 4 else { continue }
            let sizeVal = Int64(parts[0]) ?? 0
            let path = String(parts[3])
            if path.hasPrefix("__MACOSX/") || path.hasSuffix("/.DS_Store") || path == ".DS_Store" { continue }
            let isDir = path.hasSuffix("/")
            let sizeStr = isDir ? "--" : ByteCountFormatter.string(fromByteCount: sizeVal, countStyle: .file)
            entries.append(ArchiveEntry(path: path, sizeText: sizeStr, isDirectory: isDir))
            if entries.count >= 400 { break }
        }
        return entries
    }

    private static func parseTarList(_ output: String) -> [ArchiveEntry] {
        var entries: [ArchiveEntry] = []
        for rawLine in output.split(separator: "\n") {
            let line = String(rawLine)
            let parts = line.split(maxSplits: 8, omittingEmptySubsequences: true, whereSeparator: { $0.isWhitespace })
            guard parts.count >= 9 else { continue }
            let perm = String(parts[0])
            let sizeVal = Int64(parts[4]) ?? 0
            let path = String(parts[8])
            let isDir = perm.hasPrefix("d") || path.hasSuffix("/")
            let sizeStr = isDir ? "--" : ByteCountFormatter.string(fromByteCount: sizeVal, countStyle: .file)
            entries.append(ArchiveEntry(path: path, sizeText: sizeStr, isDirectory: isDir))
            if entries.count >= 400 { break }
        }
        return entries
    }
}
