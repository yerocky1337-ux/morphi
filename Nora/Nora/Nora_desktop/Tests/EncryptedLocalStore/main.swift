import Foundation
import CryptoKit

func run() throws {
    func check(_ ok: Bool) { precondition(ok) }
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let file = root.appendingPathComponent("state")
    struct Keys: SymmetricKeyProvider {
        let value = SymmetricKey(size: .bits256)
        func key(createIfMissing: Bool) throws -> SymmetricKey { value }
    }
    let store = EncryptedLocalStore(provider: Keys())
    let plain = Data("заметка".utf8)
    let sealed = try store.encrypt(plain)
    precondition(sealed.prefix(8) == Data("NORAENC1".utf8) && sealed.count == plain.count + 36)
    try check(store.decrypt(sealed) == plain)
    try check(store.encrypt(plain) != sealed)
    precondition((try? EncryptedLocalStore(provider: Keys()).decrypt(sealed)) == nil)
    for index in [0, 8, 20, sealed.count - 1] {
        var bad = sealed
        bad[index] ^= 1
        precondition((try? store.decrypt(bad)) == nil)
    }
    let second = root.appendingPathComponent("nested/empty")
    try PrivateSecretsFile.replace(plain, at: file)
    try PrivateSecretsFile.replace(Data(), at: second)
    var count = 0
    let failing = LocalDataEncryptionMigrator(store: store) { _ in
        count += 1
        if count == 2 { throw CocoaError(.fileWriteUnknown) }
    }
    do {
        try failing.migrate(directories: [root], enabled: true)
        fatalError()
    } catch { precondition(count == 2) }
    try check(Data(contentsOf: file) == plain)
    try check(Data(contentsOf: second).isEmpty)
    let migrator = LocalDataEncryptionMigrator(store: store)
    for enabled in [true, true, false, false] {
        try migrator.migrate(directories: [root], enabled: enabled)
        for (url, expected) in [(file, plain), (second, Data())] {
            let data = try Data(contentsOf: url)
            check((enabled ? try store.decrypt(data) : data) == expected)
        }
    }
    let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
    precondition((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)
}

try run()
print("EncryptedLocalStore PASS")
