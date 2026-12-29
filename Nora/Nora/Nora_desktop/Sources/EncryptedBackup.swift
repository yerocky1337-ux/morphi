import CommonCrypto
import CryptoKit
import Foundation

// MARK: - S7: Encrypted Settings & Backup Archive (PBKDF2-SHA256 + AES-256-GCM)

enum EncryptedBackupError: Error, Equatable {
    case emptyPassphrase
    case invalidHeader
    case keyDerivationFailed
    case decryptionFailed
    case invalidPayload
}

enum EncryptedBackup {
    static let magic = Data("NORABAK1".utf8)
    static let saltLength = 16
    static let nonceLength = 12
    static let tagLength = 16
    static let defaultIterations: UInt32 = 100_000

    /// Returns true if data starts with the `NORABAK1` encrypted envelope header.
    static func isEncrypted(_ data: Data) -> Bool {
        data.count >= magic.count && data.prefix(magic.count) == magic
    }

    static func seal(_ plaintext: Data, passphrase: String, iterations: UInt32 = defaultIterations) throws -> Data {
        guard !passphrase.isEmpty else { throw EncryptedBackupError.emptyPassphrase }
        let salt = try randomBytes(count: saltLength)
        let key = try deriveKey(passphrase: passphrase, salt: salt, iterations: iterations)
        let nonce = AES.GCM.Nonce()
        let sealed = try AES.GCM.seal(plaintext, using: key, nonce: nonce, authenticating: magic)

        var out = Data()
        out.reserveCapacity(magic.count + 4 + saltLength + nonceLength + sealed.ciphertext.count + tagLength)
        out.append(magic)
        var iterBE = iterations.bigEndian
        withUnsafeBytes(of: &iterBE) { out.append(contentsOf: $0) }
        out.append(salt)
        out.append(Data(nonce))
        out.append(sealed.ciphertext)
        out.append(sealed.tag)
        return out
    }

    static func open(_ envelope: Data, passphrase: String) throws -> Data {
        guard !passphrase.isEmpty else { throw EncryptedBackupError.emptyPassphrase }
        let headerSize = magic.count + 4 + saltLength + nonceLength + tagLength
        guard envelope.count >= headerSize, envelope.prefix(magic.count) == magic else {
            throw EncryptedBackupError.invalidHeader
        }

        var cursor = magic.count
        let iterSlice = envelope.subdata(in: cursor..<(cursor + 4))
        let iterations = iterSlice.withUnsafeBytes { $0.load(as: UInt32.self).bigEndian }
        guard iterations >= 1_000 else { throw EncryptedBackupError.invalidHeader }
        cursor += 4

        let salt = envelope.subdata(in: cursor..<(cursor + saltLength))
        cursor += saltLength

        let nonceData = envelope.subdata(in: cursor..<(cursor + nonceLength))
        cursor += nonceLength

        let tagStart = envelope.count - tagLength
        guard tagStart >= cursor else { throw EncryptedBackupError.invalidHeader }
        let ciphertext = envelope.subdata(in: cursor..<tagStart)
        let tag = envelope.subdata(in: tagStart..<envelope.count)

        let key = try deriveKey(passphrase: passphrase, salt: salt, iterations: iterations)
        do {
            let nonce = try AES.GCM.Nonce(data: nonceData)
            let box = try AES.GCM.SealedBox(nonce: nonce, ciphertext: ciphertext, tag: tag)
            return try AES.GCM.open(box, using: key, authenticating: magic)
        } catch {
            throw EncryptedBackupError.decryptionFailed
        }
    }

    /// Reads either an encrypted backup or a legacy plaintext backup for smooth migration.
    static func openOrLegacyPlaintext(_ data: Data, passphrase: String?) throws -> (plaintext: Data, wasEncrypted: Bool) {
        if isEncrypted(data) {
            guard let passphrase, !passphrase.isEmpty else {
                throw EncryptedBackupError.emptyPassphrase
            }
            return (try open(data, passphrase: passphrase), true)
        }
        return (data, false)
    }

    private static func deriveKey(passphrase: String, salt: Data, iterations: UInt32) throws -> SymmetricKey {
        let passwordData = Data(passphrase.utf8)
        var derived = Data(count: 32)
        let status = derived.withUnsafeMutableBytes { derivedPtr in
            salt.withUnsafeBytes { saltPtr in
                passwordData.withUnsafeBytes { passPtr in
                    CCKeyDerivationPBKDF(
                        CCPBKDFAlgorithm(kCCPBKDF2),
                        passPtr.bindMemory(to: Int8.self).baseAddress,
                        passwordData.count,
                        saltPtr.bindMemory(to: UInt8.self).baseAddress,
                        salt.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                        iterations,
                        derivedPtr.bindMemory(to: UInt8.self).baseAddress,
                        32
                    )
                }
            }
        }
        guard status == kCCSuccess else { throw EncryptedBackupError.keyDerivationFailed }
        return SymmetricKey(data: derived)
    }

    private static func randomBytes(count: Int) throws -> Data {
        var bytes = Data(count: count)
        let status = bytes.withUnsafeMutableBytes { ptr in
            SecRandomCopyBytes(kSecRandomDefault, count, ptr.baseAddress!)
        }
        guard status == errSecSuccess else { throw EncryptedBackupError.keyDerivationFailed }
        return bytes
    }
}
