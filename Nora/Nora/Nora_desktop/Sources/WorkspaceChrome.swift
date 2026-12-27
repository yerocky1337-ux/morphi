import AppKit

/// Keeps both panes in AppKit's split layout and leaves the existing screen scroll view intact.
final class WorkspaceSplitController: NSViewController {
    private let panes = NSSplitViewController()
    private let sidebar: NSSplitViewItem

    init(sidebar sidebarView: NSView, detail: NSView, background: NSView, sidebarWidth: CGFloat,
         sidebarInsets: NSEdgeInsets = NSEdgeInsetsZero) {
        let side = NSViewController()
        let sideHost = NSView()
        sideHost.addSubview(sidebarView)
        sidebarView.translatesAutoresizingMaskIntoConstraints = false
        sidebarView.pin(to: sideHost, insets: sidebarInsets)
        side.view = sideHost
        sidebar = NSSplitViewItem(viewController: side)
        let content = NSViewController()
        content.view = detail
        super.init(nibName: nil, bundle: nil)

        let root = NSView()
        view = root
        root.wantsLayer = true
        root.layer?.backgroundColor = Theme.auroraBottom.cgColor
        background.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(background)
        background.pin(to: root)
        addChild(panes)
        panes.splitView.isVertical = true
        panes.splitView.dividerStyle = .thin
        sidebar.canCollapse = false
        sidebar.holdingPriority = .defaultHigh
        panes.addSplitViewItem(sidebar)
        let detailItem = NSSplitViewItem(viewController: content)
        detailItem.minimumThickness = 400
        panes.addSplitViewItem(detailItem)
        let split = panes.view
        split.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(split)
        NSLayoutConstraint.activate([
            split.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            split.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            split.topAnchor.constraint(equalTo: root.safeAreaLayoutGuide.topAnchor),
            split.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])
        setSidebarWidth(sidebarWidth)
    }

    required init?(coder: NSCoder) { nil }

    func setSidebarWidth(_ value: CGFloat) {
        // Change the bounds in the order that won't temporarily make minimum > maximum.
        if value < sidebar.minimumThickness {
            sidebar.minimumThickness = value
            sidebar.maximumThickness = value
        } else {
            sidebar.maximumThickness = value
            sidebar.minimumThickness = value
        }
        panes.splitView.setPosition(value, ofDividerAt: 0)
    }
}

final class WorkspaceToolbar: NSObject, NSToolbarDelegate {
    private static let toggleID = NSToolbarItem.Identifier("nora.sidebar")
    private static let backID = NSToolbarItem.Identifier("nora.back")
    private static let titleID = NSToolbarItem.Identifier("nora.title")
    private static let searchID = NSToolbarItem.Identifier("nora.search")
    static let layout = [toggleID, backID, titleID, .flexibleSpace, searchID]

    let toolbar = NSToolbar(identifier: "NoraWorkspace")
    private let toggle = NSToolbarItem(itemIdentifier: toggleID)
    private let back = NSToolbarItem(itemIdentifier: backID)
    private let title = NSToolbarItem(itemIdentifier: titleID)
    private let heading = makeLabel("", font: DesignSystem.Text.heading.font)
    private let search = NSSearchToolbarItem(itemIdentifier: searchID)

    init(searchField: NSSearchField, target: AnyObject, toggleAction: Selector, backAction: Selector) {
        super.init()
        toggle.label = "Боковая панель"
        toggle.toolTip = "Свернуть или развернуть боковую панель"
        toggle.image = NSImage(compatSymbol: "sidebar.left", accessibilityDescription: toggle.label)
        toggle.target = target
        toggle.action = toggleAction
        back.label = "Назад"
        back.toolTip = back.label
        back.image = NSImage(compatSymbol: "chevron.backward", accessibilityDescription: back.label)
        back.target = target
        back.action = backAction
        back.isNavigational = true
        heading.lineBreakMode = .byTruncatingTail
        heading.widthAnchor.constraint(lessThanOrEqualToConstant: 200).isActive = true
        title.view = heading
        search.label = "Поиск по Норе"
        search.searchField = searchField
        search.preferredWidthForSearchField = 230
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
    }

    func update(title: String, canGoBack: Bool) {
        self.title.label = title
        heading.stringValue = title
        back.isEnabled = canGoBack
    }

    func beginSearch() { search.beginSearchInteraction() }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { Self.layout }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { Self.layout }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        [toggle, back, title, search].first { $0.itemIdentifier == identifier }
    }
}

/// Inline equivalent of the toolbar for an immersive full-screen window.
final class WorkspaceInlineToolbar: NSView {
    let back: NSButton
    let heading: NSTextField
    let pageIcon = SectionIconView()

