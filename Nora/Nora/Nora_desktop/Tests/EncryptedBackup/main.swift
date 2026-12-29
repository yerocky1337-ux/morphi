import Foundation

func check(_ condition: Bool, _ message: String) {
    precondition(condition, "FAIL: \(message)")
}

let payload = Data(#"{"theme":"pistachio","notes":42}"#.utf8)
let passphrase = "test-trusted-mac-passphrase-2026"

// 1. Seal & open round-trip.
let sealed = try EncryptedBackup.seal(payload, passphrase: passphrase, iterations: 10_000)
check(EncryptedBackup.isEncrypted(sealed), "Sealed archive must have NORABAK1 header")
check(sealed != payload, "Sealed archive must not match plaintext")

let opened = try EncryptedBackup.open(sealed, passphrase: passphrase)
check(opened == payload, "Decrypted payload mismatch")

// 2. Wrong passphrase fails.
do {
    _ = try EncryptedBackup.open(sealed, passphrase: "wrong-passphrase")
    check(false, "Wrong passphrase must fail")
} catch EncryptedBackupError.decryptionFailed {
    // expected
}

// 3. Tamper detection fails.
var tampered = sealed
tampered[tampered.count - 1] ^= 0xFF
do {
    _ = try EncryptedBackup.open(tampered, passphrase: passphrase)
    check(false, "Tampered ciphertext must fail")
} catch EncryptedBackupError.decryptionFailed {
    // expected
}

// 4. Legacy plaintext detection.
let legacy = try EncryptedBackup.openOrLegacyPlaintext(payload, passphrase: nil)
check(!legacy.wasEncrypted && legacy.plaintext == payload, "Legacy plaintext should pass through")

let migrated = try EncryptedBackup.openOrLegacyPlaintext(sealed, passphrase: passphrase)
check(migrated.wasEncrypted && migrated.plaintext == payload, "Encrypted data should decrypt")

print("PASS: EncryptedBackup tests passed")
