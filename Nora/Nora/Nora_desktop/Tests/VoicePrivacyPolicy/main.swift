import Foundation

func run() throws {
    func check(_ ok: Bool) { precondition(ok) }
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let file = root.appendingPathComponent("state")
    let folder = root.appendingPathComponent("audio")
    let manager = VoicePrivacyManager(settingsFile: file, recordings: folder)
    func route() throws -> String {
        try manager.recognize(onDevice: { "local" }, cloud: { "cloud" })
    }
    try check(route() == "local")
    try manager.configure(mode: .cloudWithConsent, retentionDays: 1) { false }
    try check(route() == "local")
    try manager.configure(mode: .cloudWithConsent, retentionDays: 1) { true }
    try check(manager.settings().explanation(locale: Locale(identifier: "ru")).contains("облако"))
    let old = folder.appendingPathComponent("old.wav")
    let recent = folder.appendingPathComponent("recent.wav")
    for url in [old, recent] { try PrivateSecretsFile.replace(Data(), at: url) }
    try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-172800)], ofItemAtPath: old.path)
    try check(route() == "cloud")
    precondition(!FileManager.default.fileExists(atPath: old.path))
    precondition(FileManager.default.fileExists(atPath: recent.path))
    try manager.configure(mode: .onDeviceOnly, retentionDays: 1) { fatalError() }
    try check(manager.settings().cloudConsentAt == nil)
    try check(route() == "local")
    try manager.deleteAll()
    precondition(!FileManager.default.fileExists(atPath: recent.path))
    precondition(!VoicePrivacySettings(mode: .cloudWithConsent).allowsCloud(at: Date()))
    let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
    precondition((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)
}

try run()
print("VoicePrivacyPolicy PASS")
