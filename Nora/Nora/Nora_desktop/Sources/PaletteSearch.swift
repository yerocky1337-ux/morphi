import AppKit

enum PaletteSearchScope: Int, CaseIterable {
    case all, applications, files, sections, commands

    var title: String {
        switch self {
        case .all: return "Все"
        case .applications: return "Приложения"
        case .files: return "Файлы"
        case .sections: return "Разделы"
        case .commands: return "Команды"
        }
    }

    func advanced(by offset: Int) -> Self {
        let count = Self.allCases.count
        return Self(rawValue: (rawValue + offset + count) % count) ?? .all
    }

    func includes(_ category: Self) -> Bool { self == .all || self == category }
}

enum PaletteSearch {
    static let applicationFolders = [
        "/Applications", "/Applications/Utilities", NSHomeDirectory() + "/Applications",
        "/System/Applications", "/System/Applications/Utilities", "/System/Library/CoreServices",
    ]

    static func applications(matching query: String) -> [SearchHit] {
        let urls = applicationFolders.flatMap { folder in
            (try? FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: folder), includingPropertiesForKeys: [.localizedNameKey],
                                                          options: [.skipsHiddenFiles])) ?? []
        }
        return urls.compactMap { url in
            guard url.pathExtension.lowercased() == "app" else { return nil }
            // Finder is the only app we expose from the internal system services directory.
            if url.deletingLastPathComponent().path == "/System/Library/CoreServices",
               url.lastPathComponent != "Finder.app" { return nil }
            let rawName = url.deletingPathExtension().lastPathComponent
            let localized = (try? url.resourceValues(forKeys: [.localizedNameKey]))?.localizedName ?? rawName
            let name = localized.hasSuffix(".app") ? String(localized.dropLast(4)) : localized
            let rank = [name, rawName].compactMap { SearchHit.rank(of: $0, query: query) }.min()
            guard let rank else { return nil }
            return SearchHit(title: name, path: "Приложение", symbol: "app", target: .application(url), rank: rank)
        }
    }

    static func files(matching query: String, in home: URL, entryLimit: Int = 8_000, resultLimit: Int = 9,
                      matchingExtensions: Set<String> = [], cancelled: () -> Bool) -> [SearchHit] {
        guard !query.isEmpty, entryLimit > 0, !cancelled() else { return [] }
        let manager = FileManager.default
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey]
        let options: FileManager.DirectoryEnumerationOptions = [.skipsHiddenFiles, .skipsSubdirectoryDescendants]
        let priorityFolders = ["Documents", "Desktop", "Downloads", "Pictures", "Movies", "Music"]
        var folders = [home] + priorityFolders.map { home.appendingPathComponent($0, isDirectory: true) }
        let excludedRoots = Set(priorityFolders + ["Library", "Applications"])
        var matches: [SearchHit] = []
        var folderIndex = 0
        var visited = 0
        // Breadth first gives files near the top of different folders a chance before large subtrees.
        while folderIndex < folders.count, visited < entryLimit, !cancelled() {
            let folder = folders[folderIndex]
            folderIndex += 1
            guard folder == home || (try? folder.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == false,
                  let entries = manager.enumerator(at: folder, includingPropertiesForKeys: Array(keys),
                                                   options: options) else { continue }
            for case let url as URL in entries {
                guard !cancelled() else { return [] }
                if visited >= entryLimit { break }
                visited += 1
                let name = url.lastPathComponent
                if folder == home, excludedRoots.contains(name) { continue }
                guard let values = try? url.resourceValues(forKeys: keys), values.isSymbolicLink != true else { continue }
                guard url.pathExtension.lowercased() != "app" else { continue }
                let directory = values.isDirectory == true && values.isPackage != true
                if directory { folders.append(url) }
                let matchesType = !directory && !matchingExtensions.isEmpty && matchingExtensions.contains(url.pathExtension.lowercased())
                if let rank = SearchHit.rank(of: name, query: query) ?? (matchesType ? Int.max / 2 : nil) {
                    let parent = folder == home ? "~" : "~" + folder.path.dropFirst(home.path.count)
                    matches.append(SearchHit(title: name, path: parent, symbol: directory ? "folder" : "doc",
                                             target: .file(url), rank: rank))
                }
            }
        }
        return Array(matches.sorted(by: SearchHit.precedes).prefix(max(0, resultLimit)))
    }
}
