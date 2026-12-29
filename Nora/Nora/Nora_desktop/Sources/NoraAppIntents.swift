import Foundation
#if canImport(AppIntents)
import AppIntents
#endif

// MARK: - F28: Shortcuts & App Intents

enum NoraShortcutAction: String, CaseIterable, Codable, Identifiable, Sendable {
    case quickAsk = "quick_ask"
    case createNote = "create_note"
    case addReminder = "add_reminder"
    case controlMusic = "control_music"
    case runScenario = "run_scenario"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .quickAsk: return "Быстрый вопрос Норе"
        case .createNote: return "Создать заметку"
        case .addReminder: return "Добавить напоминание"
        case .controlMusic: return "Управление музыкой"
        case .runScenario: return "Запустить сценарий"
        }
    }

    var systemImage: String {
        switch self {
        case .quickAsk: return "sparkles"
        case .createNote: return "note.text.badge.plus"
        case .addReminder: return "bell.badge"
        case .controlMusic: return "music.note"
        case .runScenario: return "play.rectangle"
        }
    }

    var urlSchemeHost: String { "intent" }

    func url(argument: String? = nil) -> URL? {
        var components = URLComponents()
        components.scheme = "nora"
        components.host = urlSchemeHost
        components.path = "/\(rawValue)"
        if let argument, !argument.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            components.queryItems = [URLQueryItem(name: "q", value: argument)]
        }
        return components.url
    }
}

struct NoraShortcutRequest: Equatable, Sendable {
    let action: NoraShortcutAction
    let argument: String?
    let source: String

    init(action: NoraShortcutAction, argument: String? = nil, source: String = "shortcut") {
        let trimmed = argument?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.action = action
        self.argument = (trimmed?.isEmpty == true) ? nil : trimmed
        self.source = source
    }
}

struct NoraShortcutResult: Equatable, Sendable {
    let ok: Bool
    let message: String
    let action: NoraShortcutAction
}

/// Маршрутизатор для `AppIntent`, URL-схемы `nora://intent/<action>?q=...` (macOS 12+) и хоткеев.
final class NoraShortcutRouter {
    static let shared = NoraShortcutRouter()
    typealias Handler = (NoraShortcutRequest) -> NoraShortcutResult

    private let lock = NSLock()
    private var handler: Handler?
    private var isLockedProvider: () -> Bool = { false }

    init(isLockedProvider: @escaping () -> Bool = { false }) {
        self.isLockedProvider = isLockedProvider
    }

    func configure(handler: @escaping Handler, isLocked: @escaping () -> Bool = { false }) {
        lock.lock()
        self.handler = handler
        self.isLockedProvider = isLocked
        lock.unlock()
    }

    static func parse(url: URL) -> NoraShortcutRequest? {
        guard url.scheme?.lowercased() == "nora",
              url.host?.lowercased() == "intent" else {
            return nil
        }
        let rawAction = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let action = NoraShortcutAction(rawValue: rawAction) else {
            return nil
        }
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let query = components?.queryItems?.first(where: { $0.name == "q" || $0.name == "text" })?.value
        return NoraShortcutRequest(action: action, argument: query, source: "url")
    }

    @discardableResult
    func dispatch(_ request: NoraShortcutRequest) -> NoraShortcutResult {
        lock.lock()
        let locked = isLockedProvider()
        let activeHandler = handler
        lock.unlock()

        if locked {
            return NoraShortcutResult(
                ok: false,
                message: "Нора заблокирована. Разблокируйте приложение, чтобы выполнить «\(request.action.title)».",
                action: request.action
            )
        }
        guard let activeHandler else {
            return NoraShortcutResult(
                ok: false,
                message: "Обработчик действия «\(request.action.title)» ещё не подключён.",
                action: request.action
            )
        }
        return activeHandler(request)
    }

    @discardableResult
    func dispatch(url: URL) -> NoraShortcutResult? {
        guard let request = Self.parse(url: url) else { return nil }
        return dispatch(request)
    }
}

#if canImport(AppIntents) && !NORA_APP_INTENTS_TEST
@available(macOS 13.0, *)
struct NoraQuickAskIntent: AppIntent {
    static var title: LocalizedStringResource = "Спросить Нору"
    static var description = IntentDescription("Открывает быстрый вопрос Норе или передаёт текст запроса.")
    static var openAppWhenRun: Bool = true

