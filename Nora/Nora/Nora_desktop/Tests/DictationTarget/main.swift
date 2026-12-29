import Foundation

func require(_ condition: Bool, _ message: String) {
    if !condition {
        fatalError("FAIL: \(message)")
    }
}

final class MockDictationBackend: DictationInsertionBackend {
    var secureInput = false
    var axSucceeds = true
    var pasteSucceeds = true
    var clipboard: String?
    var insertedViaAX: [String] = []
    var clipboardWrites: [String?] = []
    var pasteCalls = 0

    func isSecureInputActive() -> Bool {
        secureInput
    }

    func insertViaAccessibility(_ text: String) -> Bool {
        guard axSucceeds else { return false }
        insertedViaAX.append(text)
        return true
    }

    func readClipboard() -> String? {
        clipboard
    }

    func writeClipboard(_ text: String?) {
        clipboard = text
        clipboardWrites.append(text)
    }

    func sendPasteShortcut() -> Bool {
        pasteCalls += 1
        return pasteSucceeds
    }
}

// 1. Дефолты (выключено по умолчанию), кламп длительности и сохранение настроек
let defaultSettings = DictationSettings()
require(defaultSettings.enabled == false, "Dictation must be OFF by default")
require(defaultSettings.maxDurationSeconds == 60, "Default duration must be 60s")
require(defaultSettings.playSound == true, "Default playSound must be true")
require(defaultSettings.keepLastInClipboard == false, "Default keepLastInClipboard must be false")

let clampedLow = DictationSettings(enabled: true, maxDurationSeconds: 2)
let clampedHigh = DictationSettings(enabled: true, maxDurationSeconds: 999)
require(clampedLow.maxDurationSeconds == 10, "Duration below 10 must clamp to 10")
require(clampedHigh.maxDurationSeconds == 300, "Duration above 300 must clamp to 300")

let suiteName = "nora.dictation.test.\(UUID().uuidString)"
guard let defaults = UserDefaults(suiteName: suiteName) else {
    fatalError("FAIL: could not create UserDefaults suite")
}
defer { defaults.removePersistentDomain(forName: suiteName) }

require(DictationSettingsStore.load(from: defaults) == defaultSettings, "Empty store returns defaults")
let customSettings = DictationSettings(enabled: true, maxDurationSeconds: 120, playSound: false, keepLastInClipboard: true)
DictationSettingsStore.save(customSettings, to: defaults)
require(DictationSettingsStore.load(from: defaults) == customSettings, "Saved settings must round-trip")

// 2. Успешная вставка через AX (без изменения буфера)
do {
    let backend = MockDictationBackend()
    backend.clipboard = "прежний буфер"
    let result = DictationInsertionEngine.commit(
        text: "Привет, мир",
        settings: DictationSettings(enabled: true, keepLastInClipboard: false),
        backend: backend
    )
    require(result == .insertedViaAccessibility, "AX path should succeed")
    require(backend.insertedViaAX == ["Привет, мир"], "AX should receive exact text")
    require(backend.clipboard == "прежний буфер", "AX path must not touch clipboard when keepLastInClipboard is false")
    require(backend.clipboardWrites.isEmpty, "AX path must not write clipboard when keepLastInClipboard is false")
    require(backend.pasteCalls == 0, "AX path must not send Cmd+V")
}

// 3. Успешная вставка через AX с keepLastInClipboard = true
do {
    let backend = MockDictationBackend()
    backend.clipboard = "старое"
    let result = DictationInsertionEngine.commit(
        text: "Новая фраза",
        settings: DictationSettings(enabled: true, keepLastInClipboard: true),
        backend: backend
    )
    require(result == .insertedViaAccessibility, "AX path should succeed with keepLastInClipboard")
    require(backend.clipboard == "Новая фраза", "keepLastInClipboard = true should keep text in clipboard")
}

// 4. Запасной путь через буфер обмена + точное восстановление прежнего буфера
do {
    let backend = MockDictationBackend()
    backend.axSucceeds = false
    backend.clipboard = "важная ссылка"
    let result = DictationInsertionEngine.commit(
        text: "Текст диктовки",
        settings: DictationSettings(enabled: true, keepLastInClipboard: false),
        backend: backend
    )
    require(result == .insertedViaClipboardFallback(restoredPreviousClipboard: true), "Fallback should succeed and restore")
    require(backend.pasteCalls == 1, "Fallback should send Cmd+V once")
    require(backend.clipboard == "важная ссылка", "Previous clipboard must be restored exactly")
    require(backend.clipboardWrites.count == 2, "Should write text then restore previous")
}

// 5. Запасной путь через буфер обмена при keepLastInClipboard = true
do {
    let backend = MockDictationBackend()
    backend.axSucceeds = false
    backend.clipboard = "старое"
    let result = DictationInsertionEngine.commit(
        text: "Сохранить в буфер",
        settings: DictationSettings(enabled: true, keepLastInClipboard: true),
        backend: backend
    )
    require(result == .insertedViaClipboardFallback(restoredPreviousClipboard: false), "Fallback with keepLastInClipboard must not restore")
    require(backend.clipboard == "Сохранить в буфер", "Dictated text must stay in clipboard")
}

// 6. Отмена не трогает буфер обмена
do {
    let backend = MockDictationBackend()
    backend.clipboard = "не трогать"
    let result = DictationInsertionEngine.cancel()
    require(result == .cancelled, "Cancel should return .cancelled")
    require(backend.clipboard == "не трогать", "Cancel must leave clipboard untouched")
    require(backend.clipboardWrites.isEmpty, "Cancel must not write clipboard")
}

// 7. Secure Input блокирует вставку (пароли)
do {
    let backend = MockDictationBackend()
    backend.secureInput = true
    backend.clipboard = "буфер"
    let result = DictationInsertionEngine.commit(
        text: "секрет",
        settings: DictationSettings(enabled: true),
        backend: backend
    )
    require(result == .blockedSecureInput, "Secure Input must block insertion")
    require(backend.insertedViaAX.isEmpty, "Secure Input must not call AX insertion")
    require(backend.pasteCalls == 0, "Secure Input must not send Cmd+V")
    require(backend.clipboard == "буфер", "Secure Input must not touch clipboard")
}

// 8. Пустой транскрипт — no-op
do {
    let backend = MockDictationBackend()
    backend.clipboard = "буфер"
    let result = DictationInsertionEngine.commit(
        text: "   \n\t  ",
        settings: DictationSettings(enabled: true),
        backend: backend
    )
    require(result == .emptyTranscript, "Whitespace-only transcript must return .emptyTranscript")
    require(backend.insertedViaAX.isEmpty, "Empty transcript must not call AX")
    require(backend.pasteCalls == 0, "Empty transcript must not send Cmd+V")
    require(backend.clipboard == "буфер", "Empty transcript must not touch clipboard")
}

// 9. Отказ paste-шортката восстанавливает буфер и возвращает .unavailableNoTarget
do {
    let backend = MockDictationBackend()
    backend.axSucceeds = false
    backend.pasteSucceeds = false
    backend.clipboard = "исходное"
    let result = DictationInsertionEngine.commit(
        text: "Не вставилось",
        settings: DictationSettings(enabled: true, keepLastInClipboard: false),
        backend: backend
    )
    require(result == .unavailableNoTarget, "Failed paste should return .unavailableNoTarget")
    require(backend.clipboard == "исходное", "Failed paste must still restore previous clipboard")
}

print("PASS: DictationTarget (settings defaults/persistence, AX insert, clipboard fallback & restore, keepLastInClipboard, cancel, secure input, empty transcript, unavailable target)")
