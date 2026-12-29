import Foundation

// 1. Default mode and persistence round-trip
let suite = "ru.nora.speech-language-tests.\(UUID().uuidString)"
let defaults = UserDefaults(suiteName: suite)!
defer { defaults.removePersistentDomain(forName: suite) }

let store = SpeechLanguageStore(defaults: defaults)
precondition(store.mode == .russian)
precondition(store.appleLocale.identifier == "ru-RU")
precondition(store.mode.replyInstruction == nil)
print("PASS: default .russian mode and initial locale")

// 2. Switching RU / EN / bilingual + persistence round-trip
store.mode = .english
precondition(store.mode == .english)
precondition(store.appleLocale.identifier == "en-US")
precondition(store.mode.whisperLanguageArgument == "en")
precondition(store.mode.replyInstruction == "Отвечай на английском языке.")

let reloadedStore = SpeechLanguageStore(defaults: defaults)
precondition(reloadedStore.mode == .english)

reloadedStore.mode = .bilingual
precondition(store.mode == .bilingual)
precondition(store.appleLocale.identifier == "ru-RU")
precondition(store.mode.whisperLanguageArgument == "auto")
precondition(store.mode.replyInstruction == "Отвечай на языке последнего сообщения пользователя (русский или английский).")

store.mode = .russian
precondition(reloadedStore.mode == .russian)
print("PASS: switching RU/EN/bilingual and UserDefaults round-trip")

// 3. Whisper argument & Apple locale mapping for all cases
precondition(SpeechLanguageMode.russian.whisperLanguageArgument == "ru")
precondition(SpeechLanguageMode.english.whisperLanguageArgument == "en")
precondition(SpeechLanguageMode.bilingual.whisperLanguageArgument == "auto")

precondition(SpeechLanguageMode.russian.appleLocaleIdentifier == "ru-RU")
precondition(SpeechLanguageMode.english.appleLocaleIdentifier == "en-US")
precondition(SpeechLanguageMode.bilingual.appleLocaleIdentifier == "ru-RU")

precondition(SpeechLanguageMode.russian.title == "Русский")
precondition(SpeechLanguageMode.english.title == "English")
precondition(SpeechLanguageMode.bilingual.title == "Русский + English")
print("PASS: Whisper argument and Apple locale mapping")

// 4. Mixed phrase detection (Cyrillic vs Latin heuristic)
precondition(SpeechLanguageStore.detectDominantLanguage(in: "Открой Spotify и включи музыку") == .russian)
precondition(SpeechLanguageStore.detectDominantLanguage(in: "Open Настройки and check status") == .english)
precondition(SpeechLanguageStore.detectDominantLanguage(in: "Привет! Как дела?") == .russian)
precondition(SpeechLanguageStore.detectDominantLanguage(in: "Play my favorite playlist") == .english)
precondition(SpeechLanguageStore.detectDominantLanguage(in: "Да No") == .bilingual)
precondition(SpeechLanguageStore.detectDominantLanguage(in: "12345 !@#") == .russian)
print("PASS: mixed phrase dominant language detection")

// 5. ModelDownloadTracker: progress clamping, verification, finish, failure
var tracker = ModelDownloadTracker()
precondition(tracker.state == .idle)
precondition(!tracker.isActive)
precondition(tracker.progress == 0.0)

tracker.start()
precondition(tracker.state == .downloading(progress: 0.0))
precondition(tracker.isActive)

tracker.update(progress: -0.5)
precondition(tracker.state == .downloading(progress: 0.0))

tracker.update(progress: 0.42)
precondition(tracker.state == .downloading(progress: 0.42))
precondition(tracker.progress == 0.42)

tracker.update(progress: 1.8)
precondition(tracker.state == .downloading(progress: 1.0))

tracker.update(progress: .nan)
precondition(tracker.state == .downloading(progress: 0.0))

tracker.beginVerify()
precondition(tracker.state == .verifying)
precondition(tracker.isActive)
precondition(tracker.progress == 1.0)

tracker.update(progress: 0.5) // ignored outside .downloading
precondition(tracker.state == .verifying)

tracker.finish()
precondition(tracker.state == .completed)
precondition(!tracker.isActive)
precondition(tracker.progress == 1.0)
print("PASS: download progress clamping and verification/completion transitions")

// 6. Cancellation and failure transitions
var cancelTracker = ModelDownloadTracker()
cancelTracker.start()
cancelTracker.update(progress: 0.35)
cancelTracker.cancel()
precondition(cancelTracker.state == .cancelled)
precondition(!cancelTracker.isActive)
precondition(cancelTracker.progress == 0.0)

// Late progress/fail after cancel must be ignored
cancelTracker.update(progress: 0.8)
cancelTracker.fail("cancelled")
precondition(cancelTracker.state == .cancelled)

// Restart after cancel works
cancelTracker.start()
precondition(cancelTracker.state == .downloading(progress: 0.0))
cancelTracker.fail("Network timeout")
precondition(cancelTracker.state == .failed("Network timeout"))
precondition(!cancelTracker.isActive)
print("PASS: cancellation and failure state transitions")
