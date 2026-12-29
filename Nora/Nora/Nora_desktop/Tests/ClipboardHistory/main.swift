import Foundation

let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("clipboard-history-test-\(UUID().uuidString)", isDirectory: true)
try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: tempDir) }

let suiteName = "nora.clipboard.test.\(UUID().uuidString)"
guard let defaults = UserDefaults(suiteName: suiteName) else {
    preconditionFailure("Failed to create isolated UserDefaults suite")
}
defer { defaults.removePersistentDomain(forName: suiteName) }

func assertFileMode0600(_ url: URL) throws {
    let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
    let perms = (attrs[.posixPermissions] as? NSNumber)?.intValue
    precondition(perms == 0o600, "Expected 0600 permissions, got \(String(describing: perms))")
}

var currentNow = Date(timeIntervalSince1970: 1_700_000_000)
let fileURL = tempDir.appendingPathComponent("clipboard-history.json")

// 1. Default disabled state writes nothing
do {
    let store = ClipboardHistoryStore(fileURL: fileURL, defaults: defaults, now: { currentNow })
    precondition(store.settings.enabled == false, "History must be disabled by default")
    precondition(store.settings.retentionDays == 7)
    precondition(store.settings.maxItems == 100)

    let recorded = store.record(text: "secret while off", sourceApp: "Notes", sourceBundleID: "com.apple.Notes")
    precondition(!recorded, "record() must return false when disabled")
    precondition(store.entries.isEmpty)
    precondition(!FileManager.default.fileExists(atPath: fileURL.path), "No file may be created when disabled")
    print("PASS: disabled writes nothing")
}

// 2. Settings clamping & persistence
do {
    let clamped = ClipboardHistorySettings(enabled: true, retentionDays: 999, maxItems: 3, excludedApps: ["  Slack ", "slack", ""])
    precondition(clamped.retentionDays == 365)
    precondition(clamped.maxItems == 10)
    precondition(clamped.excludedApps == ["Slack"])

    let lowClamped = ClipboardHistorySettings(enabled: true, retentionDays: 0, maxItems: 900)
    precondition(lowClamped.retentionDays == 1)
    precondition(lowClamped.maxItems == 500)
    print("PASS: settings clamping and normalization")
}

// 3. Consecutive deduplication & non-consecutive preservation
do {
    let store = ClipboardHistoryStore(fileURL: fileURL, defaults: defaults, now: { currentNow })
    store.settings = ClipboardHistorySettings(enabled: true, retentionDays: 7, maxItems: 100, excludedApps: [])

    precondition(store.record(text: "alpha", sourceApp: "TextEdit", sourceBundleID: "com.apple.TextEdit"))
    precondition(!store.record(text: "alpha", sourceApp: "TextEdit", sourceBundleID: "com.apple.TextEdit"), "Consecutive duplicate must be ignored")
    precondition(store.record(text: "beta", sourceApp: "Notes", sourceBundleID: "com.apple.Notes"))
    precondition(store.record(text: "alpha", sourceApp: "TextEdit", sourceBundleID: "com.apple.TextEdit"), "Non-consecutive duplicate is allowed")
    precondition(store.entries.count == 3)
    precondition(store.entries.map(\.text) == ["alpha", "beta", "alpha"])
    print("PASS: consecutive deduplication")
}

// 4. Privacy filters: excluded apps, password managers, concealed/transient types, secure input, empty text
do {
    let store = ClipboardHistoryStore(fileURL: fileURL, defaults: defaults, now: { currentNow })
    var settings = store.settings
    settings.excludedApps = ["Terminal", "com.custom.SecretApp"]
    store.settings = settings

    precondition(!store.record(text: "   \n\t ", sourceApp: "Notes"))
    precondition(!store.record(text: "ssh-key", sourceApp: "Terminal", sourceBundleID: "com.apple.Terminal"))
    precondition(!store.record(text: "custom-secret", sourceApp: "Custom", sourceBundleID: "com.custom.SecretApp"))
    precondition(!store.record(text: "1p-pass", sourceApp: "1Password", sourceBundleID: "com.1password.1password"))
    precondition(!store.record(text: "bw-pass", sourceApp: "Bitwarden", sourceBundleID: "com.bitwarden.desktop"))
    precondition(!store.record(text: "kc-pass", sourceApp: "Keychain Access", sourceBundleID: "com.apple.keychainaccess"))
    for concealed in ClipboardPrivacyFilter.concealedPasteboardTypes {
        precondition(!store.record(text: "hidden-\(concealed)", sourceApp: "App", pasteboardTypes: [concealed]))
    }
    precondition(!store.record(text: "typed-in-secure-field", sourceApp: "Safari", isSecureInput: true))
    precondition(store.entries.count == 3, "Filtered items must not be added")
    print("PASS: privacy filters (excluded apps, password managers, concealed types, secure input)")
}

// 5. Search, delete, clearAll
do {
    let store = ClipboardHistoryStore(fileURL: fileURL, defaults: defaults, now: { currentNow })
    precondition(store.search("beta").count == 1)
    precondition(store.search("notes").count == 1)
    precondition(store.search("   ").count == 3)

    let betaID = store.search("beta")[0].id
    store.remove(id: betaID)
    precondition(store.entries.count == 2)
    precondition(store.search("beta").isEmpty)

    store.clearAll()
    precondition(store.entries.isEmpty)
    print("PASS: search, remove, clearAll")
}

// 6. maxItems cap (default 100)
do {
    let store = ClipboardHistoryStore(fileURL: fileURL, defaults: defaults, now: { currentNow })
    store.settings = ClipboardHistorySettings(enabled: true, retentionDays: 7, maxItems: 100, excludedApps: [])
    for i in 1...105 {
        currentNow = currentNow.addingTimeInterval(1)
        precondition(store.record(text: "item-\(i)", sourceApp: "Notes"))
    }
    precondition(store.entries.count == 100, "Entries must be capped at maxItems (100)")
    precondition(store.entries.first?.text == "item-105")
    precondition(store.entries.last?.text == "item-6")
    print("PASS: maxItems cap (100)")
}

// 7. Retention expiration via mock clock
do {
    let store = ClipboardHistoryStore(fileURL: fileURL, defaults: defaults, now: { currentNow })
    store.clearAll()
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    currentNow = t0
    precondition(store.record(text: "old-entry", sourceApp: "Notes"))
    currentNow = t0.addingTimeInterval(6 * 86_400)
    precondition(store.record(text: "recent-entry", sourceApp: "Notes"))
    // Advance to 8 days after t0: old-entry is > 7 days old, recent-entry is 2 days old
    currentNow = t0.addingTimeInterval(8 * 86_400)
    let pruned = store.prune()
    precondition(pruned)
    precondition(store.entries.map(\.text) == ["recent-entry"])
    print("PASS: retentionDays expiration via mock clock")
}

// 8. Persistence round-trip with 0600 permissions
do {
    let prevMask = umask(0)
    defer { umask(prevMask) }

    let store1 = ClipboardHistoryStore(fileURL: fileURL, defaults: defaults, now: { currentNow })
    precondition(store1.record(text: "persisted-item", sourceApp: "Safari", sourceBundleID: "com.apple.Safari"))
    try assertFileMode0600(fileURL)

    let store2 = ClipboardHistoryStore(fileURL: fileURL, defaults: defaults, now: { currentNow })
    precondition(store2.settings.enabled == true)
    precondition(store2.entries.map(\.text) == ["persisted-item", "recent-entry"])
    precondition(store2.entries.first?.sourceBundleID == "com.apple.Safari")
    print("PASS: persistence round-trip with 0600 permissions")
}