    @Parameter(title: "Вопрос")
    var query: String?

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let result = NoraShortcutRouter.shared.dispatch(
            NoraShortcutRequest(action: .quickAsk, argument: query, source: "app_intent")
        )
        return .result(dialog: IntentDialog(stringLiteral: result.message))
    }
}

@available(macOS 13.0, *)
struct NoraCreateNoteIntent: AppIntent {
    static var title: LocalizedStringResource = "Создать заметку в Норе"
    static var description = IntentDescription("Создаёт новую заметку с указанным текстом.")
    static var openAppWhenRun: Bool = true

    @Parameter(title: "Текст заметки")
    var text: String

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let result = NoraShortcutRouter.shared.dispatch(
            NoraShortcutRequest(action: .createNote, argument: text, source: "app_intent")
        )
        return .result(dialog: IntentDialog(stringLiteral: result.message))
    }
}

@available(macOS 13.0, *)
struct NoraAddReminderIntent: AppIntent {
    static var title: LocalizedStringResource = "Добавить напоминание в Норе"
    static var description = IntentDescription("Создаёт напоминание на русском или английском языке.")
    static var openAppWhenRun: Bool = true

    @Parameter(title: "Напоминание")
    var reminder: String

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let result = NoraShortcutRouter.shared.dispatch(
            NoraShortcutRequest(action: .addReminder, argument: reminder, source: "app_intent")
        )
        return .result(dialog: IntentDialog(stringLiteral: result.message))
    }
}

@available(macOS 13.0, *)
struct NoraControlMusicIntent: AppIntent {
    static var title: LocalizedStringResource = "Музыка в Норе"
    static var description = IntentDescription("Управляет воспроизведением: play, pause, toggle, next, previous.")
    static var openAppWhenRun: Bool = false

    @Parameter(title: "Команда", default: "toggle")
    var command: String

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let result = NoraShortcutRouter.shared.dispatch(
            NoraShortcutRequest(action: .controlMusic, argument: command, source: "app_intent")
        )
        return .result(dialog: IntentDialog(stringLiteral: result.message))
    }
}

@available(macOS 13.0, *)
struct NoraRunScenarioIntent: AppIntent {
    static var title: LocalizedStringResource = "Запустить сценарий Норы"
    static var description = IntentDescription("Открывает предпросмотр или запускает сценарий по имени.")
    static var openAppWhenRun: Bool = true

    @Parameter(title: "Название сценария")
    var name: String

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let result = NoraShortcutRouter.shared.dispatch(
            NoraShortcutRequest(action: .runScenario, argument: name, source: "app_intent")
        )
        return .result(dialog: IntentDialog(stringLiteral: result.message))
    }
}

@available(macOS 13.0, *)
struct NoraAppShortcutsProvider: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: NoraQuickAskIntent(),
            phrases: ["Спроси \(.applicationName)", "Быстрый вопрос в \(.applicationName)"],
            shortTitle: "Спросить Нору",
            systemImageName: "sparkles"
        )
        AppShortcut(
            intent: NoraCreateNoteIntent(),
            phrases: ["Заметка в \(.applicationName)", "Создай заметку в \(.applicationName)"],
            shortTitle: "Создать заметку",
            systemImageName: "note.text.badge.plus"
        )
        AppShortcut(
            intent: NoraAddReminderIntent(),
            phrases: ["Напомни в \(.applicationName)", "Новое напоминание в \(.applicationName)"],
            shortTitle: "Напомнить",
            systemImageName: "bell.badge"
        )
        AppShortcut(
            intent: NoraControlMusicIntent(),
            phrases: ["Музыка в \(.applicationName)", "Переключи трек в \(.applicationName)"],
            shortTitle: "Музыка",
            systemImageName: "music.note"
        )
        AppShortcut(
            intent: NoraRunScenarioIntent(),
            phrases: ["Сценарий в \(.applicationName)", "Запусти сценарий в \(.applicationName)"],
            shortTitle: "Сценарий",
            systemImageName: "play.rectangle"
        )
    }
}
#endif
