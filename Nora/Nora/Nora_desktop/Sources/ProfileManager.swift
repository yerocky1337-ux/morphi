import Foundation

struct NoraProfile: Codable, Equatable, Sendable {
    let id: UUID
    let name: String
    let createdAt: Date

    fileprivate init(name: String) {
        id = UUID()
        self.name = name
        createdAt = Date()
    }
}

@MainActor
final class ProfileManager {
    enum Area: String, CaseIterable { case chats, notes, memory, settings }
    enum Failure: Error { case invalidName, invalidProfile, switching, unsafeDirectory }

    private let root: URL
    private var invalidators: [() -> Void] = []
    private var switching = false
    private(set) var profiles: [NoraProfile] = []
    private(set) var active: NoraProfile?

    // base is an existing, trusted application support directory.
    init(base: URL) throws {
        root = base.appendingPathComponent("Profiles", isDirectory: true)
        if !FileManager.default.fileExists(atPath: root.path) {
            try makeDirectory(root)
        }
        try checkDirectory(root)
        let index = root.appendingPathComponent("profiles.json")
        if FileManager.default.fileExists(atPath: index.path) {
            guard try FileManager.default.attributesOfItem(atPath: index.path)[.type] as? FileAttributeType == .typeRegular
            else { throw Failure.invalidProfile }
            profiles = try JSONDecoder().decode([NoraProfile].self, from: Data(contentsOf: index))
            guard Set(profiles.map(\.id)).count == profiles.count,
                  profiles.allSatisfy({ $0.id.uuid.6 >> 4 == 4 && $0.id.uuid.8 >> 6 == 2 })
            else { throw Failure.invalidProfile }
        }
    }

    private func makeDirectory(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
    }

    private func checkDirectory(_ url: URL) throws {
        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        guard attrs[.type] as? FileAttributeType == .typeDirectory,
              (attrs[.posixPermissions] as? NSNumber)?.intValue == 0o700 else {
            throw Failure.unsafeDirectory
        }
    }

    func create(name: String) throws -> NoraProfile {
        guard !switching else { throw Failure.switching }
        try checkDirectory(root)
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw Failure.invalidName }
        let profile = NoraProfile(name: trimmed)
        let folder = root.appendingPathComponent(profile.id.uuidString, isDirectory: true)
        try makeDirectory(folder)
        do {
            for area in Area.allCases {
                try makeDirectory(folder.appendingPathComponent(area.rawValue))
            }
            let next = profiles + [profile]
            try PrivateSecretsFile.replace(JSONEncoder().encode(next), at: root.appendingPathComponent("profiles.json"))
            profiles = next
            return profile
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }

    func onCacheClear(_ callback: @escaping () -> Void) {
        invalidators.append(callback)
    }

    private func checkedFolder(_ id: UUID) throws -> URL {
        try checkDirectory(root)
        let folder = root.appendingPathComponent(id.uuidString, isDirectory: true)
        try checkDirectory(folder)
        return folder
    }

    func switchProfile(to id: UUID) throws {
        guard !switching else { throw Failure.switching }
        guard let next = profiles.first(where: { $0.id == id }) else { throw Failure.invalidProfile }
        guard active != next else { return }
        _ = try checkedFolder(id)
        switching = true
        defer { switching = false }
        active = nil
        for clear in invalidators { clear() }
        active = next
    }

    func directory(for area: Area) throws -> URL {
        guard let active else { throw Failure.invalidProfile }
        let url = try checkedFolder(active.id).appendingPathComponent(area.rawValue, isDirectory: true)
        try checkDirectory(url)
        return url
    }
}
