import AppKit

/// Captures a click outside the floating palette without activating the control beneath it.
private final class PistachioSearchBackdrop: NSView {
    var dismiss: (() -> Void)?
    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func mouseDown(with event: NSEvent) { dismiss?() }
    override func rightMouseDown(with event: NSEvent) { dismiss?() }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(Theme.isLight ? 0.13 : 0.3).setFill()
        bounds.fill()
        let box = NSRect(x: bounds.width - 512, y: 6, width: 496, height: 54)
        Pistachio.fill(box, radius: 15, color: Pistachio.surface, border: Pistachio.line)
    }
}

/// Navigation around the existing ScreenViewport. Existing routes, lock, search and
/// keyboard dispatch still belong to NoraWindowController.
final class PistachioWorkspace: PistachioCanvas {
    let side = PistachioSidebar()
    let content: NSView
    let search: NSSearchField
    private let backdrop = PistachioSearchBackdrop()
    var dismissSearch: (() -> Void)? {
        get { backdrop.dismiss }
        set { backdrop.dismiss = newValue }
    }
    func showSearch(_ visible: Bool) {
        backdrop.isHidden = !visible
        search.isHidden = !visible
    }
    private let notices = NotificationSubscriptions()
    private lazy var sideWidth = side.widthAnchor.constraint(equalToConstant: 224)
    private let popover = NSPopover()
    private var voicePanel: PistachioVoicePanel?
    private var style = PistachioStyle.pistachio
    private var page = 0
    private var compact = false
    private var appearanceOverride: Bool?

    init(detail: NSView, search: NSSearchField, compact: Bool) {
        content = detail
        self.search = search
        self.compact = compact
        super.init(frame: NSRect(x: 0, y: 0, width: 1200, height: 800))
        autoresizingMask = [.width, .height]
        wantsLayer = true
        for child in [side, detail, backdrop, search] {
            child.translatesAutoresizingMaskIntoConstraints = false
            addSubview(child)
        }
        showSearch(false)
        backdrop.pin(to: self)
        NSLayoutConstraint.activate([
            side.leadingAnchor.constraint(equalTo: leadingAnchor), side.topAnchor.constraint(equalTo: topAnchor),
            side.bottomAnchor.constraint(equalTo: bottomAnchor), sideWidth,
            detail.topAnchor.constraint(equalTo: topAnchor), detail.trailingAnchor.constraint(equalTo: trailingAnchor),
            detail.bottomAnchor.constraint(equalTo: bottomAnchor), detail.leadingAnchor.constraint(equalTo: side.trailingAnchor),
            search.topAnchor.constraint(equalTo: topAnchor, constant: 11),
            search.trailingAnchor.constraint(equalTo: detail.trailingAnchor, constant: -24),
            search.widthAnchor.constraint(equalToConstant: 480)
        ])
        notices.observe(PistachioStyle.didChange) { [weak self] in
            guard let self else { return }
            self.appearanceOverride = nil
            self.select(self.page)
        }
        notices.observe(.pistachioVoice) { [weak self] in self?.showVoice() }
        notices.observe(Notification.Name("noraWillLock")) { [weak self] in self?.popover.close() }
        select(0)
    }

    required init?(coder: NSCoder) { nil }

    func showVoice(start: Bool = false) {
        guard !AppLock.shared.isLocked, window != nil else { return }
        if popover.isShown {
            if start { voicePanel?.toggle() } else { popover.performClose(nil) }
            return
        }
        let panel = PistachioVoicePanel()
        voicePanel = panel
        let controller = NSViewController()
        controller.view = panel
        popover.behavior = .transient
        popover.contentViewController = controller
        popover.contentSize = panel.bounds.size
        popover.show(relativeTo: NSRect(x: content.bounds.midX - 1, y: content.bounds.maxY - 55, width: 2, height: 2),
                     of: content, preferredEdge: .minY)
        if start { panel.toggle() }
    }

    func refresh(_ monitor: Monitor) {
        side.refresh(monitor)
        if popover.isShown { voicePanel?.refresh(monitor) }
    }

    func select(_ index: Int) {
        let old = style
        let changedPage = page != index
        if changedPage { appearanceOverride = nil }
        page = index
        style = index == 0 ? .preferred() : .pistachio
        let rail = appearanceOverride ?? (style.hasRail || compact)
        sideWidth.constant = rail ? 104 : 224
        side.select(index, style: style, compact: rail)
        if changedPage || old != style { needsDisplay = true }
    }

    func toggleCompact() -> Bool {
        compact = !side.compact
        appearanceOverride = compact
        select(page)
        return compact
    }

