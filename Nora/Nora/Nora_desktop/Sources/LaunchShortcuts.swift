import Foundation

struct LaunchShortcut: Codable, Equatable, Identifiable {
    struct Bookmark: Codable, Equatable {
        let data: Data
        let scoped: Bool

        init(file: URL) throws {
            if let scopedData = try? file.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess]) {
                data = scopedData
                scoped = true
            } else {
                data = try file.bookmarkData()
                scoped = false
            }
        }

        func resolve() throws -> (url: URL, stale: Bool) {
            var stale = false
            let options: URL.BookmarkResolutionOptions = scoped ? [.withSecurityScope, .withoutUI] : [.withoutUI]
            let url = try URL(resolvingBookmarkData: data, options: options, bookmarkDataIsStale: &stale)
            return (url, stale)
        }
    }

    enum Target: Codable, Equatable {
        case link(URL)
        case file(Bookmark)
    }

    var id = UUID()
    let name: String
    let target: Target
}

struct LaunchShortcuts: Codable {
    enum Validation: LocalizedError {
        case emptyName, longName, duplicateName, unknownID, invalidURL

        var errorDescription: String? {
            switch self {
            case .emptyName: return "Введите название ярлыка."
            case .longName: return "Название должно быть не длиннее 80 символов."
            case .duplicateName: return "Ярлык с таким названием уже существует."
            case .unknownID: return "Ярлык уже удалён."
            case .invalidURL: return "Введите полный адрес ссылки, например https://example.org."
            }
        }
    }

    static var fileURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Nora/launch-shortcuts.json")
    }

    private(set) var entries: [LaunchShortcut] = []

    static func key(_ text: String) -> String {
        text.precomposedStringWithCanonicalMapping.split(whereSeparator: \.isWhitespace)
            .joined(separator: " ").lowercased()
    }

    static func link(_ text: String) throws -> URL {
        let address = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: address), let scheme = url.scheme?.lowercased(),
              !["file", "javascript", "data"].contains(scheme),
              !(["http", "https"].contains(scheme) && url.host?.isEmpty != false) else { throw Validation.invalidURL }
        return url
    }

    mutating func save(id: UUID?, name: String, target: LaunchShortcut.Target) throws {
        let displayName = name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let key = Self.key(displayName)
        guard !key.isEmpty else { throw Validation.emptyName }
        guard displayName.count <= 80 else { throw Validation.longName }
        guard !entries.contains(where: { $0.id != id && Self.key($0.name) == key }) else { throw Validation.duplicateName }
        if let id {
            guard let index = entries.firstIndex(where: { $0.id == id }) else { throw Validation.unknownID }
            entries[index] = LaunchShortcut(id: id, name: displayName, target: target)
        } else {
            entries.append(LaunchShortcut(name: displayName, target: target))
        }
    }

    static func read(from url: URL = fileURL) throws -> LaunchShortcuts {
        do {
            return try JSONDecoder().decode(LaunchShortcuts.self, from: Data(contentsOf: url))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return LaunchShortcuts()
        }
    }

    func write(to url: URL = fileURL) throws {
        try PrivateSecretsFile.replace(JSONEncoder().encode(self), at: url)
    }

    mutating func remove(_ id: UUID) {
        entries.removeAll { $0.id == id }
    }
}
