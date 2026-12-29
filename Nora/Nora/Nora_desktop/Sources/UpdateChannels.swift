import Foundation

enum UpdateChannel: String, Codable, Sendable { case stable, beta }

/// SemVer precedence ignores build metadata. Numeric identifiers may exceed Int.
struct ChannelVersion: Comparable, Sendable {
    private let core: [String]
    private let prerelease: [String]
    var isPrerelease: Bool { !prerelease.isEmpty }

    init?(_ raw: String) {
        let parts = raw.split(separator: "+", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 1 || Self.identifiers(parts[1], build: true) != nil else { return nil }
        let version = parts[0].split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        core = version[0].components(separatedBy: ".")
        guard core.count == 3, core.allSatisfy({ Self.numeric($0) && Self.canonical($0) }) else { return nil }
        if version.count == 2 {
            guard let ids = Self.identifiers(version[1], build: false) else { return nil }
            prerelease = ids
        } else {
            prerelease = []
        }
    }

    private static func numeric(_ id: String) -> Bool {
        !id.isEmpty && id.utf8.allSatisfy { (48...57).contains($0) }
    }

    private static func canonical(_ id: String) -> Bool { id == "0" || !id.hasPrefix("0") }

    private static func identifiers(_ value: Substring, build: Bool) -> [String]? {
        let ids = value.components(separatedBy: ".")
        for id in ids {
            guard !id.isEmpty, id.utf8.allSatisfy({
                (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45
            }) else { return nil }
            if !build && numeric(id) && !canonical(id) { return nil }
        }
        return ids
    }

    private static func precedes(_ a: String, _ b: String) -> Bool {
        let x = numeric(a), y = numeric(b)
        if x != y { return x }
        if x && a.count != b.count { return a.count < b.count }
        return a < b
    }

    static func < (lhs: Self, rhs: Self) -> Bool {
        if lhs.core != rhs.core { return lhs.core.lexicographicallyPrecedes(rhs.core, by: precedes) }
        if lhs.isPrerelease != rhs.isPrerelease { return lhs.isPrerelease }
        return lhs.prerelease.lexicographicallyPrecedes(rhs.prerelease, by: precedes)
    }
}

struct UpdateChannelRouter {
    enum Failure: Error { case identicalFeeds, rejectedVersion }
    let channel: UpdateChannel
    let feedURL: URL
    private let rollbackManager: UpdateRollbackManager

    init(channel: UpdateChannel, stableFeed: URL, betaFeed: URL,
         rollbackManager: UpdateRollbackManager = .defaultManager()) throws {
        guard stableFeed != betaFeed else { throw Failure.identicalFeeds }
        self.channel = channel
        feedURL = channel == .stable ? stableFeed : betaFeed
        self.rollbackManager = rollbackManager
    }

    func accepts(_ candidate: ChannelVersion, current: ChannelVersion) -> Bool {
        candidate > current && (channel == .beta || !candidate.isPrerelease)
    }

    func prepareForUpdate(app: URL, current: String, candidate: String) throws -> UpdateSnapshot {
        guard let old = ChannelVersion(current), let new = ChannelVersion(candidate),
              accepts(new, current: old) else { throw Failure.rejectedVersion }
        return try rollbackManager.createSnapshot(of: app, version: current)
    }

    func rollback() throws -> UpdateSnapshot {
        try rollbackManager.rollback()
    }
}