    override func draw(_ dirtyRect: NSRect) {
        Pistachio.paper.setFill()
        bounds.fill()
        if style.hasLandscape {
            Pistachio.drawHills(in: bounds)
            if style == .glass && Theme.isLight {
                Pistachio.color(0xF9F8E8).withAlphaComponent(0.25).setFill()
                bounds.fill()
            }
            let shade: CGFloat = style == .spatial ? 0.63 : (Theme.isLight ? 0 : 0.66)
            if shade > 0 {
                Pistachio.color(0x0F200F).withAlphaComponent(shade).setFill()
                bounds.fill()
            }
        } else if style == .organic || style == .editorial {
            (Theme.isLight ? Pistachio.color(style == .organic ? 0xF3F5E9 : 0xFCF9F3) : Pistachio.paper).setFill()
            bounds.fill()
        } else if page == 0 && style == .precision {
            Pistachio.color(0x181B18).setFill()
            bounds.fill()
        } else if ![0, 2, 9, 14].contains(page) {
            (Theme.customBackground ?? Theme.bg).setFill()
            bounds.fill()
        }
    }
}

final class PistachioSidebar: PistachioCanvas {
    private static let glyphs: [Int: String] = [
        0: "LayoutGrid", 9: "MessageCircle", 2: "NotebookPen", 14: "CircleCheck", 15: "CalendarDays",
        1: "Music2", 6: "CloudSun", 5: "Newspaper", 23: "Activity", 21: "Settings"
    ]
    private let scroll = NSScrollView()
    private let entries = PistachioCanvas()
    private let wordmark = Pistachio.label("nora", 29, .bold)
    private let logo = NoraFlowLogo(frame: .zero)
    private let collapse = PistachioButton("Показать или скрыть панель", icon: "PanelLeft")
    private let more = PistachioButton("Все разделы", icon: "Ellipsis", kind: .nav)
    private let settings = PistachioButton("Настройки", icon: "Settings", kind: .nav)
    private let connection = PistachioButton("Сервер", icon: "circle.fill", kind: .action)
    private let optionsButton = PistachioButton("Вид и голос", icon: "slider.horizontal.3")
    private let back = PistachioButton("Назад", icon: "chevron.left")
    private let headings = ["Избранное", "Рабочее пространство", "Сервисы"].map {
        PistachioButton($0, icon: "chevron.down", kind: .action)
    }
    private var folded = Set<Int>()
    private var rows: [PistachioButton] = []
    private var groupBreak = 0
    private var visible: [NoraSection] = []
    private var selection = 0
    private var style = PistachioStyle.pistachio
    private(set) var compact = false
    private var darkRail: Bool { style == .spatial || style == .precision }
    private var pinning = SidebarNavigationState(layout: .pistachio)
    var onSelect: ((Int) -> Void)?
    var goBack: (() -> Void)?
    var canGoBack = false { didSet { back.isHidden = !canGoBack || compact } }
    var order: [Int] { rows.map(\.tag) + visible.map(\.screen).filter { id in !rows.contains { $0.tag == id } } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.documentView = entries
        entries.mount(more)
        for (index, heading) in headings.enumerated() {
            entries.mount(heading)
            heading.alignLeading = true
            heading.leading = 12
            heading.glyphSize = 11
            heading.run = { [weak self] _ in
                guard let self else { return }
                if !self.folded.insert(index).inserted { self.folded.remove(index) }
                self.needsLayout = true
            }
        }
        mount(scroll, wordmark, logo, collapse, settings, connection, optionsButton, back)
        collapse.run = { _ in NotificationCenter.default.post(name: .pistachioToggleSidebar, object: nil) }
        back.run = { [weak self] _ in self?.goBack?() }
        back.isHidden = true
        settings.tag = 21
        settings.run = { [weak self] _ in self?.onSelect?(21) }
        connection.font = Pistachio.font(12)
        connection.alignLeading = true
        connection.glyphSize = 8
        connection.leading = 18
        connection.run = { [weak self] _ in self?.onSelect?(WorkspaceNavigation.home) }
        optionsButton.run = { button in Pistachio.appearanceMenu().presentPistachio(from: button) }
        more.run = { [weak self] button in self?.menu().presentPistachio(from: button) }
        setAccessibilityRole(.group)
        setAccessibilityLabel("Разделы Норы")
        refresh(Monitor.shared)
    }
    required init?(coder: NSCoder) { nil }

    func refresh(_ monitor: Monitor) {
        logo.update(.current(monitor), level: monitor.inputLevel)
        let connected = !Monitor.isDemo && (monitor.isMqttConnected || HomeSetup.shared.hasRecentResponse)
        let text = Monitor.isDemo ? "Деморежим" : connected ? "Сервер подключён" : "Связь с сервером"
        if connection.title != text {
            connection.title = text
            connection.toolTip = text + " · Умный дом"
            connection.setAccessibilityLabel(connection.toolTip)
        }
        connection.glyphColor = connected ? Pistachio.green : Pistachio.muted
        connection.needsDisplay = true
    }

