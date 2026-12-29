import Foundation

enum PluginCapability: String, Codable, CaseIterable {
    case files, network, clipboard, notifications
}

struct PluginPermissionGrant: Codable, Hashable {
    let pluginID: String
    let capability: PluginCapability
}

struct PluginPermissionStore {
    struct Denial: Codable {
        let timestamp: Date
        let grant: PluginPermissionGrant
    }

    private struct State: Codable {
        var grants: Set<PluginPermissionGrant> = []
        var denials: [Denial] = []
    }

    private static let lock = NSLock()
    let file: URL
    var onError: (Error) -> Void = { NSLog("Plugin permissions: %@", $0.localizedDescription) }

    private func load() throws -> State {
        do { return try JSONDecoder().decode(State.self, from: Data(contentsOf: file)) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return State() }
    }

    private func save(_ state: State) throws {
        try PrivateSecretsFile.replace(JSONEncoder().encode(state), at: file)
    }

    func grant(pluginID: String, capability: PluginCapability) throws {
        guard !pluginID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        try Self.lock.withLock {
            var state = try load()
            state.grants.insert(.init(pluginID: pluginID, capability: capability))
            try save(state)
        }
    }

    func revoke(pluginID: String, capability: PluginCapability) throws {
        try Self.lock.withLock {
            var state = try load()
            state.grants.remove(.init(pluginID: pluginID, capability: capability))
            try save(state)
        }
    }

    func authorize(pluginID: String, capability: PluginCapability) -> Bool {
        do {
            return try Self.lock.withLock {
                var state = try load()
                let grant = PluginPermissionGrant(pluginID: pluginID, capability: capability)
                if state.grants.contains(grant) { return true }
                state.denials.append(.init(timestamp: Date(), grant: grant))
                try save(state)
                return false
            }
        } catch {
            onError(error)
            return false
        }
    }

    func denials() throws -> [Denial] { try Self.lock.withLock { try load().denials } }
}
