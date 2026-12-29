import Foundation
#if !MEMORY_ARCHIVE_TEST
import AppKit
#endif

// MARK: - Настройки сводки памяти

struct MemorySummarySettings: Codable, Equatable {
    static let thresholdRange = 4...200

    var enabled: Bool
    var messageThreshold: Int {
        didSet {
            messageThreshold = Self.clamp(messageThreshold)
        }
    }

    init(enabled: Bool = true, messageThreshold: Int = 20) {
        self.enabled = enabled
        self.messageThreshold = Self.clamp(messageThreshold)
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        let rawThreshold = try container.decodeIfPresent(Int.self, forKey: .messageThreshold) ?? 20
        self.init(enabled: enabled, messageThreshold: rawThreshold)
    }

    private static func clamp(_ value: Int) -> Int {
        min(max(value, thresholdRange.lowerBound), thresholdRange.upperBound)
    }
}

// MARK: - Модели сводки

struct MemorySummaryTurn: Equatable {
    let said: String
    let reply: String

    init(said: String, reply: String = "") {
        self.said = said
        self.reply = reply
    }
}

struct MemorySummaryProposal: Equatable, Identifiable {
    let id: UUID
    let chatID: String
    let fingerprint: String
    let candidates: [MemoryItem]
}

// MARK: - Движок локальной сводки памяти

final class MemorySummaryEngine {
    static let summarySource = "сводка"

    var settings: MemorySummarySettings

    private(set) var dismissedChatIDs: Set<String> = []
    private(set) var snoozedChatIDs: Set<String> = []
    private(set) var proposedFingerprints: Set<String> = []

    init(settings: MemorySummarySettings = MemorySummarySettings()) {
        self.settings = settings
    }

    func dismiss(chatID: String) {
        dismissedChatIDs.insert(chatID)
    }

    func snooze(chatID: String) {
        snoozedChatIDs.insert(chatID)
    }

    func propose(
        chatID: String,
        turns: [MemorySummaryTurn],
        existing: [MemoryItem],
        now: Date = Date()
    ) -> MemorySummaryProposal? {
        guard settings.enabled,
              turns.count >= settings.messageThreshold,
              !dismissedChatIDs.contains(chatID),
              !snoozedChatIDs.contains(chatID) else {
            return nil
        }

        let candidates = extractCandidates(from: turns, existing: existing, now: now)
        guard !candidates.isEmpty else { return nil }

        let fingerprint = Self.fingerprint(for: candidates)
        guard !proposedFingerprints.contains(fingerprint) else { return nil }

        proposedFingerprints.insert(fingerprint)
        return MemorySummaryProposal(
            id: UUID(),
            chatID: chatID,
            fingerprint: fingerprint,
            candidates: candidates
        )
    }

    func apply(
        _ proposal: MemorySummaryProposal,
        into existing: [MemoryItem]
    ) -> (updated: [MemoryItem], addedIDs: [String]) {
        let plan = MemoryArchive(items: proposal.candidates).plan(into: existing, merge: true)
        let addedIDs = plan.result.dropFirst(existing.count).map(\.id)
        return (updated: plan.result, addedIDs: addedIDs)
    }

    func undo(addedIDs: [String], from items: [MemoryItem]) -> [MemoryItem] {
        let removed = Set(addedIDs)
        guard !removed.isEmpty else { return items }
        return items.filter { !removed.contains($0.id) }
    }

    // MARK: - Локальное извлечение фактов (без сетевых вызовов)

    func extractCandidates(
        from turns: [MemorySummaryTurn],
        existing: [MemoryItem],
        now: Date = Date()
    ) -> [MemoryItem] {
        var seenKeys = Set(existing.map(Self.normalizedKey))
        var candidates: [MemoryItem] = []

        for turn in turns {
            guard let rawFact = extractFact(from: turn.said) else { continue }
            let formatted = MemoryParser.phrase(rawFact)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard formatted.count >= 4 else { continue }

            let category = MemoryCategory.guess(formatted).rawValue
            let item = MemoryItem(
                id: UUID().uuidString,
                text: formatted,
                category: category,
                created: now,
                source: Self.summarySource
            )

            let key = Self.normalizedKey(item)
            guard !seenKeys.contains(key) else { continue }
            seenKeys.insert(key)
            candidates.append(item)
        }

        return candidates
    }

    private func extractFact(from raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.hasSuffix("?") else { return nil }

        let cleaned = trimmed.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        let lower = cleaned.lowercased()
        guard !lower.isEmpty, !Self.isBoilerplate(lower), !Self.isQuestion(lower) else {
            return nil
        }

        if let intent = MemoryParser.intent(trimmed) {
            switch intent {
            case .remember(let fact):
                return fact
            case .recall, .forget, .name:
                return nil
            }
        }

        let words = cleaned.split(whereSeparator: \.isWhitespace)
        guard words.count >= 2, words.count <= 24 else { return nil }

        if Self.matchesFactualStatement(lower) {
            return cleaned
        }
        return nil
    }

