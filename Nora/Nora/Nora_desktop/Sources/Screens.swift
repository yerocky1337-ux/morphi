import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - База экрана

/// Общий каркас: шапка (заголовок, пояснение, плашка состояния) и колонка карточек.
class ScreenView: NSView {

    let stack = NSStackView.vertical(spacing: DesignSystem.Spacing.medium, alignment: .leading)
    private let titleLabel: NSTextField
    private let subtitleLabel: NSTextField
    /// Имя экрана: используется как часть ключа для запоминания высоты карточек.
    let screenTitle: String
    private var scaffoldHeader: NSHostingView<WorkspacePageHeader>?
    private var scaffoldAction: WorkspacePageHeader.Action?
    private var scaffoldActionCreatesItem = false
    private var scaffoldWidth: CGFloat?

    /// Пара колонок, которая на узком окне разворачивается вертикально.
    private struct ColumnPair {
        let stack: NSStackView
        let left: NSView
        let right: NSView
        let fixedWidth: NSLayoutConstraint
        let fullWidth: NSLayoutConstraint
        let rightFullWidth: NSLayoutConstraint
        let equalHeights: [NSLayoutConstraint]
        let rightFirstWhenNarrow: Bool
        let divider: WorkspaceColumnDivider?
    }

    private var columnPairs: [ColumnPair] = []
    private var leadingInset: NSLayoutConstraint?
    private var trailingInset: NSLayoutConstraint?
    private var topInset: NSLayoutConstraint?
    private var bottomInset: NSLayoutConstraint?
    private var embeddedLayout = false
    private var isNarrow = false
    private var didApplyResponsive = false

    init(title: String, subtitle: String, symbol: String = "square.grid.2x2", useScaffold: Bool = false) {
        screenTitle = title
        titleLabel = makeLabel(title, font: DesignSystem.Text.title.font)
        titleLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        subtitleLabel = makeFlowLabel(subtitle, font: DesignSystem.Text.body.font, color: Theme.textDim, lines: 2)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        // Ширину задаёт окно, а не содержимое. Без этого система подгоняет размер окна
        // под «идеальную» ширину экрана — и окна на разных экранах выходят разными.
        stack.setContentHuggingPriority(.defaultLow, for: .horizontal)
        setContentHuggingPriority(.defaultLow, for: .horizontal)

        let titleStack = NSStackView.vertical(spacing: 3, alignment: .leading)
        titleStack.addArrangedSubview(titleLabel)
        titleStack.addArrangedSubview(subtitleLabel)
        subtitleLabel.widthAnchor.constraint(equalTo: titleStack.widthAnchor).isActive = true
        // Пустой подзаголовок прячем: пустая подпись в стопке сжимала заголовок до нуля.
        subtitleLabel.isHidden = subtitle.isEmpty

        let heading: NSView
        if useScaffold {
            let header = NSHostingView(rootView: scaffoldContent())
            header.translatesAutoresizingMaskIntoConstraints = false
            header.setContentHuggingPriority(.defaultLow, for: .horizontal)
            header.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            scaffoldHeader = header
            heading = header
        } else {
            heading = titleStack
        }
        stack.addArrangedSubview(heading)
        heading.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        let sectionGap = NSView()
        sectionGap.translatesAutoresizingMaskIntoConstraints = false
        sectionGap.heightAnchor.constraint(equalToConstant: 1).isActive = true
        stack.addArrangedSubview(sectionGap)
        sectionGap.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        stack.setCustomSpacing(0, after: heading)

        addSubview(stack)
        leadingInset = stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: DesignSystem.Spacing.section)
        trailingInset = stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -DesignSystem.Spacing.section)
        topInset = stack.topAnchor.constraint(equalTo: topAnchor, constant: 16)
        bottomInset = stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -16)
        NSLayoutConstraint.activate([leadingInset, trailingInset, topInset, bottomInset].compactMap { $0 })
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    func configureScaffoldAction(title: String, symbol: String, creation: Bool = true, action: @escaping () -> Void) {
        scaffoldAction = .init(title: title, symbol: symbol, run: action)
        scaffoldActionCreatesItem = creation
        updateScaffold()
    }

    func hideScaffoldHeader() {
        scaffoldHeader?.isHidden = true
    }

    @discardableResult
    func performScaffoldAction() -> Bool {
        guard scaffoldActionCreatesItem, let scaffoldAction else { return false }
        scaffoldAction.run()
        return true
    }

    private func scaffoldContent() -> WorkspacePageHeader {
        WorkspacePageHeader(title: screenTitle, subtitle: subtitleLabel.stringValue,
                            action: scaffoldAction, width: scaffoldWidth)
    }

    private func updateScaffold() {
        scaffoldHeader?.rootView = scaffoldContent()
        scaffoldHeader?.invalidateIntrinsicContentSize()
    }

    /// Ряд компактных показателей: три плитки в ширину экрана.
    func addStatRow(_ tiles: [MiniStat]) {
        let row = NSStackView.horizontal(spacing: 12)
        row.distribution = .fillEqually
        row.alignment = .top
        for tile in tiles { row.addArrangedSubview(tile) }
        addRow(row)
    }

    /// Раздаёт вложенным карточкам ключи высоты: раньше уголок размера
    /// получали только карточки, добавленные напрямую, а всё, что лежало
    /// внутри колонок и стеков, тянуть было нельзя.
    private func assignResizeIDs(in view: NSView) {
        if let card = view as? CardView, !card.managesOwnResize,
           let name = card.title, card.resizeID == nil {
            card.resizeID = "\(screenTitle)|\(name)"
        }
        for sub in view.subviews { assignResizeIDs(in: sub) }
    }

    /// Добавляет блок во всю ширину экрана.
    func addRow(_ view: NSView) {
        assignResizeIDs(in: view)
        stack.addArrangedSubview(view)
        view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }

    /// Две колонки: слева фиксированной ширины, справа — тянущаяся.
    /// На узком окне колонки встают друг под друга (см. `layout`).
    func addColumns(left: NSView, leftWidth: CGFloat, right: NSView, rightFirstWhenNarrow: Bool = false, resizeKey: String? = nil) {
        // Колонки тоже могут тянуться: обходим их целиком, вместе с карточками внутри.
        assignResizeIDs(in: left)
        assignResizeIDs(in: right)
        let columns = NSStackView.horizontal(spacing: 16)
        columns.alignment = .top
        columns.distribution = .fill
        columns.addArrangedSubview(left)
        columns.addArrangedSubview(right)

        let fixed = left.widthAnchor.constraint(equalToConstant: leftWidth)
        fixed.isActive = true
        let full = left.widthAnchor.constraint(equalTo: columns.widthAnchor)
        full.isActive = false

        /* Правую колонку растягиваем на всю ширину только когда колонки стоят
           одна под другой. В горизонтальном режиме это ограничение заставляло
           её занять всю группу — колонки налезали друг на друга. */
        let rightFull = right.widthAnchor.constraint(equalTo: columns.widthAnchor)
        rightFull.isActive = false

        right.setContentHuggingPriority(.defaultLow, for: .horizontal)
        right.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let equalHeights = [left.heightAnchor.constraint(equalTo: columns.heightAnchor),
                            right.heightAnchor.constraint(equalTo: columns.heightAnchor)]
        NSLayoutConstraint.activate(equalHeights)
        let divider = resizeKey.map { WorkspaceColumnDivider(panel: left, width: fixed, key: $0) }
        columnPairs.append(ColumnPair(stack: columns, left: left, right: right,
                                      fixedWidth: fixed, fullWidth: full,
                                      rightFullWidth: rightFull, equalHeights: equalHeights,
                                      rightFirstWhenNarrow: rightFirstWhenNarrow, divider: divider))
        addRow(columns)
    }

    func setSubtitle(_ text: String) {
        subtitleLabel.stringValue = text
        subtitleLabel.isHidden = text.isEmpty
    }

    func useEmbeddedLayout() {
        embeddedLayout = true
        stack.arrangedSubviews.prefix(2).forEach { $0.removeFromSuperview() }
        for inset in [leadingInset, trailingInset, topInset, bottomInset] { inset?.constant = 0 }
    }

    func useInstrumentHeader() {
        titleLabel.font = DesignSystem.Text.title.font
        subtitleLabel.font = DesignSystem.Text.body.font
    }

    /// Экран высотой с окно: его панели прокручиваются сами, а не всё окно.
    /// Лишнюю высоту забирает последний ряд (`addRow`) с низким «сжатием».
    var fillsWindowHeight = false
    var fitsViewportHeight = false
    private var fillHeight: NSLayoutConstraint?
    private var heightObservation: NSObjectProtocol?

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        fillHeight?.isActive = false
        fillHeight = nil
        if let heightObservation {
            NotificationCenter.default.removeObserver(heightObservation)
            self.heightObservation = nil
        }
        guard fillsWindowHeight, let clip = enclosingScrollView?.contentView else { return }
        if let last = stack.arrangedSubviews.last {
            last.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .vertical)
            (last as? NSStackView)?.setHuggingPriority(NSLayoutConstraint.Priority(1), for: .vertical)
        }
        if fitsViewportHeight {
            // Панели внутри экрана прокручиваются отдельно. Как и ширина документа,
            // высота берётся из уже разложенного viewport, без обратного влияния на окно.
            let fill = heightAnchor.constraint(equalToConstant: max(1, clip.bounds.height))
            fill.priority = NSLayoutConstraint.Priority(999)
            fill.isActive = true
            fillHeight = fill
            clip.postsFrameChangedNotifications = true
            heightObservation = NotificationCenter.default.addObserver(
                forName: NSView.frameDidChangeNotification, object: clip, queue: nil
            ) { [weak clip, weak fill] _ in
                guard let clip, let fill, clip.bounds.height > 0 else { return }
                fill.constant = clip.bounds.height
            }
            return
        }
        // Ниже, чем размер окна (500): если содержимое выше окна, включается прокрутка.
        // С 990 система растягивала само окно — оно уходило за край экрана («Память», «Расширения»).
        let fill = heightAnchor.constraint(equalTo: clip.heightAnchor)
        fill.priority = NSLayoutConstraint.Priority(450)
        fill.isActive = true
        fillHeight = fill
    }

    deinit {
        if let heightObservation { NotificationCenter.default.removeObserver(heightObservation) }
    }

    /// Отзывчивость: при узком окне колонки становятся вертикальными,
    /// а поля по краям сужаются — иначе содержимое сжимается в кашу.
    override func layout() {
        super.layout()
        if let width = scaffoldHeader?.bounds.width, width > 1, abs(width - (scaffoldWidth ?? 0)) > 0.5 {
            scaffoldWidth = width
            updateScaffold()
        }
        // Сначала подписи: длинная подпись иначе задаёт минимальную ширину экрана,
        // а окно под неё растягивается — отсюда разная ширина окон.
        fitWrappingLabels(screenWidth: bounds.width)

        // Служебная диагностика: NORA_DUMP_LAYOUT=1 — печатает «идеальную» ширину каждого
        // ряда. Нужна, чтобы найти ряд, который диктует ширину окна.
        if ProcessInfo.processInfo.environment["NORA_DUMP_LAYOUT"] != nil,
           abs(bounds.width - lastDiagWidth) > 1 {
            lastDiagWidth = bounds.width
            print("-- экран «\(titleLabel.stringValue)»: ширина \(Int(bounds.width)), "
                  + "идеальная ширина стопки \(Int(stack.fittingSize.width))")
            for (index, row) in stack.arrangedSubviews.enumerated() {
                print("   ряд \(index): ширина \(Int(row.frame.width)), "
                      + "идеальная \(Int(row.fittingSize.width))")
            }
        }

        let narrow = bounds.width < 720
        guard narrow != isNarrow || !didApplyResponsive else { return }
        isNarrow = narrow
        didApplyResponsive = true

        for pair in columnPairs {
            pair.divider?.isHidden = narrow
            if pair.rightFirstWhenNarrow {
                let position = narrow ? 0 : 1
                if pair.stack.arrangedSubviews.firstIndex(of: pair.right) != position {
                    pair.stack.removeArrangedSubview(pair.right)
                    pair.stack.insertArrangedSubview(pair.right, at: position)
                }
            }
            if narrow {
                NSLayoutConstraint.deactivate(pair.equalHeights)
                pair.fixedWidth.isActive = false
                pair.fullWidth.isActive = true
                pair.rightFullWidth.isActive = true
                pair.stack.orientation = .vertical
                pair.stack.alignment = .leading
            } else {
                pair.fullWidth.isActive = false
                pair.rightFullWidth.isActive = false
                pair.fixedWidth.isActive = true
                pair.stack.orientation = .horizontal
                pair.stack.alignment = .top
                NSLayoutConstraint.activate(pair.equalHeights)
            }
        }

        guard !embeddedLayout else { return }
        if scaffoldHeader != nil {
            let edge = narrow ? DesignSystem.Spacing.control : DesignSystem.Spacing.section
            leadingInset?.constant = edge
            trailingInset?.constant = -edge
            topInset?.constant = DesignSystem.Spacing.control
            bottomInset?.constant = -DesignSystem.Spacing.control
            return
        }
        let side: CGFloat = narrow ? 12 : 20
        leadingInset?.constant = side
        trailingInset?.constant = -side
        topInset?.constant = narrow ? 12 : 16
        // Отступ снизу отрицательный: раньше в узком окне стоял +20,
        // и низ экрана уезжал за край (на «Музыке» прятался плеер).
        bottomInset?.constant = narrow ? -12 : -16
    }

    private var lastFitWidth: CGFloat = 0
    private var lastDiagWidth: CGFloat = 0

    /// Подписи с переносом по словам: AppKit считает ширину такой подписи по всей строке
    /// целиком. Одна длинная подпись из-за этого задаёт минимальную ширину всему экрану,
    /// а окно подстраивается под неё — поэтому окна на разных экранах были разной ширины.
    /// Задаём ширину переноса явно и разрешаем подписи сжиматься.
    private func fitWrappingLabels(screenWidth: CGFloat) {
        guard screenWidth > 0 else { return }
        let widthChanged = abs(screenWidth - lastFitWidth) > 1
        lastFitWidth = screenWidth
        fitWrappingLabels(in: self, screenWidth: screenWidth, force: widthChanged)
    }

    private func fitWrappingLabels(in view: NSView, screenWidth: CGFloat, force: Bool) {
        for subview in view.subviews {
            if let field = subview as? NSTextField,
               field.lineBreakMode == .byWordWrapping || field.maximumNumberOfLines > 1 {
                if force {
                    field.usesSingleLineMode = false
                    // Ширина родителя точнее: в узкой колонке подпись переносится по её ширине,
                    // а не по ширине всего экрана. Минус сто — поля экрана и отступы карточки.
                    let parentWidth = subview.superview?.bounds.width ?? 0
                    let fallback = max(120, screenWidth - 100)
                    let target = (parentWidth > 0 && parentWidth < screenWidth) ? parentWidth : fallback
                    field.preferredMaxLayoutWidth = max(120, target)
                    field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
                }
                // При первой раскладке ширины родителя ещё нет — подпись считала, что влезает в строку,
                // и в узкой колонке обрезалась по высоте. Обрезана — переносим по её настоящей ширине.
                // Только при обрезке: так подпись не сжимается шаг за шагом от раскладки к раскладке.
                let own = field.frame.width
                if own > 1, let cell = field.cell, abs(field.preferredMaxLayoutWidth - own) > 1 {
                    let needed = cell.cellSize(forBounds: NSRect(x: 0, y: 0, width: own, height: 10_000)).height
                    // Подпись шире своей ширины переноса — переносим по настоящей ширине: строки длиннее,
                    // лишней высоты нет. Ширину здесь задают ограничения, не текст, — подпись не «ползёт».
                    if needed > field.frame.height + 1 || own > field.preferredMaxLayoutWidth + 1 {
                        field.preferredMaxLayoutWidth = own
                    }
                }
            }
            fitWrappingLabels(in: subview, screenWidth: screenWidth, force: force)
        }
    }

    func refresh(_ monitor: Monitor) {}
}

