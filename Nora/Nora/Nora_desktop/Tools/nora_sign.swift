// Подпись обновлений Норы (Ed25519, CryptoKit).
//   nora_sign keygen <закрытый-ключ>   — создать ключ, напечатать открытый (base64)
//   nora_sign sign <закрытый-ключ> <файл> — напечатать подпись файла (base64)
//   nora_sign verify <Info.plist> <файл> <подпись> — проверить ключом приложения
import CryptoKit
import Foundation

let args = CommandLine.arguments
func fail(_ text: String) -> Never { FileHandle.standardError.write((text + "\n").data(using: .utf8)!); exit(1) }
guard args.count >= 3 else { fail("использование: nora_sign keygen <ключ> | sign <ключ> <файл>") }
let keyURL = URL(fileURLWithPath: args[2])
switch args[1] {
case "keygen":
    if FileManager.default.fileExists(atPath: keyURL.path) { fail("ключ уже есть: \(keyURL.path)") }
    let key = Curve25519.Signing.PrivateKey()
    try key.rawRepresentation.base64EncodedString().write(to: keyURL, atomically: true, encoding: .utf8)
    chmod(keyURL.path, 0o600)
    print(key.publicKey.rawRepresentation.base64EncodedString())
case "sign":
    guard args.count >= 4,
          let text = try? String(contentsOf: keyURL, encoding: .utf8),
          let raw = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines)),
          let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: raw),
          let data = try? Data(contentsOf: URL(fileURLWithPath: args[3]), options: .alwaysMapped) else { fail("нет ключа или файла") }
    print(try key.signature(for: data).base64EncodedString())
case "verify":
    guard args.count == 5,
          let info = try? Data(contentsOf: keyURL),
          let plist = try? PropertyListSerialization.propertyList(from: info, format: nil) as? [String: Any],
          let text = plist["NoraUpdateKey"] as? String, let raw = Data(base64Encoded: text),
          let key = try? Curve25519.Signing.PublicKey(rawRepresentation: raw),
          let signature = Data(base64Encoded: args[4]),
          let payload = try? Data(contentsOf: URL(fileURLWithPath: args[3]), options: .mappedIfSafe),
          key.isValidSignature(signature, for: payload) else { fail("Подпись не соответствует ключу обновлений приложения.") }
    print("Подпись Ed25519 проверена ключом приложения.")
case "public":
    guard let text = try? String(contentsOf: keyURL, encoding: .utf8),
          let raw = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines)),
          let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: raw) else { fail("нет ключа") }
    print(key.publicKey.rawRepresentation.base64EncodedString())
default:
    fail("неизвестная команда")
}
