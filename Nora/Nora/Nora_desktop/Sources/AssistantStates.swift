import Foundation

#if !ASSISTANT_STATES_TEST
import AppKit
#endif

/// Действие, которое пользователь может выполнить прямо из баннера состояния ассистента.
enum AssistantStateAction: Equatable {
    case focusComposer
    case openKeys
    case retry
    case switchModel
    case stop

    var title: String {
        switch self {
        case .focusComposer: return "Написать"
        case .openKeys: return "Открыть настройки"
        case .retry: return "Повторить"
        case .switchModel: return "Сменить модель"
        case .stop: return "Остановить"
        }
    }

    var symbol: String {
        switch self {
        case .focusComposer: return "square.and.pencil"
        case .openKeys: return "key.fill"
        case .retry: return "arrow.clockwise"
        case .switchModel: return "arrow.triangle.2.circlepath"
        case .stop: return "stop.fill"
        }
    }

    var accessibilityLabel: String {
        switch self {
        case .focusComposer: return "Написать сообщение Норе"
        case .openKeys: return "Открыть настройки ключей и моделей"
        case .retry: return "Повторить последний запрос"
        case .switchModel: return "Сменить модель ИИ"
        case .stop: return "Остановить ответ Норы"
        }
    }
}

/// Пять единых состояний вкладки «Ассистент» без тупиков и бесконечной загрузки.
enum AssistantState: Equatable {
    case empty(examples: [String])
    case noKey(providerName: String)
    case noNetwork(detail: String?)
    case modelError(verdict: ConnectionVerdict)
    case waiting(elapsedSeconds: TimeInterval)
}

/// Готовая модель карточки состояния для отображения и тестирования.
struct AssistantStateCardModel: Equatable {
    let title: String
    let message: String
    let detail: String?
    let primaryAction: AssistantStateAction
    let secondaryAction: AssistantStateAction?
    let examples: [String]
    let isBusy: Bool
}

/// Определяет текущее состояние вкладки «Ассистент» и переводит его в тексты и действия.
enum AssistantStateResolver {
    static let waitTimeout: TimeInterval = 45

    static let defaultExamples: [String] = [
        "Разбери этот текст по пунктам",
        "Напиши короткий план на день",
        "Проверь, нет ли ошибок в письме"
    ]

    static func resolve(
        hasMessages: Bool,
        hasKey: Bool,
        providerName: String,
        isWaiting: Bool,
        elapsedSeconds: TimeInterval,
        lastFailure: AITextStream.Failure?,
        lastVerdict: ConnectionVerdict?,
        lastErrorText: String?
    ) -> AssistantState? {
        if isWaiting {
            if elapsedSeconds >= waitTimeout {
                return .noNetwork(detail: "Ответ не пришёл вовремя")
            }
            return .waiting(elapsedSeconds: max(0, elapsedSeconds))
        }

        if !hasKey {
            return .noKey(providerName: providerName)
        }

        if let failure = lastFailure {
            return state(from: ConnectionVerdict.from(failure), providerName: providerName)
        }

        if let verdict = lastVerdict, !verdict.isSuccess {
            return state(from: verdict, providerName: providerName)
        }

        if let errorText = trimmedNonEmpty(lastErrorText) {
            return .modelError(verdict: .serviceError(detail: errorText))
        }

        if !hasMessages {
            return .empty(examples: defaultExamples)
        }

        return nil
    }

