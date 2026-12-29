import AppKit
import SwiftUI

// MARK: - Окно

/// Контейнер содержимого прокрутки. Обязательно перевёрнутый: у обычного NSView
/// начало координат внизу, поэтому документ выше окна показывал НИЖНЮЮ часть —
/// верхние карточки (приветствие и микрофон на «Ассистенте») уезжали за край
/// и выглядели пропавшими.
final class FlippedContainerView: NSView {
    override var isFlipped: Bool { true }
}

private final class NoraWorkspaceWindow: NSWindow {
    override func cancelOperation(_ sender: Any?) {
        let monitor = Monitor.shared
        if !monitor.cancelComposerDictation(), !monitor.interruptSpeech() {
            super.cancelOperation(sender)
        }
    }
}

final class NoraWindowController: NSWindowController, NSWindowDelegate {
    static let workspaceWindowIdentifier = NSUserInterfaceItemIdentifier("nora.workspace")


    private let notifications = NotificationSubscriptions()
    private let contentHost = FlippedContainerView()
    private let voiceDock = WorkspaceVoiceModel()
    private lazy var scroll = ScreenViewport(document: contentHost)
    private lazy var sidebar = SidebarView(interfaceLayout: .active) { [weak self] index in
        self?.show(index, sidebarClick: NSApp.currentEvent?.type == .leftMouseUp)
    }
    private var pistachio: PistachioWorkspace?
    private var titleInset: NSLayoutConstraint?
    /// Ширина панели с подписями или только значками.
    private var splitChrome: WorkspaceSplitController?
    private var nativeChromeState: AnyObject?
    private var classicSidebarWidth: NSLayoutConstraint?
    private weak var searchField: NSSearchField?
    private weak var backButton: NSButton?
    private weak var currentPageLabel: NSTextField?
    private weak var pageIcon: NSImageView?
    private let sectionFlight = SectionFlight()
    private(set) var sectionHistory: SectionHistory
    var canGoBack: Bool { sectionHistory.canGoBack }
    /// Выпадающий список результатов поиска.
    private var searchResults: SearchResultsPanel?
    private var searchContentQuery: SearchContentQuery?
    private var searchContentHits: [SearchHit] = []
    private var searchScope: PaletteSearchScope = .all
    private let folderContents = FolderContents()
    private var contentFiles: [SearchHit] = []
    private var paletteFiles: [SearchHit] = []
    private var paletteApplications: [SearchHit] = []
    private var fileSearch: BlockOperation?
    private let fileSearchQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .userInitiated
        return queue
    }()

    /// ⌘F — в поиск по разделам.
    func focusSearch() {
        guard !AppLock.shared.isLocked else { return }
        window?.makeKeyAndOrderFront(nil)
        pistachio?.showSearch(true)
        if let searchField {
            searchField.isHidden = false
            window?.makeFirstResponder(searchField)
            updateSearch(from: searchField, allowsEmpty: true)
        }
    }
    /// Свёрнута ли панель. Хранится между запусками.
    private var compactSidebar = UserDefaults.standard.bool(forKey: InterfaceLayout.active.appearanceKey("nora_sidebar_compact"))
    private weak var rootView: NSView?
    /// Screens are built when opened. Global search builds its remaining content index on demand.
    static let screenMakers: [() -> ScreenView] = [
        { DashboardScreen() }, { PlayerScreen() }, { NotesScreen() }, { ShoppingScreen() },
        { RemindersScreen() }, { NewsScreen() }, { WeatherScreen() }, { ConverterScreen() },
        { MemoryScreen() }, { AssistantScreen() }, { DeviceScreen() }, { WidgetsScreen() },
        { TimersScreen() }, { AlarmScreen() }, { TodosScreen() }, { CalendarScreen() },
        { ExtensionsScreen() }, { ConnectionsScreen() }, { AppearanceScreen() }, { CommandsScreen() },
        { ScenariosScreen() }, { SettingsScreen() }, { ExtensionsScreen(avatarOnly: true) }, { AIUsageScreen() },
        { ToolsScreen() }, { HomeScreen() },
    ]
    private lazy var builtScreens: [ScreenView?] = Array(repeating: nil, count: Self.screenMakers.count)
    private var restoredAssistantDraft: AssistantScreen.Draft?

    var assistantDraft: AssistantScreen.Draft? {
        (builtScreens[9] as? AssistantScreen)?.draft ?? restoredAssistantDraft
    }

    /// Раздел по номеру: построенный — сразу, нет — строим сейчас.
    private func screen(_ index: Int) -> ScreenView {
        if let built = builtScreens[index] { return built }
        let started = CACurrentMediaTime()
        let made: ScreenView
        if index == 9, let draft = restoredAssistantDraft {
            made = AssistantScreen(restoring: draft)
            restoredAssistantDraft = nil
        } else {
            made = Self.screenMakers[index]()
        }
        if let overview = made as? DashboardScreen {
            overview.onSubmit = { [weak self] text in
                guard let self, !AppLock.shared.isLocked,
                      let chat = self.screen(9) as? AssistantScreen, chat.sendFromOverview(text) else { return false }
                self.openFromShortcut(9)
                return true
            }
        }
        builtScreens[index] = made
        if ProcessInfo.processInfo.environment["NORA_REFRESH_TIMING"] != nil {
            print(String(format: "постройка: %2d %@ — %.0f мс", index, String(describing: type(of: made)),
                         (CACurrentMediaTime() - started) * 1000))
        }
        return made
    }

    private var searchScreensWarming = false

    private func buildNextSearchScreen() {
        guard let query = searchContentQuery, searchResults != nil, searchScope.includes(.sections),
              let next = builtScreens.firstIndex(where: { $0 == nil }) else {
            searchScreensWarming = false
            return
        }
        if searchScope == .all, builtScreens[9] == nil, let assistant = screen(9) as? AssistantScreen {
            searchContentHits.append(contentsOf: assistant.searchHistory(for: query))
        } else {
            _ = screen(next)
        }
        showSearchResults(query.text)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { [weak self] in self?.buildNextSearchScreen() }
    }
    private var current: ScreenView?
    /// Окно Норы видно на экране: не спрятано, не свёрнуто в Док и не закрыто другими окнами целиком.
    private var screenOnDisplay: Bool {
        guard let window else { return false }
        return window.isVisible && !window.isMiniaturized && window.occlusionState.contains(.visible)
    }
    private var footTick = 0
    private static let frameName = "NoraDesktopWindow"
    private static let frameKey = "NSWindow Frame " + frameName
    /// Аврора-фон: держим ссылку, чтобы перерисовать его новым цветом без пересборки окна.
    private let aurora = AuroraBackgroundView()
    /// Открытый доступ к авроре для лёгкой перерисовки при смене своего цвета.
    var auroraHost: AuroraBackgroundView { aurora }
    private(set) weak var sidebarMaterialView: GlassPanel?
    /// Размер, который должен быть у окна на всех экранах.
    private var desiredFrame: NSRect?
    private var fullScreenTransition = false
    private var frameRestoreTask: DispatchWorkItem?

    init(sectionHistory: SectionHistory = SectionHistory(), assistantDraft: AssistantScreen.Draft? = nil) {
        self.sectionHistory = sectionHistory
        restoredAssistantDraft = assistantDraft
        let defaults = UserDefaults.standard
        let storedFrame = defaults.string(forKey: Self.frameKey)
        let savedFrame = WorkspaceLayout.savedWindowFrame(storedFrame)
        if storedFrame != nil && savedFrame == nil {
            defaults.removeObject(forKey: Self.frameKey)
        }
        let window = NoraWorkspaceWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1200, height: 790),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false)
        window.identifier = Self.workspaceWindowIdentifier
        window.title = DeveloperPreview.isEnabled ? "Nora Developer Preview" : "Nora"
        window.titleVisibility = .hidden
        // Фон окна задаём сами: по умолчанию в тёмной теме он почти чёрный
        // и именно он просвечивал по краям в полноэкранном режиме.
        window.backgroundColor = Theme.auroraBottom
        window.collectionBehavior.insert(.fullScreenPrimary)
        window.contentMinSize = NSSize(width: 1060, height: 660)
        window.isMovableByWindowBackground = true
        window.autorecalculatesKeyViewLoop = true
        window.center()
        let startupFrame = Self.fitToScreen(savedFrame ?? window.frame, window: window)

        super.init(window: window)
        window.delegate = self
        buildContent()
        window.setFrameAutosaveName(Self.frameName)
        window.setFrame(startupFrame, display: false)
        desiredFrame = startupFrame

        // Человек сам потянул за угол — этот размер и считаем правильным для всех экранов.
        notifications.observe(NSWindow.didEndLiveResizeNotification, object: window) { [weak self] in
            self?.enforceUniformWindowSize()
        }

        // Потеряли фокус — снимаем подсветку наведения со всех пунктов сайдбара,
        // иначе один пункт остаётся серым «залипшим», хотя вкладка сменилась.
        notifications.observe(NSWindow.didResignKeyNotification, object: window) { [weak self] in
            if self?.pistachio == nil { self?.sidebar.clearHover() }
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    func openVoiceDock(startVoice: Bool = false) {
        guard !AppLock.shared.isLocked else { return }
        window?.makeKeyAndOrderFront(nil)
        if let pistachio { pistachio.showVoice(start: startVoice); return }
        voiceDock.open()
        if startVoice { voiceDock.controlVoice() }
    }

    private func submitVoiceDockText() {
        let monitor = Monitor.shared
        guard let text = voiceDock.takeText(using: monitor) else { return }
        if monitor.handleTypedLocalCommand(text) {
            voiceDock.didSend()
            return
        }
        guard AIProviders.ready else {
            monitor.toast("Подключите модель в разделе «Устройство».")
            return
        }
        openFromShortcut(9)
        monitor.startTextChat(text)
        voiceDock.didSend()
    }

    private func makeSidebarMaterial() -> GlassPanel {
        let sidebarContent = NSView()
        sidebarContent.addSubview(sidebar)
        NSLayoutConstraint.activate([
            sidebar.leadingAnchor.constraint(equalTo: sidebarContent.leadingAnchor),
            sidebar.trailingAnchor.constraint(equalTo: sidebarContent.trailingAnchor),
            sidebar.topAnchor.constraint(equalTo: sidebarContent.safeAreaLayoutGuide.topAnchor),
            sidebar.bottomAnchor.constraint(equalTo: sidebarContent.bottomAnchor),
        ])
        let sidebarMaterial = DesignSystem.glassPanel(radius: DesignSystem.Radius.sidebar, interactive: true,
                                                     content: sidebarContent, role: .sidebar)
        sidebarMaterial.setControlTint(Theme.customSidebar ?? Theme.sidebarTop)
        sidebarMaterialView = sidebarMaterial
        return sidebarMaterial
    }

    private func buildContent() {
        guard let window else { return }
        let modern = InterfaceLayout.active.usesWorkspace
        let studio = InterfaceLayout.active == .studio
        aurora.usesWorkspaceWallpaper = modern && !studio
        let detail = NSView()
        let search = makeWorkspaceSearch()
        searchField = search
        let width = compactSidebar ? SidebarView.compactWidth : SidebarView.expandedWidth
        let root: NSView
        if InterfaceLayout.active == .pistachio {
            let workspace = PistachioWorkspace(detail: detail, search: search, compact: compactSidebar)
            self.pistachio = workspace
            workspace.side.onSelect = { [weak self] index in self?.openFromShortcut(index) }
            workspace.side.goBack = { [weak self] in self?.goBack() }
            workspace.dismissSearch = { [weak self] in
                self?.searchField?.stringValue = ""
                self?.hideSearchResults()
            }
            window.titlebarAppearsTransparent = true
            window.titlebarSeparatorStyle = .none
            window.contentView = workspace
            root = workspace
            notifications.observe(.pistachioFind) { [weak self] in self?.focusSearch() }
            notifications.observe(.pistachioToggleSidebar) { [weak self] in self?.toggleSidebar() }
            notifications.observe(Notification.Name("noraWillLock")) { [weak self] in
                Monitor.shared.clearLocalFileResults()
                self?.searchField?.stringValue = ""
                self?.hideSearchResults()
            }
        } else if modern, !studio, #available(macOS 15, *) {
            let sidebarMaterial = makeSidebarMaterial()
            let state = WorkspaceChromeState(sidebarVisible: !compactSidebar)
            state.sidebarChanged = { [weak self] visible in self?.setSidebarPreference(compact: !visible) }
            let chrome = NSHostingController(rootView: WorkspaceNativeChrome(
                state: state, sidebar: sidebarMaterial, detail: detail, background: aurora,
                searchField: search, goBack: { [weak self] in self?.goBack() },
                toggleTheme: { [weak self] in self?.toggleThemeFromToolbar() }
            ))
            chrome.sceneBridgingOptions = [.toolbars]
            chrome.sizingOptions = []
            nativeChromeState = state
            pageIcon = state.pageIcon
            window.toolbarStyle = .unified
            window.contentViewController = chrome
            root = detail
        } else if modern {
            let sidebarMaterial = makeSidebarMaterial()
            let chrome = WorkspaceSplitController(sidebar: sidebarMaterial, detail: detail,
                                                  background: aurora, sidebarWidth: width,
                                                  sidebarInsets: NSEdgeInsets(top: 5, left: 6, bottom: 6, right: 6))
            splitChrome = chrome
            window.contentViewController = chrome
            root = chrome.view
        } else {
            let sidebarMaterial = makeSidebarMaterial()
            root = NSView(frame: window.contentView?.bounds ?? window.contentLayoutRect)
            root.autoresizingMask = [.width, .height]
            root.wantsLayer = true
            root.layer?.backgroundColor = Theme.auroraBottom.cgColor
            window.contentView = root
            aurora.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(aurora)
            aurora.pin(to: root)
            root.addSubview(sidebarMaterial)
            root.addSubview(detail)
            let divider = NSView()
            divider.translatesAutoresizingMaskIntoConstraints = false
            divider.wantsLayer = true
            divider.layer?.backgroundColor = Theme.hairline.cgColor
            root.addSubview(divider)
            let widthConstraint = sidebarMaterial.widthAnchor.constraint(equalToConstant: width)
            classicSidebarWidth = widthConstraint
            sidebarMaterial.translatesAutoresizingMaskIntoConstraints = false
            detail.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                widthConstraint,
                sidebarMaterial.leadingAnchor.constraint(equalTo: root.leadingAnchor),
                sidebarMaterial.topAnchor.constraint(equalTo: root.topAnchor),
                sidebarMaterial.bottomAnchor.constraint(equalTo: root.bottomAnchor),
                divider.leadingAnchor.constraint(equalTo: sidebarMaterial.trailingAnchor),
                divider.topAnchor.constraint(equalTo: root.topAnchor),
                divider.bottomAnchor.constraint(equalTo: root.bottomAnchor),
                divider.widthAnchor.constraint(equalToConstant: 1),
                detail.leadingAnchor.constraint(equalTo: divider.trailingAnchor),
                detail.trailingAnchor.constraint(equalTo: root.trailingAnchor),
                detail.topAnchor.constraint(equalTo: root.safeAreaLayoutGuide.topAnchor),
                detail.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            ])
        }

        let column = NSStackView.vertical(spacing: 0)
        detail.addSubview(column)
        if pistachio != nil {
            let top = column.topAnchor.constraint(equalTo: detail.topAnchor)
            titleInset = top
            NSLayoutConstraint.activate([top, column.bottomAnchor.constraint(equalTo: detail.bottomAnchor),
                                         column.leadingAnchor.constraint(equalTo: detail.leadingAnchor),
                                         column.trailingAnchor.constraint(equalTo: detail.trailingAnchor)])
        } else {
            column.pin(to: detail, insets: modern ? NSEdgeInsets(top: 5, left: 8, bottom: 0, right: 10) : NSEdgeInsetsZero)
        }
        if nativeChromeState == nil && pistachio == nil {
            let header = WorkspaceInlineToolbar(search: search, target: self, backAction: #selector(backPressed),
                                                toolsAction: #selector(openToolsPanel),
                                                themeAction: modern ? #selector(toggleThemeFromToolbar) : nil)
            header.back.isEnabled = canGoBack
            backButton = header.back
            currentPageLabel = header.heading
            pageIcon = header.pageIcon
            column.addArrangedSubview(header)
            header.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        }
        column.addArrangedSubview(scroll)
        if pistachio == nil {
            let dock = NSHostingView(rootView: WorkspaceVoiceDock(model: voiceDock) { [weak self] in
                self?.submitVoiceDockText()
            })
            dock.translatesAutoresizingMaskIntoConstraints = false
            dock.setContentHuggingPriority(.required, for: .vertical)
            dock.setContentCompressionResistancePriority(.required, for: .vertical)
            column.addArrangedSubview(dock)
            dock.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        }
        notifications.observe(.noraOpenVoiceDock, object: nil) { [weak self] in self?.openVoiceDock() }
        scroll.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        column.setVisibilityPriority(.mustHold, for: scroll)
        scroll.setContentHuggingPriority(.defaultLow, for: .vertical)

        rootView = root

        // Короткая обратная связь на действия: плашка внизу окна.
        Monitor.shared.onToast = { [weak self] text, undo in
            guard let self, let host = self.rootView else { return }
            // В «Музыке» плашки не мешают: что играет — видно в плеере. Показываем только предупреждения.
            if Monitor.shared.isMusicScreenVisible, self.window?.isVisible == true, undo == nil, !ToastOverlay.isWarning(text) { return }
            // Центр — область контента: иначе плашка заезжает на панель.
            ToastOverlay.shared.show(text, in: host, centerOver: self.scroll, onUndo: undo)
        }

        Monitor.shared.visibleSection = { [weak self] in
            guard let self, self.screenOnDisplay else { return nil }
            return self.currentIndex
        }
        Monitor.shared.start()
        Monitor.shared.subscribe { [weak self] monitor in
            guard let self else { return }
            // Перерисовка экрана — десятки миллисекунд. Окна не видно — незачем; Нора идёт
            // по столу — подождём, пока остановится: так её шаги не дёргаются.
            if self.screenOnDisplay {
                if let pistachio = self.pistachio { pistachio.refresh(monitor) }
                else { self.voiceDock.update(from: monitor) }
                if PetWindowController.live?.isWalking != true { self.current?.refresh(monitor) }
            }
            self.footTick += 1
            if self.pistachio == nil && self.footTick % 3 == 0 {
                self.sidebar.setStatus("система в норме", ok: true)
                self.sidebar.setFooterNote("\(monitor.hostName) · \(monitor.uptimeText)")
            }
        }
        // Окно снова на виду — сразу свежие цифры, не дожидаясь следующего опроса.
        notifications.observe(NSWindow.didChangeOcclusionStateNotification, object: window) { [weak self] in
            guard let self, self.screenOnDisplay else { return }
            self.current?.refresh(Monitor.shared)
        }
        // Разделы включаются и выключаются — сайдбар строится по настройкам.
        Monitor.shared.onSectionsChanged = { [weak self] in self?.refreshSidebar() }
        notifications.observe(SidebarStyle.changed) { [weak self] in
            self?.refreshSidebar()
        }
        refreshSidebar()

        // Сворачивание панели до одних значков — кнопкой в подвале панели.
        if pistachio == nil {
            sidebar.onToggleCompact = { [weak self] in self?.toggleSidebar() }
            sidebar.setCompact(nativeChromeState == nil && compactSidebar)
        }

        // Возвращаемся на раздел, где остановились, если он ещё включён.
        let saved = UserDefaults.standard.object(forKey: "nora_section") as? Int ?? (pistachio == nil ? 9 : 0)
        let initial = sectionHistory.current
        show(initial?.screen ?? (saved == 21 || saved == 22 || visibleSections.contains(saved) ? saved : (visibleSections.first ?? 0)),
             settingsTab: initial?.settingsTab)
    }

    private func makeWorkspaceSearch() -> NSSearchField {
        let search = CenteredSearchField()
        configurePanelSearch(search, placeholder: "Поиск по Норе", target: self, action: #selector(searchFieldChanged(_:)))
        search.delegate = self
        search.toolTip = "Поиск по Норе (⌘K)"
        return search
    }

    @objc private func openToolsPanel() { ToolsPanel.show() }

    @objc private func toggleThemeFromToolbar() {
        Monitor.shared.themeMode = Theme.isLight ? .dark : .light
    }

    /// Перестраивает сайдбар по включённым разделам.
    func refreshSidebar() {
        let enabled = WorkspaceNavigation.displaySections(for: .active, enabled: Monitor.shared.isSectionEnabled)
        visibleSections = enabled.map { $0.screen }
        if let pistachio { pistachio.side.rebuild(enabled); return }
        sidebar.rebuild(sections: enabled)
        sidebar.select(currentIndex)
    }

    /// Сворачивает или разворачивает панель и запоминает выбор.
    private func setSidebarPreference(compact: Bool) {
        compactSidebar = compact
        UserDefaults.standard.set(compact, forKey: InterfaceLayout.active.appearanceKey("nora_sidebar_compact"))
    }

    func toggleSidebar() {
        if let pistachio { setSidebarPreference(compact: pistachio.toggleCompact()); return }
        if #available(macOS 15, *), let state = nativeChromeState as? WorkspaceChromeState {
            state.setSidebarVisible(!state.sidebarVisible)
            return
        }
        setSidebarPreference(compact: !compactSidebar)
        sidebar.setCompact(compactSidebar)
        let width = compactSidebar ? SidebarView.compactWidth : SidebarView.expandedWidth
        splitChrome?.setSidebarWidth(width)
        classicSidebarWidth?.constant = width
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Motion.off ? 0 : 0.22
            context.allowsImplicitAnimation = true
            window?.contentView?.layoutSubtreeIfNeeded()
        }
    }

    /// Служебно: сколько длится обновление каждого экрана — данные, раскладка и отрисовка (медиана из пяти).
    func timeRefreshes() {
        for index in 0..<Self.screenMakers.count {
            show(index)
            RunLoop.current.run(until: Date().addingTimeInterval(0.35))
            var samples: [(total: Double, data: Double, layout: Double)] = []
            for _ in 0..<5 {
                let start = CACurrentMediaTime()
                current?.refresh(Monitor.shared)
                let data = CACurrentMediaTime()
                window?.contentView?.layoutSubtreeIfNeeded()
                let laid = CACurrentMediaTime()
                window?.displayIfNeeded()
                let end = CACurrentMediaTime()
                samples.append(((end - start) * 1000, (data - start) * 1000, (laid - data) * 1000))
            }
            samples.sort { $0.total < $1.total }
            let mid = samples[2]
            print(String(format: "обновление: %2d %@ — %.1f мс (данные %.1f, раскладка %.1f, рисование %.1f)", index,
                         String(describing: type(of: screen(index))), mid.total, mid.data, mid.layout,
                         mid.total - mid.data - mid.layout))
        }
    }

    @objc private func backPressed() { goBack() }

    func goBack() {
        guard let destination = sectionHistory.goBack() else { return }
        show(destination.screen, settingsTab: destination.settingsTab)
    }

    func show(_ index: Int, settingsTab: String? = nil, sidebarClick: Bool = false) {
        guard index >= 0, index < Self.screenMakers.count else { return }
        if pistachio != nil, searchResults != nil {
            searchField?.stringValue = ""
            hideSearchResults()
        }
        if index == 21, let settingsTab { SettingsWindow.shared.selectTab(settingsTab) }
        let tab = index == 21 ? SettingsWindow.shared.selectedTab : nil
        sectionHistory.visit(.init(screen: index, settingsTab: tab))
        backButton?.isEnabled = canGoBack
        if #available(macOS 15, *), let state = nativeChromeState as? WorkspaceChromeState {
            state.update(hasBackHistory: canGoBack)
        }
        let heading = WorkspaceNavigation.sections.first { $0.screen == index }
            .map { WorkspaceNavigation.presentedSection($0, in: .active).title } ?? ""
        currentPageLabel?.stringValue = heading
        currentIndex = index
        pistachio?.side.canGoBack = canGoBack
        pistachio?.select(index)
        titleInset?.constant = [0, 2, 9, 14].contains(index) ? 0 : 26
        // Экран «Музыка» открыт — только тогда в фоне есть смысл спрашивать чужой плеер.
        Monitor.shared.isMusicScreenVisible = (index == 1)
        UserDefaults.standard.set(index, forKey: "nora_section")
        let previousIndex = current.flatMap { old in builtScreens.firstIndex { $0 === old } }
        let animate = sidebarClick && previousIndex != nil && previousIndex != index && !Motion.off
        sectionFlight.cancel()
        let icon = pistachio == nil ? sidebar.sectionIcon(index) : nil
        // Геометрия снимается до раскрытия группы, когда значок ещё на месте клика.
        let origin: NSRect?
        if animate, let root = window?.contentView, let icon, icon.window != nil,
           !icon.isHiddenOrHasHiddenAncestor, !icon.visibleRect.isEmpty {
            origin = icon.convert(icon.bounds, to: root)
        } else { origin = nil }
        if pistachio == nil { sidebar.select(index) }
        let chosen = pistachio == nil ? (sidebar.sectionIcon(index) ?? icon) : nil
        pageIcon?.image = chosen?.image
        pageIcon?.contentTintColor = chosen?.image?.isTemplate == true ? Theme.accent : nil
        if let old = current, old === builtScreens[index] {
            old.refresh(Monitor.shared)
            Localizer.shared.applyNavigation(screen: old, sidebar: pistachio?.side ?? sidebar, heading: currentPageLabel)
            return
        }
        current?.removeFromSuperview()
        let screen = self.screen(index)
        screen.layer?.removeAnimation(forKey: "reveal")
        screen.alphaValue = 1
        screen.translatesAutoresizingMaskIntoConstraints = false
        current = screen

        scroll.syncDocumentWidth()
        contentHost.addSubview(screen)
        NSLayoutConstraint.activate([
            screen.leadingAnchor.constraint(equalTo: contentHost.leadingAnchor),
            screen.trailingAnchor.constraint(equalTo: contentHost.trailingAnchor),
            screen.topAnchor.constraint(equalTo: contentHost.topAnchor),
            screen.bottomAnchor.constraint(equalTo: contentHost.bottomAnchor),
        ])
        screen.refresh(Monitor.shared)

        frameRestoreTask?.cancel()
        frameRestoreTask = nil
        if let window, let saved = desiredFrame, canRestoreFrame(of: window) {
            let target = NSRect(origin: window.frame.origin, size: saved.size)
            let keep = Self.fitToScreen(target, window: window)
            if window.frame != keep { window.setFrame(keep, display: true) }
            let restore = DispatchWorkItem { [weak self, weak window] in
                guard let self, let window, self.desiredFrame == saved,
                      self.canRestoreFrame(of: window), window.frame.size != keep.size else { return }
                window.setFrame(keep, display: true)
            }
            frameRestoreTask = restore
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: restore)
        }

        if animate {
            let order = pistachio?.side.order ?? sidebar.keyboardScreens
            let down = (order.firstIndex(of: index) ?? 0) >= (previousIndex.flatMap { order.firstIndex(of: $0) } ?? 0)
            Motion.reveal(screen, rise: down ? 7 : -7, duration: 0.20, initialAlpha: 0.72)
        }
        Localizer.shared.applyNavigation(screen: screen, sidebar: pistachio?.side ?? sidebar, heading: currentPageLabel)
        if let origin, let pageIcon, let root = window?.contentView {
            sectionFlight.start(from: origin, to: pageIcon, in: root)
        }
    }

    var screenCount: Int { Self.screenMakers.count }
    var currentScreenForDebug: NSView? { current }

    func previewSidebarDrag() { if pistachio == nil { sidebar.previewDrag(position: 3, dy: 130) } }

    private(set) var currentIndex = 0

    @objc private func searchFieldChanged(_ sender: NSSearchField) {
        updateSearch(from: sender, allowsEmpty: pistachio != nil && sender.currentEditor() != nil)
    }

    private var quickResult: SearchHit?

    private func updateSearch(from sender: NSSearchField, allowsEmpty: Bool = false) {
        let query = SearchHit.queryText(sender.stringValue)
        guard !query.isEmpty || allowsEmpty else { hideSearchResults(); return }
        fileSearch?.cancel()
        fileSearch = nil
        folderContents.stop()
        contentFiles = []
        paletteFiles = []
        quickResult = AppLock.shared.isLocked ? nil : SearchHit.quickPhrase(sender.stringValue, scope: searchScope)
        paletteApplications = quickResult == nil && !query.isEmpty && searchScope.includes(.applications) && !Monitor.isDemo
            ? PaletteSearch.applications(matching: query) : []
        searchContentHits = []
        searchContentQuery = nil
        if quickResult == nil, !query.isEmpty, searchScope.includes(.sections) {
            let contentQuery = SearchContentQuery(query)
            searchContentQuery = contentQuery
            if searchScope == .all {
                let monitor = Monitor.shared
                searchContentHits = NotesScreen.searchDocuments(monitor.noteDocuments, for: contentQuery)
                for todo in monitor.todos {
                    guard let match = contentQuery.match(in: todo.text) else { continue }
                    searchContentHits.append(SearchHit(title: todo.text,
                        path: todo.done ? "Дела › Выполнено" : "Дела › Входящие",
                        symbol: "checklist", target: .todo(todo.id), rank: match.rank))
                }
                for event in monitor.events {
                    guard let match = contentQuery.match(in: event.title) else { continue }
                    let date = DateFormatter.localizedString(from: event.start, dateStyle: .medium, timeStyle: event.allDay ? .none : .short)
                    searchContentHits.append(SearchHit(title: event.title, path: "Календарь › \(date)",
                        symbol: "calendar", target: .event(event.id), rank: match.rank))
                }
                if let assistant = builtScreens[9] as? AssistantScreen {
                    searchContentHits.append(contentsOf: assistant.searchHistory(for: contentQuery))
                }
            }
            if !searchScreensWarming, builtScreens.contains(where: { $0 == nil }) {
                searchScreensWarming = true
                DispatchQueue.main.async { [weak self] in self?.buildNextSearchScreen() }
            }
        }
        if quickResult == nil, !query.isEmpty, searchScope.includes(.files), !Monitor.isDemo {
            startFileSearch(query)
            if searchScope == .files && !AppLock.shared.isLocked {
                folderContents.start(query) { [weak self] hits in
                    guard let self, !AppLock.shared.isLocked else { return }
                    self.contentFiles = hits
                    self.showSearchResults(query)
                }
            }
        }
        showSearchResults(query)
    }

    private func startFileSearch(_ query: String) {
        let operation = BlockOperation()
        fileSearch = operation
        operation.addExecutionBlock { [weak self, weak operation] in
            guard let operation, !operation.isCancelled else { return }
            let home = FileManager.default.homeDirectoryForCurrentUser
            var hits = PaletteSearch.files(matching: query, in: home) { operation.isCancelled }
            let scopedFolders = FolderSearchScopeStore.shared.existingFolders()
            if !scopedFolders.isEmpty, !operation.isCancelled {
                let spotlightHits = FolderSpotlightSearcher.search(
                    query: query,
                    folders: scopedFolders,
                    maxResults: 12,
                    cancelled: { operation.isCancelled }
                ).map { hit in
                    SearchHit(
                        title: hit.fileName,
                        path: hit.folderDisplay,
                        symbol: "doc.text.magnifyingglass",
                        target: .file(hit.url),
                        rank: hit.matchedByName ? 1 : 3
                    )
                }
                hits.append(contentsOf: spotlightHits)
            }
            DispatchQueue.main.async { [weak self, weak operation] in
                guard let self, let operation, self.fileSearch === operation, !operation.isCancelled else { return }
                self.fileSearch = nil
                self.paletteFiles = hits
                self.showSearchResults(query)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self, weak operation] in
            guard let self, let operation, self.fileSearch === operation else { return }
            self.fileSearchQueue.addOperation(operation)
        }
    }

    private func showSearchResults(_ query: String) {
        let panel = searchResults ?? makeSearchResults()
        let hits = query.isEmpty ? [] : searchHits(for: query)
        panel.show(hits, query: query, scope: searchScope, searchingFiles: fileSearch != nil || folderContents.busy)
    }

    private func changeSearchScope(to scope: PaletteSearchScope) {
        guard let field = searchField, searchScope != scope else { return }
        searchScope = scope
        window?.makeFirstResponder(field)
        updateSearch(from: field, allowsEmpty: true)
    }

    func openFromShortcut(_ screen: Int) {
        if searchResults != nil {
            searchField?.stringValue = ""
            hideSearchResults()
        }
        window?.makeKeyAndOrderFront(nil)
        show(screen)
    }

    private func makeSearchResults() -> SearchResultsPanel {
        let panel = SearchResultsPanel()
        panel.onPick = { [weak self] hit in self?.open(hit) }
        panel.onScopeChange = { [weak self] scope in self?.changeSearchScope(to: scope) }
        if let root = rootView {
            root.addSubview(panel, positioned: .above, relativeTo: nil)
            NSLayoutConstraint.activate([
                panel.topAnchor.constraint(equalTo: pistachio == nil ? scroll.topAnchor : root.topAnchor, constant: pistachio == nil ? DesignSystem.Spacing.small : 66),
                panel.widthAnchor.constraint(equalToConstant: 480),
                panel.trailingAnchor.constraint(equalTo: scroll.trailingAnchor, constant: pistachio == nil ? -DesignSystem.Spacing.section : -24),
            ])
        }
        searchResults = panel
        return panel
    }

    /// Служебно: набрать запрос в поиске, как человек, и вернуть, что нашлось.
    func typeInSearch(_ query: String) -> [String] {
        guard let field = searchField else { return [] }
        pistachio?.showSearch(true)
        field.isHidden = false
        window?.makeFirstResponder(field)
        field.stringValue = query
        searchFieldChanged(field)
        let deadline = Date().addingTimeInterval(10)
        while searchScreensWarming && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        }
        return searchResults?.hits.map { "\($0.title) — \($0.path)" } ?? []
    }

    private func hideSearchResults() {
        pistachio?.showSearch(false)
        searchResults?.removeFromSuperview()
        searchResults = nil
        quickResult = nil
        searchContentQuery = nil
        searchContentHits = []
        fileSearch?.cancel()
        fileSearch = nil
        folderContents.stop()
        contentFiles = []
        paletteFiles = []
        paletteApplications = []
        searchScope = .all
    }

    /// Что нашлось: разделы, строки и карточки на их экранах, вкладки и пункты настроек.
    private func searchHits(for query: String) -> [SearchHit] {
        if let quickResult { return [quickResult] }
        var hits = searchContentHits + paletteApplications + paletteFiles + contentFiles
        if searchScope.includes(.commands) {
            for shortcut in LaunchShortcutActions.entries {
                if let rank = SearchHit.rank(of: shortcut.name, query: query) {
                    hits.append(SearchHit(title: shortcut.name, path: "Ярлыки", symbol: "link",
                                          target: .shortcut(shortcut.id), rank: rank))
                }
            }
            for command in CommandsCatalog.installed {
                if let rank = SearchHit.rank(of: command.title, query: query) {
                    hits.append(SearchHit(title: command.title, path: "Команды", symbol: command.symbol,
                                          target: .command(command), rank: rank))
                }
            }
            if let rank = SearchHit.rank(of: "Текстовые шаблоны", query: query) {
                hits.append(SearchHit(title: "Текстовые шаблоны", path: "Инструменты", symbol: "doc.text",
                                      target: .textTemplatesPanel, rank: rank))
            }
            for template in TextTemplateStore.shared.search(query) {
                let rank = SearchHit.rank(of: template.name, query: query) ?? 2
                hits.append(SearchHit(title: template.name, path: "Текстовый шаблон · Enter для копирования",
                                      symbol: "doc.on.doc", target: .textTemplate(template.id), rank: rank))
            }
        }
        if searchScope.includes(.sections) { hits.append(contentsOf: sectionSearchHits(for: query)) }
        var unique = Set<String>()
        return Array(hits.sorted(by: SearchHit.precedes).filter { unique.insert($0.identity).inserted }.prefix(9))
    }

    private func sectionSearchHits(for query: String) -> [SearchHit] {
        var hits: [SearchHit] = []
        let gestures = Localizer.shared.translate("Жесты")
        if let rank = [gestures, "Жесты", "Распознавание жестов"].compactMap({ SearchHit.rank(of: $0, query: query) }).min() {
            hits.append(SearchHit(title: gestures, path: Localizer.shared.translate("Ассистент"),
                                  symbol: "hand.raised", target: .gestures, rank: rank))
        }
        for section in WorkspaceNavigation.sections {
            let index = section.screen
            let shown = Localizer.shared.translate(section.title)
            let aliases: [String]
            switch index {
            case 8: aliases = ["Мозг", "Память Норы"]
            case 18: aliases = ["Кастомизация", "Внешний вид", "Тема Норы"]
            case WorkspaceNavigation.home: aliases = ["Дом", "Home Assistant", "Освещение", "Лампы"]
            case WorkspaceNavigation.quickTools: aliases = ["Тулбар", "Панель инструментов"]
            default: aliases = []
            }
            if let rank = ([shown, section.title] + aliases).compactMap({ SearchHit.rank(of: $0, query: query) }).min() {
                hits.append(SearchHit(title: shown, path: "Раздел", symbol: section.symbol,
                                      target: .section(index), rank: rank))
            }
            guard ![2, 9, 14, 15].contains(index), let screen = builtScreens[index] else { continue }
            var seen = Set<String>()
            func walk(_ view: NSView) {
                guard !view.isHidden else { return }
                if let field = view as? NSTextField, !field.isEditable {
                    let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                    if text.count >= 2, text.count <= 60, !text.contains("\n"), text != shown, !seen.contains(text),
                       text.contains(where: { $0.isLetter }), !text.hasSuffix("."),
                       let rank = SearchHit.rank(of: text, query: query) {
                        seen.insert(text)
                        hits.append(SearchHit(title: text, path: shown, symbol: section.symbol,
                                              target: .item(index, field), rank: rank + 1))
                    }
                }
                view.subviews.forEach(walk)
            }
            walk(screen)
        }
        for entry in SettingsWindow.searchEntries() {
            let tab = Localizer.shared.translate(entry.tab)
            let text = Localizer.shared.translate(entry.text)
            if let rank = [text, entry.text].compactMap({ SearchHit.rank(of: $0, query: query) }).min() {
                let path = entry.section == nil ? "Настройки" : "Настройки › \(tab)"
                hits.append(SearchHit(title: text, path: path, symbol: entry.symbol,
                                      target: .settings(entry.tab, section: entry.section), rank: rank))
            }
        }
        return hits
    }

    /// Открыть найденное: раздел, место в нём (с подсветкой) или вкладку настроек.
    private func open(_ hit: SearchHit) {
        hideSearchResults()
        searchField?.stringValue = ""
        switch hit.target {
        case .phrase(let raw):
            guard !AppLock.shared.isLocked else { return }
            switch QuickPhrase.parse(raw) {
            case .timer(let seconds):
                Monitor.shared.startQuickTimer(seconds)
            case .reminder(let schedule):
                let dialog = NSAlert()
                dialog.messageText = "Что напомнить?"
                dialog.informativeText = DateFormatter.localizedString(from: schedule.due, dateStyle: .full, timeStyle: .short)
                    + (schedule.weekly == nil ? "" : " · каждую неделю")
                let input = NSTextField(string: schedule.text)
                input.frame.size = NSSize(width: 320, height: 26)
                input.placeholderString = "Например, позвонить"
                dialog.accessoryView = input
                dialog.window.initialFirstResponder = input
                dialog.addButton(withTitle: "Сохранить")
                dialog.addButton(withTitle: "Отмена")
                guard dialog.runModal() == .alertFirstButtonReturn, !AppLock.shared.isLocked else { return }
                let text = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty, schedule.due > Date() else {
                    Monitor.shared.toast("Напоминание не сохранено. Проверьте текст и время.")
                    return
                }
                Monitor.shared.addReminder(text, at: schedule.due, weekly: schedule.weekly)
                Monitor.shared.toast("Напоминание сохранено")
            case nil: Monitor.shared.toast("Проверьте время в команде")
            }
        case .section(let index):
            show(index)
        case .gestures:
            GesturesWindow.show()
        case .item(let index, let view):
            show(index)
            // Когда экран доехал — прокрутить к найденному и мягко подсветить его.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                view.scrollToVisible(view.bounds.insetBy(dx: 0, dy: -60))
                Self.flash(view)
            }
        case .settings(let tab, let section):
            show(WorkspaceNavigation.settings, settingsTab: tab)
            if let section, let view = SettingsWindow.shared.sectionView(section) {
                Self.revealSearchRow(view)
            }
        case .shortcut(let id):
            Monitor.shared.toast(LaunchShortcutActions.open(id))
        case .textTemplatesPanel:
            TextTemplatesWindowController.show()
        case .textTemplate(let id):
            guard !AppLock.shared.isLocked,
                  let template = TextTemplateStore.shared.templates.first(where: { $0.id == id }) else { return }
            Monitor.shared.toast(TextTemplateStore.shared.insert(template))
        case .application(let url), .file(let url):
            if !Monitor.shared.openJournalFile(url, title: hit.title) {
                Monitor.shared.toast("Не удалось открыть «\(hit.title)».")
            }
        case .command(let command):
            CommandsCatalog.open(command)
        case .todo(let id):
            show(14)
            if let row = (current as? TodosScreen)?.revealTodo(id) { Self.revealSearchRow(row) }
        case .event(let id):
            show(15)
            if let row = (current as? CalendarScreen)?.revealEvent(id) { Self.revealSearchRow(row) }
        case .note(let id, let query):
            revealNote(id, query: query)
        case .chat(let id, let exchange, let mine):
            show(9)
            if let bubble = (current as? AssistantScreen)?.revealHistoryResult(id: id, exchange: exchange, mine: mine) {
                Self.flash(bubble, enclosing: false)
            }
        }
    }

    private static func revealSearchRow(_ row: NSView) {
        row.window?.layoutIfNeeded()
        row.scrollToVisible(row.bounds)
        flash(row, enclosing: false)
    }

    func revealNote(_ id: UUID, query: String? = nil) {
        show(2)
        (current as? NotesScreen)?.revealNote(id: id, query: query)
    }

    /// Подсветка найденного: карточка или строка вокруг него на секунду обводится акцентом.
    private static func flash(_ view: NSView, enclosing: Bool = true) {
        var target: NSView = view
        var ancestor = enclosing ? view.superview : nil
        while let current = ancestor {
            if current is CardView || current is HoverRowView { target = current; break }
            ancestor = current.superview
        }
        if enclosing, target === view, let parent = view.superview { target = parent }
        target.wantsLayer = true
        let old = (target.layer?.borderWidth ?? 0, target.layer?.borderColor)
        target.layer?.borderWidth = 2
        target.layer?.borderColor = Theme.accent.withAlphaComponent(0.8).cgColor
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.4
                target.layer?.borderWidth = old.0
                target.layer?.borderColor = old.1
            }
        }
    }

    /// Экраны, которые сейчас видны в сайдбаре.
    private var visibleSections: [Int] = []

    func section(at position: Int) -> NoraSection? {
        let screens = pistachio?.side.order ?? sidebar.keyboardScreens
        guard screens.indices.contains(position) else { return nil }
        return WorkspaceNavigation.sections.first { $0.screen == screens[position] }
    }

    func showSection(at position: Int) {
        if let section = section(at: position) { show(section.screen) }
    }

    var currentSectionIsFavorite: Bool { pistachio?.side.isFavorite(currentIndex) ?? sidebar.isFavorite(currentIndex) }

    func toggleCurrentFavorite() {
        if let pistachio { pistachio.side.toggleFavorite(currentIndex); return }
        sidebar.toggleFavorite(currentIndex)
    }

    func step(_ delta: Int) {
        let order = pistachio?.side.order ?? sidebar.keyboardScreens
        guard let current = order.firstIndex(of: currentIndex), !order.isEmpty else {
            if let next = delta >= 0 ? order.first : order.last { show(next) }
            return
        }
        show(order[(current + delta + order.count) % order.count])
    }

    private func canRestoreFrame(of window: NSWindow) -> Bool {
        !fullScreenTransition && !window.styleMask.contains(.fullScreen) && !window.inLiveResize
    }

    /// Remember the current window size after a live resize.
    func enforceUniformWindowSize() {
        guard let window, canRestoreFrame(of: window) else { return }
        frameRestoreTask?.cancel()
        frameRestoreTask = nil
        let frame = window.frame.isEmpty ? (desiredFrame ?? window.frame) : window.frame
        guard !frame.isEmpty else { return }
        let fitted = Self.fitToScreen(frame, window: window)
        if fitted != window.frame { window.setFrame(fitted, display: true) }
        desiredFrame = fitted
    }

    /// Окно целиком на экране: не шире и не выше видимой области и не за её краями.
    /// Раздел с широким содержимым растягивал окно, и оно уезжало за правый край экрана.
    static func fitToScreen(_ frame: NSRect, window: NSWindow) -> NSRect {
        guard let visible = (window.screen ?? NSScreen.main)?.visibleFrame else { return frame }
        return WorkspaceLayout.fitWindowFrame(frame, in: visible)
    }

    /// Отрисовывает окно в PNG — служебная проверка интерфейса без снятия экрана.
    func dumpSnapshot(to path: String) {
        if ProcessInfo.processInfo.environment["NORA_DUMP_LAYOUT"] != nil {
            layoutReport()
        }

        guard let window, let view = window.contentView,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        guard let data = rep.representation(using: .png, properties: [:]) else { return }
        try? data.write(to: URL(fileURLWithPath: path))
    }

    /// Служебный отчёт о раскладке: наложения соседей и подозрительные рамки.
    ///
    /// Прежний дамп печатал `frame` в системе координат родителя, обходил только
    /// текущий экран и до третьего уровня — сравнивать элементы из разных
    /// контейнеров по нему нельзя, отсюда «дамп врёт». Здесь всё приводится
    /// к координатам окна, а раскладка доводится до конца перед замером.
    func layoutReport() {
        guard let window, let root = window.contentView else { return }

        root.layoutSubtreeIfNeeded()
        window.layoutIfNeeded()

        func fmt(_ r: NSRect) -> String {
            "x=\(Int(r.origin.x.rounded())) y=\(Int(r.origin.y.rounded())) "
                + "w=\(Int(r.width.rounded())) h=\(Int(r.height.rounded()))"
        }

        var out: [String] = []
        let clip = scroll.contentView
        out.append("-- прокрутка: contentHost=\(fmt(contentHost.frame)) "
                   + "перевёрнут=\(contentHost.isFlipped) окно=\(fmt(clip.bounds)) "
                   + "видно=\(fmt(scroll.documentVisibleRect))")
        if let screen = current {
            out.append("-- экран: \(fmt(screen.frame)) в окне \(fmt(screen.convert(screen.bounds, to: root)))")
            if let firstStack = screen.subviews.compactMap({ $0 as? NSStackView }).first {
                let visible = scroll.documentVisibleRect
                var rows: [String] = []
                for (index, sub) in firstStack.arrangedSubviews.enumerated() {
                    let rect = sub.convert(sub.bounds, to: clip)
                    let off = visible.intersects(rect) ? "" : "  ← ВНЕ ВИДИМОГО"
                    rows.append("\(index): \(type(of: sub)) [\(fmt(rect))]\(off)")
                }
                out.append("-- блоки экрана: " + rows.joined(separator: " | "))
            }
        }

        struct Item {
            let view: NSView
            let rect: NSRect
            let path: String
            let parent: ObjectIdentifier?
        }
        var items: [Item] = []

        // Внутренности системных элементов управления (NSSwitch, NSButton, сегменты
        // и прочие) пересекаются сами с собой всегда — в отчёт о наложениях они не нужны.
        let controlClasses: Set<String> = ["NSSwitch", "NSSegmentedControl",
                                           "NSPopUpButton", "NSSlider", "NSComboBox",
                                           "NSSearchField", "NSProgressIndicator"]

        func walk(_ view: NSView, _ path: String, _ parent: ObjectIdentifier?, _ inControl: Bool) {
            if view.isHidden || view.alphaValue < 0.01 { return }
            let name = String(describing: type(of: view))
            let isControl = inControl || controlClasses.contains(name)
            if !isControl && !name.hasPrefix("_") {
                items.append(Item(view: view,
                                  rect: view.convert(view.bounds, to: root),
                                  path: path,
                                  parent: parent))
            }
            for (index, sub) in view.subviews.enumerated() {
                walk(sub, "\(path)/\(type(of: sub))[\(index)]", ObjectIdentifier(view), isControl)
            }
        }
        walk(root, String(describing: type(of: root)), nil, false)

        // Наложения ищем только между соседями по родителю: вложенные виды
        // пересекаются всегда, и это нормально.
        let layered: Set<String> = ["AuroraBackgroundView", "ToastOverlay"]
        var overlaps = 0
        for i in 0..<items.count {
            for j in (i + 1)..<items.count {
                let a = items[i]
                let b = items[j]
                guard let pa = a.parent, let pb = b.parent, pa == pb else { continue }
                if layered.contains(String(describing: type(of: a.view))) { continue }
                if layered.contains(String(describing: type(of: b.view))) { continue }
                // Внутренности обычных кнопок и чекбоксов — не наша вёрстка.
                if String(describing: type(of: a.view)) == "NSButton" { continue }
                if String(describing: type(of: b.view)) == "NSButton" { continue }
                // Затемнение под сайдбаром лежит поверх него намеренно.
                let inter = a.rect.intersection(b.rect)
                guard !inter.isNull, inter.width > 4, inter.height > 4 else { continue }
                overlaps += 1
                out.append("НАЛОЖЕНИЕ \(Int(inter.width))x\(Int(inter.height)) в \(fmt(inter)): "
                           + "\(a.path) [\(fmt(a.rect))] × \(b.path) [\(fmt(b.rect))]")
            }
        }

        // Видимый вид нулевого размера — обычно следствие нерешённых ограничений.
        for item in items where item.rect.width < 0.5 || item.rect.height < 0.5 {
            out.append("ПУСТОЙ РАЗМЕР: \(item.path) [\(fmt(item.rect))]")
        }

        out.append("-- видов: \(items.count), наложений: \(overlaps)")

        // Кнопки с подписями и рамками: по этому списку видно, что «съехало».
        var buttons: [String] = []
        for item in items {
            guard let button = item.view as? NSButton else { continue }
            let title = button.title.isEmpty ? "(значок)" : button.title
            let asked = (button as? PillButton)?.fixedHeight.map { String(format: "%.0f", $0) } ?? "—"
            // Какие ограничения высоты реально висят на самой кнопке.
            let heights = button.constraints
                .filter { ($0.firstItem as? NSView) === button && $0.firstAttribute == .height }
                .map { String(format: "%.0f", $0.constant) }
                .joined(separator: ",")
            buttons.append("\(title) [\(fmt(item.rect))] задано=\(asked) "
                           + "кадр=\(Int(button.frame.height)) ограничений=[\(heights)]")
        }
        if !buttons.isEmpty {
            out.append("-- кнопки: " + buttons.joined(separator: " | "))
        }

        // Поля ввода: по их рамкам видно, совпадает ли высота с соседней кнопкой.
        var fields: [String] = []
        for item in items {
            guard let field = item.view as? NSTextField, field.isEditable else { continue }
            fields.append("«\(field.placeholderString ?? "")» [\(fmt(item.rect))]")
        }
        if !fields.isEmpty {
            out.append("-- поля ввода: " + fields.joined(separator: " | "))
        }
        for line in out {
            FileHandle.standardError.write((line + "\n").data(using: .utf8)!)
        }
    }
}