    func rebuild(_ sections: [NoraSection]) {
        let available = WorkspaceNavigation.displaySections(for: .pistachio, enabled: { _ in true })
        let favorites = available.filter { option in
            pinning.favorites.contains(option.screen) && !sections.contains { $0.screen == option.screen }
        }
        visible = sections + favorites
        rows.forEach { $0.removeFromSuperview() }
        rows = []
        let ids = Set(visible.map(\.screen))
        let first = WorkspaceNavigation.SidebarGroup.workspace.screens(for: .pistachio)
        let second = WorkspaceNavigation.SidebarGroup.library.screens(for: .pistachio)
        var used = Set<Int>()
        let workspace = (pinning.favorites + first).filter { ids.contains($0) && $0 != 21 && used.insert($0).inserted }
        groupBreak = workspace.count
        let main = workspace + second.filter { ids.contains($0) && used.insert($0).inserted }
        for id in main {
            guard let section = visible.first(where: { $0.screen == id }) else { continue }
            let button = PistachioButton(Localizer.shared.translate(section.title), icon: Self.glyphs[id] ?? section.symbol, kind: .nav)
            button.tag = id
            if SidebarStyle.custom(for: id) != nil { button.alternateIcon = SidebarStyle.image(for: id, standard: section.symbol).image }
            button.run = { [weak self] _ in self?.onSelect?(id) }
            let menu = NSMenu()
            menu.pistachioAction(isFavorite(id) ? "Убрать из избранного" : "Добавить в избранное") { [weak self] in self?.toggleFavorite(id) }
            menu.pistachioAction("Сменить значок…") { [weak button] in
                if let button { SidebarStyle.showPicker(for: id, relativeTo: button) }
            }
            let colors = NSMenu()
            for item in SidebarStyle.colors {
                colors.pistachioAction(item.title, checked: SidebarStyle.colorKey == item.key) { SidebarStyle.colorKey = item.key }
            }
            menu.addItem(withTitle: "Цвет значков", action: nil, keyEquivalent: "").submenu = colors
            button.menu = menu
            entries.mount(button)
            rows.append(button)
        }
        select(selection, style: style, compact: compact)
        needsLayout = true
    }

    func isFavorite(_ id: Int) -> Bool { pinning.favorites.contains(id) }
    func toggleFavorite(_ id: Int) {
        guard id != 21 else { return }
        pinning.toggleFavorite(id)
        rebuild(WorkspaceNavigation.displaySections(for: .pistachio, enabled: Monitor.shared.isSectionEnabled))
    }

    private func menu() -> NSMenu {
        let menu = NSMenu()
        menu.pistachioAction("Найти в Норе…") { NotificationCenter.default.post(name: .pistachioFind, object: nil) }
        menu.pistachioAction("Голосовой режим") { NotificationCenter.default.post(name: .pistachioVoice, object: nil) }
        menu.addItem(withTitle: "Вид обзора", action: nil, keyEquivalent: "").submenu = Pistachio.styleMenu()
        if canGoBack { menu.pistachioAction("Назад") { [weak self] in self?.goBack?() } }
        for group in WorkspaceNavigation.allCases {
            menu.addItem(.separator())
            let label = menu.addItem(withTitle: group.title, action: nil, keyEquivalent: "")
            label.isEnabled = false
            for item in group.sections {
                let route = WorkspaceNavigation.presentedSection(item, in: .pistachio)
                let row = menu.pistachioAction(route.title, checked: selection == item.screen) { [weak self] in self?.onSelect?(item.screen) }
                row.image = NSImage(compatSymbol: item.symbol, accessibilityDescription: nil)
            }
        }
        return menu
    }

