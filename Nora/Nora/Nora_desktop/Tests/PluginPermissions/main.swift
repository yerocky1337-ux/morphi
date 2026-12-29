import Foundation

func run() throws {
    func check(_ ok: Bool) { precondition(ok) }
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let file = root.appendingPathComponent("state")
    var errors = 0
    let store = PluginPermissionStore(file: file) { _ in errors += 1 }
    let reader = PluginPermissionStore(file: file)
    for capability in PluginCapability.allCases {
        precondition(!reader.authorize(pluginID: "a", capability: capability))
        try store.grant(pluginID: "a", capability: capability)
        precondition(reader.authorize(pluginID: "a", capability: capability))
        precondition(!reader.authorize(pluginID: "b", capability: capability))
        try store.revoke(pluginID: "a", capability: capability)
        precondition(!reader.authorize(pluginID: "a", capability: capability))
    }
    try check(store.denials().count == 12)
    try PrivateSecretsFile.replace(Data("bad".utf8), at: file)
    precondition(!store.authorize(pluginID: "a", capability: .files) && errors == 1)
    let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
    precondition((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)
}

try run()
print("PluginPermissions PASS")
