import Foundation
import CryptoKit

func check(_ value: Bool) { precondition(value) }
func rejects(_ body: () throws -> Void) {
    do { try body(); fatalError("accepted") } catch {}
}
let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
defer { try? FileManager.default.removeItem(at: root) }
let key = Curve25519.Signing.PrivateKey()
let pub = key.publicKey.rawRepresentation
let manager = PluginManager(root: root, trustedKeys: ["demo": pub])
let entry = Data("demo".utf8)
var m = PluginManifest(id: "demo", version: "1", entryPoint: "main.js",
                       requestedCapabilities: [.files], publicKeyBase64: pub.base64EncodedString(), signatureBase64: "")
m.signatureBase64 = try key.signature(for: PluginSignatureVerifier.payload(m, entry: entry)).base64EncodedString()
rejects { try manager.install(m, entry: entry + Data([1])) }
rejects { try PluginManager(root: root, trustedKeys: [:]).install(m, entry: entry) }
rejects { try manager.uninstall("../demo") }
try manager.install(m, entry: entry)
rejects { try manager.install(m, entry: entry) }
rejects {
    try manager.request("demo", capability: .files) { _ in
        try! manager.uninstall("demo")
        try! manager.install(m, entry: entry)
        return true
    }
}
try manager.setEnabled("demo", true)
try check(!manager.allows("demo", .files))
rejects { try manager.request("demo", capability: .network) { _ in true } }
try manager.request("demo", capability: .files) { _ in true }
try check(manager.allows("demo", .files))
try manager.setEnabled("demo", false)
try check(!manager.allows("demo", .files))
try manager.uninstall("demo")
try check(FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)
try manager.install(m, entry: entry)
try manager.setEnabled("demo", true)
try check(!manager.allows("demo", .files))
try manager.uninstall("demo")
print("PluginManager OK")
