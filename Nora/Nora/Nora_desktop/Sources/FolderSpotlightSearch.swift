import Foundation

final class FolderSearchScopeStore {
    static let shared = FolderSearchScopeStore()
    static let defaultsKey = "nora_folder_search_roots"

    private let defaults: UserDefaults
    private let key: String
    private let lock = NSLock()

    init(defaults: UserDefaults = .standard, key: String = FolderSearchScopeStore.defaultsKey) {
        self.defaults = defaults
        self.key = key
    }

    var folderPaths: [String] {
        lock.lock()
        defer { lock.unlock() }
        return normalizedUniquePaths(defaults.stringArray(forKey: key) ?? [])
    }

    func addFolder(_ url: URL) {
        let normalized = Self.normalizePath(url.path)
        guard !normalized.isEmpty else { return }

        lock.lock()
        defer { lock.unlock() }
        var paths = normalizedUniquePaths(defaults.stringArray(forKey: key) ?? [])
        if !paths.contains(normalized) {
            paths.append(normalized)
            defaults.set(paths, forKey: key)
        }
    }

    func removeFolder(path: String) {
        let normalized = Self.normalizePath(path)
        lock.lock()
        defer { lock.unlock() }
        var paths = normalizedUniquePaths(defaults.stringArray(forKey: key) ?? [])
        paths.removeAll { $0 == normalized }
        defaults.set(paths, forKey: key)
    }

    func existingFolders() -> [URL] {
        let fm = FileManager.default
        return folderPaths.compactMap { path in
            var isDirectory: ObjCBool = false
            guard fm.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue else {
                return nil
            }
            return URL(fileURLWithPath: path, isDirectory: true)
        }
    }

    private func normalizedUniquePaths(_ rawPaths: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for raw in rawPaths {
            let normalized = Self.normalizePath(raw)
            guard !normalized.isEmpty, seen.insert(normalized).inserted else { continue }
            result.append(normalized)
        }
        return result
    }

    static func normalizePath(_ path: String) -> String {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        return URL(fileURLWithPath: trimmed).standardizedFileURL.path
    }
}

enum SpotlightQueryBuilder {
    static func sanitizedQuery(_ query: String) -> String? {
        let strippedScalars = query.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }
        let cleaned = String(String.UnicodeScalarView(strippedScalars))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? nil : cleaned
    }

    static func escape(_ query: String) -> String? {
        guard let cleaned = sanitizedQuery(query) else { return nil }
        return cleaned
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "'", with: "\\'")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }

    static func buildPredicate(for query: String) -> String? {
        guard let escaped = escape(query) else { return nil }
        return "kMDItemFSName == '*\(escaped)*'cdw || kMDItemTextContent == '*\(escaped)*'cdw"
    }

    static func buildArguments(query: String, folders: [URL]) -> [String]? {
        guard !folders.isEmpty, let predicate = buildPredicate(for: query) else { return nil }
        var args: [String] = []
        args.reserveCapacity(folders.count * 2 + 1)
        for folder in folders {
            args.append("-onlyin")
            args.append(folder.standardizedFileURL.path)
        }
        args.append(predicate)
        return args
    }
}

struct FolderSpotlightResult: Equatable {
    let url: URL
    let fileName: String
    let folderDisplay: String
    let matchedByName: Bool
}

enum FolderSpotlightSearcher {
    static let maxLocalContentBytes = 256 * 1024

    static func search(
        query: String,
        folders: [URL],
        maxResults: Int = 12,
        cancelled: () -> Bool = { false }
    ) -> [FolderSpotlightResult] {
        guard maxResults > 0,
              !cancelled(),
              let cleanQuery = SpotlightQueryBuilder.sanitizedQuery(query),
              let arguments = SpotlightQueryBuilder.buildArguments(query: query, folders: folders) else {
            return []
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/mdfind")
        process.arguments = arguments
        let stdoutPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            return []
        }

        var outputData = Data()
        let readDone = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            outputData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
            readDone.signal()
        }

        while readDone.wait(timeout: .now() + 0.02) == .timedOut {
            if cancelled() {
                if process.isRunning {
                    process.terminate()
                }
                _ = readDone.wait(timeout: .now() + 0.2)
                return []
            }
        }

        if process.isRunning {
            process.waitUntilExit()
        }

        guard !cancelled(),
              let output = String(data: outputData, encoding: .utf8),
              !output.isEmpty else {
            return []
        }

