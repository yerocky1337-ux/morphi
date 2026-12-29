import Foundation
import CryptoKit

struct BankInstitution: Codable, Equatable, Sendable {
    enum Source: String, Codable, Sendable { case openBanking, ofx, csv }
    let id: String
    let name: String
    let countryCode: String
    let sources: [Source]
}

struct BankCatalog {
    let institutions: [BankInstitution]
    var countries: [String] { Set(institutions.map { $0.countryCode.uppercased() }).sorted() }

    func banks(in countryCode: String) -> [BankInstitution] {
        institutions.filter { $0.countryCode.uppercased() == countryCode.uppercased() }
    }
}

struct BankAccount: Codable, Equatable, Sendable {
    let id: String
    let currency: String
    let balance: Decimal
}

struct BankTransaction: Codable, Equatable, Sendable {
    let id: String
    let accountID: String
    let date: Date
    let amount: Decimal
    let description: String
}

protocol BankReadOnlyAdapter {
    var institution: BankInstitution { get }
    var source: BankInstitution.Source { get }
    func accounts() throws -> [BankAccount]
    func transactions(for account: BankAccount) throws -> [BankTransaction]
    // File importers have no remote grant. Online implementations must revoke it.
    func revokeAccess() throws
}

final class BankVaultStore {
    struct Snapshot: Codable, Equatable {
        let institution: BankInstitution
        let source: BankInstitution.Source
        let accounts: [BankAccount]
        let transactions: [BankTransaction]
    }

    enum Failure: Error { case consentRequired, invalidSource, invalidAccount, unsafePath, disconnected }

    private struct VaultKey: SymmetricKeyProvider {
        let master: SymmetricKeyProvider
        let scope: Data
        func key(createIfMissing: Bool) throws -> SymmetricKey {
            let input = try master.key(createIfMissing: createIfMissing)
            guard input.bitCount == 256 else { throw CryptoKitError.incorrectKeySize }
            return HKDF<SHA256>.deriveKey(inputKeyMaterial: input, salt: scope,
                                          info: Data("NoraDesktop.BankVault.v1".utf8), outputByteCount: 32)
        }
    }

    private let directory: URL
    private let store: EncryptedLocalStore
    private let adapter: BankReadOnlyAdapter
    private let lock = NSLock()
    private var disconnected = false
    private var file: URL { directory.appendingPathComponent("snapshot.enc") }

    // One active adapter per trusted, profile-specific base. Do not include
    // BankVault in the general data migration or any calendar/search index.
    init(base: URL, adapter: BankReadOnlyAdapter,
         provider: SymmetricKeyProvider = EncryptedLocalStore.Keychain()) {
        directory = base.appendingPathComponent("BankVault", isDirectory: true)
        let scope = Data(base.standardizedFileURL.lastPathComponent.utf8)
        store = EncryptedLocalStore(provider: VaultKey(master: provider, scope: scope))
        self.adapter = adapter
    }

    private func checkDirectory(create: Bool) throws -> Bool {
        let fm = FileManager.default
        do {
            let attrs = try fm.attributesOfItem(atPath: directory.path)
            guard attrs[.type] as? FileAttributeType == .typeDirectory,
                  attrs[.posixPermissions] as? Int == 0o700 else { throw Failure.unsafePath }
        } catch CocoaError.fileReadNoSuchFile {
            guard create else { return false }
            try fm.createDirectory(at: directory, withIntermediateDirectories: false,
                                   attributes: [.posixPermissions: 0o700])
        }
        return true
    }

    func refresh(consent: Bool) throws {
        guard consent else { throw Failure.consentRequired }
        lock.lock()
        defer { lock.unlock() }
        guard !disconnected else { throw Failure.disconnected }
        let bank = adapter.institution
        let source = adapter.source
        guard bank.sources.contains(source) else { throw Failure.invalidSource }
        let accounts = try adapter.accounts()
        guard Set(accounts.map(\.id)).count == accounts.count else { throw Failure.invalidAccount }
        var entries: [BankTransaction] = []
        for account in accounts {
            let rows = try adapter.transactions(for: account)
            guard rows.allSatisfy({ $0.accountID == account.id }) else { throw Failure.invalidAccount }
            entries += rows
        }
        let snapshot = Snapshot(institution: bank, source: source, accounts: accounts, transactions: entries)
        let encrypted = try store.encrypt(JSONEncoder().encode(snapshot))
        _ = try checkDirectory(create: true)
        try PrivateSecretsFile.replace(encrypted, at: file)
    }

    func read() throws -> Snapshot? {
        lock.lock()
        defer { lock.unlock() }
        guard !disconnected, try checkDirectory(create: false) else { return nil }
        let attrs = try FileManager.default.attributesOfItem(atPath: file.path)
        guard attrs[.type] as? FileAttributeType == .typeRegular,
              attrs[.referenceCount] as? Int == 1 else { throw Failure.unsafePath }
        let data = try store.decrypt(Data(contentsOf: file))
        let snapshot = try JSONDecoder().decode(Snapshot.self, from: data)
        guard snapshot.institution == adapter.institution, snapshot.source == adapter.source
        else { throw Failure.invalidSource }
        return snapshot
    }

    func disconnect() throws {
        lock.lock()
        defer { lock.unlock() }
        disconnected = true
        if try checkDirectory(create: false) {
            try FileManager.default.removeItem(at: directory)
        }
        try adapter.revokeAccess()
    }
}
