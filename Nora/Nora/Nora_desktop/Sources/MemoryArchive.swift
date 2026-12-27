import Foundation

enum MemoryStore {
    static let key = "nora_memory_items"

    static func read(from defaults: UserDefaults) throws -> [MemoryItem]? {
        guard let stored = defaults.object(forKey: key) else { return nil }
        guard let data = stored as? Data else { throw CocoaError(.fileReadCorruptFile) }
        return try JSONDecoder().decode([MemoryItem].self, from: data)
    }

    @discardableResult
    static func write(_ items: [MemoryItem], to defaults: UserDefaults, recoveryDirectory: URL? = nil) throws -> URL? {
        let data = try JSONEncoder().encode(items)
        var backup: URL?
        do {
            _ = try read(from: defaults)
        } catch {
            guard let recoveryDirectory, let stored = defaults.object(forKey: key) else { throw error }
            let backupData = try PropertyListSerialization.data(fromPropertyList: ["memory": stored], format: .binary, options: 0)
            let file = recoveryDirectory.appendingPathComponent("Memory-\(UUID().uuidString).plist")
            try PrivateSecretsFile.replace(backupData, at: file)
            backup = file
        }
        defaults.set(data, forKey: key)
        return backup
    }
}

struct MemoryArchive: Codable {
    private static let currentVersion = 1
    let version: Int
    let items: [MemoryItem]

    init(items: [MemoryItem]) {
        version = Self.currentVersion
        self.items = items.filter { $0.category != MemoryCategory.skills.rawValue }
    }

    static func decode(_ data: Data) throws -> MemoryArchive {
        let archive = try JSONDecoder().decode(Self.self, from: data)
        guard archive.version == currentVersion,
              !archive.items.contains(where: { $0.category == MemoryCategory.skills.rawValue }) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return archive
    }

    struct ImportPlan {
        let duplicates: Int
        let additions: Int
        let result: [MemoryItem]
    }

    func plan(into existing: [MemoryItem], merge: Bool, reservedIDs: Set<String> = []) -> ImportPlan {
        var result = existing
        var duplicates = 0
        var byID = reservedIDs.union(existing.map(\.id))
        var byFact: [String: Int] = [:]
        for (offset, item) in result.enumerated() where byFact[Self.key(item)] == nil {
            byFact[Self.key(item)] = offset
        }
        for var item in items {
            let fact = Self.key(item)
            if let existingIndex = byFact[fact] {
                duplicates += 1
                if merge {
                    if item.isPinned { result[existingIndex].pinned = true }
                    continue
                }
            }
            while item.id.isEmpty || byID.contains(item.id) { item.id = UUID().uuidString }
            byID.insert(item.id)
            if byFact[fact] == nil { byFact[fact] = result.count }
            result.append(item)
        }
        return ImportPlan(duplicates: duplicates, additions: result.count - existing.count, result: result)
    }

    private static func key(_ item: MemoryItem) -> String {
        let text = item.text.precomposedStringWithCanonicalMapping.split(whereSeparator: \.isWhitespace)
            .joined(separator: " ").lowercased()
        return item.category + "\u{0}" + text
    }
}