    private static func isBoilerplate(_ lower: String) -> Bool {
        let exact: Set<String> = [
            "привет", "здравствуй", "здравствуйте", "спасибо", "благодарю", "пожалуйста",
            "ок", "окей", "ладно", "хорошо", "понял", "понятно", "ясно", "да", "нет",
            "угу", "ага", "пока", "до свидания", "доброе утро", "добрый день",
            "добрый вечер", "спокойной ночи"
        ]
        if exact.contains(lower) { return true }

        let commandPrefixes = [
            "помоги ", "сделай ", "открой ", "покажи ", "найди ", "включи ",
            "выключи ", "проверь ", "запусти ", "напиши ", "объясни ", "расскажи "
        ]
        return commandPrefixes.contains { lower.hasPrefix($0) }
    }

    private static func isQuestion(_ lower: String) -> Bool {
        let questionPrefixes = [
            "как ", "почему ", "зачем ", "что ", "когда ", "где ", "кто ",
            "какой ", "какая ", "какое ", "какие ", "можно ли ", "подскажи "
        ]
        return questionPrefixes.contains { lower.hasPrefix($0) }
    }

    private static func matchesFactualStatement(_ lower: String) -> Bool {
        let markers = [
            // Проекты
            "проект", "работаю над ", "делаю ", "разрабатываю ", "пишу на ", "пишу приложение",
            "запускаю ", "собираю ", "релиз ",
            // Договорённости
            "договорились", "договорился", "договорилась", "решили ", "согласовали",
            "используем ", "переходим на ", "выбрали ",
            // Предпочтения
            "предпочитаю ", "мне удобнее", "привык ", "привыкла ", "обычно ",
            "я люблю ", "я не люблю ", "мне нравится ", "мне не нравится ", "обожаю ",
            // Сроки и дедлайны
            "дедлайн", "срок ", "до конца ", "нужно успеть ", "сдать ",
            "к понедельнику", "ко вторнику", "к среде", "к четвергу",
            "к пятнице", "к субботе", "к воскресенью",
            "в понедельник", "во вторник", "в среду", "в четверг",
            "в пятницу", "в субботу", "в воскресенье",
            "на следующей неделе"
        ]
        return markers.contains { lower.contains($0) }
    }

    static func normalizedKey(_ item: MemoryItem) -> String {
        let text = item.text.precomposedStringWithCanonicalMapping
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
            .lowercased()
        return item.category + "\u{0}" + text
    }

    static func fingerprint(for items: [MemoryItem]) -> String {
        items.map(normalizedKey)
            .sorted()
            .joined(separator: "\n")
    }
}

// MARK: - Баннер сводки памяти в окне ассистента

#if !MEMORY_ARCHIVE_TEST
final class MemorySummaryCardView: NSView {
    var onApply: (() -> Void)?
    var onSnooze: (() -> Void)?
    var onDismiss: (() -> Void)?

    private let titleLabel = NSTextField(labelWithString: "Сохранить важное из разговора?")
    private let factsStack = NSStackView()
    private let applyButton = NSButton(title: "Добавить в память", target: nil, action: nil)
    private let snoozeButton = NSButton(title: "Не сейчас", target: nil, action: nil)
    private let dismissButton = NSButton(title: "Не надо", target: nil, action: nil)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }

    func configure(with proposal: MemorySummaryProposal) {
        for view in factsStack.arrangedSubviews {
            factsStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        for item in proposal.candidates.prefix(5) {
            let line = NSTextField(wrappingLabelWithString: "• " + item.text)
            line.font = .systemFont(ofSize: 12.5)
            line.textColor = .secondaryLabelColor
            factsStack.addArrangedSubview(line)
        }
        if proposal.candidates.count > 5 {
            let more = NSTextField(labelWithString: "И ещё \(proposal.candidates.count - 5)…")
            more.font = .systemFont(ofSize: 11.5)
            more.textColor = .tertiaryLabelColor
            factsStack.addArrangedSubview(more)
        }
    }

    private func setup() {
        wantsLayer = true
        layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
        layer?.cornerRadius = 12
        layer?.borderWidth = 1
        layer?.borderColor = NSColor.separatorColor.cgColor

        titleLabel.font = .systemFont(ofSize: 13.5, weight: .semibold)
        titleLabel.textColor = .labelColor

        factsStack.orientation = .vertical
        factsStack.alignment = .leading
        factsStack.spacing = 4

        configureButton(applyButton, title: "Добавить в память", action: #selector(handleApply), primary: true)
        configureButton(snoozeButton, title: "Не сейчас", action: #selector(handleSnooze), primary: false)
        configureButton(dismissButton, title: "Не надо", action: #selector(handleDismiss), primary: false)

        let buttons = NSStackView(views: [applyButton, snoozeButton, dismissButton, NSView()])
        buttons.orientation = .horizontal
        buttons.spacing = 8

        let container = NSStackView(views: [titleLabel, factsStack, buttons])
        container.orientation = .vertical
        container.alignment = .leading
        container.spacing = 8
        container.translatesAutoresizingMaskIntoConstraints = false

        addSubview(container)
        NSLayoutConstraint.activate([
            container.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            container.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            container.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            container.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12)
        ])
    }

    private func configureButton(_ button: NSButton, title: String, action: Selector, primary: Bool) {
        button.title = title
        button.target = self
        button.action = action
        button.bezelStyle = .rounded
        button.setAccessibilityLabel(title)
        if primary {
            button.keyEquivalent = "\r"
        }
        button.translatesAutoresizingMaskIntoConstraints = false
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
    }

    @objc private func handleApply() { onApply?() }
    @objc private func handleSnooze() { onSnooze?() }
    @objc private func handleDismiss() { onDismiss?() }
}
#endif
