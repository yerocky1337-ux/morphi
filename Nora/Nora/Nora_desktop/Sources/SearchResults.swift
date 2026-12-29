import AppKit

// MARK: - Поиск как в настройках iPhone

/// Что нашлось: название, путь («Устройство › Ресурсы») и куда вести.
struct SearchHit {
    enum Target {
        /// Раздел целиком.
        case section(Int)
        case gestures
        /// Строка или карточка внутри раздела — её подсветим.
        case item(Int, NSView)
        /// Вкладка настроек.
        case settings(String, section: String? = nil)
        case note(UUID, query: String)
        case todo(String)
        case event(String)
        case shortcut(UUID)
        case textTemplate(UUID)
        case textTemplatesPanel
        case application(URL)
        case file(URL)
        case command(AppCommand)
        case phrase(String)
        case chat(String, exchange: Int, mine: Bool)
    }

    let title: String
    let path: String
    let symbol: String
    let target: Target
    /// Чем меньше, тем выше в списке: начало названия, начало слова, просто совпадение.
    let rank: Int

    var identity: String {
        switch target {
        case .application(let url): return "application:\(url.standardizedFileURL.path)"
        case .gestures: return "window:gestures"
        case .file(let url): return "file:\(url.standardizedFileURL.path)"
        case .phrase(let text): return "phrase:" + text
        case .command(let command): return "command:\(command.id)"
        case .note(let id, _): return "note:\(id)"
        case .todo(let id): return "todo:\(id)"
        case .event(let id): return "event:\(id)"
        case .shortcut(let id): return "shortcut:\(id)"
        case .textTemplate(let id): return "textTemplate:\(id)"
        case .textTemplatesPanel: return "window:textTemplates"
        case .settings(let tab, let section): return "settings:\(tab)|\(section ?? "")|\(title)"
        case .chat(let id, let exchange, let mine): return "chat:\(id):\(exchange):\(mine)"
        default: return "screen:\(path)|\(title)"
        }
    }

    static func precedes(_ lhs: Self, _ rhs: Self) -> Bool {
        (lhs.rank, lhs.title.count, lhs.title, lhs.identity) < (rhs.rank, rhs.title.count, rhs.title, rhs.identity)
    }

    static func quickPhrase(_ input: String, scope: PaletteSearchScope) -> Self? {
        guard scope.includes(.commands) else { return nil }
        let raw = input.trimmingCharacters(in: .whitespacesAndNewlines)
        switch QuickPhrase.parse(raw) {
        case .timer(let seconds):
            let formatter = DateComponentsFormatter()
            formatter.unitsStyle = .abbreviated
            formatter.allowedUnits = [.hour, .minute, .second]
            let duration = formatter.string(from: TimeInterval(seconds))
            return SearchHit(title: "Запустить таймер на " + (duration ?? raw),
                path: "Быстрая фраза · Enter для запуска", symbol: "timer", target: .phrase(raw), rank: -1)
        case .reminder(let schedule):
            let due = DateFormatter.localizedString(from: schedule.due, dateStyle: .medium, timeStyle: .short)
            return SearchHit(title: schedule.text.isEmpty ? "Что напомнить?" : schedule.text,
                path: "Напоминание · " + due + " · Подтвердить…", symbol: "bell", target: .phrase(raw), rank: -1)
        case nil: return nil
        }
    }

    static func queryText(_ input: String) -> String {
        input.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased()
    }

    /// Совпадение учитывает регистр, диакритику и русское написание латинских названий.
    static func matchRange(in text: String, query: String) -> Range<String.Index>? {
        let query = queryText(query)
        guard !query.isEmpty else { return nil }
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        if let match = text.range(of: query, options: options) { return match }
        let transliterated = latin(query)
        guard !transliterated.isEmpty, transliterated != query else { return nil }
        return text.range(of: transliterated, options: options)
    }

    static func rank(of text: String, query: String) -> Int? {
        guard let range = matchRange(in: text, query: query) else { return nil }
        if range.lowerBound == text.startIndex { return range.upperBound == text.endIndex ? -1 : 0 }
        let before = text[text.index(before: range.lowerBound)]
        return before.isLetter || before.isNumber ? 2 : 1
    }

