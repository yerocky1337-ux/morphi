import AppKit

@MainActor
enum ComponentShowcase {
    final class Target: NSObject {
        var backCount = 0
        @objc func search(_ sender: Any?) {}
        @objc func goBack(_ sender: Any?) { backCount += 1 }
        @objc func toggleSidebar(_ sender: Any?) {}
    }

    static func run(output: URL) throws {
        _ = NSApplication.shared
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let policy = DesignSystem.GlassMaterial.needsOpaque
        for (reduce, contrast) in [(true, false), (false, true), (true, true)] {
            precondition(policy(false, reduce, contrast))
        }
        precondition(!policy(false, false, false))
        for light in [true, false] {
            Theme.mode = light ? .light : .dark
            Theme.applyAppearance()
            for opaque in [false, true] {
                for ink in [Theme.text, Theme.textDim, Theme.accent] {
                    for tint in [nil as NSColor?, .black, .white] {
                        let ratio = DesignSystem.glassContrast(ink, light: light, opaque: opaque, tint: tint)
                        precondition(ratio >= 4.5, "Contrast below AA: \(ratio), light: \(light), opaque: \(opaque)")
                    }
                }
            }
            try capture(output, light: light, opaque: false)
            try capture(output, light: light, opaque: true)
        }
        print("PASS: native split and toolbar, sidebar selection and disclosure, 50 interruptible flights, inline Back, AA glass and opaque controls")
    }

