import Foundation

/// Режим языка распознавания речи и ответов Норы.
enum SpeechLanguageMode: String, CaseIterable, Codable, Equatable {
    case russian
    case english
    case bilingual

    var title: String {
        switch self {
        case .russian: return "Русский"
        case .english: return "English"
        case .bilingual: return "Русский + English"
        }
    }

    var appleLocaleIdentifier: String {
        switch self {
        case .russian, .bilingual: return "ru-RU"
        case .english: return "en-US"
        }
    }

    var whisperLanguageArgument: String {
        switch self {
        case .russian: return "ru"
        case .english: return "en"
        case .bilingual: return "auto"
        }
    }

    var replyInstruction: String? {
        switch self {
        case .russian:
            return nil
        case .english:
            return "Отвечай на английском языке."
        case .bilingual:
            return "Отвечай на языке последнего сообщения пользователя (русский или английский)."
        }
    }
}

/// Хранилище выбранного языка распознавания речи и вспомогательная эвристика для смешанных фраз.
final class SpeechLanguageStore {
    static let defaultsKey = "nora_speech_language_mode"
    static let shared = SpeechLanguageStore()

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var mode: SpeechLanguageMode {
        get {
            guard let raw = defaults.string(forKey: Self.defaultsKey),
                  let value = SpeechLanguageMode(rawValue: raw) else {
                return .russian
            }
            return value
        }
        set {
            defaults.set(newValue.rawValue, forKey: Self.defaultsKey)
        }
    }

    var appleLocale: Locale {
        Locale(identifier: mode.appleLocaleIdentifier)
    }

    /// Определяет преобладающий язык текста по соотношению кириллических и латинских букв.
    static func detectDominantLanguage(in text: String) -> SpeechLanguageMode {
        var cyrillicCount = 0
        var latinCount = 0

        for scalar in text.unicodeScalars {
            let value = scalar.value
            if (0x0400...0x04FF).contains(value) || (0x0500...0x052F).contains(value) {
                cyrillicCount += 1
            } else if (0x0041...0x005A).contains(value)
                || (0x0061...0x007A).contains(value)
                || (0x00C0...0x024F).contains(value) {
                latinCount += 1
            }
        }

        if cyrillicCount == 0 && latinCount == 0 {
            return .russian
        }
        if cyrillicCount > latinCount {
            return .russian
        }
        if latinCount > cyrillicCount {
            return .english
        }
        return .bilingual
    }
}

/// Состояние загрузки и проверки локальной модели распознавания речи.
enum ModelDownloadState: Equatable {
    case idle
    case downloading(progress: Double)
    case verifying
    case completed
    case cancelled
    case failed(String)
}

/// Чистый конечный автомат состояния загрузки модели Whisper.
struct ModelDownloadTracker: Equatable {
    private(set) var state: ModelDownloadState = .idle

    init(state: ModelDownloadState = .idle) {
        self.state = state
    }

    var isActive: Bool {
        switch state {
        case .downloading, .verifying:
            return true
        case .idle, .completed, .cancelled, .failed:
            return false
        }
    }

    var progress: Double {
        switch state {
        case .downloading(let value):
            return value
        case .verifying, .completed:
            return 1.0
        case .idle, .cancelled, .failed:
            return 0.0
        }
    }

    mutating func start() {
        guard !isActive else { return }
        state = .downloading(progress: 0)
    }

    mutating func update(progress: Double) {
        guard case .downloading = state else { return }
        let clamped = progress.isNaN ? 0.0 : min(1.0, max(0.0, progress))
        state = .downloading(progress: clamped)
    }

    mutating func beginVerify() {
        guard case .downloading = state else { return }
        state = .verifying
    }

    mutating func finish() {
        switch state {
        case .downloading, .verifying:
            state = .completed
        case .idle, .completed, .cancelled, .failed:
            break
        }
    }

    mutating func cancel() {
        switch state {
        case .idle, .downloading, .verifying:
            state = .cancelled
        case .completed, .cancelled, .failed:
            break
        }
    }

    mutating func fail(_ message: String) {
        switch state {
        case .downloading, .verifying, .idle:
            state = .failed(message)
        case .completed, .cancelled, .failed:
            break
        }
    }
}