    static func cardModel(for state: AssistantState) -> AssistantStateCardModel {
        switch state {
        case .empty(let examples):
            let cleanExamples = examples.compactMap { trimmedNonEmpty($0) }
            return AssistantStateCardModel(
                title: "Начните диалог",
                message: "Напишите задачу или выберите один из примеров ниже — я помогу с текстом, планом или кодом.",
                detail: nil,
                primaryAction: .focusComposer,
                secondaryAction: nil,
                examples: cleanExamples,
                isBusy: false
            )

        case .noKey(let providerName):
            let provider = trimmedNonEmpty(providerName) ?? "выбранного сервиса"
            return AssistantStateCardModel(
                title: "Нет ключа для \(provider)",
                message: "Добавьте ключ API в настройках или выберите локальную модель, чтобы отправлять запросы.",
                detail: nil,
                primaryAction: .openKeys,
                secondaryAction: nil,
                examples: [],
                isBusy: false
            )

        case .noNetwork(let detail):
            let title = "Нет связи с сервисом"
            let message = "Проверьте подключение к интернету и доступность сервиса, затем повторите запрос."
            return AssistantStateCardModel(
                title: title,
                message: message,
                detail: sanitizedDetail(detail, title: title, message: message),
                primaryAction: .retry,
                secondaryAction: nil,
                examples: [],
                isBusy: false
            )

        case .modelError(let verdict):
            let title = verdict.title
            let message = verdict.advice
            return AssistantStateCardModel(
                title: title,
                message: message,
                detail: sanitizedDetail(verdict.detail, title: title, message: message),
                primaryAction: .retry,
                secondaryAction: .switchModel,
                examples: [],
                isBusy: false
            )

        case .waiting(let elapsedSeconds):
            let message = elapsedSeconds >= 10
                ? "Запрос ещё выполняется. Можно подождать или остановить и изменить формулировку."
                : "Собираю ответ — это обычно занимает несколько секунд."
            return AssistantStateCardModel(
                title: "Нора отвечает…",
                message: message,
                detail: nil,
                primaryAction: .stop,
                secondaryAction: nil,
                examples: [],
                isBusy: true
            )
        }
    }

    private static func state(from verdict: ConnectionVerdict, providerName: String) -> AssistantState {
        switch verdict {
        case .noKey:
            return .noKey(providerName: providerName)
        case .noNetwork(let detail):
            return .noNetwork(detail: detail)
        default:
            return .modelError(verdict: verdict)
        }
    }

    private static func trimmedNonEmpty(_ text: String?) -> String? {
        guard let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    private static func sanitizedDetail(_ raw: String?, title: String, message: String) -> String? {
        guard let detail = trimmedNonEmpty(raw) else { return nil }
        let normalized = detail.lowercased()
        if normalized == title.lowercased() || normalized == message.lowercased() {
            return nil
        }
        return detail
    }
}

#if !ASSISTANT_STATES_TEST
/// Баннер единого состояния вкладки «Ассистент» с поддержкой клавиатуры и VoiceOver.
final class AssistantStateBannerView: NSView {
    var onAction: ((AssistantStateAction) -> Void)?
    var onSelectExample: ((String) -> Void)?

    private let stack = NSStackView()
    private let headerRow = NSStackView()
    private let spinner = NSProgressIndicator()
    private let titleLabel = NSTextField(wrappingLabelWithString: "")
    private let messageLabel = NSTextField(wrappingLabelWithString: "")
    private let detailLabel = NSTextField(wrappingLabelWithString: "")
    private let examplesStack = NSStackView()
    private let actionsRow = NSStackView()

    private var currentModel: AssistantStateCardModel?
    private var primaryAction: AssistantStateAction?
    private var secondaryAction: AssistantStateAction?

    override var acceptsFirstResponder: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }

    func apply(_ state: AssistantState?) {
        apply(model: state.map(AssistantStateResolver.cardModel(for:)))
    }

