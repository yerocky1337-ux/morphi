import Foundation

func testChannels() throws {
    let ordered = ["1.0.0-1", "1.0.0-alpha", "1.0.0-beta", "1.0.0-beta.2",
                   "1.0.0-beta.10", "1.0.0-rc.1", "1.0.0", "1.0.10", "2.0.0", "10.0.0"]
    let versions = ordered.compactMap(ChannelVersion.init)
    precondition(versions.count == ordered.count)
    for (a,b) in zip(versions, versions.dropFirst()) { precondition(a < b) }
    precondition(ChannelVersion("1.0.0+build.02") == ChannelVersion("1.0.0"))
    for bad in ["", "01.0.0", "1.0", "1.0.0-", "1.0.0-beta.02", "1.0.0+a+b", "1.0.0-a..b"] {
        precondition(ChannelVersion(bad) == nil)
    }
    let fm = FileManager.default
    let base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at: base) }
    let app = base.appendingPathComponent("Nora.app")
    let file = app.appendingPathComponent("Contents/MacOS/NoraDesktop")
    try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data([1]).write(to: file)
    let manager = UpdateRollbackManager(rollbackRootURL: base.appendingPathComponent("rollback"))
    let a = base.appendingPathComponent("stable.json"), b = base.appendingPathComponent("beta.json")
    let stable = try UpdateChannelRouter(channel: .stable, stableFeed: a, betaFeed: b, rollbackManager: manager)
    let beta = try UpdateChannelRouter(channel: .beta, stableFeed: a, betaFeed: b, rollbackManager: manager)
    precondition(stable.feedURL == a && beta.feedURL == b)
    precondition(!stable.accepts(versions[3], current: versions[0]))
    precondition(stable.accepts(versions[6], current: versions[3]))
    precondition(!beta.accepts(versions[3], current: versions[6]))
    _ = try beta.prepareForUpdate(app: app, current: "0.9.9", candidate: ordered[3])
    try Data([2]).write(to: file)
    _ = try beta.rollback()
    let restored = try Data(contentsOf: file)
    precondition(restored == Data([1]))
}
try testChannels()
print("UpdateChannels OK")