    /// Русские буквы латиницей, как их обычно пишут в названиях: «телеграм» → «telegram».
    static func latin(_ text: String) -> String {
        let map: [Character: String] = ["а": "a", "б": "b", "в": "v", "г": "g", "д": "d", "е": "e", "ё": "e", "ж": "zh",
            "з": "z", "и": "i", "й": "y", "к": "k", "л": "l", "м": "m", "н": "n", "о": "o", "п": "p", "р": "r",
            "с": "s", "т": "t", "у": "u", "ф": "f", "х": "h", "ц": "c", "ч": "ch", "ш": "sh", "щ": "sch", "ы": "y",
            "э": "e", "ю": "yu", "я": "ya", "ь": "", "ъ": ""]
        return text.map { map[$0] ?? String($0) }.joined()
    }
}

struct SearchContentQuery {
    let text: String
    let patterns: [NSRegularExpression]

    init(_ text: String) {
        self.text = text
        let latin = SearchHit.latin(text)
        let forms = latin == text ? [text] : [text, latin]
        patterns = forms.compactMap { form in
            let words = form.split(whereSeparator: \.isWhitespace)
            guard !words.isEmpty else { return nil }
            let pattern = words.map { NSRegularExpression.escapedPattern(for: String($0)) }.joined(separator: #"\s+"#)
            return try? NSRegularExpression(pattern: pattern, options: .caseInsensitive)
        }
    }

    func range(in text: String) -> Range<String.Index>? {
        let full = NSRange(text.startIndex..., in: text)
        for pattern in patterns {
            guard let match = pattern.firstMatch(in: text, range: full) else { continue }
            if let range = Range(match.range, in: text) { return range }
        }
        return nil
    }

    func match(in text: String) -> (preview: String, rank: Int)? {
        guard let match = range(in: text) else { return nil }
        let rank: Int
        if match.lowerBound == text.startIndex {
            rank = 0
        } else {
            let before = text[text.index(before: match.lowerBound)]
            rank = before.isLetter || before.isNumber ? 2 : 1
        }
        let start = text.index(match.lowerBound, offsetBy: -22, limitedBy: text.startIndex) ?? text.startIndex
        let end = text.index(match.upperBound, offsetBy: 55, limitedBy: text.endIndex) ?? text.endIndex
        let preview = text[start..<end].split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return ((start == text.startIndex ? "" : "…") + preview + (end == text.endIndex ? "" : "…"), rank)
    }
}

/// Выпадающий список под строкой поиска: значок, название с выделенным совпадением и путь.
/// Стрелки выбирают, Enter открывает, Esc закрывает — как поиск в настройках iPhone.
final class SearchResultsPanel: NSView {

    var onPick: ((SearchHit) -> Void)?
    var onScopeChange: ((PaletteSearchScope) -> Void)?
    private let scopes: NSSegmentedControl
    private static let filtersHeight: CGFloat = 40
    private let list = NSStackView.vertical(spacing: 2, alignment: .leading)
    private var rows: [HoverRowView] = []
    private var displayedQuery = ""
    private var displayedScope: PaletteSearchScope?
    private var userMovedSelection = false
    private var panelHeight: NSLayoutConstraint!
    private(set) var hits: [SearchHit] = []
    private(set) var selected = 0

    init() {
        scopes = NSSegmentedControl(labels: PaletteSearchScope.allCases.map { Localizer.shared.translate($0.title) },
                                    trackingMode: .selectOne, target: nil, action: nil)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        // Список лежит поверх экрана — фон плотный, иначе сквозь него читаются заголовки.
        wantsLayer = true
        layer?.cornerRadius = 14
        layer?.cornerCurve = .continuous
        layer?.backgroundColor = Theme.cardStrong.withAlphaComponent(0.99).cgColor
        layer?.borderWidth = 1
        layer?.borderColor = Theme.veil(0.12).cgColor
        shadow = NSShadow()
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.35
        layer?.shadowRadius = 18
        layer?.shadowOffset = CGSize(width: 0, height: -6)
        list.translatesAutoresizingMaskIntoConstraints = false
        list.edgeInsets = NSEdgeInsets(top: 6, left: 6, bottom: 6, right: 6)
        let (scroll, _) = makePanelScroll(list)
        addSubview(scroll)
        scopes.target = self
        scopes.action = #selector(filterChanged(_:))
        scopes.segmentDistribution = .fillEqually
        scopes.toolTip = Localizer.shared.translate("Tab и Shift-Tab переключают категории")
        scopes.setAccessibilityLabel(Localizer.shared.translate("Категории поиска"))
        scopes.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scopes)
        scroll.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            scopes.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            scopes.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            scopes.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            scroll.topAnchor.constraint(equalTo: topAnchor, constant: Self.filtersHeight),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        panelHeight = heightAnchor.constraint(equalToConstant: Self.filtersHeight + 52)
        panelHeight.isActive = true
        setAccessibilityRole(.group)
        setAccessibilityLabel("Результаты поиска")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    // Щелчки по списку не уходят в окно под ним.
    override var mouseDownCanMoveWindow: Bool { false }