// MARK: - Строка «подпись — значение»

/// Строка сведений с обновляемым значением.
final class DetailRow: NSView {

    private let valueLabel: NSTextField

    var value: String {
        get { valueLabel.stringValue }
        set { valueLabel.stringValue = newValue }
    }

    init(_ title: String, value: String = "—", mono: Bool = true,
         color: NSColor = Theme.text) {
        valueLabel = makeLabel(value,
                               font: mono ? Theme.mono(12.5, .medium) : Theme.text(12.5, .medium),
                               color: color)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        let row = NSStackView.horizontal(spacing: 10)
        row.addArrangedSubview(makeLabel(title, font: Theme.text(12.5), color: Theme.textDim))
        row.addArrangedSubview(NSView())
        row.addArrangedSubview(valueLabel)
        addSubview(row)
        row.pin(to: self)
        heightAnchor.constraint(greaterThanOrEqualToConstant: 20).isActive = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }
}

/// Абзац-пояснение под блоком кнопок.
func makeNote(_ text: String = "") -> NSTextField {
    let label = makeLabel(text, font: Theme.text(11.5), color: Theme.textMuted)
    label.lineBreakMode = .byWordWrapping
    label.usesSingleLineMode = false
    // Без переноса в ячейке пояснение обрезалось на первой строке.
    label.cell?.wraps = true
    label.cell?.isScrollable = false
    label.maximumNumberOfLines = 3
    // Длинная подпись не должна требовать ширину всей строки: иначе она задаёт
    // минимальную ширину экрана, и окно растягивается под неё.
    label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    return label
}

// MARK: - Подключения

/// Быстрый доступ к сервисам: нажатие открывает приложение или сайт.
final class ConnectionsScreen: ScreenView {

    private struct Service {
        let title: String
        let symbol: String
        let url: String
        let isCustom: Bool
    }

    private let builtInServices: [Service] = [
        Service(title: "Chrome", symbol: "globe", url: "googlechrome://", isCustom: false),
        Service(title: "Firefox", symbol: "flame", url: "firefox://", isCustom: false),
        Service(title: "Spotify", symbol: "music.note", url: "spotify://", isCustom: false),
        Service(title: "Discord", symbol: "bubble.left.and.bubble.right", url: "discord://", isCustom: false),
        Service(title: "Telegram", symbol: "paperplane", url: "tg://", isCustom: false),
        Service(title: "Word", symbol: "doc.text", url: "ms-word://", isCustom: false),
        Service(title: "Outlook", symbol: "envelope", url: "ms-outlook://", isCustom: false),
        Service(title: "Steam", symbol: "gamecontroller", url: "steam://", isCustom: false),
        Service(title: "Epic Games", symbol: "gamecontroller.fill", url: "com.epicgames.launcher://", isCustom: false),
        Service(title: "YouTube", symbol: "play.rectangle", url: "https://youtube.com", isCustom: false),
        Service(title: "Netflix", symbol: "tv", url: "https://netflix.com", isCustom: false),
        Service(title: "Reddit", symbol: "bubble.left", url: "https://reddit.com", isCustom: false),
        Service(title: "Twitch", symbol: "dot.radiowaves.left.and.right", url: "https://twitch.tv", isCustom: false),
        Service(title: "GitHub", symbol: "chevron.left.forwardslash.chevron.right", url: "https://github.com", isCustom: false),
    ]

    /// Контейнер под плитки; пересобираем при добавлении/удалении.
    private let card = CardView(title: "Сервисы", symbol: "link")

    /// Все сервисы: встроенные + свои.
    private var allServices: [Service] {
        builtInServices + Monitor.shared.customConnections.map {
            Service(title: $0.title, symbol: $0.symbol, url: $0.url, isCustom: true)
        }
    }

