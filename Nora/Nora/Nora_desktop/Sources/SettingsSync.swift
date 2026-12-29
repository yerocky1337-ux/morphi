import AppKit

// Connect the redacting store in the application, keeping the standalone report independent.
extension DiagnosticLogStore: SafeDiagnostics.LogExporter {}

// MARK: - Сохранение и синхронизация настроек

/// Копия всех настроек Норы в файле — чтобы они пережили обновление, переустановку
/// и переезд на другой Mac. Копия лежит в «Application Support/Nora», а с включённой
/// синхронизацией — ещё и в iCloud Drive, откуда её подхватит Нора на другом Mac.
/// Ключ Claude сюда не попадает: он хранится только в связке ключей.
enum SettingsSync {

    private static let prefix = "nora_"
    /// Метка «эта установка уже видела свои настройки» — по ней понимаем, что настройки пропали.
    private static let markerKey = "nora_settings_marker"
    private static let lastSavedKey = "nora_settings_saved_at"
    private static let syncKey = "nora_icloud_sync"
    /// Не сохраняем то, что относится к самой копии.
    private static let skipped: Set<String> = [markerKey, lastSavedKey]

    static var localURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Nora/settings.plist")
    }

    /// Папка iCloud Drive, если он включён на этом Mac.
    static var iCloudFolder: URL? {
        let drive = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs")
        return FileManager.default.fileExists(atPath: drive.path) ? drive.appendingPathComponent("Nora") : nil
    }

    static var iCloudURL: URL? { iCloudFolder?.appendingPathComponent("settings.plist") }

    static var syncEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: syncKey) }
        set {
            UserDefaults.standard.set(newValue, forKey: syncKey)
            if newValue { save() }
        }
    }

    static var lastSaved: Date? { UserDefaults.standard.object(forKey: lastSavedKey) as? Date }

    /// Все настройки Норы из UserDefaults.
    static func currentSettings() -> [String: Any] {
        var settings = UserDefaults.standard.dictionaryRepresentation()
            .filter { $0.key.hasPrefix(prefix) && !skipped.contains($0.key) }
        if let data = try? Data(contentsOf: NoteLibrary.storageURL) { settings["nora_note_library_backup"] = data }
        return settings
    }

    // MARK: Сохранение

    private static var saveTimer: Timer?
    private static var restoring = false
    private static var observer: NSObjectProtocol?
    private static var lastSnapshot: NSDictionary?

    /// Запуск: вернуть настройки, если они пропали, затем следить за изменениями.
    static func startAtLaunch() {
        restoreIfLost()
        // Любое изменение настроек — сохраняем через несколько секунд, разом.
        observer = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification,
                                                          object: nil, queue: .main) { _ in
            // Сохраняем, только если сами настройки поменялись: запись отметок о копии
            // тоже шлёт это уведомление, и без проверки копия писалась бы по кругу.
            guard !restoring, !(lastSnapshot?.isEqual(to: currentSettings()) ?? false) else { return }
            saveTimer?.invalidate()
            saveTimer = Timer.scheduledTimer(withTimeInterval: 4, repeats: false) { _ in save() }
        }
        save()
    }

    /// Пишет копию настроек. Возвращает число сохранённых параметров.
    @discardableResult
    static func save(to url: URL? = nil) -> Int {
        let settings = currentSettings()
        guard !settings.isEmpty else { return 0 }
        if url == nil { lastSnapshot = settings as NSDictionary }
        let now = Date()
        guard let data = try? backupData(settings, savedAt: now) else { return 0 }
        var targets = url.map { [$0] } ?? [localURL]
        if url == nil, syncEnabled, let cloud = iCloudURL { targets.append(cloud) }
        var written = 0
        for target in targets {
            if (try? PrivateSecretsFile.replace(data, at: target)) != nil { written += 1 }
        }
        guard written > 0 else { return 0 }
        if url == nil {
            restoring = true
            UserDefaults.standard.set(now, forKey: lastSavedKey)
            UserDefaults.standard.set(true, forKey: markerKey)
            restoring = false
        }
        return settings.count
    }

    private static func backupData(_ settings: [String: Any], savedAt now: Date) throws -> Data {
        let payload: [String: Any] = [
            "savedAt": now,
            "host": Host.current().localizedName ?? "Mac",
            "version": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
            "settings": settings,
        ]
        return try PropertyListSerialization.data(fromPropertyList: payload, format: .binary, options: 0)
    }

    @discardableResult
    static func saveEncrypted(to url: URL, passphrase: String) throws -> Int {
        let settings = currentSettings()
        guard !settings.isEmpty else { return 0 }
        let plaintext = try backupData(settings, savedAt: Date())
        try PrivateSecretsFile.replace(EncryptedBackup.seal(plaintext, passphrase: passphrase), at: url)
        return settings.count
    }

    // MARK: Восстановление

    struct Backup {
        let savedAt: Date
        let host: String
        let version: String
        let settings: [String: Any]
    }

    static func read(_ url: URL) -> Backup? {
        try? read(url, passphrase: nil)
    }

    static func read(_ url: URL, passphrase: String?) throws -> Backup {
        let data = try EncryptedBackup.openOrLegacyPlaintext(Data(contentsOf: url), passphrase: passphrase).plaintext
        guard let plist = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let settings = plist["settings"] as? [String: Any] else { throw CocoaError(.fileReadCorruptFile) }
        return Backup(savedAt: plist["savedAt"] as? Date ?? .distantPast,
                      host: plist["host"] as? String ?? "",
                      version: plist["version"] as? String ?? "",
                      settings: settings)
    }

    /// Применяет копию. Возвращает число восстановленных параметров.
    @discardableResult
    static func apply(_ backup: Backup) -> Int {
        restoring = true
        defer { restoring = false }
        var count = 0
        for (key, value) in backup.settings where key.hasPrefix(prefix) && !skipped.contains(key) {
            if key == "nora_note_library_backup" {
                guard let data = value as? Data, let library = try? JSONDecoder().decode(NoteLibrary.self, from: data),
                      (try? library.write(to: NoteLibrary.storageURL)) != nil else { continue }
            } else { UserDefaults.standard.set(value, forKey: key) }
            count += 1
        }
        UserDefaults.standard.set(true, forKey: markerKey)
        return count
    }

    /// Настройки пропали (новая установка, чистый Mac, сбой) — тихо возвращаем последнюю копию.
    /// Копию из iCloud берём, если она свежее своей.
    private static func restoreIfLost() {
        guard UserDefaults.standard.object(forKey: markerKey) == nil else { return }
        let candidates = [read(localURL), syncEnabledOrCloudOnly()].compactMap { $0 }
        guard let newest = candidates.max(by: { $0.savedAt < $1.savedAt }) else { return }
        let restored = apply(newest)
        restoredOnLaunch = restored
    }

    /// На чистом Mac настроек синхронизации ещё нет — смотрим в iCloud Drive всегда.
    private static func syncEnabledOrCloudOnly() -> Backup? {
        iCloudURL.flatMap(read)
    }

    /// Сколько параметров вернули при запуске — экран покажет это один раз.
    static var restoredOnLaunch = 0

    /// Копия с другого Mac в iCloud свежее своей — её можно применить.
    static var newerCloudBackup: Backup? {
        guard syncEnabled, let url = iCloudURL, let cloud = read(url),
              cloud.host != (Host.current().localizedName ?? ""),
              cloud.savedAt > (lastSaved ?? .distantPast).addingTimeInterval(5) else { return nil }
        return cloud
    }

    /// Перезапуск Норы: настройки читаются при запуске.
    static func relaunch() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "sleep 1; /usr/bin/open -n \"$0\"", Bundle.main.bundlePath]
        try? process.run()
        NSApp.terminate(nil)
    }
}
