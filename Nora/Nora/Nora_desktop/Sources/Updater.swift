import AppKit
import CryptoKit

extension Bundle {
    /// Версия приложения для показа человеку.
    var shortVersion: String {
        object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    }
}

/// Автообновление через папку iCloud Drive: «Nora/Обновления».
///
/// Каждая сборка (release.sh → publish-update.sh) кладёт туда образ и latest.json
/// с версией и подписью Ed25519. Нора раз в час (и при запуске) смотрит latest.json:
/// версия новее — докачивает образ из iCloud, проверяет подпись открытым ключом
/// из Info.plist (NoraUpdateKey), ставит новую версию на место старой и перезапускается.
/// Без закрытого ключа (~/.nora/update_key) подделать обновление нельзя.
final class Updater: NSObject {
    static let shared = Updater()

    enum State: Equatable {
        case idle, checking, upToDate, downloading(String), installing(String), failed(String)
    }

    private(set) var state: State = .idle
    private(set) var lastCheck: Date?
    /// Что нашлось при последней проверке.
    private(set) var foundUpdate: String?
    /// Проверка закончилась — можно смотреть результат.
    private(set) var checkFinished = false
    private var timer: Timer?
    private var wakeCheck: DispatchWorkItem?
    private var started = false
    private let queue = DispatchQueue(label: "nora.updater", qos: .utility)

    private override init() { super.init() }

    /// Служебно: NORA_UPDATE_FOLDER и NORA_UPDATE_TARGET — проверка установки в стороне.
    private static let env = ProcessInfo.processInfo.environment

