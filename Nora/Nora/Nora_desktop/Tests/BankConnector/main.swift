import Foundation
import CryptoKit

private struct Keys: SymmetricKeyProvider {
    let value = SymmetricKey(size: .bits256)
    func key(createIfMissing: Bool) throws -> SymmetricKey { value }
}

private final class Adapter: BankReadOnlyAdapter {
    let institution = BankInstitution(id: "test", name: "Test Bank", countryCode: "GB", sources: [.csv])
    let source = BankInstitution.Source.csv
    var calls = 0
    var revoked = false
    func accounts() -> [BankAccount] {
        calls += 1
        return [.init(id: "private-account", currency: "GBP", balance: 123.45)]
    }
    func transactions(for account: BankAccount) -> [BankTransaction] {
        [.init(id: "t", accountID: account.id, date: Date(), amount: -1, description: "private-merchant")]
    }
    func revokeAccess() { revoked = true }
}

func testVault() throws {
    let fm = FileManager.default
    let base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(at: base, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: base) }
    let notes = base.appendingPathComponent("notes")
    try Data([42]).write(to: notes)
    let adapter = Adapter()
    let catalog = BankCatalog(institutions: [adapter.institution])
    precondition(catalog.countries == ["GB"] && catalog.banks(in: "gb") == [adapter.institution])
    let keys = Keys()
    let vault = BankVaultStore(base: base, adapter: adapter, provider: keys)
    let dir = base.appendingPathComponent("BankVault")
    do { try vault.refresh(consent: false); fatalError() } catch BankVaultStore.Failure.consentRequired {}
    precondition(adapter.calls == 0 && !fm.fileExists(atPath: dir.path))
    try vault.refresh(consent: true)
    let snapshot = try vault.read()
    precondition(snapshot?.accounts.first?.balance == 123.45 && snapshot?.transactions.first?.amount == -1)
    let file = dir.appendingPathComponent("snapshot.enc")
    let attrs = try fm.attributesOfItem(atPath: dir.path)
    let fileAttrs = try fm.attributesOfItem(atPath: file.path)
    precondition(attrs[.posixPermissions] as? Int == 0o700 && fileAttrs[.posixPermissions] as? Int == 0o600)
    var bytes = try Data(contentsOf: file)
    precondition(bytes.range(of: Data("private-".utf8)) == nil)
    do { _ = try EncryptedLocalStore(provider: keys).decrypt(bytes); fatalError() }
    catch CryptoKitError.authenticationFailure {}
    let second = base.appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(at: second, withIntermediateDirectories: false)
    try fm.copyItem(at: dir, to: second.appendingPathComponent("BankVault"))
    let copied = BankVaultStore(base: second, adapter: adapter, provider: keys)
    do { _ = try copied.read(); fatalError() } catch CryptoKitError.authenticationFailure {}
    bytes[bytes.count - 1] ^= 1
    try bytes.write(to: file)
    do { _ = try vault.read(); fatalError() } catch CryptoKitError.authenticationFailure {}
    try vault.disconnect()
    let preserved = try Data(contentsOf: notes)
    precondition(adapter.revoked && !fm.fileExists(atPath: dir.path) && preserved == Data([42]))
    do { try vault.refresh(consent: true); fatalError() } catch BankVaultStore.Failure.disconnected {}
    try fm.createSymbolicLink(at: dir, withDestinationURL: base)
    let other = BankVaultStore(base: base, adapter: adapter, provider: keys)
    do { try other.refresh(consent: true); fatalError() } catch BankVaultStore.Failure.unsafePath {}
}
try testVault()
print("BankConnector OK")
