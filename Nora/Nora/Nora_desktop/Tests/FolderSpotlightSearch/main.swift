import Foundation

private func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() {
        fputs("FAILED: \(message)\n", stderr)
        exit(1)
    }
}

private func makeTempDir() throws -> URL {
    let dir = FileManager.default.temporaryDirectory
        .appendingPathComponent("nora-f12-test-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

// 1. FolderSearchScopeStore: add, remove, dedup, persistence, existingFolders
do {
    let suiteName = "nora.f12.test.\(UUID().uuidString)"
    guard let defaults = UserDefaults(suiteName: suiteName) else {
        fatalError("Could not create UserDefaults suite")
    }
    defaults.removePersistentDomain(forName: suiteName)
    defer { defaults.removePersistentDomain(forName: suiteName) }

    let tempRoot = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: tempRoot) }

    let dirA = tempRoot.appendingPathComponent("Docs", isDirectory: true)
    let dirB = tempRoot.appendingPathComponent("Notes", isDirectory: true)
    let missingDir = tempRoot.appendingPathComponent("Missing", isDirectory: true)
    try FileManager.default.createDirectory(at: dirA, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: dirB, withIntermediateDirectories: true)

    let store1 = FolderSearchScopeStore(defaults: defaults)
    check(store1.folderPaths.isEmpty, "Initial scope should be empty")

    store1.addFolder(dirA)
    store1.addFolder(URL(fileURLWithPath: dirA.path + "/"))
    store1.addFolder(dirB)
    store1.addFolder(missingDir)
    check(store1.folderPaths.count == 3, "Should deduplicate normalized paths")

    let store2 = FolderSearchScopeStore(defaults: defaults)
    check(store2.folderPaths == store1.folderPaths, "Should persist across store instances")

    let existing = store2.existingFolders()
    check(existing.map(\.path) == [dirA.standardizedFileURL.path, dirB.standardizedFileURL.path],
          "existingFolders should filter out missing directories")

    store2.removeFolder(path: dirA.path + "/")
    check(store2.folderPaths == [dirB.standardizedFileURL.path, missingDir.standardizedFileURL.path],
          "removeFolder should normalize and remove matching path")
}

// 2. SpotlightQueryBuilder: escaping quotes, backslashes, newlines/control chars, empty query, -onlyin order
do {
    check(SpotlightQueryBuilder.buildPredicate(for: "") == nil, "Empty query should return nil")
    check(SpotlightQueryBuilder.buildPredicate(for: "   \n\t\r  ") == nil, "Whitespace/control-only query should return nil")

    let tricky = "a\\b'c\"d\ne\rf"
    let predicate = SpotlightQueryBuilder.buildPredicate(for: tricky)
    check(predicate == "kMDItemFSName == '*a\\\\b\\'c\\\"def*'cdw || kMDItemTextContent == '*a\\\\b\\'c\\\"def*'cdw",
          "Predicate escaping mismatch: \(predicate ?? "nil")")

    let folder1 = URL(fileURLWithPath: "/tmp/first")
    let folder2 = URL(fileURLWithPath: "/tmp/second/")
    let args = SpotlightQueryBuilder.buildArguments(query: "report", folders: [folder1, folder2])
    check(args == [
        "-onlyin", "/tmp/first",
        "-onlyin", "/tmp/second",
        "kMDItemFSName == '*report*'cdw || kMDItemTextContent == '*report*'cdw"
    ], "buildArguments should preserve -onlyin order")

    check(SpotlightQueryBuilder.buildArguments(query: "report", folders: []) == nil,
          "Empty folders should return nil arguments")
}

// 3. FolderSpotlightSearcher.localFallbackSearch: filename + full-text content, ranking, size limit, dedup, cancellation
do {
    let tempRoot = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: tempRoot) }

    let subDir = tempRoot.appendingPathComponent("Projects", isDirectory: true)
    try FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)

    let contentOnlyFile = tempRoot.appendingPathComponent("notes.txt")
    try "Quarterly budget and roadmap".write(to: contentOnlyFile, atomically: true, encoding: .utf8)

    let nameMatchFile = subDir.appendingPathComponent("roadmap-2026.md")
    try "Unrelated body text".write(to: nameMatchFile, atomically: true, encoding: .utf8)

    let largeFile = tempRoot.appendingPathComponent("huge.txt")
    let largePayload = String(repeating: "x", count: FolderSpotlightSearcher.maxLocalContentBytes + 1024) + " roadmap"
    try largePayload.write(to: largeFile, atomically: true, encoding: .utf8)

    let results = FolderSpotlightSearcher.localFallbackSearch(
        query: "roadmap",
        in: [tempRoot, subDir],
        maxResults: 12
    )

    check(results.count == 2, "Should find 2 matches (ignoring >256 KiB content-only file and deduplicating)")
    check(results[0].url == nameMatchFile.standardizedFileURL && results[0].matchedByName == true,
          "Filename match must rank first")
    check(results[1].url == contentOnlyFile.standardizedFileURL && results[1].matchedByName == false,
          "Content-only match must rank second")

    let cancelledResults = FolderSpotlightSearcher.localFallbackSearch(
        query: "roadmap",
        in: [tempRoot],
        cancelled: { true }
    )
    check(cancelledResults.isEmpty, "Cancelled local search must return empty")

    let cancelledSpotlight = FolderSpotlightSearcher.search(
        query: "roadmap",
        folders: [tempRoot],
        cancelled: { true }
    )
    check(cancelledSpotlight.isEmpty, "Cancelled mdfind search must return empty")
}

print("FolderSpotlightSearch checks passed")
