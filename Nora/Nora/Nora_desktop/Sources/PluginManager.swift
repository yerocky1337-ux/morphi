import Foundation
import CryptoKit

struct PluginManifest: Codable {
    let id: String
    let version: String
    let entryPoint: String
    let requestedCapabilities: [PluginCapability]
    let publicKeyBase64: String
    var signatureBase64: String
}

enum PluginSignatureVerifier {
    static func payload(_ manifest: PluginManifest, entry: Data) throws -> Data {
        var unsigned = manifest
        unsigned.signatureBase64 = ""
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(unsigned) + Data([0]) + entry
    }

    static func verify(_ manifest: PluginManifest, entry: Data, trustedKey: Data) throws -> Bool {
        guard manifest.publicKeyBase64 == trustedKey.base64EncodedString(),
              let signature = Data(base64Encoded: manifest.signatureBase64) else { return false }
        let key = try Curve25519.Signing.PublicKey(rawRepresentation: trustedKey)
        return try key.isValidSignature(signature, for: payload(manifest, entry: entry))
    }
}

// Host-only broker. Entry bytes are inert and never executed in the host process.
struct PluginSandboxPolicy {
    let manifest: PluginManifest
    let enabled: Bool
    let permissions: PluginPermissionStore

    func allows(_ capability: PluginCapability) -> Bool {
        enabled && manifest.requestedCapabilities.contains(capability)
            && permissions.authorize(pluginID: manifest.id, capability: capability)
    }
}

final class PluginManager {
    enum Failure: Error { case invalid, alreadyInstalled, undeclared }
    private struct Package: Codable {
        let installationID: UUID
        let manifest: PluginManifest
        let entry: Data
        var enabled = false
    }

    private let root: URL
    private let trustedKeys: [String: Data]

    init(root: URL, trustedKeys: [String: Data]) {
        self.root = root
        self.trustedKeys = trustedKeys
    }

    private func validName(_ name: String) -> Bool {
        !name.isEmpty && name.utf8.count <= 128 && !name.hasPrefix(".")
            && !name.contains("..") && name.utf8.allSatisfy {
                (97...122).contains($0) || (48...57).contains($0) || [45, 46, 95].contains($0)
            }
    }

    private func directory(_ id: String) throws -> URL {
        guard validName(id) else { throw Failure.invalid }
        let dir = root.appendingPathComponent(id + ".noraplugin", isDirectory: true)
        if (try? FileManager.default.destinationOfSymbolicLink(atPath: dir.path)) != nil {
            throw Failure.invalid
        }
        return dir
    }

    private func validate(_ package: Package) throws {
        let m = package.manifest
        guard validName(m.entryPoint), !m.version.isEmpty, !package.entry.isEmpty,
              let key = trustedKeys[m.id],
              try PluginSignatureVerifier.verify(m, entry: package.entry, trustedKey: key)
        else { throw Failure.invalid }
    }

    private func load(_ id: String) throws -> Package {
        let url = try directory(id).appendingPathComponent("package.json")
        let package = try JSONDecoder().decode(Package.self, from: Data(contentsOf: url))
        guard package.manifest.id == id else { throw Failure.invalid }
        try validate(package)
        return package
    }

    private func save(_ package: Package) throws {
        let url = try directory(package.manifest.id).appendingPathComponent("package.json")
        try PrivateSecretsFile.replace(JSONEncoder().encode(package), at: url)
    }

    private func store(_ id: String) throws -> PluginPermissionStore {
        try PluginPermissionStore(file: directory(id).appendingPathComponent("permissions.json"))
    }

    func install(_ manifest: PluginManifest, entry: Data) throws {
        let dir = try directory(manifest.id)
        let package = Package(installationID: UUID(), manifest: manifest, entry: entry)
        try validate(package)
        let fm = FileManager.default
        guard !fm.fileExists(atPath: dir.path) else { throw Failure.alreadyInstalled }
        try fm.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try fm.createDirectory(at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        do { try save(package) }
        catch {
            try? fm.removeItem(at: dir)
            throw error
        }
    }

    func request(_ id: String, capability: PluginCapability, approve: (PluginManifest) -> Bool) throws {
        let package = try load(id)
        guard package.manifest.requestedCapabilities.contains(capability) else { throw Failure.undeclared }
        let approved = approve(package.manifest)
        guard try load(id).installationID == package.installationID else { throw Failure.invalid }
        if approved {
            try store(id).grant(pluginID: id, capability: capability)
        } else {
            try store(id).revoke(pluginID: id, capability: capability)
        }
    }

    func setEnabled(_ id: String, _ enabled: Bool) throws {
        var package = try load(id)
        package.enabled = enabled
        try save(package)
    }

    func allows(_ id: String, _ capability: PluginCapability) throws -> Bool {
        let package = try load(id)
        return try PluginSandboxPolicy(manifest: package.manifest, enabled: package.enabled,
                                       permissions: store(id)).allows(capability)
    }

    func uninstall(_ id: String) throws {
        let dir = try directory(id)
        guard FileManager.default.fileExists(atPath: dir.appendingPathComponent("package.json").path)
        else { throw Failure.invalid }
        try FileManager.default.removeItem(at: dir)
    }
}
