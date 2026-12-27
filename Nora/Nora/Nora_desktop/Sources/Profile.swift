import AppKit

// MARK: - Профиль: имя и @username, как в Telegram

/// Без входа в аккаунт: имя для подписи и имя пользователя с «@» хранятся на этом Mac.
enum Profile {

    private static let nameKey = "nora_profile_name"
    private static let usernameKey = "nora_profile_username"

    /// Имя для подписи; пусто — имя пользователя macOS.
    static var name: String {
        get {
            let stored = UserDefaults.standard.string(forKey: nameKey) ?? ""
            if !stored.isEmpty { return stored }
            return NSFullUserName().split(separator: " ").first.map(String.init) ?? "Вы"
        }
        set {
            UserDefaults.standard.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: nameKey)
            changed()
        }
    }

    /// Имя пользователя без «@»; nil — ещё не выбрано.
    static var username: String? {
        let stored = UserDefaults.standard.string(forKey: usernameKey) ?? ""
        return stored.isEmpty ? nil : stored
    }

    /// «@имя» для подписи; пусто — имя ещё не выбрано.
    static var handle: String { username.map { "@" + $0 } ?? "" }

    /// Сколько коротких (1–2 буквы) имён можно занять.
    static let shortLimit = 2

    /// Занятые короткие имена: остаются занятыми, даже если сменить имя на другое.
    static var shortClaimed: [String] {
        get { UserDefaults.standard.stringArray(forKey: "nora_profile_short_usernames") ?? [] }
        set { UserDefaults.standard.set(newValue, forKey: "nora_profile_short_usernames") }
    }

    // MARK: Аватар

    static var avatarURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Nora/profile-avatar.png")
    }

    /// Аватар профиля; nil — кружок с первой буквой имени.
    static var avatar: NSImage? { NSImage(contentsOf: avatarURL) }

    /// Картинка → квадрат по центру 256×256 в PNG. false — файл не картинка.
    @discardableResult
    static func setAvatar(from file: URL) -> Bool {
        guard let image = NSImage(contentsOf: file),
              let source = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return false }
        let side = min(source.width, source.height)
        let crop = CGRect(x: (source.width - side) / 2, y: (source.height - side) / 2, width: side, height: side)
        guard let square = source.cropping(to: crop),
              let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 256, pixelsHigh: 256, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return false }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGraphicsContext.current?.imageInterpolation = .high
        NSImage(cgImage: square, size: NSSize(width: 256, height: 256))
            .draw(in: NSRect(x: 0, y: 0, width: 256, height: 256))
        NSGraphicsContext.restoreGraphicsState()
        guard let png = rep.representation(using: .png, properties: [:]) else { return false }
        try? FileManager.default.createDirectory(at: avatarURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard (try? png.write(to: avatarURL, options: .atomic)) != nil else { return false }
        changed()
        return true
    }

    static func removeAvatar() {
        try? FileManager.default.removeItem(at: avatarURL)
        changed()
    }

    static let reserved: Set<String> = ["nora", "noradesktop", "admin", "administrator", "support",
                                        "help", "root", "system", "official", "settings", "username"]

    /// Что не так с именем, или nil, если его можно взять. Правила как в Telegram:
    /// 5–32 символа, латиница, цифры и «_», начинается с буквы, без «__» и «_» в конце.
    static func usernameProblem(_ raw: String) -> String? {
        let name = clean(raw)
        // Короткие имена — 1–2 латинские буквы. Таких можно занять только два.
        if (1...2).contains(name.count) {
            guard name.allSatisfy({ $0.isASCII && $0.isLetter }) else { return "Короткое имя из 1–2 латинских букв" }
            let taken = shortClaimed
            if !taken.contains(name), taken.count >= shortLimit {
                return "Короткие имена уже заняты: " + taken.map { "@" + $0 }.joined(separator: ", ")
            }
            return nil
        }
        if name.count < 5 { return "Минимум 5 символов (или 1–2 буквы, но таких имён всего два)" }
        if name.count > 32 { return "Максимум 32 символа" }
        let allowed = Set("abcdefghijklmnopqrstuvwxyz0123456789_")
        if !name.allSatisfy(allowed.contains) { return "Только латиница, цифры и «_»" }
        if !(name.first?.isLetter ?? false) { return "Должно начинаться с буквы" }
        if name.hasSuffix("_") || name.contains("__") { return "Без «_» в конце и двух «_» подряд" }
        if reserved.contains(name) { return "Это имя занято" }
        return nil
    }

    /// Ставит имя пользователя; возвращает причину отказа или nil.
    @discardableResult
    static func setUsername(_ raw: String) -> String? {
        let name = clean(raw)
        if let problem = usernameProblem(name) { return problem }
        if name.count <= 2, !shortClaimed.contains(name) { shortClaimed.append(name) }
        UserDefaults.standard.set(name, forKey: usernameKey)
        changed()
        return nil
    }

    private static func clean(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "@", with: "").lowercased()
    }

    private static func changed() {
        NotificationCenter.default.post(name: .noraProfileChanged, object: nil)
    }

    /// Вход в аккаунт убран: имя и @username из прежнего аккаунта переносим в профиль,
    /// сам аккаунт и его данные на этом Mac удаляем.
    static func migrateFromAccount() {
        let defaults = UserDefaults.standard
        guard let data = defaults.data(forKey: "nora_account") else { return }
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if (defaults.string(forKey: nameKey) ?? "").isEmpty, let old = json["name"] as? String, !old.isEmpty {
                defaults.set(old, forKey: nameKey)
            }
            if username == nil, let old = json["username"] as? String, usernameProblem(old) == nil {
                defaults.set(old, forKey: usernameKey)
            }
        }
        defaults.removeObject(forKey: "nora_account")
        defaults.removeObject(forKey: "nora_account_last")
        let support = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Nora")
        for file in ["accounts.json", "usernames.json"] {
            try? FileManager.default.removeItem(at: support.appendingPathComponent(file))
        }
        try? FileManager.default.removeItem(at: FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".nora/oauth.json"))
        let tokens = KeychainStore(service: "Nora Desktop · Аккаунт")
        for provider in ["google", "yandex"] {
            for kind in ["access", "refresh"] { tokens.remove("\(provider)-\(kind)") }
        }
    }
}

extension Notification.Name {
    /// Имя или @username поменялись — подпись в боковой панели обновляется.
    static let noraProfileChanged = Notification.Name("noraProfileChanged")
}