        let normalizedRoots = folders.map { $0.standardizedFileURL.resolvingSymlinksInPath().path }
        let fm = FileManager.default
        var seenPaths = Set<String>()
        var nameMatches: [FolderSpotlightResult] = []
        var contentMatches: [FolderSpotlightResult] = []

        for rawLine in output.split(whereSeparator: \.isNewline) {
            if cancelled() { return [] }
            let path = String(rawLine).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !path.isEmpty else { continue }

            let fileURL = URL(fileURLWithPath: path).standardizedFileURL
            let standardizedPath = fileURL.path
            guard seenPaths.insert(standardizedPath).inserted else { continue }

            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: standardizedPath, isDirectory: &isDir), !isDir.boolValue else {
                continue
            }

            let resolvedPath = fileURL.resolvingSymlinksInPath().path
            guard isInsideRoots(resolvedPath, roots: normalizedRoots) else {
                continue
            }

            let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey])
            if let isRegular = values?.isRegularFile, !isRegular {
                continue
            }

            let fileName = fileURL.lastPathComponent
            let matchedByName = fileName.localizedCaseInsensitiveContains(cleanQuery)
            let result = FolderSpotlightResult(
                url: fileURL,
                fileName: fileName,
                folderDisplay: displayFolder(for: fileURL),
                matchedByName: matchedByName
            )
            if matchedByName {
                nameMatches.append(result)
            } else {
                contentMatches.append(result)
            }
        }

        return Array((nameMatches + contentMatches).prefix(maxResults))
    }

    static func localFallbackSearch(
        query: String,
        in folders: [URL],
        maxResults: Int = 12,
        cancelled: () -> Bool = { false }
    ) -> [FolderSpotlightResult] {
        guard maxResults > 0,
              !cancelled(),
              !folders.isEmpty,
              let cleanQuery = SpotlightQueryBuilder.sanitizedQuery(query) else {
            return []
        }

        let fm = FileManager.default
        let resourceKeys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey, .fileSizeKey]
        var seenPaths = Set<String>()
        var nameMatches: [FolderSpotlightResult] = []
        var contentMatches: [FolderSpotlightResult] = []

        for folder in folders {
            if cancelled() { return [] }
            let rootURL = folder.standardizedFileURL
            guard let enumerator = fm.enumerator(
                at: rootURL,
                includingPropertiesForKeys: resourceKeys,
                options: [.skipsHiddenFiles, .skipsPackageDescendants]
            ) else {
                continue
            }

            for case let itemURL as URL in enumerator {
                if cancelled() { return [] }

                let fileURL = itemURL.standardizedFileURL
                guard let values = try? fileURL.resourceValues(forKeys: Set(resourceKeys)),
                      values.isRegularFile == true,
                      values.isDirectory != true else {
                    continue
                }

                guard seenPaths.insert(fileURL.path).inserted else { continue }

                let fileName = fileURL.lastPathComponent
                if fileName.localizedCaseInsensitiveContains(cleanQuery) {
                    nameMatches.append(FolderSpotlightResult(
                        url: fileURL,
                        fileName: fileName,
                        folderDisplay: displayFolder(for: fileURL),
                        matchedByName: true
                    ))
                    continue
                }

                let fileSize = values.fileSize ?? 0
                guard fileSize > 0, fileSize <= maxLocalContentBytes else { continue }
                guard let data = try? Data(contentsOf: fileURL, options: .mappedIfSafe),
                      let text = String(data: data, encoding: .utf8),
                      text.localizedCaseInsensitiveContains(cleanQuery) else {
                    continue
                }

                contentMatches.append(FolderSpotlightResult(
                    url: fileURL,
                    fileName: fileName,
                    folderDisplay: displayFolder(for: fileURL),
                    matchedByName: false
                ))
            }
        }

        return Array((nameMatches + contentMatches).prefix(maxResults))
    }

    private static func isInsideRoots(_ resolvedPath: String, roots: [String]) -> Bool {
        for root in roots {
            if resolvedPath == root { return true }
            let prefix = root.hasSuffix("/") ? root : root + "/"
            if resolvedPath.hasPrefix(prefix) { return true }
        }
        return false
    }

    private static func displayFolder(for fileURL: URL) -> String {
        let parentPath = fileURL.deletingLastPathComponent().path
        return (parentPath as NSString).abbreviatingWithTildeInPath
    }
}