    private static func capture(_ output: URL, light: Bool, opaque: Bool) throws {
        if opaque { setenv("NORA_SOLID_GLASS", "1", 1) }
        else { unsetenv("NORA_SOLID_GLASS") }
        let target = Target()
        let fixture = "nora-navigation-fixture-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: fixture)!
        defer { defaults.removePersistentDomain(forName: fixture) }
        let state = SidebarNavigationState(defaults: defaults)
        state.toggleFavorite(2)
        state.toggleFavorite(1)
        var picked: Int?
        let sidebar = SidebarView(sections: WorkspaceNavigation.sections, navigationState: state, showsProfile: false) {
            picked = $0
        }
        sidebar.select(9)
        precondition(Array(sidebar.visibleScreens.prefix(2)) == [2, 1])
        precondition(sidebar.visibleScreens.count == Set(sidebar.visibleScreens).count && !sidebar.visibleScreens.contains(10))
        sidebar.openGroup(.tools)
        precondition(picked == 8 && sidebar.visibleScreens.contains(10))
        state.setCollapsed(true, for: .tools)
        sidebar.rebuild(sections: WorkspaceNavigation.sections)

        let side = DesignSystem.glassPanel(radius: DesignSystem.Radius.sidebar, interactive: true, content: sidebar, role: .sidebar)
        let detail = NSView()
        let background = NSView()
        let chrome = WorkspaceSplitController(sidebar: side, detail: detail, background: background, sidebarWidth: SidebarView.expandedWidth)
        let root = chrome.view
        root.appearance = NSApp.appearance
        root.setFrameSize(NSSize(width: 1100, height: 800))
        let search = CenteredSearchField()
        configurePanelSearch(search, placeholder: "Поиск по Норе", target: target, action: #selector(Target.search(_:)))
        let toolbar = WorkspaceToolbar(searchField: search, target: target,
                                       toggleAction: #selector(Target.toggleSidebar(_:)), backAction: #selector(Target.goBack(_:)))
        toolbar.update(title: "Ассистент", canGoBack: true)
        let defaultItems = toolbar.toolbarDefaultItemIdentifiers(toolbar.toolbar)
        precondition(defaultItems == WorkspaceToolbar.layout)
        // AppKit applies the default item order when the toolbar is attached to a window.
        if toolbar.toolbar.items.isEmpty {
            for (index, identifier) in defaultItems.enumerated() {
                toolbar.toolbar.insertItem(withItemIdentifier: identifier, at: index)
            }
        }
        precondition(toolbar.toolbar.items.map(\.itemIdentifier) == defaultItems)

        let searchInWindow = CenteredSearchField()
        configurePanelSearch(searchInWindow, placeholder: "Поиск по Норе", target: target, action: #selector(Target.search(_:)))
        let inline = WorkspaceInlineToolbar(search: searchInWindow, target: target, backAction: #selector(Target.goBack(_:)))
        inline.heading.stringValue = "Ассистент"
        inline.pageIcon.image = NSImage(systemSymbolName: "bubble.left", accessibilityDescription: nil)
        inline.pageIcon.contentTintColor = Theme.accent
        inline.back.performClick(nil)
        precondition(target.backCount == 1)
        let sample = NSStackView.vertical(spacing: 16, alignment: .leading)
        detail.addSubview(sample)
        sample.pin(to: detail, insets: .init(top: 12, left: 24, bottom: 24, right: 24))
        sample.addArrangedSubview(inline)
        inline.widthAnchor.constraint(equalTo: sample.widthAnchor).isActive = true
        sample.addArrangedSubview(makeLabel("Ассистент", font: DesignSystem.Text.title.font))
        let history = CardView(title: "Текущий разговор", symbol: "bubble.left")
        history.content.addArrangedSubview(makeLabel("Здесь появится переписка с Норой.", font: DesignSystem.Text.body.font, color: Theme.textDim))
        sample.addArrangedSubview(history)
        history.widthAnchor.constraint(equalTo: sample.widthAnchor).isActive = true
        let spacer = NSView()
        sample.addArrangedSubview(spacer)
        spacer.setContentHuggingPriority(.init(1), for: .vertical)
        let input = GrowingTextInput(placeholder: "Напишите Норе…")
        let composer = DesignSystem.glassPanel(radius: DesignSystem.Radius.panel, interactive: true, content: input, role: .composer)
        composer.translatesAutoresizingMaskIntoConstraints = false
        sample.addArrangedSubview(composer)
        composer.widthAnchor.constraint(equalTo: sample.widthAnchor).isActive = true

        root.layoutSubtreeIfNeeded()
        precondition(abs(side.frame.width - SidebarView.expandedWidth) <= 2, "Unexpected sidebar frame \(side.frame)")
        precondition(sidebar.visibleScreens.contains(21) && sidebar.visibleScreens.contains(22))
        precondition(root.bounds.contains(root.convert(inline.back.bounds, from: inline.back)))
        precondition(root.bounds.contains(root.convert(composer.bounds, from: composer)))
        // Change screen repeatedly before the previous flight can finish.
        let slot = inline.pageIcon
        let box = slot.convert(slot.bounds, to: root)
        precondition(root.bounds.contains(box) && box.width > 1)
        let count = root.subviews.count
        let flight = SectionFlight()
        for step in 0..<50 {
            let from = NSRect(x: 32, y: 120 + 9 * step, width: 20, height: 20)
            flight.start(from: from, to: slot, in: root)
            if Motion.off {
                precondition(root.subviews.count == count && slot.alphaValue == 1)
            } else {
                precondition(root.subviews.count == count + 1 && slot.alphaValue == 0)
                guard let flyer = root.subviews.last as? SectionIconView,
                      let group = flyer.layer?.animation(forKey: "sectionFlight") as? CAAnimationGroup else {
                    preconditionFailure("Missing flight")
                }
                precondition(flyer.hitTest(NSPoint(x: box.midX, y: box.midY)) == nil)
                precondition(group.duration <= 0.3 && group.animations?.count == 2)
            }
        }
        flight.cancel()
        precondition(root.subviews.count == count && slot.alphaValue == 1)
        flight.start(from: .zero, to: slot, in: root)
        precondition(root.subviews.count == count && slot.alphaValue == 1)
        guard let bitmap = root.bitmapImageRepForCachingDisplay(in: root.bounds) else {
            throw CocoaError(.fileWriteUnknown)
        }
        root.cacheDisplay(in: root.bounds, to: bitmap)
        guard let png = bitmap.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
        let suffix = opaque ? "-opaque" : ""
        try png.write(to: output.appendingPathComponent((light ? "light" : "dark") + suffix + ".png"), options: .atomic)
    }
}