extension NoraWindowController {
    /// Полный экран: строка заголовка прячется и выезжает только у верхнего края.
    /// Без этого macOS держала под ней пустую чёрную полосу через всё окно.
    func window(_ window: NSWindow, willUseFullScreenPresentationOptions proposedOptions: NSApplication.PresentationOptions = []) -> NSApplication.PresentationOptions {
        proposedOptions.union([.fullScreen, .autoHideMenuBar]).subtracting(.autoHideToolbar)
    }

    func windowWillEnterFullScreen(_ notification: Notification) {
        fullScreenTransition = true
        frameRestoreTask?.cancel()
        frameRestoreTask = nil
    }

    func windowDidEnterFullScreen(_ notification: Notification) {
        fullScreenTransition = false
    }

    func windowDidFailToEnterFullScreen(_ window: NSWindow) {
        fullScreenTransition = false
    }

    func windowWillExitFullScreen(_ notification: Notification) {
        fullScreenTransition = true
    }

    func windowDidExitFullScreen(_ notification: Notification) {
        fullScreenTransition = false
        enforceUniformWindowSize()
    }

    func windowDidFailToExitFullScreen(_ window: NSWindow) {
        fullScreenTransition = false
    }
}

// Стрелки, Enter и Esc в строке поиска управляют списком результатов.
extension NoraWindowController: NSSearchFieldDelegate {
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard control === searchField, let panel = searchResults else { return false }
        switch selector {
        case #selector(NSResponder.insertTab(_:)):
            changeSearchScope(to: searchScope.advanced(by: 1))
            return true
        case #selector(NSResponder.insertBacktab(_:)):
            changeSearchScope(to: searchScope.advanced(by: -1))
            return true
        case #selector(NSResponder.moveDown(_:)): panel.move(1); return true
        case #selector(NSResponder.moveUp(_:)): panel.move(-1); return true
        case #selector(NSResponder.insertNewline(_:)): panel.pickSelected(); return true
        case #selector(NSResponder.cancelOperation(_:)):
            searchField?.stringValue = ""
            hideSearchResults()
            return true
        default: return false
        }
    }
}
