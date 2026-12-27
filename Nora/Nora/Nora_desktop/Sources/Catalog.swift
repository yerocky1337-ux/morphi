import AppKit

extension Notification.Name {
    /// Каталог/команды изменились — перерисовать открытые окна и списки.
    static let noraCatalogChanged = Notification.Name("noraCatalogChanged")
}

// MARK: - Элемент каталога

/// Одна карточка каталога: иконка, название, пояснение и кнопка действия.
struct CatalogItem {
    let id: String
    let symbol: String
    let title: String
    let subtitle: String
    let tint: NSColor
    /// Подпись кнопки: «Установить», «Удалить», «Добавить»…
    let actionTitle: String
    /// Активное состояние (установлено) — для подсветки рамки.
    let active: Bool
    /// Группа каталога: «Приложения», «Веб-сайты», «Другое», «Модули»…
    let group: String
    let action: () -> Void
}

// MARK: - Карточка каталога

/// Карточка в сетке каталога. Единый вид для расширений и команд.
final class CatalogCardView: NSView {

    private let item: CatalogItem

    init(item: CatalogItem) {
        self.item = item
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = 16
        layer?.cornerCurve = .continuous
        layer?.backgroundColor = Theme.veil(0.06).cgColor
        layer?.borderWidth = 1
        layer?.borderColor = (item.active
            ? item.tint.withAlphaComponent(0.55)
            : Theme.stroke).cgColor

        let icon = makeIconChip(item.symbol, box: 38, iconSize: 17, tint: item.tint)

        let title = makeLabel(item.title, font: Theme.rounded(13.5, .semibold), color: Theme.text)
        title.lineBreakMode = .byTruncatingTail
        let subtitle = makeLabel(item.subtitle, font: Theme.text(11), color: Theme.textMuted)
        subtitle.lineBreakMode = .byWordWrapping
        subtitle.usesSingleLineMode = false
        subtitle.maximumNumberOfLines = 2

        let button = makePillButton(item.actionTitle, style: item.active ? .plain : .accent,
                                    height: 28, target: self, action: #selector(run))
        button.setContentCompressionResistancePriority(.required, for: .horizontal)

        let stack = NSStackView.vertical(spacing: 7, alignment: .leading)
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(icon)
        stack.addArrangedSubview(title)
        stack.addArrangedSubview(subtitle)
        stack.addArrangedSubview(NSView())
        stack.addArrangedSubview(button)
        addSubview(stack)
        stack.pin(to: self, insets: NSEdgeInsets(top: 14, left: 14, bottom: 14, right: 14))

        button.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        heightAnchor.constraint(greaterThanOrEqualToConstant: 168).isActive = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    @objc private func run() { item.action() }
}

// MARK: - Окно каталога

/// Отдельное окно с крупным каталогом: поиск, фильтр по группам и сетка
/// карточек по три в ряд. Одно окно служит и расширениям, и командам.
final class CatalogWindowController: NSWindowController {

    private let itemsProvider: () -> [CatalogItem]
    private let filterRow = NSStackView.horizontal(spacing: 6)
    private let grid = NSStackView.vertical(spacing: 14, alignment: .leading)
    private let search = CenteredSearchField()
    private let countLabel = makeLabel("", font: Theme.text(11.5), color: Theme.textMuted)
    private var query = ""
    private var selectedGroup: String?
    private var groupsSignature = ""
    private var refreshTimer: Timer?

    init(title: String, subtitle: String, itemsProvider: @escaping () -> [CatalogItem]) {
        self.itemsProvider = itemsProvider

        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 860, height: 660),
                              styleMask: [.titled, .closable, .resizable],
                              backing: .buffered, defer: false)
        window.title = title
        window.minSize = NSSize(width: 640, height: 480)
        window.backgroundColor = Theme.auroraBottom
        window.titlebarAppearsTransparent = true
        window.center()

        super.init(window: window)

        let root = NSView()
        root.wantsLayer = true
        root.layer?.backgroundColor = Theme.auroraBottom.cgColor
        window.contentView = root

        let head = NSStackView.vertical(spacing: 3, alignment: .leading)
        let titleLabel = makeLabel(title, font: Theme.rounded(24, .bold), color: Theme.text)
        let subLabel = makeLabel(subtitle, font: Theme.text(12), color: Theme.textDim)
        subLabel.lineBreakMode = .byWordWrapping
        subLabel.usesSingleLineMode = false
        subLabel.maximumNumberOfLines = 2
        head.addArrangedSubview(titleLabel)
        head.addArrangedSubview(subLabel)

        search.translatesAutoresizingMaskIntoConstraints = false
        search.placeholderString = "Поиск в каталоге"
        search.font = Theme.text(12.5)
        search.target = self
        search.action = #selector(searchChanged)
        search.sendsSearchStringImmediately = true
        search.widthAnchor.constraint(greaterThanOrEqualToConstant: 240).isActive = true

        let filterScroll = NSView()
        filterScroll.translatesAutoresizingMaskIntoConstraints = false
        filterRow.translatesAutoresizingMaskIntoConstraints = false
        filterScroll.addSubview(filterRow)
        filterRow.pin(to: filterScroll, insets: NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0))