    init() {
        super.init(title: "Подключения", subtitle: "Инструменты, программы и сайты", symbol: "link", useScaffold: true)

        let tools = NSHostingView(rootView: StudioServicesView())
        tools.translatesAutoresizingMaskIntoConstraints = false
        addRow(tools)

        // Первую строку с «+» и подсказкой собираем в init, список — в render().
        let addToolbar = NSStackView.horizontal(spacing: 10)
        addToolbar.addArrangedSubview(
            makeFlowLabel("Библиотека, к которой можно добавить свои программы и сайты.",
                          font: Theme.text(13), color: Theme.textDim, lines: 3)
        )
        let addButton = makePillButton("Добавить", symbol: "plus", style: .accent, height: 28,
                                       target: self, action: #selector(addConnection))
        addButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        addButton.setContentHuggingPriority(.required, for: .horizontal)
        addToolbar.addArrangedSubview(addButton)
        card.content.addArrangedSubview(addToolbar)
        addToolbar.widthAnchor.constraint(equalTo: card.content.widthAnchor).isActive = true
        addRow(card)

        renderAll()
    }

    /// Пересобирает сетку плиток (встроенные + свои) без пересоздания экрана.
    private func renderAll() {
        // Убираем только сервисные плитки: они в подконтейнере.
        servicesStack?.removeFromSuperview()

        let stack = NSStackView.vertical(spacing: 12, alignment: .leading)
        stack.translatesAutoresizingMaskIntoConstraints = false
        var pending: [NSView] = []
        for (index, service) in allServices.enumerated() {
            let button = makePillButton(service.title, symbol: service.symbol, height: 78,
                                        target: self, action: #selector(openService(_:)))
            // Плитка: иконка сверху, подпись снизу — читается как сетка сервисов.
            // Программа есть на этом Mac — её настоящая иконка; нет — крупный значок.
            if let icon = Self.appIcon(for: service.url) {
                icon.size = NSSize(width: 30, height: 30)
                button.symbolConfiguration = nil
                button.image = icon
            } else {
                button.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 18, weight: .medium)
            }
            button.imagePosition = .imageAbove
            // Кнопка-пилюля ужимает картинку под высоту строки — у плитки места хватает.
            button.imageScaling = .scaleNone
            button.tag = index
            button.toolTip = service.isCustom ? service.url : "Открыть"
            pending.append(button)
            if pending.count == 3 {
                let row = NSStackView.horizontal(spacing: 8)
                row.distribution = .fillEqually
                for v in pending { row.addArrangedSubview(v) }
                stack.addArrangedSubview(row)
                row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
                pending = []
            }
        }
        if !pending.isEmpty {
            let row = NSStackView.horizontal(spacing: 8)
            row.distribution = .fillEqually
            for v in pending { row.addArrangedSubview(v) }
            stack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }

        // Отдельно — свои подключения с кнопкой удаления.
        let customs = Monitor.shared.customConnections
        if !customs.isEmpty {
            for (index, c) in customs.enumerated() {
                let row = NSStackView.horizontal(spacing: 8)
                row.addArrangedSubview(makeSymbol(c.symbol.isEmpty ? "link" : c.symbol,
                                                  size: 13, color: Theme.accent))
                row.addArrangedSubview(makeLabel(c.title, font: Theme.text(12.5), color: Theme.text))
                row.addArrangedSubview(NSView())
                let remove = makePillButton("Убрать", symbol: "xmark", style: .plain, height: 26,
                                            target: self, action: #selector(removeConnection(_:)))
                remove.tag = index
                row.addArrangedSubview(remove)
                stack.addArrangedSubview(row)
                row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
            }
        }

        card.content.addArrangedSubview(stack)
        stack.widthAnchor.constraint(equalTo: card.content.widthAnchor).isActive = true
        servicesStack = stack
    }

    private weak var servicesStack: NSStackView?

    /// Иконка программы, которая откроет адрес: путь к .app или схема вроде «tg://». Сайтам — nil.
    private static func appIcon(for raw: String) -> NSImage? {
        let address = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if address.hasPrefix("/") {
            return FileManager.default.fileExists(atPath: address) ? NSWorkspace.shared.icon(forFile: address) : nil
        }
        guard !address.hasPrefix("http"), let url = URL(string: address),
              let app = NSWorkspace.shared.urlForApplication(toOpen: url) else { return nil }
        return NSWorkspace.shared.icon(forFile: app.path)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    /// Открывает сервис по индексу в общем списке.
    @objc private func openService(_ sender: NSButton) {
        let list = allServices
        guard sender.tag >= 0, sender.tag < list.count else { return }
        let service = list[sender.tag]
        openConnection(service)
    }

    /// Надёжно открывает подключение: сайт (http/https), путь к .app или схему.
    private func openConnection(_ service: Service) {
        let raw = service.url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else {
            Monitor.shared.toast("У «\(service.title)» пустой адрес.")
            return
        }

        // Сайт — открываем URL как есть.
        if raw.hasPrefix("http://") || raw.hasPrefix("https://") {
            if let url = URL(string: raw) {
                if NSWorkspace.shared.open(url) { return }
                Monitor.shared.toast("Не удалось открыть сайт «\(service.title)»")
            }
            return
        }

        // Путь к установленному приложению — открываем его напрямую.
        if raw.hasSuffix(".app") || raw.hasPrefix("/Applications/") || raw.hasPrefix("/System/") {
            let pathURL = URL(fileURLWithPath: raw)
            NSWorkspace.shared.openApplication(at: pathURL,
                                               configuration: NSWorkspace.OpenConfiguration())
            return
        }

        // Схема вида bundle-id:// или name:// — открываем по URL-схеме.
        var scheme = raw
        if !scheme.contains("://") { scheme += "://" }
        if let url = URL(string: scheme) {
            if NSWorkspace.shared.open(url) { return }
            // Схема не сработала — попробуем как путь или предупредим.
            Monitor.shared.toast("Не удалось открыть «\(service.title)». Проверьте схему (например cat://) или используйте сайт.")
            return
        }
        Monitor.shared.toast("Некорректный адрес у «\(service.title)».")
    }

    /// «+»: добавить свою программу или сайт. Неблокирующая панель ввода —
    /// системный NSAlert.runModal() поверх живого стекла давал артефакты
    /// (размытие и «обрывки» букв под окном), поэтому своя панель.
    @objc private func addConnection() {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 320, height: 265),
                            styleMask: [.titled, .closable, .fullSizeContentView],
                            backing: .buffered, defer: false)
        panel.title = "Добавить подключение"
        panel.titleVisibility = .visible
        panel.isReleasedWhenClosed = false
        panel.level = .modalPanel
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]

        let content = FlippedContainerView()
        content.translatesAutoresizingMaskIntoConstraints = false
        let stack = NSStackView.vertical(spacing: 10, alignment: .leading)

        stack.addArrangedSubview(
            makeLabel("Имя и адрес, или выберите приложение через «Найти приложение».",
                      font: Theme.text(11.5), color: Theme.textMuted)
        )
        let nameField = NSTextField(string: "")
        nameField.placeholderString = "Имя, например: Avito"
        nameField.font = Theme.text(13)
        nameField.translatesAutoresizingMaskIntoConstraints = false
        let urlField = NSTextField(string: "")
        urlField.placeholderString = "https://… или app://"
        urlField.font = Theme.text(13)
        urlField.translatesAutoresizingMaskIntoConstraints = false
        // Поле без ширины схлопывается до нуля и не видно — задаём явно.
        NSLayoutConstraint.activate([
            nameField.widthAnchor.constraint(equalToConstant: 280),
            urlField.widthAnchor.constraint(equalToConstant: 280),
        ])
        stack.addArrangedSubview(nameField)
        stack.addArrangedSubview(urlField)

        // Выбор приложения через Finder (NSOpenPanel) вместо ручного ввода схемы.
        let picker = makePillButton("Найти приложение…", symbol: "folder",
                                    style: .plain, height: 28,
                                    target: self, action: #selector(pickApp(_:)))
        stack.addArrangedSubview(picker)

        let bottom = NSStackView.horizontal(spacing: 8)
        bottom.addArrangedSubview(makePillButton("Отмена", style: .plain, height: 28,
                                                 target: self, action: #selector(cancelAddPanel)))
        bottom.addArrangedSubview(NSView())
        let addBtn = makePillButton("Добавить", style: .accent, height: 28,
                                    target: self, action: #selector(commitAddPanel))
        addBtn.tag = -1
        bottom.addArrangedSubview(addBtn)
        stack.addArrangedSubview(bottom)

        content.addSubview(stack)
        stack.pin(to: content, insets: NSEdgeInsets(top: 40, left: 16, bottom: 16, right: 16))
        panel.contentView = content

        // Храним поля, чтобы commit прочитал их; панель держим ссылкой.
        self.addNameField = nameField
        self.addURLField = urlField
        self.addPanel = panel
        panel.center()
        panel.makeKeyAndOrderFront(nil)
        panel.contentView?.layoutSubtreeIfNeeded()
    }

    private weak var addPanel: NSPanel?
    private weak var addNameField: NSTextField?
    private weak var addURLField: NSTextField?

    @objc private func cancelAddPanel() {
        addPanel?.close()
        addPanel = nil
    }

    @objc private func commitAddPanel() {
        let title = (addNameField?.stringValue ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        var url = (addURLField?.stringValue ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, !url.isEmpty else {
            Monitor.shared.toast("Укажите и имя, и адрес.")
            return
        }
        // Автоматически дописываем :// для схем без него (cat → cat://).
        if !url.contains("://") && !url.hasSuffix(".app")
            && !url.hasPrefix("/") && !url.hasPrefix("http") {
            url += "://"
        }
        Monitor.shared.addCustomConnection(title: title, symbol: "link", url: url)
        addPanel?.close()
        addPanel = nil
        renderAll()
    }

    @objc private func removeConnection(_ sender: NSButton) {
        Monitor.shared.removeCustomConnection(at: sender.tag)
        renderAll()
    }

    /// Кнопка «Найти приложение…»: открывает Finder (NSOpenPanel) на /Applications.
    /// Выбранное .app подставляется в поля — имя и схема для запуска.
    @objc private func pickApp(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.title = "Выберите приложение"
        panel.prompt = "Выбрать"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        guard panel.runModal() == .OK, let url = panel.url else { return }

        // Имя — название бандла без расширения; адрес — путь к приложению,
        // который надёжно открывается через openApplication (схема bundle-id
        // у многих приложений не зарегистрирована и «Открыть» не срабатывал).
        let displayName = (url.deletingPathExtension().lastPathComponent)
        addNameField?.stringValue = displayName
        addURLField?.stringValue = url.path
    }
}

// MARK: - Виджеты (в духе Purify)

/// Плитки-показатели и быстрые действия на одном экране: плеер, память,
/// диск, громкость, сеть и активность.
final class WidgetsScreen: ScreenView {

    private var tiles: [String: NSView] = [:]
    /// Ограничение высоты плитки (для размера 1×2 / 2×2) — одно на плитку.
    private var tileHeights: [String: NSLayoutConstraint] = [:]
    /// Уголки для смены размера прямо на экране — по одному на плитку.
    private var tileHandles: [String: TileResizeHandle] = [:]
    /// Состояние перетаскивания уголка: какая плитка и от какого размера тянется.
    private var resizeKey: String?
    private var resizeCols = 1
    private var resizeRows = 1
    private var resizeDX: CGFloat = 0
    private var resizeDY: CGFloat = 0
    /// Живой контур при растягивании за угол: идёт за курсором 1:1, внутри — пунктир размера,
    /// в который плитка встанет. Отпустили — контур пружиной встаёт в этот размер.
    private var resizeGhost: WidgetResizeGhost?
    private var resizeStartFrame: NSRect = .zero
    /// Режим правки как на iPhone: плитки покачиваются, «−» убирает, перетаскивание меняет порядок.
    private var editing = false
    /// Слой правки поверх каждой плитки — создаётся один раз на плитку.
    private var editOverlays: [String: WidgetEditOverlay] = [:]
    /// Плитки, у которых уже есть долгое нажатие «войти в правку».
    private var longPressKeys: Set<String> = []

    private let trackLabel = makeLabel("—", font: Theme.rounded(15, .semibold))
    private let artistLabel = makeLabel("", font: Theme.text(11.5), color: Theme.textMuted)
    private let progress = BarView(height: 4)
    private let playButton = NSButton()
    // Поля премиального плеер-виджета: обложка, буква на ней, круглый play,
    // статус-плашка в шапке карточки.
    private var widgetCover: GradientTile!
    private var widgetCoverLetter: NSTextField!
    private var widgetArtwork: NSImageView!
    private var widgetPlayCircle: NSButton?
    private var playerTime: NSTextField!
    private var playerDuration: NSTextField!

    private let ramValue = makeLabel("—", font: Theme.digits(15, .semibold))
    private let ramBar = BarView()
    private let diskValue = makeLabel("—", font: Theme.digits(15, .semibold))
    private let diskBar = BarView()

    private let volumeSlider = NSSlider()
    private let volumeLabel = makeLabel("—", font: Theme.digits(13, .medium))

    private let downLabel = makeLabel("—", font: Theme.digits(15, .semibold))
    private let upLabel = makeLabel("—", font: Theme.digits(15, .semibold))
    private let netChart = SparklineView()

    private let activityLabel = makeLabel("—", font: Theme.digits(15, .semibold))
    private let micLabel = makeLabel("", font: Theme.text(12), color: Theme.textDim)

    private let weatherValue = makeLabel("—", font: Theme.digits(15, .semibold))
    private let weatherSub = makeLabel("", font: Theme.text(11), color: Theme.textMuted)
    private let rateValue: NSTextField = {
        let l = makeLabel("—", font: Theme.digits(13, .semibold))
        l.lineBreakMode = .byWordWrapping
        l.usesSingleLineMode = false
        l.cell?.wraps = true
        l.cell?.isScrollable = false
        l.maximumNumberOfLines = 10
        return l
    }()
    private let rateSub = makeLabel("", font: Theme.text(11), color: Theme.textMuted)
    private let tasksValue = makeLabel("—", font: Theme.digits(15, .semibold))
    private let tasksSub = makeLabel("", font: Theme.text(11), color: Theme.textMuted)
    private let calValue = makeLabel("—", font: Theme.digits(15, .semibold))
    private let calSub = makeLabel("", font: Theme.text(11), color: Theme.textMuted)
    private let notesValue = makeLabel("—", font: Theme.digits(15, .semibold))
    private let notesSub = makeLabel("", font: Theme.text(11), color: Theme.textMuted)
    private let clockValue = makeLabel("—", font: Theme.digits(15, .semibold))
    private let clockSub = makeLabel("", font: Theme.text(11), color: Theme.textMuted)
    private let uptimeValue = makeLabel("—", font: Theme.digits(15, .semibold))
    private let uptimeSub = makeLabel("", font: Theme.text(11), color: Theme.textMuted)
    private let commandValue = makeLabel("—", font: Theme.text(12.5), color: Theme.text)
    private let newsValue = makeLabel("—", font: Theme.text(12.5), color: Theme.text)

    // Плитки функций Норы.
    private let noraValue = makeLabel("—", font: Theme.rounded(15, .semibold))
    private let noraSub = makeLabel("", font: Theme.text(11), color: Theme.textMuted)
    private let noraState = StatusChipView(tint: Theme.textMuted, text: "ждёт")
    private let topValue = makeLabel("—", font: Theme.rounded(15, .semibold))
    private let topSub = makeLabel("", font: Theme.text(11), color: Theme.textMuted)
    private let topBars = NSStackView.vertical(spacing: 5, alignment: .leading)
    private let personValue = makeLabel("—", font: Theme.digits(15, .semibold))
    private let personSub = makeLabel("", font: Theme.text(11), color: Theme.textMuted)
    private let voiceValue = makeLabel("—", font: Theme.rounded(15, .semibold))
    private let voiceSub = makeLabel("", font: Theme.text(11), color: Theme.textMuted)
    private let memoryValue = makeLabel("—", font: Theme.digits(15, .semibold))
    private let memorySub = makeLabel("", font: Theme.text(11.5), color: Theme.textMuted)
    private let outletsValue = makeLabel("—", font: Theme.text(12.5), color: Theme.text)
    private let outletsSub = makeLabel("", font: Theme.text(11), color: Theme.textMuted)
    private let playlistsValue = makeLabel("—", font: Theme.digits(15, .semibold))
    private let playlistsSub = makeLabel("", font: Theme.text(11), color: Theme.textMuted)
    private let gesturesValue = makeLabel("—", font: Theme.digits(15, .semibold))
    private let gesturesSub = makeLabel("", font: Theme.text(11), color: Theme.textMuted)
    private let timerPicker = DurationPicker(minutes: 10)
    private let timerRunning = makeLabel("", font: Theme.digits(12.5, .semibold), color: Theme.textDim)
    /// Профиль живого человека читается с диска — не чаще раза в 10 секунд.
    private var personChecked = Date.distantPast

    init() {
        super.init(title: "Виджеты", subtitle: "Настраиваемая сетка для дел, музыки и состояния Mac", useScaffold: true)

        configureScaffoldAction(title: "Добавить виджет", symbol: "plus") { [weak self] in
            self?.openGallery()
        }

        // 1. Музыка — как виджет Apple Music: обложка, трек и артист, тонкая полоса
        // с прошедшим и оставшимся временем, под ней — простые значки управления, без кружков.
        let player = CardView(title: "Музыка", symbol: "music.note")

        // Обложка: настоящая, если есть; иначе спокойная заглушка со значком ноты.
        widgetCover = GradientTile(radius: Theme.radiusSmall, colors: [Theme.accent.withAlphaComponent(0.32), Theme.accentAlt.withAlphaComponent(0.26)])
        widgetCover.translatesAutoresizingMaskIntoConstraints = false
        widgetCoverLetter = makeLabel("♪", font: Theme.text(24), color: Instrument.inkFaint, align: .center)
        widgetCover.addSubview(widgetCoverLetter)
        widgetCoverLetter.centerXAnchor.constraint(equalTo: widgetCover.centerXAnchor).isActive = true
        widgetCoverLetter.centerYAnchor.constraint(equalTo: widgetCover.centerYAnchor).isActive = true
        widgetArtwork = NSImageView()
        widgetArtwork.translatesAutoresizingMaskIntoConstraints = false
        widgetArtwork.imageScaling = .scaleProportionallyUpOrDown
        widgetArtwork.wantsLayer = true
        widgetArtwork.layer?.cornerRadius = Instrument.radius
        widgetArtwork.layer?.cornerCurve = .continuous
        widgetArtwork.layer?.masksToBounds = true
        widgetArtwork.isHidden = true
        widgetCover.addSubview(widgetArtwork)
        widgetArtwork.pin(to: widgetCover)

        trackLabel.font = Theme.rounded(16, .semibold)
        trackLabel.lineBreakMode = .byTruncatingTail
        artistLabel.font = Theme.text(12.5)
        artistLabel.textColor = Theme.textDim
        artistLabel.lineBreakMode = .byTruncatingTail
        let infoCol = NSStackView.vertical(spacing: 2, alignment: .leading)
        infoCol.addArrangedSubview(trackLabel)
        infoCol.addArrangedSubview(artistLabel)
        trackLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        artistLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let body = NSStackView.horizontal(spacing: 14)
        body.alignment = .centerY
        body.addArrangedSubview(widgetCover)
        body.addArrangedSubview(infoCol)
        body.addArrangedSubview(flexSpacer())
        widgetCover.widthAnchor.constraint(equalToConstant: 72).isActive = true
        widgetCover.heightAnchor.constraint(equalToConstant: 72).isActive = true
        player.content.addArrangedSubview(body)
        body.widthAnchor.constraint(equalTo: player.content.widthAnchor).isActive = true

        // Тонкая полоса, под ней время: слева прошло, справа осталось.
        progress.tint = Instrument.inkDim
        progress.translatesAutoresizingMaskIntoConstraints = false
        playerTime = makeLabel("0:00", font: Theme.digits(10.5, .medium), color: Theme.textMuted)
        playerDuration = makeLabel("", font: Theme.digits(10.5, .medium), color: Theme.textMuted, align: .right)
        // Прошло — у левого края, осталось — у правого.
        let timeRow = NSView()
        timeRow.translatesAutoresizingMaskIntoConstraints = false
        for label in [playerTime!, playerDuration!] {
            label.translatesAutoresizingMaskIntoConstraints = false
            timeRow.addSubview(label)
        }
        NSLayoutConstraint.activate([
            playerTime.leadingAnchor.constraint(equalTo: timeRow.leadingAnchor),
            playerDuration.trailingAnchor.constraint(equalTo: timeRow.trailingAnchor),
            playerTime.topAnchor.constraint(equalTo: timeRow.topAnchor),
            playerTime.bottomAnchor.constraint(equalTo: timeRow.bottomAnchor),
            playerDuration.centerYAnchor.constraint(equalTo: timeRow.centerYAnchor),
        ])
        let scrub = NSStackView.vertical(spacing: 5, alignment: .leading)
        scrub.addArrangedSubview(progress)
        scrub.addArrangedSubview(timeRow)
        progress.widthAnchor.constraint(equalTo: scrub.widthAnchor).isActive = true
        timeRow.widthAnchor.constraint(equalTo: scrub.widthAnchor).isActive = true
        player.content.addArrangedSubview(scrub)
        scrub.widthAnchor.constraint(equalTo: player.content.widthAnchor).isActive = true

        // Управление — значки без подложек, play крупнее, как в Apple Music.
        func glyph(_ symbol: String, size: CGFloat, title: String, action: Selector) -> NSButton {
            let button = makeCircleButton(symbol, diameter: 40, title: title, tint: Theme.text, style: .ghost,
                                          target: self, action: action)
            button.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: size, weight: .semibold)
            return button
        }
        let prev = glyph("backward.fill", size: 15, title: "Предыдущий трек", action: #selector(previousTrack))
        let cc = glyph("play.fill", size: 22, title: "Играть", action: #selector(togglePlay))
        let next = glyph("forward.fill", size: 15, title: "Следующий трек", action: #selector(nextTrack))
        widgetPlayCircle = cc
        let transport = NSStackView.horizontal(spacing: 28)
        transport.addArrangedSubview(prev)
        transport.addArrangedSubview(cc)
        transport.addArrangedSubview(next)
        // Строго по центру виджета.
        let transportRow = NSView()
        transportRow.translatesAutoresizingMaskIntoConstraints = false
        transport.translatesAutoresizingMaskIntoConstraints = false
        transportRow.addSubview(transport)
        NSLayoutConstraint.activate([
            transport.centerXAnchor.constraint(equalTo: transportRow.centerXAnchor),
            transport.topAnchor.constraint(equalTo: transportRow.topAnchor),
            transport.bottomAnchor.constraint(equalTo: transportRow.bottomAnchor),
        ])
        player.content.addArrangedSubview(transportRow)
        transportRow.widthAnchor.constraint(equalTo: player.content.widthAnchor).isActive = true
        playButton.isHidden = true

        // 2. Память
        let ram = CardView(title: "Память", symbol: "memorychip", tint: Theme.textDim)
        ram.content.addArrangedSubview(ramValue)
        ram.content.addArrangedSubview(ramBar)
        ramBar.widthAnchor.constraint(equalTo: ram.content.widthAnchor).isActive = true
        ram.content.addArrangedSubview(makePillButton("Сбросить кэш", symbol: "arrow.triangle.2.circlepath",
                                                     height: 28, target: self, action: #selector(flushCache)))
        ram.content.addArrangedSubview(flexSpacer())

        // 3. Диск
        let disk = CardView(title: "Диск", symbol: "internaldrive")
        disk.content.addArrangedSubview(diskValue)
        disk.content.addArrangedSubview(diskBar)
        diskBar.widthAnchor.constraint(equalTo: disk.content.widthAnchor).isActive = true
        disk.content.addArrangedSubview(makePillButton("Очистить временные", symbol: "trash",
                                                      height: 28, target: self, action: #selector(clearTemp)))
        disk.content.addArrangedSubview(flexSpacer())

        // 4. Громкость
        let volume = CardView(title: "Громкость", symbol: "speaker.wave.2")
        volumeSlider.minValue = 0
        volumeSlider.maxValue = 1
        volumeSlider.isContinuous = true
        volumeSlider.target = self
        volumeSlider.action = #selector(volumeChanged)
        volumeSlider.translatesAutoresizingMaskIntoConstraints = false
        volume.content.addArrangedSubview(volumeSlider)
        volumeSlider.widthAnchor.constraint(equalTo: volume.content.widthAnchor).isActive = true
        let volumeRow = NSStackView.horizontal(spacing: 8)
        volumeRow.addArrangedSubview(volumeLabel)
        volumeRow.addArrangedSubview(NSView())
        volumeRow.addArrangedSubview(makePillButton("Mute", symbol: "speaker.slash", height: 28,
                                                    target: self, action: #selector(toggleMute)))
        volume.content.addArrangedSubview(volumeRow)
        volume.content.addArrangedSubview(flexSpacer())

        // 5. Сеть
        let net = CardView(title: "Интернет", symbol: "arrow.up.arrow.down", tint: Theme.textDim)
        let netRow = NSStackView.horizontal(spacing: 8)
        netRow.addArrangedSubview(makeSymbol("arrow.down", size: 12, weight: .semibold, color: Theme.good))
        netRow.addArrangedSubview(downLabel)
        netRow.addArrangedSubview(makeSymbol("arrow.up", size: 12, weight: .semibold, color: Theme.warn))
        netRow.addArrangedSubview(upLabel)
        netRow.addArrangedSubview(NSView())
        net.content.addArrangedSubview(netRow)
        netChart.tint = Instrument.amber
        netChart.filled = false
        netChart.translatesAutoresizingMaskIntoConstraints = false
        net.content.addArrangedSubview(netChart)
        netChart.widthAnchor.constraint(equalTo: net.content.widthAnchor).isActive = true
        netChart.heightAnchor.constraint(equalToConstant: 44).isActive = true
        net.content.addArrangedSubview(flexSpacer())

        // 6. Активность
        let activity = CardView(title: "Активность", symbol: "bolt.horizontal")
        activity.content.addArrangedSubview(activityLabel)
        activity.content.addArrangedSubview(micLabel)
        activity.content.addArrangedSubview(makePillButton("Микрофон", symbol: "mic", height: 28,
                                                           target: self, action: #selector(toggleMic)))
        activity.content.addArrangedSubview(flexSpacer())

        // 7. Погода
        let weather = CardView(title: "Погода", symbol: "cloud.sun")
        weather.content.addArrangedSubview(weatherValue)
        weather.content.addArrangedSubview(weatherSub)
        weather.content.addArrangedSubview(flexSpacer())

        // 8. Курс: выбор валюты + актуальный курс к рублю.
        let rate = CardView(title: "Курс", symbol: "dollarsign.circle")
        // Кнопки выбора валюты.
        let ratePick = NSStackView.horizontal(spacing: 6)
        for (i, code) in Monitor.rateCurrenciesList.enumerated() {
            let b = makePillButton(code, style: .plain, height: 24,
                                   target: self, action: #selector(pickRate(_:)))
            b.tag = i
            b.toolTip = "Показать курс: " + code
            ratePick.addArrangedSubview(b)
        }
        ratePick.addArrangedSubview(NSView())
        rate.content.addArrangedSubview(ratePick)
        rate.content.addArrangedSubview(rateValue)
        rate.content.addArrangedSubview(rateSub)
        rate.content.addArrangedSubview(flexSpacer())

        // 9. Задачи
        let tasks = CardView(title: "Делишки", symbol: "checklist", tint: Theme.textDim)
        tasks.content.addArrangedSubview(tasksValue)
        tasks.content.addArrangedSubview(tasksSub)
        tasks.content.addArrangedSubview(flexSpacer())

        // 10. Календарь
        let cal = CardView(title: "Календарь", symbol: "calendar")
        cal.content.addArrangedSubview(calValue)
        cal.content.addArrangedSubview(calSub)
        cal.content.addArrangedSubview(flexSpacer())

        // 11. Заметки
        let notes = CardView(title: "Заметки", symbol: "note.text")
        notes.content.addArrangedSubview(notesValue)
        notes.content.addArrangedSubview(notesSub)
        notes.content.addArrangedSubview(flexSpacer())

        // 12. Часы
        let clock = CardView(title: "Часы", symbol: "clock")
        clock.content.addArrangedSubview(clockValue)
        clock.content.addArrangedSubview(clockSub)
        clock.content.addArrangedSubview(flexSpacer())

        // 13. Время работы
        let uptime = CardView(title: "Время работы", symbol: "power")
        uptime.content.addArrangedSubview(uptimeValue)
        uptime.content.addArrangedSubview(uptimeSub)
        uptime.content.addArrangedSubview(flexSpacer())

        // 14. Последняя команда
        let command = CardView(title: "Последняя команда", symbol: "terminal")
        command.content.addArrangedSubview(commandValue)
        command.content.addArrangedSubview(flexSpacer())

        // 15. Новости
        let news = CardView(title: "Новости", symbol: "newspaper")
        news.content.addArrangedSubview(newsValue)
        news.content.addArrangedSubview(flexSpacer())

        // 16. Нора — ассистент: что делает сейчас, слушает ли «Нора», ИИ-помощник.
        let nora = CardView(title: "Нора", symbol: "sparkles", accessory: noraState)
        nora.content.addArrangedSubview(noraValue)
        nora.content.addArrangedSubview(noraSub)
        let noraButtons = NSStackView.horizontal(spacing: 6)
        noraButtons.addArrangedSubview(makePillButton("Говорить", symbol: "mic.fill", height: 28,
                                                      target: self, action: #selector(talkToNora)))
        noraButtons.addArrangedSubview(makePillButton("Ассистент", symbol: "arrow.up.right", style: .plain, height: 28,
                                                      target: self, action: #selector(openAssistant)))
        nora.content.addArrangedSubview(noraButtons)
        nora.content.addArrangedSubview(flexSpacer())

        // 17. Мой топ за неделю: лидер и три полосы.
        let top = CardView(title: "Мой топ · неделя", symbol: "chart.bar.fill")
        top.content.addArrangedSubview(topValue)
        top.content.addArrangedSubview(topSub)
        top.content.addArrangedSubview(topBars)
        topBars.widthAnchor.constraint(equalTo: top.content.widthAnchor).isActive = true
        top.content.addArrangedSubview(flexSpacer())

        // 18. Живой человек из папки с видео и фото.
        let person = CardView(title: "Живой человек", symbol: "person.crop.rectangle.stack")
        person.content.addArrangedSubview(personValue)
        person.content.addArrangedSubview(personSub)
        person.content.addArrangedSubview(makePillButton("Папка с видео…", symbol: "folder", height: 28,
                                                         target: self, action: #selector(openPersonFolder)))
        person.content.addArrangedSubview(flexSpacer())

        // 19. Голос Норы.
        let voice = CardView(title: "Голос", symbol: "waveform")
        voice.content.addArrangedSubview(voiceValue)
        voice.content.addArrangedSubview(voiceSub)
        let voiceButtons = NSStackView.horizontal(spacing: 6)
        voiceButtons.addArrangedSubview(makePillButton("Послушать", symbol: "play.fill", height: 28,
                                                       target: self, action: #selector(previewVoice)))
        voiceButtons.addArrangedSubview(makePillButton("Сменить…", style: .plain, height: 28,
                                                       target: self, action: #selector(openVoices)))
        voice.content.addArrangedSubview(voiceButtons)
        voice.content.addArrangedSubview(flexSpacer())

        // 20. Память Норы о вас.
        let memory = CardView(title: "Нора помнит", symbol: "brain.head.profile")
        memory.content.addArrangedSubview(memoryValue)
        memorySub.lineBreakMode = .byTruncatingTail
        memory.content.addArrangedSubview(memorySub)
        memory.content.addArrangedSubview(makePillButton("Память", symbol: "arrow.up.right", style: .plain, height: 28,
                                                         target: self, action: #selector(openMemory)))
        memory.content.addArrangedSubview(flexSpacer())

        // 21. Издания: свежий заголовок из добавленных сайтов.
        let outlets = CardView(title: "Издания сегодня", symbol: "newspaper.fill")
        outletsValue.lineBreakMode = .byTruncatingTail
        outlets.content.addArrangedSubview(outletsValue)
        outlets.content.addArrangedSubview(outletsSub)
        outlets.content.addArrangedSubview(makePillButton("Читать", symbol: "arrow.up.right", style: .plain, height: 28,
                                                          target: self, action: #selector(openNews)))
        outlets.content.addArrangedSubview(flexSpacer())

        // 22. Плейлисты, в том числе из Яндекс Музыки.
        let playlists = CardView(title: "Плейлисты", symbol: "music.note.list")
        playlists.content.addArrangedSubview(playlistsValue)
        playlists.content.addArrangedSubview(playlistsSub)
        playlists.content.addArrangedSubview(makePillButton("Музыка", symbol: "arrow.up.right", style: .plain, height: 28,
                                                            target: self, action: #selector(openMusic)))
        playlists.content.addArrangedSubview(flexSpacer())

        // 24. Таймер на любое время: часы, минуты, секунды и идущие таймеры.
        let timer = CardView(title: "Таймер", symbol: "timer")
        timerPicker.translatesAutoresizingMaskIntoConstraints = false
        timer.content.addArrangedSubview(timerPicker)
        timerPicker.widthAnchor.constraint(equalTo: timer.content.widthAnchor).isActive = true
        let timerStart = makePillButton("Запустить", symbol: "play.fill", style: .accent, height: 30,
                                        target: self, action: #selector(startWidgetTimer))
        timer.content.addArrangedSubview(timerStart)
        timerStart.widthAnchor.constraint(equalTo: timer.content.widthAnchor).isActive = true
        timerRunning.lineBreakMode = .byTruncatingTail
        timer.content.addArrangedSubview(timerRunning)
        timer.content.addArrangedSubview(flexSpacer())

        // 23. Жесты.
        let gestures = CardView(title: "Жесты", symbol: "hand.raised")
        gestures.content.addArrangedSubview(gesturesValue)
        gestures.content.addArrangedSubview(gesturesSub)
        gestures.content.addArrangedSubview(makePillButton("Открыть жесты", symbol: "hand.wave", height: 28,
                                                           target: self, action: #selector(openGestures)))
        gestures.content.addArrangedSubview(flexSpacer())

        // Сетка собирается по настройке владельца: какие плитки включены.
        tiles = ["timer": timer, "nora": nora, "top": top, "person": person, "voice": voice, "memory": memory,
                 "outlets": outlets, "playlists": playlists, "gestures": gestures,
                 "player": player, "ram": ram, "disk": disk, "volume": volume,
                 "net": net, "activity": activity, "weather": weather, "rate": rate,
                 "tasks": tasks, "cal": cal, "notes": notes,
                 "clock": clock, "uptime": uptime, "command": command, "news": news]
        for case let card as CardView in tiles.values {
            card.managesOwnResize = true
            card.applyWidgetLook(tint: Theme.textDim)
            card.layer?.cornerRadius = NoraUI.Radius.card
        }
        for label in [tasksValue, calValue, notesValue, memoryValue, playlistsValue, gesturesValue] {
            label.font = Theme.digits(26, .medium)
            label.textColor = Instrument.ink
        }
        weatherValue.font = Theme.digits(26, .medium)
        weatherValue.textColor = Instrument.ink
        clockValue.font = Theme.digits(22, .medium)
        clockValue.textColor = Instrument.ink
        uptimeValue.font = Theme.digits(18, .medium)
        uptimeValue.textColor = Instrument.ink
        for label in [ramValue, diskValue, personValue] {
            label.font = Theme.text(13, .medium)
            label.textColor = Instrument.ink
        }
        for label in [downLabel, upLabel] {
            label.font = Theme.text(14, .medium)
            label.textColor = Instrument.ink
        }
        for label in [rateValue, commandValue, newsValue, outletsValue] {
            label.font = Theme.text(11.5)
            label.textColor = Instrument.inkDim
        }
        for label in [topValue, noraValue, voiceValue] {
            label.font = Theme.text(12.5, .medium)
            label.textColor = Instrument.ink
        }
        for label in [weatherSub, rateSub, tasksSub, calSub, notesSub, clockSub, uptimeSub, topSub, personSub,
                      voiceSub, memorySub, outletsSub, playlistsSub, gesturesSub, noraSub, micLabel, timerRunning] {
            label.font = Theme.text(10)
            label.textColor = Instrument.inkFaint
        }
        activityLabel.font = Theme.text(11.5)
        activityLabel.textColor = Instrument.inkDim
        trackLabel.font = Theme.text(13, .medium)
        trackLabel.textColor = Instrument.ink
        artistLabel.font = Theme.text(10.5)
        artistLabel.textColor = Instrument.inkFaint
        volumeLabel.font = Theme.text(11)
        playerTime?.font = Theme.text(9.5)
        playerDuration?.font = Theme.text(9.5)
        playerTime?.textColor = Instrument.inkFaint
        playerDuration?.textColor = Instrument.inkFaint
        // Служебно: NORA_WIDGET_EDIT=1 — открыть режим правки для снапшота.
        editing = ProcessInfo.processInfo.environment["NORA_WIDGET_EDIT"] != nil
        rebuildTiles()
        // Служебно: NORA_WIDGET_RESIZE=1 — середина растягивания второй плитки за угол, для снапшота.
        if ProcessInfo.processInfo.environment["NORA_WIDGET_RESIZE"] != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in
                guard let self, let key = Monitor.shared.widgetOrder.filter(Monitor.shared.isWidgetOn).dropFirst().first
                else { return }
                self.beginTileResize(key)
                self.continueTileResize(260, -110)
            }
        }
        Monitor.shared.onWidgetsChanged = { [weak self] in
            self?.rebuildTiles()
            self?.refresh(Monitor.shared)
        }
    }

    /// Гибкий вертикальный распор между содержимым карточки и её низом:
    /// равномерно «размазывает» контент по высоте плитки вместо прилипания к верху.
    private func flexSpacer() -> NSView {
        let v = NSView()
        v.setContentHuggingPriority(.defaultLow, for: .vertical)
        v.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        return v
    }

    /// Пересобирает экран: панель управления, при необходимости редактор, затем плитки.
    private var widgetColumnCount = 2

    override func layout() {
        super.layout()
        let columns = WorkspaceLayout.widgetColumns(for: stack.bounds.width)
        guard columns != widgetColumnCount else { return }
        widgetColumnCount = columns
        DispatchQueue.main.async { [weak self] in self?.rebuildTiles() }
    }

    private func rebuildTiles() {
        // Шапка и линия под ней остаются, пересобираются только панель и плитки.
        stack.arrangedSubviews.dropFirst(2).forEach { $0.removeFromSuperview() }

        addRow(buildToolbar())

        var placed: [(value: NSView, span: Int)] = []
        for key in Monitor.shared.widgetOrder where Monitor.shared.isWidgetOn(key) {
            guard let view = tiles[key] else { continue }
            view.menu = sizeMenu(for: key)
            let size = Monitor.shared.widgetSize(key)
            Self.letLabelsShrink(view)
            setTileHeight(view, key: key, rows: size.rows)
            attachResizeHandle(view, key: key)
            attachEditing(view, key: key)
            placed.append((size.rows == 0 ? miniFrame(for: view, key: key) : view, size.cols))
        }
        if placed.isEmpty {
            let add = makePillButton("Открыть галерею", symbol: "plus", target: self, action: #selector(openGallery))
            addRow(EmptyStateView(symbol: "square.grid.2x2", title: "На столе нет виджетов",
                                  note: "Добавьте нужные карточки из галереи.", action: add))
            return
        }
        let columns = widgetColumnCount
        let gap = WorkspaceLayout.widgetGap
        for tiles in WorkspaceLayout.packWidgets(placed, columns: columns) {
            let row = NSStackView.horizontal(spacing: gap)
            row.alignment = .top
            addRow(row)
            for (view, span) in tiles {
                row.addArrangedSubview(view)
                let ratio = CGFloat(span) / CGFloat(columns)
                view.widthAnchor.constraint(equalTo: row.widthAnchor, multiplier: ratio,
                                            constant: gap * (ratio - 1)).isActive = true
            }
            if tiles.reduce(0, { $0 + $1.span }) < columns {
                let spacer = NSView()
                spacer.setContentHuggingPriority(.init(1), for: .horizontal)
                row.addArrangedSubview(spacer)
            }
        }
        // Покачивание — после раскладки, когда известны размеры плиток.
        DispatchQueue.main.async { [weak self] in self?.updateJiggle() }
    }

    /// Длинный текст в плитке (название трека, заголовок новости) обрезается, а не расширяет сетку:
    /// плитки в паре равной ширины, и одна длинная подпись раздвигала обе — окно становилось шире экрана.
    static func letLabelsShrink(_ view: NSView) {
        for sub in view.subviews {
            if let label = sub as? NSTextField, !label.isEditable {
                label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
                if label.maximumNumberOfLines == 1 || label.lineBreakMode == .byClipping { label.lineBreakMode = .byTruncatingTail }
            } else if let stack = sub as? NSStackView {
                stack.setClippingResistancePriority(.defaultLow, for: .horizontal)
            }
            letLabelsShrink(sub)
        }
    }

    /// Низкая рамка «мини»: плитка прижата к верху, низ обрезан. Высота — 84 точки.
    private func miniFrame(for view: NSView, key: String) -> NSView {
        let frame = MiniTileFrame()
        frame.translatesAutoresizingMaskIntoConstraints = false
        frame.wantsLayer = true
        frame.layer?.cornerRadius = NoraUI.Radius.card
        frame.layer?.masksToBounds = true
        view.removeFromSuperview()
        frame.addSubview(view)
        frame.menu = view.menu
        NSLayoutConstraint.activate([
            frame.heightAnchor.constraint(equalToConstant: WorkspaceLayout.compactWidgetHeight),
            view.topAnchor.constraint(equalTo: frame.topAnchor),
            view.leadingAnchor.constraint(equalTo: frame.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: frame.trailingAnchor),
        ])
        return frame
    }

    /// Меню размеров открывается правым кликом и из режима редактирования.
    private func sizeMenu(for key: String) -> NSMenu {
        let menu = NSMenu()
        let current = Monitor.shared.widgetSize(key)
        for (title, cols, rows) in Self.widgetSizes {
            let item = NSMenuItem(title: title, action: #selector(resizeWidget(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = "\(key)|\(cols)|\(rows)"
            item.state = (current.cols == cols && current.rows == rows) ? .on : .off
            menu.addItem(item)
        }
        let visible = Monitor.shared.widgetOrder.filter(Monitor.shared.isWidgetOn)
        if let position = visible.firstIndex(of: key) {
            menu.addItem(.separator())
            for (offset, title) in [(-1, "Переместить раньше"), (1, "Переместить позже")] {
                guard visible.indices.contains(position + offset) else { continue }
                let item = NSMenuItem(title: title, action: #selector(moveWidget(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = key
                item.tag = offset
                menu.addItem(item)
            }
        }
        menu.addItem(.separator())
        let remove = menu.addItem(withTitle: "Убрать виджет", action: #selector(removeFromMenu(_:)), keyEquivalent: "")
        remove.target = self
        remove.representedObject = key
        return menu
    }

    @objc private func removeFromMenu(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        removeWidget(key)
    }

    private func removeWidget(_ key: String) {
        let monitor = Monitor.shared
        monitor.editWidgetLayoutWithUndo("Виджет «\(titleFor(key))» убран") {
            monitor.setWidget(key, false)
        }
    }

    @objc private func moveWidget(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        let visible = Monitor.shared.widgetOrder.filter(Monitor.shared.isWidgetOn)
        guard let position = visible.firstIndex(of: key), visible.indices.contains(position + sender.tag) else { return }
        let neighbor = visible[position + sender.tag]
        if sender.tag < 0 {
            Monitor.shared.moveWidget(key, before: neighbor)
        } else {
            Monitor.shared.moveWidget(neighbor, before: key)
        }
    }

    @objc private func resizeWidget(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String else { return }
        let parts = raw.split(separator: "|")
        guard parts.count == 3,
              let cols = Int(parts[1]), let rows = Int(parts[2]) else { return }
        let key = String(parts[0])
        Monitor.shared.setWidgetSize(key, cols: cols, rows: rows)
    }

    private func buildToolbar() -> NSView {
        let row = FlowLayoutView()
        row.spacing = DesignSystem.Spacing.medium
        row.lineSpacing = DesignSystem.Spacing.small
        var controls: [NSView] = []

        controls.append(makeLabel("Рабочий стол", font: DesignSystem.Text.caption.font, color: Theme.textDim))
        let pagePopup = NSPopUpButton()
        pagePopup.translatesAutoresizingMaskIntoConstraints = false
        pagePopup.addItems(withTitles: Monitor.shared.pages.map { $0.name })
        if Monitor.shared.pages.indices.contains(Monitor.shared.activePageIndex) {
            pagePopup.selectItem(at: Monitor.shared.activePageIndex)
        }
        pagePopup.target = self
        pagePopup.action = #selector(pageChanged(_:))
        pagePopup.isBordered = false
        pagePopup.font = DesignSystem.Text.body.font
        pagePopup.contentTintColor = Instrument.inkDim
        sizeWorkspaceControl(pagePopup)
        pagePopup.setAccessibilityLabel("Рабочий стол")
        controls.append(pagePopup)

        let edit = makePillButton(editing ? "Готово" : "Настроить",
                                  symbol: editing ? "checkmark" : "slider.horizontal.3",
                                  style: editing ? .accent : .plain, target: self,
                                  action: #selector(toggleEditing))
        edit.toolTip = "Переставить виджеты и изменить их размер"
        let options = makeCircleButton("ellipsis", diameter: DesignSystem.ControlSize.regular.rawValue,
                                       title: "Управление рабочим столом", target: self,
                                       action: #selector(showDeskOptions(_:)))
        controls.append(contentsOf: [edit, options])
        row.setViews(controls)
        let toolbar = NSView()
        toolbar.translatesAutoresizingMaskIntoConstraints = false
        toolbar.addSubview(row)
        let inset = DesignSystem.Spacing.medium
        row.pin(to: toolbar, insets: NSEdgeInsets(top: inset, left: inset, bottom: inset, right: inset))
        let glass = DesignSystem.glassPanel(radius: NoraUI.Radius.panel, interactive: true,
                                           grouped: true, content: toolbar, role: .toolbar)
        glass.translatesAutoresizingMaskIntoConstraints = false
        galleryAnchor = options
        return glass
    }

    /// Цвет всех виджетов: ровный, тёмный или светлый вариант — по теме.
    private func widgetColorsMenu() -> NSMenu {
        let menu = NSMenu()
        for color in Theme.widgetColors {
            let item = NSMenuItem(title: color.title, action: #selector(pickWidgetColor(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = color.key
            item.state = color.key == Theme.widgetColorKey ? .on : .off
            let swatch = NSImage(size: NSSize(width: 14, height: 14), flipped: false) { rect in
                (Theme.isLight ? color.light : color.dark).setFill()
                NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1)).fill()
                NSColor(calibratedWhite: 0.5, alpha: 0.6).setStroke()
                NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1)).stroke()
                return true
            }
            item.image = swatch
            menu.addItem(item)
        }
        return menu
    }

    @objc private func showDeskOptions(_ sender: NSButton) {
        let menu = NSMenu()
        let new = NSMenuItem(title: "Новый стол", action: nil, keyEquivalent: "")
        new.submenu = pageTemplateMenu()
        menu.addItem(new)
        let colors = NSMenuItem(title: "Цвет виджетов", action: nil, keyEquivalent: "")
        colors.submenu = widgetColorsMenu()
        menu.addItem(colors)
        menu.addItem(.separator())
        let reset = menu.addItem(withTitle: "Сбросить раскладку", action: #selector(resetLayout), keyEquivalent: "")
        reset.target = self
        let remove = menu.addItem(withTitle: "Удалить этот стол", action: #selector(deletePage), keyEquivalent: "")
        remove.target = self
        menu.autoenablesItems = false
        remove.isEnabled = Monitor.shared.pages.count > 1
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height), in: sender)
    }

    @objc private func pickWidgetColor(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        Theme.applyWidgetColor(key)
    }

    @objc private func pageChanged(_ sender: NSPopUpButton) {
        Monitor.shared.setActivePage(sender.indexOfSelectedItem)
    }

    private func pageTemplateMenu() -> NSMenu {
        let menu = NSMenu()
        for (index, template) in Monitor.pageTemplates.enumerated() {
            let item = NSMenuItem(title: template.title,
                                  action: #selector(addPageFromTemplate(_:)), keyEquivalent: "")
            item.target = self
            item.tag = index
            menu.addItem(item)
        }
        return menu
    }

    @objc private func addPageFromTemplate(_ sender: NSMenuItem) {
        guard Monitor.pageTemplates.indices.contains(sender.tag) else { return }
        let template = Monitor.pageTemplates[sender.tag]
        let existing = Monitor.shared.pages.map { $0.name }
        var name = template.title
        var suffix = 2
        while existing.contains(name) {
            name = "\(template.title) \(suffix)"
            suffix += 1
        }
        Monitor.shared.addPage(named: name, templateVisible: template.visible)
        Monitor.shared.toast("Стол «\(name)» создан")
    }

    @objc private func deletePage() {
        guard Monitor.shared.pages.count > 1 else {
            Monitor.shared.toast("Должен остаться хотя бы один стол")
            return
        }
        let monitor = Monitor.shared
        let index = monitor.activePageIndex
        let name = monitor.pages[index].name
        monitor.editWidgetLayoutWithUndo("Стол «\(name)» удалён") {
            monitor.removePage(at: index)
        }
    }

    @objc private func toggleEditing() {
        setEditing(!editing)
    }

    private func setEditing(_ on: Bool) {
        guard on != editing else { return }
        editing = on
        rebuildTiles()
    }

    @objc private func resetLayout() {
        let monitor = Monitor.shared
        monitor.editWidgetLayoutWithUndo("Раскладка сброшена") {
            monitor.resetWidgetLayout()
        }
    }

    /// Высота плитки по числу строк сетки. Ограничение создаётся один раз.
    private func setTileHeight(_ view: NSView, key: String, rows: Int) {
        // Как сетка iPhone: высокий виджет — ровно два маленьких с промежутком.
        let base: CGFloat = rows == 2 ? WorkspaceLayout.tallWidgetHeight : (rows == 0 ? 0 : WorkspaceLayout.widgetHeight)
        if let existing = tileHeights[key] {
            existing.constant = base
            return
        }
        let constraint = view.heightAnchor.constraint(greaterThanOrEqualToConstant: base)
        constraint.isActive = true
        tileHeights[key] = constraint
    }

    // MARK: - Размер виджета одним движением за правый нижний угол

    /// Прикрепляет уголок-захват к плитке. Создаётся один раз на плитку:
    /// при пересборке экрана плитки переиспользуются, а уголок остаётся их подвидом.
    private func attachResizeHandle(_ view: NSView, key: String) {
        let handle: TileResizeHandle
        if let existing = tileHandles[key] {
            handle = existing
        } else {
            handle = TileResizeHandle()
            handle.translatesAutoresizingMaskIntoConstraints = false
            handle.toolTip = "Потяните, чтобы изменить размер"
            view.addSubview(handle)
            NSLayoutConstraint.activate([
                handle.widthAnchor.constraint(equalToConstant: 30),
                handle.heightAnchor.constraint(equalToConstant: 30),
                handle.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -2),
                handle.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -2),
            ])
            handle.onBegin = { [weak self] in self?.beginTileResize(key) }
            handle.onDrag = { [weak self] dx, dy in self?.continueTileResize(dx, dy) }
            handle.onEnd = { [weak self] in self?.finishTileResize() }
            tileHandles[key] = handle

            // Уголок виден только у той плитки, на которую навели курсор:
            // в спокойном состоянии сетка выглядит чисто, без значков.
            if let card = view as? CardView {
                card.onHoverChange = { [weak self, weak handle] hovering in
                    guard let self, let handle else { return }
                    handle.isHidden = !(self.editing || hovering || self.resizeKey == key)
                }
            }
        }
        handle.isHidden = !editing && resizeKey != key
        handle.prominent = editing
    }

    private func beginTileResize(_ key: String) {
        guard let view = tiles[key] else { return }
        let size = Monitor.shared.widgetSize(key)
        resizeKey = key
        resizeCols = size.cols
        resizeRows = size.rows
        resizeDX = 0
        resizeDY = 0
        resizeStartFrame = view.convert(view.bounds, to: stack)
        // Контур — поверх всего экрана, а не внутри сетки: сетка его не перекроет и не переставит.
        let ghost = WidgetResizeGhost()
        ghost.frame = convert(resizeStartFrame, from: stack)
        addSubview(ghost, positioned: .above, relativeTo: nil)
        resizeGhost = ghost
        ghost.update(title: Self.sizeTitle(cols: size.cols, rows: size.rows), target: ghost.bounds)
        if Motion.off {
            view.alphaValue = 0.35
        } else {
            NSAnimationContext.runAnimationGroup { $0.duration = 0.12; view.animator().alphaValue = 0.35 }
        }
    }

    private func widthForWidgetSpan(_ span: Int) -> CGFloat {
        let columns = widgetColumnCount
        let gap = WorkspaceLayout.widgetGap
        let units = CGFloat(min(span, columns))
        return units * (stack.bounds.width + gap) / CGFloat(columns) - gap
    }

    /// Мягкая граница: за пределом контур тянется всё туже, а не упирается (rubber-banding).
    private static func rubberband(_ value: CGFloat, min low: CGFloat, max high: CGFloat) -> CGFloat {
        func band(_ over: CGFloat) -> CGFloat { over * 120 * 0.55 / (120 + 0.55 * over) }
        if value < low { return low - band(low - value) }
        if value > high { return high + band(value - high) }
        return value
    }

    /// Контур идёт за курсором 1:1; пунктиром внутри — размер, в который плитка встанет.
    private func continueTileResize(_ dx: CGFloat, _ dy: CGFloat) {
        guard resizeKey != nil, let ghost = resizeGhost else { return }
        resizeDX += dx
        resizeDY += dy
        let smallWidth = widthForWidgetSpan(1)
        let columnStep = smallWidth + WorkspaceLayout.widgetGap
        let width = Self.rubberband(resizeStartFrame.width + resizeDX,
                                    min: smallWidth, max: widthForWidgetSpan(2))
        let height = Self.rubberband(resizeStartFrame.height - resizeDY,
                                     min: WorkspaceLayout.widgetHeight, max: WorkspaceLayout.tallWidgetHeight)
        ghost.frame = convert(frameInStack(width: width, height: height), from: stack)
        let size = WorkspaceLayout.WidgetSize.closest(
            widthInColumns: (width + WorkspaceLayout.widgetGap) / columnStep, height: height)
        resizeCols = size.columns
        resizeRows = size.rows
        let target = frameInStack(width: widthForWidgetSpan(size.columns), height: size.height)
        ghost.update(title: Self.sizeTitle(cols: resizeCols, rows: resizeRows),
                     target: ghost.convert(convert(target, from: stack), from: self))
    }

    /// Рамка в координатах сетки от левого верхнего угла плитки (он стоит на месте).
    /// Плитка в правой колонке растёт влево, чтобы не вылезать за край сетки.
    private func frameInStack(width: CGFloat, height: CGFloat) -> NSRect {
        let top = stack.isFlipped ? resizeStartFrame.minY : resizeStartFrame.maxY
        let rightColumn = resizeStartFrame.minX > widthForWidgetSpan(1) / 2
        let x = WorkspaceLayout.widgetOrigin(
            desired: rightColumn ? resizeStartFrame.maxX - width : resizeStartFrame.minX,
            widgetWidth: width, gridWidth: stack.bounds.width)
        return NSRect(x: x, y: stack.isFlipped ? top : top - height, width: width, height: height)
    }

    private func finishTileResize() {
        guard let key = resizeKey else { return }
        let cols = resizeCols
        let rows = resizeRows
        resizeKey = nil
        tileHandles[key]?.isHidden = !editing
        let height = rows == 2 ? WorkspaceLayout.tallWidgetHeight
            : (rows == 0 ? WorkspaceLayout.compactWidgetHeight : WorkspaceLayout.widgetHeight)
        let target = frameInStack(width: widthForWidgetSpan(cols), height: height)
        let ghost = resizeGhost
        resizeGhost = nil
        let commit = { [weak self] in
            guard let self else { return }
            self.tiles[key]?.alphaValue = 1
            let current = Monitor.shared.widgetSize(key)
            if current.cols != cols || current.rows != rows {
                Monitor.shared.setWidgetSize(key, cols: cols, rows: rows)
            } else {
                self.rebuildTiles()
            }
            if Motion.off {
                ghost?.removeFromSuperview()
            } else {
                NSAnimationContext.runAnimationGroup({ $0.duration = 0.18; ghost?.animator().alphaValue = 0 },
                                                     completionHandler: { ghost?.removeFromSuperview() })
            }
        }
        // Пружина без отскока (как у Apple: damping 1, ~0.35 с): контур встаёт в клетку.
        guard let ghost, !Motion.off else { commit(); return }
        ghost.update(title: Self.sizeTitle(cols: cols, rows: rows), target: nil)
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.34
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1)
            ghost.animator().frame = self.convert(target, from: self.stack)
        }, completionHandler: commit)
    }

    /// Будущий размер по накопленному смещению уголка: вправо/вниз — крупнее,
    /// влево/вверх — мельче. Порог 45 точек, чтобы случайное дрожание не меняло размер.
    static func proposedSize(cols: Int, rows: Int,
                             dx: CGFloat, dy: CGFloat) -> (cols: Int, rows: Int) {
        var newCols = cols
        var newRows = rows
        if dx > 45 { newCols = 2 } else if dx < -45 { newCols = 1 }
        // Экранные координаты идут снизу вверх: потянули вниз — dy отрицательный.
        // Поэтому вниз = крупнее, вверх = мельче (как и ждёт рука).
        if dy < -45 { newRows = 2 } else if dy > 45 { newRows = 1 }
        return (newCols, newRows)
    }

    /// Названия и значки плиток — для редактора раскладки.
    private static let widgetMeta: [(String, String, String)] = [
        ("timer", "Таймер", "timer"),
        ("nora", "Нора", "sparkles"),
        ("top", "Мой топ", "chart.bar.fill"),
        ("person", "Живой человек", "person.crop.rectangle.stack"),
        ("voice", "Голос", "waveform"),
        ("memory", "Нора помнит", "brain.head.profile"),
        ("outlets", "Издания", "newspaper.fill"),
        ("playlists", "Плейлисты", "music.note.list"),
        ("gestures", "Жесты", "hand.raised"),
        ("player", "Сейчас играет", "music.note"),
        ("ram", "Память", "memorychip"),
        ("disk", "Диск", "internaldrive"),
        ("volume", "Громкость", "speaker.wave.2"),
        ("net", "Интернет", "arrow.up.arrow.down"),
        ("activity", "Активность", "bolt.horizontal"),
        ("weather", "Погода", "cloud.sun"),
        ("rate", "Курс USD/RUB", "dollarsign.circle"),
        ("tasks", "Делишки", "checklist"),
        ("cal", "Календарь", "calendar"),
        ("notes", "Заметки", "note.text"),
        ("clock", "Часы", "clock"),
        ("uptime", "Время работы", "power"),
        ("command", "Последняя команда", "terminal"),
        ("news", "Новости", "newspaper"),
    ]

    private func titleFor(_ key: String) -> String {
        Self.widgetMeta.first { $0.0 == key }?.1 ?? key
    }

    // MARK: - Правка как на iPhone

    /// Размеры, как у виджетов iPhone.
    private static let widgetSizes = WorkspaceLayout.WidgetSize.allCases.map {
        (title: $0.title, cols: $0.columns, rows: $0.rows)
    }

    static func sizeTitle(cols: Int, rows: Int) -> String {
        widgetSizes.first { $0.cols == cols && $0.rows == rows }?.title ?? "Размер"
    }

    /// Слой правки поверх плитки и долгое нажатие «войти в правку». Создаётся один раз.
    private func attachEditing(_ view: NSView, key: String) {
        let overlay: WidgetEditOverlay
        if let existing = editOverlays[key] {
            overlay = existing
        } else {
            overlay = WidgetEditOverlay(key: key, title: titleFor(key))
            overlay.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(overlay, positioned: .above, relativeTo: nil)
            overlay.pin(to: view)
            overlay.onRemove = { [weak self] in self?.removeWidget(key) }
            overlay.onReorder = { source, target, after in Monitor.shared.moveWidget(source, before: target, placeAfter: after) }
            overlay.onSizeMenu = { [weak self] in self?.sizeMenu(for: key) ?? NSMenu() }
            editOverlays[key] = overlay
        }
        // Слой правки поверх плитки, а уголок размера — поверх слоя: за него тянут, как на iPhone.
        if view.subviews.last !== overlay { view.addSubview(overlay, positioned: .above, relativeTo: nil) }
        if let handle = tileHandles[key] { view.addSubview(handle, positioned: .above, relativeTo: overlay) }
        overlay.menu = view.menu
        overlay.isHidden = !editing
        overlay.setSize(cols: Monitor.shared.widgetSize(key).cols, rows: Monitor.shared.widgetSize(key).rows)

        if !longPressKeys.contains(key) {
            // Как на iPhone: подержать палец на виджете — и все начинают покачиваться.
            let press = NSPressGestureRecognizer(target: self, action: #selector(longPressed(_:)))
            press.minimumPressDuration = 0.6
            press.allowableMovement = 6
            view.addGestureRecognizer(press)
            longPressKeys.insert(key)
        }
    }

    @objc private func longPressed(_ gesture: NSPressGestureRecognizer) {
        guard gesture.state == .began, !editing else { return }
        setEditing(true)
    }

    /// Покачивание плиток в режиме правки — у каждой в своём ритме.
    private func updateJiggle() {
        for (key, view) in tiles {
            guard let layer = view.layer else { continue }
            layer.removeAnimation(forKey: "nora.jiggle")
            guard editing, view.superview != nil, Monitor.shared.isWidgetOn(key),
                  !Motion.off else { continue }
            let cx = view.bounds.midX, cy = view.bounds.midY
            func turn(_ degrees: CGFloat) -> NSValue {
                var t = CATransform3DMakeTranslation(cx, cy, 0)
                t = CATransform3DRotate(t, degrees * .pi / 180, 0, 0, 1)
                return NSValue(caTransform3D: CATransform3DTranslate(t, -cx, -cy, 0))
            }
            // Широкой плитке хватает меньшего угла — иначе края ходят слишком сильно.
            let angle: CGFloat = view.bounds.width > 400 ? 0.45 : 0.9
            let jiggle = CAKeyframeAnimation(keyPath: "transform")
            jiggle.values = [turn(-angle), turn(angle), turn(-angle)]
            jiggle.duration = 0.26 + Double(abs(key.hashValue) % 5) * 0.012
            jiggle.repeatCount = .infinity
            jiggle.timeOffset = Double(abs(key.hashValue) % 10) * 0.03
            layer.add(jiggle, forKey: "nora.jiggle")
        }
    }

    // MARK: Галерея виджетов

    private weak var galleryAnchor: NSView?
    private var galleryPopover: NSPopover?

    @objc private func openGallery() {
        guard let anchor = galleryAnchor, anchor.window != nil else { return }
        if galleryPopover?.isShown == true {
            galleryPopover?.performClose(nil)
            return
        }
        let monitor = Monitor.shared
        let candidates = monitor.widgetOrder.filter { !monitor.isWidgetOn($0) }.compactMap { key in
            Self.widgetMeta.first { $0.0 == key }.map { meta -> WidgetGallery.Item in
                let current = monitor.widgetSize(key)
                let size = WorkspaceLayout.WidgetSize.allCases.first {
                    $0.columns == current.cols && $0.rows == current.rows
                } ?? .small
                return WidgetGallery.Item(id: key, title: meta.1, symbol: meta.2, size: size)
            }
        }
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = NSHostingController(rootView: WidgetGallery(items: candidates, glassEnabled: !Glass.prefersSolid) { [weak self] key, size in
            self?.addFromGallery(key, size: size)
        })
        popover.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
        galleryPopover = popover
    }

    private func addFromGallery(_ key: String, size: WorkspaceLayout.WidgetSize) {
        galleryPopover?.close()
        let monitor = Monitor.shared
        let first = monitor.widgetOrder.first { monitor.isWidgetOn($0) }
        monitor.editWidgetLayoutWithUndo("Виджет «\(titleFor(key))» добавлен") {
            monitor.setWidgetSize(key, cols: size.columns, rows: size.rows)
            monitor.setWidget(key, true)
            if let first { monitor.moveWidget(key, before: first) }
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    override func refresh(_ monitor: Monitor) {
        let snap = monitor.snap

        trackLabel.stringValue = monitor.trackTitle
        artistLabel.stringValue = monitor.trackArtist
        progress.ratio = monitor.trackDuration > 0 ? monitor.trackPosition / monitor.trackDuration : 0
        let playing = monitor.isPlaying
        let hasTrack = !monitor.trackTitle.isEmpty
        playerTime?.stringValue = Self.mmss(hasTrack ? monitor.trackPosition : 0)
        // Справа — сколько осталось, как в Apple Music.
        playerDuration?.stringValue = monitor.trackDuration > 0
            ? "−" + Self.mmss(monitor.trackDuration - monitor.trackPosition) : ""

        // Обложка: настоящая, если есть; иначе заглушка — нота или первая буква трека.
        if let art = monitor.trackArtwork {
            widgetArtwork.image = art
            widgetArtwork.isHidden = false
            widgetCoverLetter.isHidden = true
        } else {
            widgetArtwork.isHidden = true
            widgetCoverLetter.isHidden = false
            widgetCoverLetter.stringValue = hasTrack ? String(monitor.trackTitle.prefix(1)).uppercased() : "♪"
            widgetCoverLetter.textColor = hasTrack ? Instrument.inkDim : Instrument.inkFaint
        }
        if hasTrack {
            trackLabel.textColor = Instrument.ink
            artistLabel.stringValue = playing ? monitor.trackArtist : (monitor.trackArtist + " · пауза")
        } else {
            trackLabel.stringValue = "Не играет"
            trackLabel.textColor = Instrument.inkDim
            artistLabel.stringValue = "Music или свой файл"
        }
        widgetPlayCircle?.image = NSImage(compatSymbol: playing ? "pause.fill" : "play.fill",
                                          accessibilityDescription: nil)
        widgetPlayCircle?.setAccessibilityLabel(playing ? "Пауза" : "Играть")
        // Старая кнопка больше не используется, но оставляем поля согласованными.
        playButton.title = playing ? "Пауза" : "Играть"
        playButton.image = NSImage(compatSymbol: playing ? "pause.fill" : "play.fill",
                                   accessibilityDescription: nil)

        ramValue.stringValue = "\(Monitor.gb(snap.ram_free_gb)) свободно из \(Monitor.gb(snap.ram_total_gb))"
        ramBar.ratio = snap.ram_used_ratio
        ramBar.tint = Theme.load(snap.ram_used_ratio)

        diskValue.stringValue = "\(Monitor.gb(snap.disk_free_gb)) свободно из \(Monitor.gb(snap.disk_total_gb))"
        diskBar.ratio = snap.disk_used_ratio
        diskBar.tint = Theme.load(snap.disk_used_ratio)

        if NSEvent.pressedMouseButtons == 0 { volumeSlider.doubleValue = monitor.volume }
        volumeLabel.stringValue = String(format: "%.0f%%%@", monitor.volume * 100,
                                         monitor.isMuted ? " · выключен" : "")

        downLabel.stringValue = Monitor.speed(monitor.downloadMBs)
        upLabel.stringValue = Monitor.speed(monitor.uploadMBs)
        netChart.values = monitor.netHistoryDown

        activityLabel.stringValue = "Команд: \(monitor.commandCount)"
        micLabel.stringValue = monitor.micEnabled ? "Микрофон слушает" : "Микрофон выключен"

        weatherValue.stringValue = monitor.weatherText.isEmpty ? "—" : monitor.weatherText
        weatherSub.stringValue = monitor.weatherCity

        // Курсы всех доступных валют к рублю + выбранная крупно.
        let selected = monitor.rateCurrency
        let lines = Monitor.rateCurrenciesList.map { code -> String in
            if let r = monitor.rate(code, "RUB") {
                return String(format: "%@: %.2f ₽", code, r)
            }
            return "\(code): —"
        }
        rateValue.stringValue = lines.joined(separator: "\n")
        rateSub.stringValue = monitor.ratesLoading ? "загружаю…"
            : (monitor.ratesUpdated != nil
                ? "все к рублю · выбран \(selected)"
                : "курсы скоро")

        let open = monitor.openTodoCount
        tasksValue.stringValue = "\(open)"
        tasksSub.stringValue = open == 0 ? "дел нет" : "дел открыто"

        let today = monitor.events(on: Date())
        calValue.stringValue = today.isEmpty ? "—" : "\(today.count)"
        calSub.stringValue = today.isEmpty ? "событий сегодня нет" : "событие сегодня"

        notesValue.stringValue = "\(monitor.notes.count)"
        notesSub.stringValue = "заметок"

        let now = Date()
        let timeFmt = DateFormatter()
        timeFmt.locale = Locale(identifier: "ru_RU")
        timeFmt.dateFormat = "HH:mm:ss"
        let dateFmt = DateFormatter()
        dateFmt.locale = Locale(identifier: "ru_RU")
        dateFmt.dateFormat = "d MMMM, EEEE"
        clockValue.stringValue = timeFmt.string(from: now)
        clockSub.stringValue = dateFmt.string(from: now)

        uptimeValue.stringValue = monitor.uptimeText
        uptimeSub.stringValue = "с момента включения"

        if let last = monitor.commands.first {
            commandValue.stringValue = last.text
            commandValue.lineBreakMode = .byTruncatingTail
        } else {
            commandValue.stringValue = "Команд пока не было"
        }

        refreshFeatures(monitor)

        if let firstNews = monitor.news.first {
            newsValue.stringValue = firstNews.title
            newsValue.lineBreakMode = .byTruncatingTail
        } else {
            newsValue.stringValue = monitor.newsLoading ? "Загружаю…" : "Новостей пока нет"
        }
    }

    /// Цвет виджета — по смыслу: музыка розовая, система зелёная, погода голубая…
    /// Все виджеты — одного стиля и цвета: нейтральный, как стандартные виджеты Apple.
    static func widgetTint(_ key: String) -> NSColor { Theme.textDim }

    @objc private func startWidgetTimer() {
        let total = timerPicker.totalSeconds
        guard total > 0 else { Monitor.shared.toast("Выберите время больше нуля"); return }
        Monitor.shared.addTimer(title: "Таймер \(durationTitle(total))", seconds: Double(total))
    }

    /// Плитки функций Норы.
    private func refreshFeatures(_ monitor: Monitor) {
        // Таймер: что сейчас идёт.
        let running = monitor.timers.filter { $0.running || $0.fired }
        timerRunning.stringValue = running.isEmpty ? "Нет идущих таймеров"
            : running.prefix(2).map { "\($0.fired ? "✓" : "⏱") \(Monitor.clock($0.remaining)) · \($0.title)" }
                .joined(separator: "   ")
        // Нора: этап разговора, фоновое слушание, ИИ-помощник.
        switch monitor.conversation {
        case .listening: noraState.set("слушает"); noraState.tint(Theme.accent)
        case .thinking: noraState.set("думает"); noraState.tint(Theme.warn)
        case .speaking: noraState.set("говорит"); noraState.tint(Theme.good)
        case .idle: noraState.set("ждёт"); noraState.tint(Theme.textMuted)
        }
        noraValue.stringValue = monitor.alwaysListening ? "Слышит «Нора, …»" : "Слушает по кнопке"
        let agent = monitor.agentEnabled && AIProviders.ready
        noraSub.stringValue = "ИИ-помощник: " + (agent ? "включён" : "подключите ИИ") + " · команд \(monitor.commandCount)"

        // Мой топ за неделю.
        let top = ListeningStats.top(monitor.listeningLog, period: .week)
        topBars.arrangedSubviews.forEach { $0.removeFromSuperview() }
        if let leader = top.first {
            topValue.stringValue = leader.artist
            topSub.stringValue = ListeningStats.duration(leader.seconds) + " за неделю"
            for entry in top.prefix(3) {
                let row = NSStackView.horizontal(spacing: 6)
                let bar = BarView()
                bar.tint = Instrument.amber
                bar.ratio = entry.seconds / max(1, leader.seconds)
                let name = makeLabel(entry.artist, font: Theme.text(10), color: Instrument.inkFaint)
                name.lineBreakMode = .byTruncatingTail
                name.widthAnchor.constraint(equalToConstant: 92).isActive = true
                row.addArrangedSubview(name)
                row.addArrangedSubview(bar)
                bar.setContentHuggingPriority(.defaultLow, for: .horizontal)
                topBars.addArrangedSubview(row)
                row.widthAnchor.constraint(equalTo: topBars.widthAnchor).isActive = true
            }
        } else {
            topValue.stringValue = "Пока пусто"
            topSub.stringValue = "включите музыку, и Нора посчитает часы"
        }

        // Живой человек: видео, фото, голос.
        if Date().timeIntervalSince(personChecked) > 10 {
            personChecked = Date()
            let profile = PersonProfile.load()
            if profile.videos.isEmpty {
                personValue.stringValue = "—"
                personSub.stringValue = "киньте видео или фото в «Нора — видео»"
            } else {
                let moving = profile.clips(.calm).count + profile.clips(.talk).count
                personValue.stringValue = "\(moving) кусочков · \(profile.clips(.photo).count) поз"
                personSub.stringValue = "файлов \(profile.videos.count) · голос \(Int(profile.voiceSeconds.rounded())) с"
            }
        }

        // Голос.
        let option = monitor.voiceOptions.first { $0.id == monitor.voiceChoice }
        voiceValue.stringValue = option?.title ?? "Системный"
        voiceSub.stringValue = (option?.engine ?? "macOS") + " · темп "
            + (Monitor.speechRates.first { $0.value == monitor.speechRate }?.title.lowercased() ?? "обычный")

        // Память.
        let items = monitor.memoryItems
        memoryValue.stringValue = "\(items.count)"
        let pinned = items.first { $0.pinned == true } ?? items.max { $0.created < $1.created }
        memorySub.stringValue = pinned.map { "«\($0.text)»" } ?? "скажите «Нора, запомни, что…»"

        // Издания.
        let fresh = monitor.newsOutlets.compactMap { outlet -> (String, String)? in
            monitor.todayHeadlines(outlet.id).items.first.map { (outlet.name, $0.title) }
        }
        if let first = fresh.first {
            outletsValue.stringValue = first.1
            let total = monitor.newsOutlets.reduce(0) { $0 + monitor.todayHeadlines($1.id).items.count }
            outletsSub.stringValue = "\(first.0) · заголовков сегодня \(total)"
        } else {
            outletsValue.stringValue = monitor.newsOutlets.isEmpty ? "Изданий нет" : "Свежих заголовков нет"
            outletsSub.stringValue = monitor.newsOutlets.isEmpty ? "добавьте ссылку в «Новостях»"
                : "изданий: \(monitor.newsOutlets.count)"
        }

        // Плейлисты.
        let lists = monitor.playlists
        playlistsValue.stringValue = "\(lists.count)"
        let imported = lists.filter(\.isImported).count
        let tracks = lists.reduce(0) { $0 + $1.tracks.count }
        playlistsSub.stringValue = "треков \(tracks)" + (imported > 0 ? " · из сервисов \(imported)" : "")

        // Жесты.
        let signs = GestureBook.shared.signs.count
        gesturesValue.stringValue = "\(signs)"
        gesturesSub.stringValue = signs == 0 ? "научите Нору первому жесту" : "выученных жестов"
    }

    private static func openScreen(_ index: Int) {
        NotificationCenter.default.post(name: .noraOpenScreen, object: index)
    }

    @objc private func talkToNora() { Monitor.shared.toast(Monitor.shared.toggleListening()) }
    @objc private func openAssistant() { Self.openScreen(9) }
    @objc private func openMemory() { Self.openScreen(8) }
    @objc private func openNews() { Self.openScreen(5) }
    @objc private func openMusic() { Self.openScreen(1) }
    @objc private func openPersonFolder() { PersonFolderWatcher.reveal() }
    @objc private func openVoices() { VoicePickerWindow.show() }
    @objc private func previewVoice() { Monitor.shared.previewVoice(Monitor.shared.voiceChoice) }
    @objc private func openGestures() { GesturesWindow.show() }

    @objc private func togglePlay() { Monitor.shared.togglePlay() }
    @objc private func nextTrack() { Monitor.shared.nextTrack() }
    @objc private func previousTrack() { Monitor.shared.previousTrack() }

    private static func mmss(_ s: Double) -> String {
        let v = max(0, Int(s))
        return String(format: "%d:%02d", v / 60, v % 60)
    }

    @objc private func flushCache() {
        Monitor.shared.toast(Monitor.shared.flushMemoryCache())
    }

    @objc private func clearTemp() {
        Monitor.shared.toast(Monitor.shared.clearTemp())
    }

    @objc private func volumeChanged() {
        Monitor.shared.setVolume(volumeSlider.doubleValue)
        // Показываем процент сразу, не дожидаясь следующего тика:
        // во время перетаскивания ядро уже изменило громкость.
        volumeLabel.stringValue = String(format: "%.0f%%", volumeSlider.doubleValue * 100)
    }

    @objc private func toggleMute() {
        Monitor.shared.setMuted(!Monitor.shared.isMuted)
        refresh(Monitor.shared)
    }

    /// Выбор валюты для виджета «Курс».
    @objc private func pickRate(_ sender: NSButton) {
        let list = Monitor.rateCurrenciesList
        guard list.indices.contains(sender.tag) else { return }
        Monitor.shared.rateCurrency = list[sender.tag]
        refresh(Monitor.shared)
    }

    @objc private func toggleMic() {
        Monitor.shared.micEnabled.toggle()
        Monitor.shared.logCommand(Monitor.shared.micEnabled ? "Прослушивание включено"
                                                           : "Прослушивание выключено")
        refresh(Monitor.shared)
    }
}

// MARK: - Ячейка редактора раскладки

let widgetDragType = NSPasteboard.PasteboardType("com.nora.widget.key")

/// Слой правки поверх плитки, как на iPhone: «−» убирает виджет, перетаскивание меняет
/// порядок, кнопка снизу меняет размер. Пока он виден, кнопки самой плитки не нажимаются.
final class WidgetEditOverlay: NSView, NSDraggingSource {

    let key: String

    var onRemove: (() -> Void)?
    var onReorder: ((String, String, Bool) -> Void)?
    var onSizeMenu: (() -> NSMenu)?

    private let dropMarker = CALayer()
    private var sizeButton: NSButton!
    private var pressStart: NSPoint?
    private var dragging = false

    init(key: String, title: String) {
        self.key = key
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = NoraUI.Radius.card
        layer?.cornerCurve = .continuous
        dropMarker.cornerRadius = 1.5
        dropMarker.backgroundColor = Theme.accent.cgColor
        dropMarker.isHidden = true
        layer?.addSublayer(dropMarker)

        let remove = makeCircleButton("minus", diameter: DesignSystem.ControlSize.compact.rawValue,
                                      title: "Убрать «\(title)»", target: self, action: #selector(removeTapped))
        addSubview(remove)

        sizeButton = makePillButton("Маленький", symbol: "arrow.up.left.and.arrow.down.right", height: 26,
                                    target: self, action: #selector(sizeTapped(_:)))
        sizeButton.toolTip = "Размер виджета"
        addSubview(sizeButton)

        NSLayoutConstraint.activate([
            remove.leadingAnchor.constraint(equalTo: leadingAnchor, constant: NoraUI.Space.half),
            remove.topAnchor.constraint(equalTo: topAnchor, constant: NoraUI.Space.half),
            sizeButton.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: DesignSystem.Spacing.small),
            sizeButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -DesignSystem.ControlSize.regular.rawValue),
            sizeButton.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
        ])
        registerForDraggedTypes([widgetDragType])
        setAccessibilityLabel("Виджет «\(title)». Перетащите, чтобы поменять место")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    func setSize(cols: Int, rows: Int) {
        sizeButton.title = WidgetsScreen.sizeTitle(cols: cols, rows: rows)
    }

    @objc private func removeTapped() { onRemove?() }

    @objc private func sizeTapped(_ sender: NSButton) {
        onSizeMenu?().popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .openHand)
    }

    // MARK: Перетаскивание всей плитки

    override func mouseDown(with event: NSEvent) {
        pressStart = event.locationInWindow
        dragging = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = pressStart, !dragging,
              hypot(event.locationInWindow.x - start.x, event.locationInWindow.y - start.y) > 4,
              let tile = superview else { return }
        dragging = true
        let item = NSPasteboardItem()
        item.setString(key, forType: widgetDragType)
        let dragged = NSDraggingItem(pasteboardWriter: item)
        dragged.setDraggingFrame(bounds, contents: Self.snapshot(of: tile))
        beginDraggingSession(with: [dragged], event: event, source: self).animatesToStartingPositionsOnCancelOrFail = true
        tile.alphaValue = 0.35
    }

    override func mouseUp(with event: NSEvent) {
        pressStart = nil
    }

    func draggingSession(_ session: NSDraggingSession,
                         sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .withinApplication ? .move : []
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        superview?.alphaValue = 1
        dragging = false
    }

    private static func snapshot(of view: NSView) -> NSImage {
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return NSImage(size: view.bounds.size) }
        view.cacheDisplay(in: view.bounds, to: rep)
        let image = NSImage(size: view.bounds.size)
        image.addRepresentation(rep)
        return image
    }

    // MARK: Приём: встать перед этой плиткой

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        draggingUpdated(sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard let source = sender.draggingPasteboard.string(forType: widgetDragType), source != key else { return [] }
        let after = dropsAfter(sender)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        dropMarker.frame = NSRect(x: after ? bounds.maxX - 4 : 1, y: 8, width: 3, height: max(0, bounds.height - 16))
        dropMarker.isHidden = false
        CATransaction.commit()
        return .move
    }

    override func draggingExited(_ sender: NSDraggingInfo?) { dropMarker.isHidden = true }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        dropMarker.isHidden = true
        guard let source = sender.draggingPasteboard.string(forType: widgetDragType), source != key else { return false }
        onReorder?(source, key, dropsAfter(sender))
        return true
    }

    private func dropsAfter(_ sender: NSDraggingInfo) -> Bool {
        convert(sender.draggingLocation, from: nil).x >= bounds.midX
    }

}

/// Ручка-захват: только она начинает перетаскивание, остальные клики не мешают.
final class DragGripView: NSView {

    var onBeginDrag: ((NSEvent) -> Void)?
    private var pressStart: NSPoint?
    private var started = false

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .openHand)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.secondaryLabelColor.setFill()
        for index in 0..<3 {
            let rect = NSRect(x: 2, y: 4 + CGFloat(index) * 4,
                              width: bounds.width - 4, height: 1.5)
            NSBezierPath(roundedRect: rect, xRadius: 1, yRadius: 1).fill()
        }
    }

    override func mouseDown(with event: NSEvent) {
        pressStart = event.locationInWindow
        started = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = pressStart else { return }
        if !started,
           abs(event.locationInWindow.x - start.x) > 2 || abs(event.locationInWindow.y - start.y) > 2 {
            started = true
            onBeginDrag?(event)
        }
    }

    override func mouseUp(with event: NSEvent) {
        pressStart = nil
    }
}

/// Уголок для изменения размера: тянется мышью, рисует диагональные штрихи.
final class ResizeHandleView: NSView {

    var onDrag: ((CGFloat, CGFloat) -> Void)?
    var onEnd: (() -> Void)?
    private var lastPoint: NSPoint?

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.secondaryLabelColor.setStroke()
        let path = NSBezierPath()
        path.lineWidth = 1
        for offset in [3.0, 6.0, 9.0] {
            path.move(to: NSPoint(x: bounds.maxX - offset, y: bounds.minY + 1))
            path.line(to: NSPoint(x: bounds.maxX - 1, y: bounds.minY + offset))
        }
        path.stroke()
    }

    override func mouseDown(with event: NSEvent) {
        lastPoint = event.locationInWindow
    }

    override func mouseDragged(with event: NSEvent) {
        guard let last = lastPoint else { return }
        let dx = event.locationInWindow.x - last.x
        let dy = event.locationInWindow.y - last.y
        lastPoint = event.locationInWindow
        onDrag?(dx, dy)
    }

    override func mouseUp(with event: NSEvent) {
        lastPoint = nil
        onEnd?()
    }
}

/// Уголок плитки на самом экране виджетов: тянется одним движением,
/// меняя размер 1×1 → 2×1 → 1×2 → 2×2. Пока тянут, по центру виден будущий размер.
final class TileResizeHandle: NSView {

    var onBegin: (() -> Void)?
    var onDrag: ((CGFloat, CGFloat) -> Void)?
    var onEnd: (() -> Void)?

    private var lastPoint: NSPoint?
    private var hovering = false
    private var tracking: NSTrackingArea?
    private weak var badgeHost: NSView?
    private var badge: NSTextField?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        let inside = resetHoverTracking(&tracking)
        if inside != hovering {
            hovering = inside
            needsDisplay = true
        }
    }

    override func mouseEntered(with event: NSEvent) {
        hovering = true
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        hovering = false
        needsDisplay = true
    }

    /// В режиме правки уголок виден всегда и крупнее — как ручка размера у виджетов iPhone.
    var prominent = false { didSet { needsDisplay = true } }

    /// Дуга вдоль скруглённого угла плитки.
    override func draw(_ dirtyRect: NSRect) {
        let active = lastPoint != nil || hovering
        let color = prominent ? NSColor(calibratedWhite: 1, alpha: active ? 1 : 0.85)
            : (active ? Theme.text : Theme.textDim)
        let path = NSBezierPath()
        let radius: CGFloat = 16
        let corner = NSPoint(x: bounds.maxX - 5, y: bounds.minY + 5)
        path.move(to: NSPoint(x: corner.x, y: corner.y + radius))
        path.appendArc(withCenter: NSPoint(x: corner.x - radius, y: corner.y + radius), radius: radius,
                       startAngle: 0, endAngle: -90, clockwise: true)
        path.line(to: NSPoint(x: corner.x - radius - 0.1, y: corner.y))
        path.lineWidth = prominent ? 4.5 : 3
        path.lineCapStyle = .round
        if prominent {
            NSGraphicsContext.saveGraphicsState()
            let shadow = NSShadow()
            shadow.shadowColor = NSColor(calibratedWhite: 0, alpha: 0.45)
            shadow.shadowBlurRadius = 3
            shadow.set()
            color.setStroke()
            path.stroke()
            NSGraphicsContext.restoreGraphicsState()
        } else {
            color.setStroke()
            path.stroke()
        }
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
    }

    override func mouseDown(with event: NSEvent) {
        lastPoint = event.locationInWindow
        needsDisplay = true
        onBegin?()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let last = lastPoint else { return }
        let dx = event.locationInWindow.x - last.x
        let dy = event.locationInWindow.y - last.y
        lastPoint = event.locationInWindow
        onDrag?(dx, dy)
    }

    override func mouseUp(with event: NSEvent) {
        lastPoint = nil
        needsDisplay = true
        onEnd?()
    }

    // MARK: Плашка с будущим размером

    func showBadge(_ text: String, in host: NSView) {
        let label: NSTextField
        if let badge, badgeHost === host {
            label = badge
        } else {
            badge?.removeFromSuperview()
            let fresh = NSTextField(labelWithString: text)
            fresh.font = Theme.digits(12, .semibold)
            fresh.textColor = Theme.text
            fresh.alignment = .center
            fresh.wantsLayer = true
            fresh.layer?.cornerRadius = 8
            fresh.layer?.cornerCurve = .continuous
            fresh.layer?.backgroundColor = Theme.veil(0.12).cgColor
            fresh.layer?.borderWidth = 1
            fresh.layer?.borderColor = Theme.stroke.cgColor
            fresh.translatesAutoresizingMaskIntoConstraints = false
            fresh.setContentHuggingPriority(.required, for: .horizontal)
            host.addSubview(fresh)
            NSLayoutConstraint.activate([
                fresh.centerXAnchor.constraint(equalTo: host.centerXAnchor),
                fresh.centerYAnchor.constraint(equalTo: host.centerYAnchor),
                fresh.widthAnchor.constraint(greaterThanOrEqualToConstant: 56),
                fresh.heightAnchor.constraint(equalToConstant: 24),
            ])
            badge = fresh
            badgeHost = host
            label = fresh
        }
        label.stringValue = text
        label.isHidden = false
    }

    func hideBadge() {
        badge?.isHidden = true
    }
}


// MARK: - Контур при растягивании виджета

/// Полупрозрачный контур плитки, пока её тянут за угол: следует за курсором,
/// пунктиром показывает размер, в который встанет, и подписывает его.
final class WidgetResizeGhost: NSView {

    private let outline = CAShapeLayer()
    private let label = makeLabel("", font: Theme.text(9.5, .medium),
                                  color: Instrument.screenInk, align: .center)

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = Instrument.radius
        layer?.backgroundColor = Instrument.well.withAlphaComponent(0.9).cgColor
        layer?.borderWidth = 1
        layer?.borderColor = Instrument.amber.withAlphaComponent(0.7).cgColor
        outline.fillColor = NSColor.clear.cgColor
        outline.strokeColor = Instrument.amber.withAlphaComponent(0.85).cgColor
        outline.lineWidth = 1
        outline.lineDashPattern = [4, 4]
        layer?.addSublayer(outline)
        label.wantsLayer = true
        label.layer?.cornerRadius = 2
        label.layer?.backgroundColor = Instrument.screen.withAlphaComponent(0.92).cgColor
        addSubview(label)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    /// Подпись размера и пунктир будущей клетки (nil — спрятать пунктир).
    func update(title: String, target: NSRect?) {
        label.stringValue = title
        outline.isHidden = target == nil
        if let target {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            outline.path = CGPath(roundedRect: target.insetBy(dx: 3, dy: 3), cornerWidth: 3, cornerHeight: 3, transform: nil)
            CATransaction.commit()
        }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let size = NSSize(width: label.intrinsicContentSize.width + 22, height: 22)
        label.frame = NSRect(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2,
                             width: size.width, height: size.height)
    }
}

/// Рамка плитки размера «мини».
final class MiniTileFrame: NSView {}
