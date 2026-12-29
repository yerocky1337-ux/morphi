import Foundation

@MainActor func testProfiles() throws {
    let fm = FileManager.default
    let base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(at: base, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: base) }
    let manager = try ProfileManager(base: base)
    let a = try manager.create(name: "../A")
    let b = try manager.create(name: "../A")
    let reopened = try ProfileManager(base: base)
    precondition(reopened.profiles == [a,b] && a.id != b.id && a.id.uuid.6 >> 4 == 4)
    try manager.switchProfile(to: a.id)
    var cache = "secret"
    var count = 0
    manager.onCacheClear { [weak manager] in
        precondition(manager?.active == nil)
        cache = ""
    }
    manager.onCacheClear { count += 1 }
    for area in ProfileManager.Area.allCases {
        let dir = try manager.directory(for: area)
        let parent = dir.deletingLastPathComponent()
        let attrs = try fm.attributesOfItem(atPath: parent.path)
        precondition(parent.lastPathComponent == a.id.uuidString && attrs[.posixPermissions] as? Int == 0o700)
        try Data(cache.utf8).write(to: dir.appendingPathComponent("test"))
    }
    try manager.switchProfile(to: a.id)
    do { try manager.switchProfile(to: UUID()); fatalError() } catch ProfileManager.Failure.invalidProfile {}
    precondition(count == 0 && manager.active == a)
    try manager.switchProfile(to: b.id)
    precondition(cache.isEmpty && count == 1)
    for area in ProfileManager.Area.allCases {
        let dir = try manager.directory(for: area)
        precondition(!fm.fileExists(atPath: dir.appendingPathComponent("test").path))
    }
    let dir = try manager.directory(for: .notes)
    try fm.removeItem(at: dir)
    try fm.createSymbolicLink(at: dir, withDestinationURL: base)
    do { _ = try manager.directory(for: .notes); fatalError() } catch ProfileManager.Failure.unsafeDirectory {}
}
try MainActor.assumeIsolated { try testProfiles() }
print("ProfileManager OK")