    func apply(model: AssistantStateCardModel?) {
        currentModel = model
        guard let model else {
            isHidden = true
            spinner.stopAnimation(nil)
            return
        }

        isHidden = false
        titleLabel.stringValue = model.title
        messageLabel.stringValue = model.message
        detailLabel.stringValue = model.detail ?? ""
        detailLabel.isHidden = model.detail == nil

        spinner.isHidden = !model.isBusy
        if model.isBusy {
            spinner.startAnimation(nil)
        } else {
            spinner.stopAnimation(nil)
        }

        rebuildExamples(model.examples)
        rebuildActions(primary: model.primaryAction, secondary: model.secondaryAction)

        setAccessibilityRole(.group)
        setAccessibilityLabel(model.title)
        applyColors()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func setup() {
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = DesignSystem.Radius.card
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 1

        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = DesignSystem.Spacing.small
        stack.translatesAutoresizingMaskIntoConstraints = false

        headerRow.orientation = .horizontal
        headerRow.alignment = .centerY
        headerRow.spacing = DesignSystem.Spacing.small
        headerRow.translatesAutoresizingMaskIntoConstraints = false

        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        spinner.translatesAutoresizingMaskIntoConstraints = false
        spinner.setAccessibilityElement(false)

        titleLabel.font = DesignSystem.Text.heading.font
        titleLabel.maximumNumberOfLines = 0
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        messageLabel.font = DesignSystem.Text.body.font
        messageLabel.maximumNumberOfLines = 0
        messageLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        detailLabel.font = DesignSystem.Text.caption.font
        detailLabel.maximumNumberOfLines = 0
        detailLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        examplesStack.orientation = .vertical
        examplesStack.alignment = .leading
        examplesStack.spacing = DesignSystem.Spacing.half
        examplesStack.translatesAutoresizingMaskIntoConstraints = false

        actionsRow.orientation = .horizontal
        actionsRow.alignment = .centerY
        actionsRow.spacing = DesignSystem.Spacing.small
        actionsRow.translatesAutoresizingMaskIntoConstraints = false

        headerRow.addArrangedSubview(spinner)
        headerRow.addArrangedSubview(titleLabel)

        stack.addArrangedSubview(headerRow)
        stack.addArrangedSubview(messageLabel)
        stack.addArrangedSubview(detailLabel)
        stack.addArrangedSubview(examplesStack)
        stack.addArrangedSubview(actionsRow)

        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: DesignSystem.Spacing.control),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: DesignSystem.Spacing.control),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -DesignSystem.Spacing.control),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -DesignSystem.Spacing.control),
            examplesStack.widthAnchor.constraint(equalTo: stack.widthAnchor)
        ])

        applyColors()
    }

    private func rebuildExamples(_ examples: [String]) {
        examplesStack.arrangedSubviews.forEach {
            examplesStack.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }
        examplesStack.isHidden = examples.isEmpty
        for example in examples {
            let button = makeAccessibleButton(
                title: example,
                symbol: "text.bubble",
                accessibilityLabel: "Подставить пример: \(example)",
                role: .secondary,
                action: #selector(exampleTapped(_:))
            )
            button.identifier = NSUserInterfaceItemIdentifier(example)
            examplesStack.addArrangedSubview(button)
        }
    }

    private func rebuildActions(primary: AssistantStateAction, secondary: AssistantStateAction?) {
        primaryAction = primary
        secondaryAction = secondary
        actionsRow.arrangedSubviews.forEach {
            actionsRow.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }

        let primaryButton = makeAccessibleButton(
            title: primary.title,
            symbol: primary.symbol,
            accessibilityLabel: primary.accessibilityLabel,
            role: primary == .stop ? .danger : .primary,
            action: #selector(primaryTapped)
        )
        actionsRow.addArrangedSubview(primaryButton)

        if let secondary {
            let secondaryButton = makeAccessibleButton(
                title: secondary.title,
                symbol: secondary.symbol,
                accessibilityLabel: secondary.accessibilityLabel,
                role: .secondary,
                action: #selector(secondaryTapped)
            )
            actionsRow.addArrangedSubview(secondaryButton)
        }
    }

    private func makeAccessibleButton(
        title: String,
        symbol: String,
        accessibilityLabel: String,
        role: DesignSystem.ButtonRole,
        action: Selector
    ) -> NSButton {
        let button = NSButton(title: title, target: self, action: action)
        button.bezelStyle = .rounded
        button.isBordered = true
        button.translatesAutoresizingMaskIntoConstraints = false
        button.focusRingType = .default
        button.font = DesignSystem.Text.body.font
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        button.imagePosition = .imageLeading
        button.setAccessibilityLabel(accessibilityLabel)
        button.toolTip = accessibilityLabel

        let targetSize = DesignSystem.minimumTarget
        NSLayoutConstraint.activate([
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: targetSize),
            button.widthAnchor.constraint(greaterThanOrEqualToConstant: targetSize)
        ])

        if role == .primary {
            button.keyEquivalent = "\r"
        }
        return button
    }

    private func applyColors() {
        let isLight = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .aqua
        layer?.backgroundColor = DesignSystem.surface.resolve(isLight).cgColor
        layer?.borderColor = DesignSystem.separator.resolve(isLight).withAlphaComponent(0.35).cgColor
        titleLabel.textColor = DesignSystem.ink.resolve(isLight)
        messageLabel.textColor = DesignSystem.secondaryInk.resolve(isLight)
        detailLabel.textColor = DesignSystem.muted.resolve(isLight)
    }

    @objc private func primaryTapped() {
        guard let primaryAction else { return }
        onAction?(primaryAction)
    }

    @objc private func secondaryTapped() {
        guard let secondaryAction else { return }
        onAction?(secondaryAction)
    }

    @objc private func exampleTapped(_ sender: NSButton) {
        guard let example = sender.identifier?.rawValue, !example.isEmpty else { return }
        onSelectExample?(example)
    }
}
#endif