    func select(_ id: Int, style next: PistachioStyle, compact small: Bool) {
        let changed = style != next || small != compact
        style = next
        compact = small
        selection = id
        let secondary = !rows.contains { $0.tag == id } && id != 21
        more.title = secondary ? (visible.first { $0.screen == id }?.title ?? "Все разделы") : "Все разделы"
        more.setAccessibilityLabel(secondary ? more.title + ". Все разделы" : more.title)
        let ink = darkRail ? Pistachio.color(0xF2F6EC) : Pistachio.ink
        let muted = darkRail ? Pistachio.color(0xB6BFB0) : Pistachio.muted
        for (index, item) in (rows + [more, settings]).enumerated() {
            let selected = item === more ? secondary : id == item.tag
            item.toolTip = item === more && secondary ? more.title + " · Все разделы" : item.title
            item.active = selected
            item.kind = small ? .icon : .nav
            item.alignLeading = !small
            item.foreground = selected && darkRail && small ? Pistachio.onLime : ink
            item.glyphColor = selected ? (darkRail ? (small ? Pistachio.onLime : Pistachio.lime) : Pistachio.green) : (SidebarStyle.tint ?? muted)
            item.fill = selected && darkRail ? (small ? Pistachio.selection.withAlphaComponent(1) : Pistachio.color(0x35462B)) : nil
            if selected && darkRail && small { item.fill = Pistachio.color(0xDCECCB) }
            item.font = Pistachio.font(style == .precision ? 13 : 14, selected ? .semibold : .regular)
            item.detail = style == .precision && index < min(rows.count, 9) ? "\(index + 1)" : ""
            item.setAccessibilityValue(selected ? "Выбрано" : "")
            item.needsDisplay = true
        }
        headings.forEach { $0.foreground = muted }
        wordmark.textColor = ink
        logo.ink = darkRail ? Pistachio.lime : Pistachio.green
        connection.foreground = muted
        collapse.foreground = muted
        back.foreground = muted
        optionsButton.foreground = muted
        back.isHidden = !canGoBack || compact
        if changed { needsDisplay = true }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let w = bounds.width, h = bounds.height
        guard w > 0, h > 0 else { return }
        let tight = h < 736
        let precision = style == .precision
        let showGroups = !compact && !precision
        let inset: CGFloat = compact ? (w - 52) / 2 : 11
        let navWidth = w - 2 * inset
        let head: CGFloat = compact ? 86 : (precision ? 117 : (tight ? 100 : 130))
        let footer: CGFloat = compact || precision ? 71 : 105
        let unit: CGFloat = 44
        let viewport = max(1, h - head - footer)
        scroll.place(inset, head, navWidth, viewport)
        let pinned = rows.prefix(groupBreak).prefix { isFavorite($0.tag) }.count
        let groups = [0..<pinned, pinned..<groupBreak, groupBreak..<rows.count]
        var y: CGFloat = 0
        for (index, group) in groups.enumerated() {
            let heading = headings[index]
            let collapsed = showGroups && folded.contains(index)
            heading.isHidden = !showGroups || group.isEmpty
            guard !group.isEmpty else { continue }
            if y > 0 { y += tight ? 4 : 8 }
            if showGroups {
                heading.glyph = collapsed ? "chevron.right" : "chevron.down"
                heading.setAccessibilityValue(collapsed ? "Свёрнуто" : "Развёрнуто")
                heading.font = Pistachio.font(12, .semibold)
                if index == 1 {
                    let full = heading.toolTip ?? heading.title
                    let width = (full as NSString).size(withAttributes: [.font: heading.font ?? NSFont.systemFont(ofSize: 12)]).width
                    heading.title = width + 32 > navWidth ? "Пространство" : full
                }
                heading.place(0, y, navWidth, unit)
                y += unit
            }
            for row in rows[group] {
                row.isHidden = collapsed && !row.active
                if row.isHidden { continue }
                row.place(0, y, navWidth, unit)
                y += unit
            }
        }
        more.place(0, y, navWidth, unit)
        entries.place(0, 0, navWidth, max(viewport, y + unit))
        wordmark.isHidden = compact
        logo.isHidden = compact
        logo.place(17, tight ? 49 : 64, 43, 43)
        wordmark.place(66, tight ? 51 : 65, 110, 39)
        collapse.place(compact ? w / 2 - 22 : w - 53, compact ? 37 : 7, 44, 44)
        back.place(w - 99, 7, 44, 44)
        settings.place(inset, h - footer + 7, compact ? navWidth : navWidth - 44, 44)
        optionsButton.isHidden = compact
        optionsButton.place(w - 55, h - footer + 7, 44, 44)
        connection.isHidden = compact || precision
        connection.place(inset, h - 54, navWidth, 44)
    }

    override func draw(_ rect: NSRect) {
        let w = bounds.width, h = bounds.height
        if compact {
            let shade = darkRail ? Pistachio.color(0x192713) : Pistachio.surface
            Pistachio.fill(NSRect(x: (w - 62) / 2, y: 33, width: 62, height: h - 48), radius: 31,
                           color: shade.withAlphaComponent(Glass.prefersSolid ? 1 : 0.82))
            return
        }
        let bg: NSColor
        switch style {
        case .editorial: bg = Theme.isLight ? Pistachio.color(0xF4F0E6) : Pistachio.sidebar
        case .glass: bg = Pistachio.surface.withAlphaComponent(Glass.prefersSolid ? 1 : 0.68)
        case .precision, .spatial: bg = Pistachio.color(0x1D211D)
        default: bg = Theme.customSidebar ?? Pistachio.sidebar
        }
        bg.setFill()
        bounds.fill()
        (darkRail ? Pistachio.color(0x343B33) : Pistachio.line).setFill()
        if !style.hasLandscape { NSRect(x: w - 1, y: 0, width: 1, height: h).fill() }
        NSRect(x: 20, y: h - (style == .precision ? 71 : 105), width: w - 40, height: 1).fill()
    }
}
