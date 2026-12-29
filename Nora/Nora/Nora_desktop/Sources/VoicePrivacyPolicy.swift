import Foundation
import Darwin

enum VoiceRecognitionMode: String, Codable {
    case onDeviceOnly, cloudWithConsent
}

struct VoicePrivacySettings: Codable {
    var mode: VoiceRecognitionMode = .onDeviceOnly
    var retentionDays = 7
    var cloudConsentAt: Date?

    func allowsCloud(at now: Date) -> Bool {
        guard mode == .cloudWithConsent, let consent = cloudConsentAt else { return false }
        return consent <= now
    }

    func explanation(locale: Locale = .current, now: Date = Date()) -> String {
        if locale.languageCode == "ru" {
            let route = allowsCloud(at: now) ? "С вашего согласия звук отправляется в облако для распознавания."
                : "Звук распознаётся только на устройстве."
            return "\(route) Срок хранения локальных записей в днях — \(retentionDays)."
        }
        let route = allowsCloud(at: now) ? "With your consent, audio is sent to the cloud for recognition."
            : "Audio is recognized only on this device."
        return "\(route) Local recordings are kept for \(retentionDays) days."
    }
}

/// Use a dedicated, flat recordings directory, separate from the settings file.
struct VoicePrivacyManager {
    let settingsFile: URL
    let recordings: URL
    var now: () -> Date = Date.init

    func settings() throws -> VoicePrivacySettings {
        do {
            let value = try JSONDecoder().decode(VoicePrivacySettings.self, from: Data(contentsOf: settingsFile))
            guard value.retentionDays >= 0 else { throw CocoaError(.fileReadCorruptFile) }
            return value
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return VoicePrivacySettings()
        }
    }

    func configure(mode: VoiceRecognitionMode, retentionDays: Int, consent: () -> Bool) throws {
        guard retentionDays >= 0 else { throw CocoaError(.fileWriteUnknown) }
        let cloud = mode == .cloudWithConsent && consent()
        let value = VoicePrivacySettings(mode: cloud ? .cloudWithConsent : .onDeviceOnly,
                                         retentionDays: retentionDays, cloudConsentAt: cloud ? now() : nil)
        try PrivateSecretsFile.replace(JSONEncoder().encode(value), at: settingsFile)
        try purgeExpired()
    }

    func recognize<T>(onDevice: () throws -> T, cloud: () throws -> T) throws -> T {
        try purgeExpired()
        if try settings().allowsCloud(at: now()) { return try cloud() }
        return try onDevice()
    }

    func purgeExpired() throws {
        let cutoff = try now().addingTimeInterval(-Double(settings().retentionDays) * 86400)
        try remove { $0 <= cutoff }
    }

    func deleteAll() throws { try remove { _ in true } }

    private func remove(where matches: (Date) -> Bool) throws {
        guard recordings.isFileURL, recordings.standardizedFileURL.path != "/",
              recordings.resolvingSymlinksInPath().path != settingsFile.deletingLastPathComponent().resolvingSymlinksInPath().path
        else { throw CocoaError(.fileWriteNoPermission) }
        let manager = FileManager.default
        let attrs: [FileAttributeKey: Any]
        do { attrs = try manager.attributesOfItem(atPath: recordings.path) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return }
        guard attrs[.type] as? FileAttributeType == .typeDirectory else { throw CocoaError(.fileReadNoPermission) }
        for file in try manager.contentsOfDirectory(at: recordings, includingPropertiesForKeys: nil) {
            let info = try manager.attributesOfItem(atPath: file.path)
            guard info[.type] as? FileAttributeType == .typeRegular,
                  let date = info[.modificationDate] as? Date, matches(date) else { continue }
            guard unlink(file.path) == 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        }
    }
}