        let searchRow = NSStackView.horizontal(spacing: 10)
        searchRow.addArrangedSubview(search)
        searchRow.addArrangedSubview(NSView())
        searchRow.addArrangedSubview(countLabel)

        grid.translatesAutoresizingMaskIntoConstraints = false

        let scroll = NSScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.autohidesScrollers = true
        let doc = NSView()
        doc.translatesAutoresizingMaskIntoConstraints = false
        doc.addSubview(grid)
        grid.pin(to: doc, insets: NSEdgeInsets(top: 6, left: 0, bottom: 6, right: 0))
        scroll.documentView = doc

        let content = NSStackView.vertical(spacing: 12, alignment: .leading)
        content.translatesAutoresizingMaskIntoConstraints = false
        content.addArrangedSubview(head)
        content.addArrangedSubview(searchRow)
        content.addArrangedSubview(filterScroll)
        content.addArrangedSubview(scroll)
        root.addSubview(content)
        content.pin(to: root, insets: NSEdgeInsets(top: 20, left: 22, bottom: 20, right: 22))

        head.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        searchRow.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        filterScroll.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        filterScroll.heightAnchor.constraint(equalToConstant: 30).isActive = true
        scroll.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        doc.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor).isActive = true
        grid.widthAnchor.constraint(equalTo: doc.widthAnchor).isActive = true

        rebuild()

        // Мгновенно перерисовываем каталог, когда что-то добавили или убрали.
        NotificationCenter.default.addObserver(forName: .noraCatalogChanged,
                                               object: nil, queue: .main) { [weak self] _ in
            self?.rebuild()
        }

        // Пока окно открыто — подтягиваем новые данные каталога.
        let timer = Timer(timeInterval: 1.5, repeats: true) { [weak self] _ in
            self?.rebuild()
        }
        RunLoop.main.add(timer, forMode: .common)
        refreshTimer = timer
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    deinit { refreshTimer?.invalidate() }

    @objc private func searchChanged() {
        query = search.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        rebuild()
    }

    @objc private func pickGroup(_ sender: NSButton) {
        selectedGroup = sender.tag < 0 ? nil : sender.title
        rebuild()
    }

    private func rebuild() {
        let all = itemsProvider()
        let groups = orderedGroups(all)
        rebuildFilters(groups: groups)

        var visible = all
        if let selectedGroup, groups.contains(selectedGroup) {
            visible = visible.filter { $0.group == selectedGroup }
        }
        if !query.isEmpty {
            visible = visible.filter {
                $0.title.localizedCaseInsensitiveContains(query)
                    || $0.subtitle.localizedCaseInsensitiveContains(query)
            }
        }
        countLabel.stringValue = "\(visible.count) из \(all.count)"

        grid.arrangedSubviews.forEach { $0.removeFromSuperview() }

        if selectedGroup == nil {
            // Группированный вид: заголовок раздела и сетка по три в ряд.
            for group in groups {
                let inGroup = visible.filter { $0.group == group }
                guard !inGroup.isEmpty else { continue }
                grid.addArrangedSubview(makeCapsLabel(group, size: 11))
                renderGrid(inGroup)
            }
        } else {
            renderGrid(visible)
        }
    }

    private func orderedGroups(_ items: [CatalogItem]) -> [String] {
        var order: [String] = []
        for item in items where !order.contains(item.group) { order.append(item.group) }
        return order
    }

    private func rebuildFilters(groups: [String]) {
        let signature = groups.joined(separator: "|")
        guard signature != groupsSignature else {
            // Обновляем только подсветку выбранного.
            for v in filterRow.arrangedSubviews {
                guard let b = v as? NSButton else { continue }
                let isAll = b.tag < 0
                let chosen = isAll ? (selectedGroup == nil) : (b.title == selectedGroup)
                b.layer?.backgroundColor = (chosen
                    ? Theme.accent.withAlphaComponent(0.85)
                    : Theme.veil(0.075)).cgColor
                b.contentTintColor = chosen ? .white : Theme.textDim
            }
            return
        }
        groupsSignature = signature
        filterRow.arrangedSubviews.forEach { $0.removeFromSuperview() }

        let allBtn = makePillButton("Все", style: .plain, height: 26,
                                    target: self, action: #selector(pickGroup(_:)))
        allBtn.tag = -1
        filterRow.addArrangedSubview(allBtn)
        for group in groups {
            let b = makePillButton(group, style: .plain, height: 26,
                                   target: self, action: #selector(pickGroup(_:)))
            b.tag = 0
            filterRow.addArrangedSubview(b)
        }
        // Подсветка выбранного.
        for v in filterRow.arrangedSubviews {
            guard let b = v as? NSButton else { continue }
            let isAll = b.tag < 0
            let chosen = isAll ? (selectedGroup == nil) : (b.title == selectedGroup)
            b.layer?.backgroundColor = (chosen
                ? Theme.accent.withAlphaComponent(0.85)
                : Theme.veil(0.075)).cgColor
            b.contentTintColor = chosen ? .white : Theme.textDim
        }
    }

    private func renderGrid(_ items: [CatalogItem]) {
        var pending: [NSView] = []
        for item in items {
            pending.append(CatalogCardView(item: item))
            if pending.count == 3 {
                appendRow(pending)
                pending = []
            }
        }
        if !pending.isEmpty { appendRow(pending) }
    }

    private func appendRow(_ views: [NSView]) {
        let row = NSStackView.horizontal(spacing: 12)
        row.distribution = .fillEqually
        row.alignment = .top
        for v in views { row.addArrangedSubview(v) }
        if views.count < 3 { row.addArrangedSubview(NSView()) }
        grid.addArrangedSubview(row)
        row.widthAnchor.constraint(equalTo: grid.widthAnchor).isActive = true
    }
}

// MARK: - Показ каталога

/// Держит окна каталогов живыми и не даёт открыть две копии одного каталога.
final class CatalogPresenter {

    static let shared = CatalogPresenter()
    private var windows: [String: CatalogWindowController] = [:]

    private init() {}

    func show(key: String, title: String, subtitle: String,
              itemsProvider: @escaping () -> [CatalogItem]) {
        if let existing = windows[key] {
            existing.window?.makeKeyAndOrderFront(nil)
            return
        }
        let controller = CatalogWindowController(title: title, subtitle: subtitle,
                                                 itemsProvider: itemsProvider)
        windows[key] = controller
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}
