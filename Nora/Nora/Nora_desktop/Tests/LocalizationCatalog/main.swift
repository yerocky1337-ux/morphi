import Foundation

typealias Object = [String: Any]

func require(_ condition: Bool, _ message: String) {
    if !condition {
        print("FAIL: \(message)")
        exit(1)
    }
}

func unit(_ object: Object, _ context: String) -> String {
    guard let unit = object["stringUnit"] as? Object,
          let value = unit["value"] as? String,
          !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
          unit["state"] as? String == "translated" else {
        print("Missing or incomplete translation: \(context)")
        exit(1)
    }
    return value
}

func verify(_ catalog: LocalizationCatalog, entries: [String: Object]) {
    let counters = [
        ("messages", "message", "сообщение", "сообщения", "сообщений"),
        ("minutes", "minute", "минута", "минуты", "минут"),
        ("reminders", "reminder", "напоминание", "напоминания", "напоминаний"),
        ("files", "file", "файл", "файла", "файлов"),
        ("notes", "note", "заметка", "заметки", "заметок"),
        ("items", "item", "элемент", "элемента", "элементов"),
        ("tracks", "track", "трек", "трека", "треков"),
        ("days", "day", "день", "дня", "дней")
    ]
    for (name, en, one, few, many) in counters {
        let key = "count." + name
        let examples = [(0, many), (1, one), (2, few), (4, few), (5, many), (11, many),
                        (12, many), (13, many), (14, many), (21, one), (22, few), (25, many),
                        (101, one), (111, many), (114, many), (-1, one), (-22, few), (Int.min, many)]
        for (n, word) in examples {
            let english = n.magnitude == 1 ? en : en + "s"
            require(catalog.localizedPlural(key, count: n) == "\(n) \(word)", "ru \(key) \(n)")
            require(catalog.localizedPlural(key, count: n, locale: "en") == "\(n) \(english)", "en \(key) \(n)")
        }
    }
    for (key, entry) in entries {
        guard let translations = entry["localizations"] as? [String: Object] else { exit(1) }
        for (language, object) in translations where object["stringUnit"] != nil {
            require(catalog.localized(key, locale: language) == unit(object, key), "\(language) \(key)")
        }
    }
    require(catalog.localized("Нора", locale: "en-US") == "Nora", "regional locale")
    require(catalog.localized("missing.key") == "missing.key", "unknown key")
}

func run() throws {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
    let url = root.appendingPathComponent("Resources/Localizable.xcstrings")
    let json = try JSONSerialization.jsonObject(with: Data(contentsOf: url))
    guard let document = json as? Object, let entries = document["strings"] as? [String: Object] else {
        throw CocoaError(.fileReadCorruptFile)
    }
    require(document["version"] as? String == "1.0", "version")
    require(document["sourceLanguage"] as? String == "ru", "sourceLanguage")
    var modules = Set<String>()
    var pluralCount = 0
    for (key, entry) in entries {
        require(!key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "blank key")
        if let module = entry["comment"] as? String { modules.insert(module) }
        guard let translations = entry["localizations"] as? [String: Object] else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let plural = translations["ru"]?["variations"] != nil
        if plural { pluralCount += 1 }
        for lang in ["ru", "en"] {
            let context = "\(key) [\(lang)]"
            let translation = translations[lang] ?? [:]
            if plural {
                let variations = translation["variations"] as? Object
                let forms = variations?["plural"] as? [String: Object] ?? [:]
                let expected = lang == "ru" ? ["one", "few", "many", "other"] : ["one", "other"]
                require(Set(forms.keys) == Set(expected), context)
                for (category, form) in forms {
                    let value = unit(form, context + category)
                    require(value.hasPrefix("%lld ") && value.count > 5, context + category)
                }
            } else {
                let value = unit(translation, context)
                require(lang != "ru" || value == key, context)
            }
        }
    }
    let required = ["MeetingMode", "ProactiveCards", "AppleCalendarSync", "WeatherAlerts",
                    "NewsTopicsCache", "NoraAppIntents", "GatewayWizard", "SmartHomeBridge",
                    "MenuBarStatus", "UnifiedNotificationCenter", "VoicePrivacyPolicy",
                    "DangerousActionGuard", "PluginPermissions", "EncryptedLocalStore"]
    for module in required { require(modules.contains(module), module) }

    // Compare the literal englishPack pairs without importing the AppKit localizer.
    let catalog = try LocalizationCatalog(url: url)
    let source = try String(contentsOf: root.appendingPathComponent("Sources/Localizer.swift"), encoding: .utf8)
    guard let start = source.range(of: "static let englishPack: [String: String] = ["),
          let end = source.range(of: "\n    ]", range: start.upperBound..<source.endIndex) else {
        throw CocoaError(.fileReadCorruptFile)
    }
    let pack = String(source[start.upperBound..<end.lowerBound]) as NSString
    let pattern = try NSRegularExpression(pattern: #""([^"]*)"\s*:\s*"([^"]*)""#)
    let matches = pattern.matches(in: pack as String, range: NSRange(location: 0, length: pack.length))
    require(matches.count >= 563, "englishPack extraction")
    for match in matches {
        let key = pack.substring(with: match.range(at: 1))
        let english = pack.substring(with: match.range(at: 2))
        require(entries[key] != nil && catalog.localized(key, locale: "en") == english, key)
    }
    verify(catalog, entries: entries)
    if let path = CommandLine.arguments.dropFirst().first {
        guard let bundle = Bundle(path: path) else { throw CocoaError(.fileNoSuchFile) }
        try verify(LocalizationCatalog(bundle: bundle), entries: entries)
    }
    print("PASS: \(entries.count) keys, \(matches.count) original pairs, \(pluralCount) counters, RU/EN complete")
}

do {
    try run()
} catch {
    print("FAIL: \(error)")
    exit(1)
}