    init(search: NSSearchField, target: AnyObject, backAction: Selector, toolsAction: Selector? = nil, themeAction: Selector? = nil) {
        let studio = InterfaceLayout.active == .studio
        let targetSize = themeAction == nil ? 32 : DesignSystem.primaryTarget
        let style: PillStyle = studio ? .ghost : .plain
        back = makeCircleButton("chevron.backward", diameter: targetSize, title: "Назад", style: style,
                                target: target, action: backAction)
        heading = makeLabel("", font: DesignSystem.Text.heading.font)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        let row = NSStackView.horizontal(spacing: DesignSystem.Spacing.small)
        row.edgeInsets = .init(top: studio ? 4 : 8, left: 16, bottom: studio ? 4 : 8, right: 16)
        row.addArrangedSubview(back)
        row.addArrangedSubview(pageIcon)
        row.addArrangedSubview(heading)
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        row.addArrangedSubview(spacer)
        heading.lineBreakMode = .byTruncatingTail
        heading.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let searchWidth = search.widthAnchor.constraint(equalToConstant: 208)
        searchWidth.priority = .defaultHigh
        searchWidth.isActive = true
        search.widthAnchor.constraint(greaterThanOrEqualToConstant: 116).isActive = true
        row.addArrangedSubview(search)
        if let toolsAction {
            row.addArrangedSubview(makeCircleButton("slider.horizontal.3", diameter: targetSize,
                                                   title: "Панель инструментов", style: style, target: target, action: toolsAction))
        }
        if let themeAction {
            row.addArrangedSubview(makeCircleButton(Theme.isLight ? "moon" : "sun.max", diameter: targetSize,
                                                   title: Theme.isLight ? "Включить тёмную тему" : "Включить светлую тему",
                                                   style: style, target: target, action: themeAction))
        }
        if studio {
            addSubview(row)
            row.pin(to: self, insets: .init(top: 0, left: 0, bottom: 1, right: 0))
            let divider = makeDivider()
            addSubview(divider)
            NSLayoutConstraint.activate([
                divider.bottomAnchor.constraint(equalTo: bottomAnchor),
                divider.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
                divider.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            ])
        } else {
            let panel = DesignSystem.glassPanel(radius: DesignSystem.Radius.toolbar, interactive: true, grouped: true,
                                                content: row, role: .toolbar)
            panel.translatesAutoresizingMaskIntoConstraints = false
            addSubview(panel)
            panel.pin(to: self)
        }
        if themeAction != nil {
            heightAnchor.constraint(greaterThanOrEqualToConstant: (targetSize * ButtonSize.scale).rounded() + (studio ? 9 : 16)).isActive = true
        }
    }

    required init?(coder: NSCoder) { nil }
}

/// Одно место в заголовке для системных и пользовательских значков.
final class SectionIconView: NSImageView {
    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        imageScaling = .scaleProportionallyUpOrDown
        symbolConfiguration = NSImage.SymbolConfiguration(pointSize: DesignSystem.IconSize.sidebar, weight: .medium)
        setAccessibilityHidden(true)
        let side = DesignSystem.IconSize.sidebarSlot
        NSLayoutConstraint.activate([widthAnchor.constraint(equalToConstant: side),
                                     heightAnchor.constraint(equalToConstant: side)])
    }

    required init?(coder: NSCoder) { nil }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Перелёт не участвует в раскладке и не перехватывает мышь.
@MainActor
final class SectionFlight {
    private weak var copy: SectionIconView?
    private weak var destination: NSImageView?
    private var generation: UInt = 0

    func cancel() {
        generation &+= 1
        copy?.layer?.removeAllAnimations()
        copy?.removeFromSuperview()
        destination?.alphaValue = 1
        copy = nil
        destination = nil
    }

    func start(from source: NSRect, to icon: NSImageView, in host: NSView) {
        cancel()
        guard !Motion.off, let image = icon.image, !icon.isHiddenOrHasHiddenAncestor,
              icon.window === host.window, source.width > 1, source.height > 1 else { return }
        let target = icon.convert(icon.bounds, to: host)
        guard target.width > 1, target.height > 1, host.bounds.intersects(target) else { return }
        let flyer = SectionIconView()
        flyer.translatesAutoresizingMaskIntoConstraints = true
        flyer.frame = target
        flyer.image = image
        flyer.contentTintColor = icon.contentTintColor
        flyer.wantsLayer = true
        guard let layer = flyer.layer else { return }
        copy = flyer
        destination = icon
        let token = generation
        let dx = source.midX - target.midX, dy = source.midY - target.midY
        let arc = min(26, hypot(dx, dy) * 0.12) * (host.isFlipped ? -1 : 1)
        let path = CGMutablePath()
        path.move(to: NSPoint(x: dx, y: dy))
        path.addQuadCurve(to: .zero, control: NSPoint(x: dx * 0.43, y: dy * 0.58 + arc))
        let flight = CAKeyframeAnimation(keyPath: "position")
        flight.path = path
        flight.isAdditive = true
        flight.calculationMode = .paced
        let size = CAKeyframeAnimation(keyPath: "transform.scale")
        size.values = [1, 1.12, 1]
        size.keyTimes = [0, 0.55, 1]
        let group = CAAnimationGroup()
        group.animations = [flight, size]
        group.duration = 0.24
        group.timingFunction = CAMediaTimingFunction(controlPoints: 0.32, 0.72, 0, 1)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { [weak self] in
            guard let self, self.generation == token else { return }
            self.cancel()
        }
        icon.alphaValue = 0
        host.addSubview(flyer, positioned: .above, relativeTo: nil)
        layer.add(group, forKey: "sectionFlight")
        CATransaction.commit()
    }
}
