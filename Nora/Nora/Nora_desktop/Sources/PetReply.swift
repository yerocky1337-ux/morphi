import AppKit

// MARK: - Ответ Норе прямо у аватара

/// Окно Норы на рабочем столе. Становится главным только пока человек пишет ответ:
/// в остальное время не отбирает клавиатуру у других программ.
/// Панель, а не обычное окно: только «неактивирующая» панель macOS показывает поверх чужих
/// полноэкранных приложений — так Нора ходит за вами и в полноэкранном режиме.
final class PetWindow: NSPanel {
    var acceptsTyping = false
    override var canBecomeKey: Bool { acceptsTyping }
    override var canBecomeMain: Bool { false }
}

/// Быстрые ответы на реплику питомца и поле для своего ответа.
final class PetReplyBar: NSView, NSTextFieldDelegate {

    /// Ответ готов: текст кнопки или то, что человек написал.
    var onReply: ((String) -> Void)?
    /// Открыли или закрыли поле ввода: окну нужно стать главным, а облачку — не исчезать.
    var onTypingChanged: ((Bool) -> Void)?

    private let chips = NSStackView.horizontal(spacing: 5)
    private let field = NSTextField()
    private(set) var typing = false

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        chips.translatesAutoresizingMaskIntoConstraints = false
        chips.alignment = .centerY
        addSubview(chips)
        field.translatesAutoresizingMaskIntoConstraints = false
        field.placeholderString = "Ответить Норе…"
        field.font = Theme.text(12.5)
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.textColor = NSColor(calibratedWhite: 0.95, alpha: 1)
        field.placeholderAttributedString = NSAttributedString(string: "Ответить Норе…", attributes: [
            .foregroundColor: NSColor(calibratedWhite: 1, alpha: 0.45), .font: Theme.text(12.5),
        ])
        field.delegate = self
        field.cell?.isScrollable = true
        field.isHidden = true
        let fieldBox = Self.capsule()
        fieldBox.identifier = NSUserInterfaceItemIdentifier("reply-field")
        fieldBox.isHidden = true
        fieldBox.addSubview(field)
        addSubview(fieldBox)
        NSLayoutConstraint.activate([
            chips.centerXAnchor.constraint(equalTo: centerXAnchor),
            chips.topAnchor.constraint(equalTo: topAnchor),
            chips.bottomAnchor.constraint(equalTo: bottomAnchor),
            chips.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor),
            fieldBox.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            fieldBox.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            fieldBox.centerYAnchor.constraint(equalTo: centerYAnchor),
            fieldBox.heightAnchor.constraint(equalToConstant: 28),
            field.leadingAnchor.constraint(equalTo: fieldBox.leadingAnchor, constant: 12),
            field.trailingAnchor.constraint(equalTo: fieldBox.trailingAnchor, constant: -12),
            field.centerYAnchor.constraint(equalTo: fieldBox.centerYAnchor),
            heightAnchor.constraint(equalToConstant: 28),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    /// Быстрые ответы под реплику — по смыслу вопроса: «как дела?» → «Хорошо», «Так себе»;
    /// «чай или кофе?» → «Чай», «Кофе»; «включить музыку?» → «Включи», «Не надо» и т. д.
    static func quickReplies(for line: String) -> [String] {
        let low = line.lowercased()
        func has(_ words: String...) -> Bool { words.contains { low.contains($0) } }

        if has("ё посидим", "минутку или", "планируешь посидеть") { return ["Ещё немного", "На сегодня всё"] }
        // «…чай или кофе?» — варианты из самого вопроса.
        if line.contains("?"), let choice = choiceOptions(in: line) { return choice }
        if has("как дела", "как ты", "как настроение", "как день", "как спалось", "как самочувствие") {
            return ["Отлично", "Так себе"]
        }
        if has("погладь", "погладишь", "обними") { return ["Погладить", "Потом"] }
        if has("музык", "песн", "трек", "послушаем", "плейлист") { return ["Включи", "Не надо"] }
        if has("перерыв", "отдохн", "передохн", "разомнись", "встань", "попей", "водичк", "чаю", "кофе") {
            return ["Сейчас", "Позже"]
        }
        if has("напомн", "таймер", "будильник") { return ["Да, напомни", "Не нужно"] }
        if has("погод", "зонт", "холодно", "жарко") { return ["Спасибо", "Какая погода?"] }
        if has("спокойной ночи", "спать", "поздно") { return ["Спокойной ночи", "Ещё посижу"] }
        if has("доброе утро", "проснул") { return ["Доброе утро", "Ещё сплю"] }
        if has("предлага", "может, ", "давай", "хочешь", "хочется", "не хочешь") { return ["Давай", "Не сейчас"] }
        if line.contains("?") {
            // Открытый вопрос («что», «как», «почему»…) — «да/нет» не подходят.
            let open = ["что ", "что?", "как ", "почему", "зачем", "где", "когда", "кто", "какой", "какая", "какое",
                        "какие", "сколько", "чем "]
            if open.contains(where: { low.hasPrefix($0) || low.contains(" " + $0) }) { return ["Расскажи", "Не знаю"] }
            return ["Да", "Нет"]
        }
        if has("ура", "получилось", "молодец", "умница") { return ["Спасибо!", "Ты тоже"] }
        if has("груст", "одиноко", "печаль") { return ["Я рядом", "Что случилось?"] }
        if has("скучно", "скуча") { return ["Поболтаем", "Включи музыку"] }
        if has("устала", "устал", "сонн", "зева", "выдохлась") { return ["Отдохни", "Держись"] }
        if has("голодн", "есть хочу", "покушать", "перекус") { return ["Пора поесть", "Потом"] }
        if has("шутк", "анекдот", "ха-ха", "хаха", "смешно") { return ["Ха-ха", "Ещё одну"] }
        if has("не забудь", "напоминаю", "не забыл") { return ["Помню", "Напомни позже"] }
        if has("работ", "дела", "задач", "учёб", "учеб", "домашк") { return ["Помоги мне", "Всё под контролем"] }
        if has("знаешь", "интересн", "факт", "оказывается", "смотри") { return ["Интересно", "Расскажи ещё"] }
        if has("красив", "нравишься", "люблю", "обожаю", "милый", "милая") { return ["Спасибо!", "Ты тоже"] }
        if has("привет", "здравствуй", "приветик") { return ["Привет!", "Как ты?"] }
        if has("пока", "до встречи", "до завтра") { return ["Пока!", "До завтра"] }
        if has("извини", "прости") { return ["Ничего страшного", "Всё хорошо"] }
        return ["Спасибо", "Расскажи ещё"]
    }

    /// Варианты из вопроса «X или Y?»: последние слова до и после «или». nil — не такой вопрос.
    static func choiceOptions(in line: String) -> [String]? {
        guard let question = line.split(separator: "?").first,
              let range = question.range(of: " или ", options: .caseInsensitive) else { return nil }
        let before = question[..<range.lowerBound].split(whereSeparator: { " ,—:".contains($0) }).last
        let after = question[range.upperBound...].split(whereSeparator: { " ,—:".contains($0) }).first
        guard let before, let after, before.count > 1, after.count > 1, before.count < 20, after.count < 20 else { return nil }
        return [String(before).capitalized(with: Locale(identifier: "ru_RU")),
                String(after).capitalized(with: Locale(identifier: "ru_RU"))]
    }

    /// Показать ответы под новой репликой.
    func show(for line: String) {
        setTyping(false)
        chips.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let concise = PetWindowController.displayedRemark(line)
        for title in concise.contains("?") ? Self.quickReplies(for: concise) : [] {
            chips.addArrangedSubview(chip(title, symbol: nil, action: #selector(quickTapped(_:))))
        }
        let write = chip("", symbol: "arrowshape.turn.up.left", action: #selector(startTyping))
        write.toolTip = "Ответить своими словами"
        write.setAccessibilityLabel("Ответить своими словами")
        chips.addArrangedSubview(write)
    }

    private func chip(_ title: String, symbol: String?, action: Selector) -> NSButton {
        let button = NSButton(title: title, target: self, action: action)
        button.isBordered = false
        button.translatesAutoresizingMaskIntoConstraints = false
        button.font = Theme.text(11, .medium)
        button.contentTintColor = PetBubbleView.speechColor
        button.attributedTitle = NSAttributedString(string: title, attributes: [
            .foregroundColor: NSColor(calibratedWhite: 0.97, alpha: 1), .font: Theme.text(11, .medium),
        ])
        if let symbol {
            button.image = NSImage(compatSymbol: symbol, accessibilityDescription: nil)
            button.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 10.5, weight: .semibold)
            button.imagePosition = title.isEmpty ? .imageOnly : .imageLeading
            button.imageHugsTitle = true
        }
        button.wantsLayer = true
        button.layer?.cornerRadius = 13
        button.layer?.backgroundColor = PetBubbleView.surface.cgColor
        button.layer?.borderWidth = 0.75
        button.layer?.borderColor = PetBubbleView.speechColor.withAlphaComponent(0.16).cgColor
        let width = title.isEmpty ? 24 : (title as NSString).size(withAttributes: [.font: button.font ?? Theme.text(11)]).width + 20
        button.widthAnchor.constraint(equalToConstant: ceil(width)).isActive = true
        button.heightAnchor.constraint(equalToConstant: 24).isActive = true
        let spoken = title.isEmpty ? "Ответить своими словами" : "Ответить «\(title)»"
        button.toolTip = spoken
        button.setAccessibilityLabel(spoken)
        return button
    }

    private static func capsule() -> NSView {
        let view = NSView()
        view.translatesAutoresizingMaskIntoConstraints = false
        view.wantsLayer = true
        view.layer?.cornerRadius = 14
        view.layer?.backgroundColor = PetBubbleView.surface.cgColor
        view.layer?.borderWidth = 0.75
        view.layer?.borderColor = PetBubbleView.speechColor.withAlphaComponent(0.24).cgColor
        return view
    }

    @objc private func quickTapped(_ sender: NSButton) {
        onReply?(sender.title)
    }

    @objc private func startTyping() { setTyping(true) }

    func dismiss() {
        isHidden = true
        setTyping(false)
    }

    private func setTyping(_ on: Bool) {
        guard on != typing else { return }
        typing = on
        chips.isHidden = on
        field.isHidden = !on
        subviews.first { $0.identifier?.rawValue == "reply-field" }?.isHidden = !on
        field.stringValue = ""
        onTypingChanged?(on)
        if on {
            DispatchQueue.main.async { [weak self] in
                guard let self, self.typing, !self.isHiddenOrHasHiddenAncestor, self.window?.isVisible == true else { return }
                self.window?.makeFirstResponder(self.field)
            }
        }
    }

    /// Return — отправить, Esc — передумать.
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(NSResponder.insertNewline(_:)) {
            let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            setTyping(false)
            if !text.isEmpty { onReply?(text) }
            return true
        }
        if selector == #selector(NSResponder.cancelOperation(_:)) {
            setTyping(false)
            return true
        }
        return false
    }
}