    @objc private func filterChanged(_ sender: NSSegmentedControl) {
        guard let scope = PaletteSearchScope(rawValue: sender.selectedSegment) else { return }
        onScopeChange?(scope)
    }

    func show(_ hits: [SearchHit], query: String, scope: PaletteSearchScope, searchingFiles: Bool) {
        let sameSearch = displayedQuery == query && displayedScope == scope
        let previous = sameSearch && userMovedSelection && self.hits.indices.contains(selected) ? self.hits[selected] : nil
        scopes.selectedSegment = scope.rawValue
        self.hits = hits
        displayedQuery = query
        displayedScope = scope
        let kept = previous.flatMap { prior in hits.firstIndex { $0.identity == prior.identity } }
        userMovedSelection = kept != nil
        selected = kept ?? 0
        list.arrangedSubviews.forEach { $0.removeFromSuperview() }
        rows = []
        panelHeight.constant = Self.filtersHeight + CGFloat(min(max(hits.count, 1), 5) * 46 + 12)
        if hits.isEmpty {
            let message = query.isEmpty ? "Введите запрос" : searchingFiles ? "Ищем файлы…" : "Ничего не нашлось"
            let empty = makeLabel(Localizer.shared.translate(message), font: Theme.text(13), color: Theme.textDim)
            let holder = HoverRowView()
            holder.addSubview(empty)
            empty.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                holder.heightAnchor.constraint(equalToConstant: 40),
                empty.leadingAnchor.constraint(equalTo: holder.leadingAnchor, constant: 12),
                empty.centerYAnchor.constraint(equalTo: holder.centerYAnchor),
            ])
            add(holder)
        }
        for (index, hit) in hits.enumerated() {
            let row = HoverRowView()
            row.selectionColor = Theme.rowSelection
            let icon = makeIconChip(hit.symbol, box: 26, iconSize: 12, tint: Theme.accent)
            let title = NSTextField(labelWithAttributedString: Self.marked(hit.title, query: query))
            title.lineBreakMode = .byTruncatingTail
            title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            let path = makeLabel(hit.path, font: Theme.text(11.5), color: Theme.textDim)
            path.lineBreakMode = .byTruncatingTail
            path.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            let text = NSStackView.vertical(spacing: 1, alignment: .leading)
            text.addArrangedSubview(title)
            text.addArrangedSubview(path)
            let line = NSStackView.horizontal(spacing: 10)
            line.alignment = .centerY
            line.translatesAutoresizingMaskIntoConstraints = false
            line.addArrangedSubview(icon)
            line.addArrangedSubview(text)
            row.addSubview(line)
            NSLayoutConstraint.activate([
                row.heightAnchor.constraint(equalToConstant: 46),
                line.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 10),
                line.trailingAnchor.constraint(lessThanOrEqualTo: row.trailingAnchor, constant: -10),
                line.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            ])
            row.onTap = { [weak self] in self?.pick(index) }
            row.setAccessibilityRole(.button)
            row.setAccessibilityLabel("\(hit.title), \(hit.path)")
            add(row)
            rows.append(row)
        }
        updateSelection()
    }

    private func add(_ row: NSView) {
        list.addArrangedSubview(row)
        row.widthAnchor.constraint(equalTo: list.widthAnchor, constant: -12).isActive = true
    }

    func move(_ delta: Int) {
        guard !hits.isEmpty else { return }
        userMovedSelection = true
        selected = (selected + delta + hits.count) % hits.count
        updateSelection()
        if rows.indices.contains(selected) { rows[selected].scrollToVisible(rows[selected].bounds) }
    }

    func pickSelected() { pick(selected) }

    private func pick(_ index: Int) {
        guard hits.indices.contains(index) else { return }
        onPick?(hits[index])
    }

    private func updateSelection() {
        for (index, row) in rows.enumerated() { row.isSelected = index == selected }
    }

    /// Совпадение — жирным, остальное обычным: видно, за что зацепился поиск.
    static func marked(_ text: String, query: String) -> NSAttributedString {
        let result = NSMutableAttributedString(string: text, attributes: [
            .font: Theme.text(13.5), .foregroundColor: Theme.text])
        if let range = SearchHit.matchRange(in: text, query: query) {
            result.addAttributes([.font: Theme.text(13.5, .bold)], range: NSRange(range, in: text))
        }
        return result
    }
}
