import Foundation

/// Automated end-to-end verification suite invoked via `--self-test` in an isolated temp folder.
enum SelfTestRunner {
    static func runAndExit() -> Never {
        Task {
            do {
                try await runAllTests()
                print("ALL_SELF_TESTS_PASSED")
                exit(0)
            } catch {
                fputs("SELF_TEST_FAILED: \(error)\n", stderr)
                exit(1)
            }
        }
        RunLoop.main.run()
        exit(0)
    }

    private static func assertTrue(_ cond: Bool, _ msg: String) throws {
        guard cond else {
            throw NSError(domain: "SelfTest", code: 1, userInfo: [NSLocalizedDescriptionKey: "Assertion failed: \(msg)"])
        }
    }

    private static func runAllTests() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("panefinder-selftest-\(UUID().uuidString)")
        let dirA = root.appendingPathComponent("dirA")
        let dirB = root.appendingPathComponent("dirB")
        let sub = dirA.appendingPathComponent("sub")
        try fm.createDirectory(at: sub, withIntermediateDirectories: true)
        try fm.createDirectory(at: dirB, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        // 1. Create files & folders via FileService
        let txtURL = try FileService.createItem(template: .txt, in: dirA, customName: "hello.txt")
        try "Line 1\nNeedleKeyword42\nLine 3\n".write(to: txtURL, atomically: true, encoding: .utf8)
        let mdURL = try FileService.createItem(template: .md, in: sub, customName: "deep_note.md")
        try "# Deep\nSome content NeedleKeyword42\n".write(to: mdURL, atomically: true, encoding: .utf8)
        let itemsA = try await FileService.listDirectory(at: dirA, includeHidden: false)
        try assertTrue(itemsA.count == 2, "Expected 2 items in dirA, got \(itemsA.count)")
        print("[PASS] 1. Directory create & listing")

        // 2. Copy, conflict detection, skip / keepBoth / replace
        let copied1 = try FileService.copyItems([txtURL], to: dirB, resolution: .keepBoth)
        try assertTrue(copied1.count == 1 && fm.fileExists(atPath: copied1[0].path), "Copy to dirB failed")
        let conflicts = FileService.findConflicts(sources: [txtURL], in: dirB, isMove: false)
        try assertTrue(conflicts == ["hello.txt"], "Conflict detection failed: \(conflicts)")
        let skipped = try FileService.copyItems([txtURL], to: dirB, resolution: .skip)
        try assertTrue(skipped.isEmpty, "Skip resolution should create 0 files")
        let keptBoth = try FileService.copyItems([txtURL], to: dirB, resolution: .keepBoth)
        try assertTrue(keptBoth.count == 1 && keptBoth[0].lastPathComponent.contains("副本"), "KeepBoth should create duplicate name")
        print("[PASS] 2. Copy & conflict resolution (skip / keepBoth)")

        // 3. Move & rename
        let moved = try FileService.moveItems([keptBoth[0]], to: dirA, resolution: .keepBoth)
        try assertTrue(moved.count == 1 && fm.fileExists(atPath: moved[0].to.path), "Move failed")
        let renamed = try FileService.renameItem(at: moved[0].to, to: "renamed_file.txt")
        try assertTrue(fm.fileExists(atPath: renamed.path) && !fm.fileExists(atPath: moved[0].to.path), "Rename failed")
        print("[PASS] 3. Move & rename")

        // 4. Archive compress (.zip + .tar.gz), list entries, extract
        let zipURL = try await ArchiveAndSearchService.compressToZip(urls: [txtURL, sub], destinationDir: dirB, archiveBaseName: "bundle")
        try assertTrue(fm.fileExists(atPath: zipURL.path), "ZIP archive not created")
        let zipEntries = await ArchiveAndSearchService.listArchiveEntries(at: zipURL)
        try assertTrue(zipEntries.contains(where: { $0.path.contains("hello.txt") }), "ZIP listing missing hello.txt")
        let extractedDir = try await ArchiveAndSearchService.extractArchive(zipURL, to: dirB, intoSubfolder: true)
        try assertTrue(fm.fileExists(atPath: extractedDir.appendingPathComponent("hello.txt").path), "ZIP extraction failed")

        let tarURL = try await ArchiveAndSearchService.compressToTarGz(urls: [txtURL], destinationDir: dirB)
        try assertTrue(fm.fileExists(atPath: tarURL.path), "tar.gz archive not created")
        let tarEntries = await ArchiveAndSearchService.listArchiveEntries(at: tarURL)
        try assertTrue(tarEntries.contains(where: { $0.path.contains("hello.txt") }), "tar.gz listing missing hello.txt")
        print("[PASS] 4. Archive compress, preview listing & extract (.zip & .tar.gz)")

        // 5. Recursive search (fd filename + rg content)
        let nameHits = await ArchiveAndSearchService.searchRecursive(query: "deep_note", in: dirA, mode: .recursiveName, includeHidden: false)
        try assertTrue(nameHits.contains(where: { $0.name == "deep_note.md" && $0.relativeFolder == "sub" }), "Recursive filename search failed")
        let contentHits = await ArchiveAndSearchService.searchRecursive(query: "NeedleKeyword42", in: dirA, mode: .recursiveContent, includeHidden: false)
        try assertTrue(contentHits.count >= 2, "Recursive content search expected >=2 hits, got \(contentHits.count)")
        print("[PASS] 5. Recursive filename (fd) & content (rg) search")

        // 6. Folder size calculation
        let sizeBytes = await ArchiveAndSearchService.computeDirectorySize(at: dirA)
        try assertTrue(sizeBytes > 0, "Folder size calculation returned 0")
        print("[PASS] 6. Async folder size calculation (\(sizeBytes) bytes)")

        // 7. Text preview snippet & permissions
        let snip = FileService.textPreviewSnippet(for: txtURL)
        try assertTrue(snip?.contains("NeedleKeyword42") == true, "Text preview snippet failed")
        let perms = FileService.posixPermissions(for: txtURL)
        try assertTrue(perms.count == 3, "POSIX permissions format unexpected: \(perms)")
        print("[PASS] 7. Text preview & POSIX permissions (\(perms))")

        // 8. Native macOS Finder tags (read / toggle / clear)
        let addedRed = try FileService.toggleTag(.red, for: [txtURL])
        try assertTrue(addedRed, "Expected red tag to be added")
        let tagsAfterAdd = FileService.getTags(for: txtURL)
        try assertTrue(tagsAfterAdd.contains(where: { FinderTagColor.matches(tagName: $0, preset: .red) }), "Red tag missing after add: \(tagsAfterAdd)")
        _ = try FileService.toggleTag(.blue, for: [txtURL])
        let removedRed = try FileService.toggleTag(.red, for: [txtURL])
        try assertTrue(!removedRed, "Expected red tag to be removed on second toggle")
        let tagsAfterToggle = FileService.getTags(for: txtURL)
        try assertTrue(!tagsAfterToggle.contains(where: { FinderTagColor.matches(tagName: $0, preset: .red) }) && tagsAfterToggle.contains(where: { FinderTagColor.matches(tagName: $0, preset: .blue) }), "Unexpected tags after toggle: \(tagsAfterToggle)")
        try FileService.clearTags(for: [txtURL])
        try assertTrue(FileService.getTags(for: txtURL).isEmpty, "Expected tags empty after clearTags")
        print("[PASS] 8. Native Finder colored tags (add / toggle / clear)")

        // 9. Address bar Tab path auto-completion
        let comp = FileService.completeDirectoryPath(dirA.path + "/s")
        try assertTrue(comp.completed == sub.path + "/", "Expected single completion to \(sub.path)/, got \(comp.completed)")
        try assertTrue(comp.suggestions.contains(sub.path), "Expected suggestions to include \(sub.path)")
        print("[PASS] 9. Address bar Tab path auto-completion")

        // 10. Core file pin & custom annotation store (including dotfile visibility)
        let dotEnvURL = dirA.appendingPathComponent(".env.local")
        try "PORT=8080\n".write(to: dotEnvURL, atomically: true, encoding: .utf8)
        await MainActor.run {
            FileAnnotationStore.shared.setAnnotation(for: dotEnvURL, isPinned: true, note: "核心配置")
        }
        let isPinnedDotEnv = await MainActor.run { FileAnnotationStore.shared.isPinned(dotEnvURL) }
        let noteDotEnv = await MainActor.run { FileAnnotationStore.shared.note(for: dotEnvURL) }
        let pinnedInDirA = await MainActor.run { FileAnnotationStore.shared.pinnedURLs(in: dirA) }
        try assertTrue(isPinnedDotEnv && noteDotEnv == "核心配置", "Pin & note persistence failed")
        try assertTrue(pinnedInDirA.contains(dotEnvURL.standardizedFileURL), "Pinned dotfile lookup failed")
        await MainActor.run {
            FileAnnotationStore.shared.removeAnnotation(for: dotEnvURL)
        }
        print("[PASS] 10. Core file pin & annotation store (with dotfile surfacing)")
    }
}
