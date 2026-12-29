import Foundation
import CryptoKit
import Security

protocol SymmetricKeyProvider {
    func key(createIfMissing: Bool) throws -> SymmetricKey
}

struct EncryptedLocalStore {
    struct Keychain: SymmetricKeyProvider {
        func key(createIfMissing: Bool) throws -> SymmetricKey {
            let item: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: "NoraDesktop.LocalData",
                kSecAttrAccount as String: "NORAENC1"
            ]
            var query = item
            query[kSecReturnData as String] = true
            var result: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &result)
            if status == errSecItemNotFound && createIfMissing {
                let key = SymmetricKey(size: .bits256)
                var entry = item
                entry[kSecValueData as String] = key.withUnsafeBytes { Data($0) }
                entry[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
                let added = SecItemAdd(entry as CFDictionary, nil)
                if added == errSecDuplicateItem { return try self.key(createIfMissing: false) }
                guard added == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(added)) }
                return key
            }
            guard status == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
            guard let bytes = result as? Data, bytes.count == 32 else { throw CryptoKitError.incorrectKeySize }
            return SymmetricKey(data: bytes)
        }
    }

    static let header = Data("NORAENC1".utf8)
    let provider: SymmetricKeyProvider

    init(provider: SymmetricKeyProvider = Keychain()) { self.provider = provider }

    private func key(create: Bool) throws -> SymmetricKey {
        let key = try provider.key(createIfMissing: create)
        guard key.bitCount == 256 else { throw CryptoKitError.incorrectKeySize }
        return key
    }

    func encrypt(_ data: Data) throws -> Data {
        let box = try AES.GCM.seal(data, using: key(create: true), authenticating: Self.header)
        guard let combined = box.combined else { throw CocoaError(.fileWriteUnknown) }
        return Self.header + combined
    }

    func decrypt(_ data: Data) throws -> Data {
        guard data.starts(with: Self.header) else { throw CocoaError(.fileReadCorruptFile) }
        let box = try AES.GCM.SealedBox(combined: data.dropFirst(Self.header.count))
        return try AES.GCM.open(box, using: key(create: false), authenticating: Self.header)
    }
}

/// Requires exclusive access to dedicated data trees. Originals stay in RAM until commit.
struct LocalDataEncryptionMigrator {
    let store: EncryptedLocalStore
    var beforeReplace: (URL) throws -> Void = { _ in }

    struct RollbackFailure: Error {
        let cause: Error
        let unrestored: [URL]
    }

    func migrate(directories: [URL], enabled: Bool) throws {
        var originals: [(URL, Data)] = []
        do {
            for directory in directories {
                try visit(directory, enabled: enabled, originals: &originals)
            }
        } catch {
            var failed: [URL] = []
            for (file, bytes) in originals.reversed() {
                do { try PrivateSecretsFile.replace(bytes, at: file) }
                catch { failed.append(file) }
            }
            if !failed.isEmpty { throw RollbackFailure(cause: error, unrestored: failed) }
            throw error
        }
    }

    private func visit(_ url: URL, enabled: Bool, originals: inout [(URL, Data)]) throws {
        guard url.isFileURL else { throw CocoaError(.fileReadUnsupportedScheme) }
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        switch attributes[.type] as? FileAttributeType {
        case .typeDirectory:
            for child in try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil) {
                try visit(child, enabled: enabled, originals: &originals)
            }
        case .typeRegular:
            guard (attributes[.referenceCount] as? NSNumber)?.intValue == 1 else {
                throw CocoaError(.fileWriteNoPermission)
            }
            let old = try Data(contentsOf: url)
            let next: Data
            if old.starts(with: EncryptedLocalStore.header) {
                let plain = try store.decrypt(old)
                if enabled { return }
                next = plain
            } else {
                guard enabled else { return }
                next = try store.encrypt(old)
                guard try store.decrypt(next) == old else { throw CocoaError(.fileReadCorruptFile) }
            }
            try beforeReplace(url)
            guard try Data(contentsOf: url) == old else { throw CocoaError(.fileWriteUnknown) }
            try PrivateSecretsFile.replace(next, at: url)
            originals.append((url, old))
        default:
            throw CocoaError(.fileReadNoPermission)
        }
    }
}