    var channel: UpdateChannel {
        get { UpdateChannel(rawValue: UserDefaults.standard.string(forKey: "nora_update_channel") ?? "") ?? .stable }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "nora_update_channel") }
    }

    private static func router(for channel: UpdateChannel) throws -> UpdateChannelRouter {
        // A test install must never overwrite the user's recovery copy.
        let manager = env["NORA_UPDATE_TARGET"].map {
            UpdateRollbackManager(rollbackRootURL: URL(fileURLWithPath: $0 + ".rollback", isDirectory: true))
        } ?? .defaultManager()
        return try UpdateChannelRouter(channel: channel, stableFeed: folder.appendingPathComponent("latest.json"),
                                       betaFeed: folder.appendingPathComponent("beta.json"), rollbackManager: manager)
    }

    /// Restores the bundle on disk. Relaunch to run the restored version.
    @MainActor @discardableResult
    func rollbackToPreviousVersion() throws -> UpdateSnapshot {
        guard !DeveloperPreview.isEnabled, state != .checking, !isBusy else {
            throw AgentError(message: "Сейчас откат недоступен.")
        }
        return try Self.router(for: channel).rollback()
    }

    static var folder: URL {
        if let custom = env["NORA_UPDATE_FOLDER"] { return URL(fileURLWithPath: custom, isDirectory: true) }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs/Nora/Обновления", isDirectory: true)
    }

    /// Запуск: первая проверка через полминуты, дальше раз в час.
    func start() {
        guard !started else { return }
        started = true
        lastCheck = UserDefaults.standard.object(forKey: "nora_update_last_check") as? Date
        // В служебных прогонах ничего само не ставится.
        guard !ProcessInfo.processInfo.environment.keys.contains(where: { $0.hasPrefix("NORA_") }) else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in self?.automaticCheck() }
        let timer = Timer(timeInterval: 3600, repeats: true) { [weak self] _ in self?.automaticCheck() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(scheduleWakeCheck),
                                                          name: NSWorkspace.didWakeNotification, object: nil)
    }

    /// Готово ли автообновление: папка доступна и в сборке есть ключ проверки.
    var isReady: Bool { started && publicKey != nil }

    private var publicKey: Curve25519.Signing.PublicKey? {
        guard let text = Bundle.main.object(forInfoDictionaryKey: "NoraUpdateKey") as? String,
              let raw = Data(base64Encoded: text) else { return nil }
        return try? Curve25519.Signing.PublicKey(rawRepresentation: raw)
    }

    func setAutomaticallyChecks(_ enabled: Bool) {
        if enabled { automaticCheck() }
    }

    @objc private func scheduleWakeCheck() {
        wakeCheck?.cancel()
        let check = DispatchWorkItem { [weak self] in self?.automaticCheck() }
        wakeCheck = check
        DispatchQueue.main.asyncAfter(deadline: .now() + 15, execute: check)
    }

    private func automaticCheck() {
        guard Monitor.shared.autoUpdateChecks else { return }
        check(install: Monitor.shared.autoUpdateInstall, manual: false)
    }

    /// «Проверить обновления»: если есть новее — ставит сразу.
    func checkNow() { check(install: true, manual: true) }

    /// Тихая проверка без установки — для служебного прогона.
    func checkQuietly() { check(install: false, manual: false) }

    // MARK: - Проверка

    struct Release: Decodable {
        let version: String
        let file: String
        let signature: String
        let size: Int?
        let notes: String?
    }

    static func isNewer(_ a: String, than b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }, y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let l = i < x.count ? x[i] : 0, r = i < y.count ? y[i] : 0
            if l != r { return l > r }
        }
        return false
    }

    private func check(install: Bool, manual: Bool) {
        guard !DeveloperPreview.isEnabled, state != .checking, !isBusy else { return }
        setState(.checking)
        let selectedChannel = channel
        queue.async { [self] in
            let finish: (State, String?) -> Void = { state, toast in
                DispatchQueue.main.async {
                    self.lastCheck = Date()
                    UserDefaults.standard.set(self.lastCheck, forKey: "nora_update_last_check")
                    self.checkFinished = true
                    self.setState(state)
                    if manual, let toast { Monitor.shared.toast(toast) }
                }
            }
            let router: UpdateChannelRouter
            let release: Release
            do {
                router = try Self.router(for: selectedChannel)
                guard let available = try readManifest(router) else {
                    finish(.idle, "Манифест обновлений пока недоступен в iCloud Drive.")
                    return
                }
                release = available
            } catch {
                finish(.failed(error.localizedDescription), error.localizedDescription)
                return
            }
            let current = Bundle.main.shortVersion
            guard let installed = ChannelVersion(current), let candidate = ChannelVersion(release.version) else {
                finish(.failed("Некорректная версия"), "Не удалось сравнить версии.")
                return
            }
            guard router.accepts(candidate, current: installed) else {
                foundUpdate = nil
                finish(.upToDate, "У вас последняя версия, \(current)")
                return
            }
            foundUpdate = release.version
            print("обновление: найдено новее — \(release.version)")
            guard install else { finish(.idle, "Есть версия \(release.version)"); return }
            DispatchQueue.main.async {
                self.lastCheck = Date()
                self.checkFinished = true
                Monitor.shared.toast("Вышла Нора \(release.version), обновляюсь…")
                PetWindowController.live?.say("Я обновляюсь до \(release.version), сейчас вернусь! ♥")
            }
            do {
                try installRelease(release, router: router)
            } catch {
                finish(.failed(error.localizedDescription), "Обновление не удалось: \(error.localizedDescription)")
            }
        }
    }

    private var isBusy: Bool {
        switch state {
        case .downloading, .installing: return true
        default: return false
        }
    }

    private func setState(_ new: State) {
        if Thread.isMainThread { state = new } else { DispatchQueue.main.async { self.state = new } }
    }

    /// latest.json; в iCloud он может быть ещё не скачан — просим скачать и ждём немного.
    private func readManifest(_ router: UpdateChannelRouter) throws -> Release? {
        let url = router.feedURL
        guard ensureDownloaded(url, timeout: 20) else { return nil }
        guard let data = try? Data(contentsOf: url), let release = Self.decodeManifest(data, channel: router.channel) else {
            throw AgentError(message: "Не удалось прочитать манифест обновления.")
        }
        return release
    }

    static func decodeManifest(_ data: Data) -> Release? {
        decodeManifest(data, channel: .stable)
    }

    private static func decodeManifest(_ data: Data, channel: UpdateChannel) -> Release? {
        guard let release = try? JSONDecoder().decode(Release.self, from: data),
              let version = ChannelVersion(release.version),
              channel == .beta || (!version.isPrerelease && !release.version.contains("+")),
              release.file == "Nora Desktop \(release.version).dmg",
              release.size.map({ $0 > 0 }) ?? true else { return nil }
        return release
    }

    /// Файл из iCloud Drive, которого ещё нет на этом Mac, — попросить скачать и дождаться.
    @discardableResult
    private func ensureDownloaded(_ url: URL, timeout: TimeInterval) -> Bool {
        let fm = FileManager.default
        let deadline = Date().addingTimeInterval(timeout)
        var asked = false
        while Date() < deadline {
            let status = try? url.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]).ubiquitousItemDownloadingStatus
            if fm.fileExists(atPath: url.path), status == nil || status == .current || status == .downloaded { return true }
            if !asked { try? fm.startDownloadingUbiquitousItem(at: url); asked = true }
            Thread.sleep(forTimeInterval: 1)
        }
        return fm.fileExists(atPath: url.path)
    }

    // MARK: - Установка

    private func run(_ path: String, _ args: [String]) -> (Int32, String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = args
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do { try process.run() } catch { return (-1, error.localizedDescription) }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(data: data, encoding: .utf8) ?? "")
    }

    private func installRelease(_ release: Release, router: UpdateChannelRouter) throws {
        let dmg = Self.folder.appendingPathComponent(release.file)
        setState(.downloading(release.version))
        guard ensureDownloaded(dmg, timeout: 600) else { throw AgentError(message: "образ не скачался из iCloud") }

        // Подпись: образ ровно тот, что выложил владелец ключа.
        guard let key = publicKey, let signature = Data(base64Encoded: release.signature),
              let data = try? Data(contentsOf: dmg),
              key.isValidSignature(signature, for: data) else {
            throw AgentError(message: "подпись образа не сходится — ставить не буду")
        }

        setState(.installing(release.version))
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("nora-update-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        var handedOff = false
        defer { if !handedOff { try? FileManager.default.removeItem(at: work) } }
        // Mount only the verified bytes, never reopen the shared download.
        let verified = work.appendingPathComponent("verified.dmg")
        try data.write(to: verified, options: .withoutOverwriting)
        try FileManager.default.setAttributes([.posixPermissions: 0o400], ofItemAtPath: verified.path)
        let mount = work.appendingPathComponent("mnt").path
        let (attached, attachLog) = run("/usr/bin/hdiutil", ["attach", verified.path, "-nobrowse", "-readonly", "-noautoopen",
                                                             "-mountpoint", mount])
        guard attached == 0 else { throw AgentError(message: "образ не открылся: \(attachLog.prefix(120))") }
        defer { _ = run("/usr/bin/hdiutil", ["detach", mount, "-force"]) }
        // Куда ставить: на место текущей, а если Нора запущена с образа — в «Программы».
        var target = Bundle.main.bundleURL
        if let custom = Self.env["NORA_UPDATE_TARGET"] {
            target = URL(fileURLWithPath: custom)
        } else if target.path.hasPrefix("/Volumes/") || !FileManager.default.isWritableFile(atPath: target.deletingLastPathComponent().path) {
            target = URL(fileURLWithPath: "/Applications/Nora Desktop.app")
        }
        let staging = target.deletingLastPathComponent()
            .appendingPathComponent(".nora-update-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { if !handedOff { try? FileManager.default.removeItem(at: staging) } }
        let newApp = staging.appendingPathComponent("new.app")
        let (copied, _) = run("/usr/bin/ditto", ["\(mount)/Nora Desktop.app", newApp.path])
        guard copied == 0, let bundle = Bundle(url: newApp), bundle.shortVersion == release.version else {
            throw AgentError(message: "в образе не та версия")
        }

        if FileManager.default.fileExists(atPath: target.path) {
            guard let existing = Bundle(url: target) else {
                throw AgentError(message: "Не удалось определить версию приложения для отката.")
            }
            _ = try router.prepareForUpdate(app: target, current: existing.shortVersion, candidate: release.version)
        }

        let script = work.appendingPathComponent("install.sh")
        let pid = ProcessInfo.processInfo.processIdentifier
        try Self.installScript.write(to: script, atomically: true, encoding: .utf8)
        let launcher = Process()
        launcher.executableURL = URL(fileURLWithPath: "/bin/bash")
        launcher.arguments = [script.path, String(pid), staging.path, target.path, work.path,
                              Self.env["NORA_UPDATE_TARGET"] == nil ? "launch" : "test"]
        launcher.standardOutput = FileHandle.nullDevice
        launcher.standardError = FileHandle.nullDevice
        try launcher.run()
        handedOff = true
        UserDefaults.standard.synchronize()
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { NSApp.terminate(nil) }
    }

    /// Shell arguments keep literal bundle paths out of executable script text.
    static let installScript = #"""
    set -eu
    pid=$1
    staging=$2
    target=$3
    work=$4
    mode=$5
    trap '/bin/rm -rf "$staging" "$work"' EXIT
    [ -d "$staging/new.app" ]
    while kill -0 "$pid" 2>/dev/null; do sleep 0.5; done
    if [ -e "$target" ]; then
        /bin/mv "$target" "$staging/previous.app"
    fi
    if ! /bin/mv "$staging/new.app" "$target"; then
        if [ -e "$staging/previous.app" ]; then
            if ! /bin/mv "$staging/previous.app" "$target"; then
                trap '/bin/rm -rf "$work"' EXIT
            elif [ "$mode" = launch ]; then
                /usr/bin/open "$target" || true
            fi
        fi
        exit 1
    fi
    /usr/bin/xattr -dr com.apple.quarantine "$target" 2>/dev/null || true
    if [ "$mode" = launch ]; then
        /usr/bin/open "$target"
    else
        touch "$work.done"
    fi
    """#

    /// Подпись выложенного образа сходится (nil — в папке ничего нет). Для самотеста.
    func verifyPublished() -> Bool? {
        guard let router = try? Self.router(for: channel),
              let data = try? Data(contentsOf: router.feedURL),
              let release = Self.decodeManifest(data, channel: router.channel) else { return nil }
        let dmg = Self.folder.appendingPathComponent(release.file)
        guard let key = publicKey, let signature = Data(base64Encoded: release.signature),
              let file = try? Data(contentsOf: dmg, options: .alwaysMapped) else { return false }
        return key.isValidSignature(signature, for: file)
    }

    // MARK: - Для экрана

    var statusText: String {
        switch state {
        case .checking: return "проверяю…"
        case .downloading(let v): return "скачиваю \(v) из iCloud…"
        case .installing(let v): return "ставлю \(v)…"
        case .failed(let why): return "не удалось: \(why)"
        case .upToDate, .idle:
            if let found = foundUpdate { return "есть версия \(found)" }
            return lastCheckText
        }
    }

    /// Когда проверяли в последний раз — для подписи на экране.
    var lastCheckText: String {
        guard let date = lastCheck else { return "ещё не проверяли" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ru_RU")
        formatter.dateFormat = "d MMMM, HH:mm"
        return "последняя версия · проверено " + formatter.string(from: date)
    }
}
