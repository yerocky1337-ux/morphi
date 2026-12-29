import AppKit

/// The music browser stays mounted while a lyric view expands or collapses.
/// Each child has its own scroll view. The bottom transport never moves.
final class MusicWorkspace: NSView, NSTextFieldDelegate {
    override var isFlipped: Bool { true }
    let previous = MusicButton("chevron.left", "Назад по музыке", .tile)
    let next = MusicButton("chevron.right", "Вперёд по музыке", .tile)
    let home = MusicButton("house", "Главная", .tile)
    let library = MusicButton("books.vertical.fill", "Медиатека", .tile)
    let add = MusicButton("plus", "Добавить треки или плейлист", .tile)
    let transfer = MusicButton("square.and.arrow.down", "Перенести музыку по ссылке", .tile)
    let lyrics = MusicButton("text.alignleft", "Текст песни", .tile)
    private let brand = NSTextField(labelWithString: "Музыка")
    private let searchBG = NSView()
    private let searchIcon = NSImageView()
    let search = NSTextField()
    private let shortcut = NSTextField(labelWithString: "/")
    private let line = MusicDivider()
    private let main = NSView()
    private let side = NSView()
    private let bottom = NSView()
    private let top = NSView()
    private let status = NSView()
    private let matchText = NSTextField(labelWithString: "")
    private let meter = NSView()
    private let stopLookup = MusicButton("xmark", "Остановить поиск версий Explicit", .flat)
    private var fraction: Double = 0
    private var hasActivity = false
    private(set) var editor: MusicMovieEditor?
    private var preferredWidth: CGFloat = 0
    private var isCollapsed = false
    private var lastWidth: CGFloat = 0
    private weak var browser: NSView?
    private weak var detail: MusicLyricsPane?
    var onSearch: ((String) -> Void)?
    var onHidden: (() -> Void)?
    var onVisible: (() -> Void)?
    var onNarrowLibrary: (() -> Void)?
    var onNarrowChange: ((Bool) -> Void)?
    private var isNarrow = true
    var showsLibrary: Bool { !side.isHidden && bounds.width >= 745 }
    var fitsLyricsSidebar: Bool {
        let sideWidth = isCollapsed || bounds.width < 745 ? 0 : min(maxSidebar, max(212, preferredWidth > 0 ? preferredWidth : min(285, (bounds.width*0.215).rounded()))) + 14
        return bounds.width - sideWidth >= 819
    }
    private var keyMonitor: Any?
    private let widthKey = "nora_music_browser_width"

    init(sidebar: NSView, browser: NSView, bar: NSView) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        appearance = NSAppearance(named: MusicStyle.dark ? .darkAqua : .aqua)
        self.browser = browser
        preferredWidth = Monitor.isDemo ? 0 : CGFloat(UserDefaults.standard.double(forKey: widthKey))
        for (box, view) in [(side, sidebar), (main, browser), (bottom, bar)] {
            view.translatesAutoresizingMaskIntoConstraints = false
            box.addSubview(view)
            view.pin(to: box)
        }
        for item in [side, main, bottom, top, line] as [NSView] { addSubview(item) }
        for item in [brand, previous, next, home, library, transfer, add, lyrics, searchBG] as [NSView] { top.addSubview(item) }
        brand.font = .systemFont(ofSize: 24, weight: .heavy)
        applyPalette()
        searchBG.wantsLayer = true
        searchBG.layer?.backgroundColor = MusicStyle.chrome.cgColor
        searchBG.layer?.cornerRadius = 11
        searchIcon.image = NSImage(compatSymbol: "magnifyingglass", accessibilityDescription: nil)
        searchIcon.contentTintColor = MusicStyle.secondary
        searchIcon.symbolConfiguration = .init(pointSize: 16, weight: .medium)
        search.isBordered = false
        search.drawsBackground = false
        search.focusRingType = .none
        search.font = .systemFont(ofSize: 15)
        search.textColor = MusicStyle.ink
        search.placeholderString = "Что хочешь включить?"
        search.setAccessibilityLabel("Поиск музыки или импорт по ссылке")
        search.toolTip = "Название песни, исполнитель или ссылка на музыку. Нажмите Return."
        search.lineBreakMode = .byTruncatingTail
        search.cell?.isScrollable = true
        search.delegate = self
        search.target = self
        search.action = #selector(submit)
        (search.cell as? NSTextFieldCell)?.sendsActionOnEndEditing = false
        shortcut.textColor = MusicStyle.secondary
        shortcut.wantsLayer = true
        shortcut.alignment = .center
        shortcut.layer?.cornerRadius = 5
        shortcut.layer?.backgroundColor = MusicStyle.ink.withAlphaComponent(0.095).cgColor
        for item in [search, searchIcon, shortcut] as [NSView] { searchBG.addSubview(item) }
        home.iconSize = 17
        previous.isEnabled = false
        next.isEnabled = false
        line.adjust = { [weak self] value, final in
            guard let self else { return }
            self.preferredWidth = value == 0 ? 0 : min(self.maxSidebar, max(212, value))
            if final && !Monitor.isDemo { UserDefaults.standard.set(Double(self.preferredWidth), forKey: self.widthKey) }
            self.needsLayout = true
        }
        library.run = { [weak self] _ in
            guard let self else { return }
            if self.bounds.width < 745 { self.onNarrowLibrary?() }
            else { self.isCollapsed.toggle(); self.needsLayout = true }
        }
        status.wantsLayer = true
        status.layer?.backgroundColor = MusicStyle.dock.cgColor
        status.layer?.cornerRadius = 11
        status.isHidden = true
        meter.wantsLayer = true
        meter.layer?.backgroundColor = MusicStyle.accent.cgColor
        meter.layer?.cornerRadius = 1.5
        matchText.font = .systemFont(ofSize:13,weight:.medium)
        matchText.textColor = MusicStyle.ink
        matchText.lineBreakMode = .byTruncatingTail
        stopLookup.run = { _ in MusicMatchJob.shared.cancel() }
        status.addSubview(matchText)
        status.addSubview(stopLookup)
        status.addSubview(meter)
        addSubview(status)
        setAccessibilityLabel("Музыка")
    }
    required init?(coder: NSCoder) { nil }
    deinit { if let keyMonitor { NSEvent.removeMonitor(keyMonitor) } }
    var onPreview: ((String) -> Void)?
    private var preview: DispatchWorkItem?
    func applyPalette() {
        let light = MusicStyle.paletteIndex == 2 || (MusicStyle.paletteIndex != 1 && Theme.isLight)
        top.wantsLayer = true
        top.layer?.backgroundColor = MusicStyle.background.cgColor
        brand.textColor = light ? .black : .white
        for button in [previous, next, home, library, transfer, add, lyrics] {
            button.contentTintColor = brand.textColor
        }
    }

    func controlTextDidChange(_ notification: Notification) {
        preview?.cancel()
        let value = search.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.contains("://"), (search.currentEditor() as? NSTextView)?.hasMarkedText() != true else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.search.currentEditor() != nil,
                  self.search.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) == value else { return }
            self.onPreview?(value)
        }
        preview = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22, execute: work)
    }
    @objc private func submit() { preview?.cancel(); onSearch?(search.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)) }
    func show(_ view: MusicLyricsPane?, as mode: MusicLyricsPane.Mode?) {
        guard let view, let mode else {
            detail?.stopClock()
            detail?.removeFromSuperview()
            detail = nil
            browser?.isHidden = false
            lyrics.selected = false
            needsLayout = true
            return
        }
        if detail !== view {
            detail?.removeFromSuperview()
            detail = view
            addSubview(view, positioned: .above, relativeTo: main)
        }
        view.mode = mode
        lyrics.selected = true
        needsLayout = true
        layoutSubtreeIfNeeded()
        view.resumeClock()
        view.focus()
        if !MusicStyle.lite, let layer = view.layer {
            let effect = CATransition()
            effect.type = .fade
            effect.duration = 0.21
            effect.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            layer.add(effect, forKey: "lyricsScene")
        }
    }

    func showActivity(_ label: String?, progress: Double = 0, canCancel: Bool = false) {
        let changed = hasActivity != (label != nil)
        hasActivity = label != nil
        status.isHidden = !hasActivity || editor != nil
        stopLookup.isHidden = !canCancel
        matchText.stringValue = label ?? ""
        fraction = min(1,max(0,progress))
        if changed { needsLayout = true }
        sizeActivity()
    }

    func edit(_ movie: MusicMovie, at position: Double) {
        guard editor == nil, detail != nil, !AppLock.shared.isLocked else { return }
        let view = MusicMovieEditor(movie:movie,at:position)
        view.onClose = { [weak self,weak view] in
            guard let self, self.editor === view else { return }
            view?.removeFromSuperview()
            self.editor = nil
            self.detail?.isHidden = false
            self.bottom.isHidden = false
            self.status.isHidden = !self.hasActivity
            self.needsLayout = true
            self.layoutSubtreeIfNeeded()
            self.detail?.resumeClock()
            self.detail?.focus()
        }
        editor = view
        for item in [side, main, bottom, top, line, status] { item.isHidden = true }
        detail?.isHidden = true
        view.frame = bounds
        addSubview(view)
        window?.makeFirstResponder(view)
        needsLayout = true
    }

    private func sizeActivity() {
        let width = status.bounds.width
        matchText.frame = NSRect(x:15,y:14,width:max(1,width-62),height:18)
        stopLookup.frame = NSRect(x:width-46,y:0,width:44,height:44)
        meter.frame = NSRect(x:12,y:2,width:CGFloat(fraction)*max(0,width-24),height:3)
    }

    private var maxSidebar: CGFloat { max(212, min(392, bounds.width - 530)) }
    override func layout() {
        super.layout()
        if let editor { editor.frame = bounds; return }
        let w = bounds.width.rounded(), h = bounds.height.rounded()
        guard w > 0, h > 0 else { return }
        let full = detail?.mode == .full
        let single = w < 745 || isCollapsed
        let compact = w < 640
        let gap: CGFloat = compact ? 9 : 14
        let head: CGFloat = full ? 0 : 44 + gap
        let sideWidth = single || full ? 0 : min(maxSidebar, max(212, preferredWidth > 0 ? preferredWidth : min(285, (w*0.215).rounded())))
        let dockH: CGFloat = max(88, (76 * ButtonSize.base).rounded())
        let statusH: CGFloat = !status.isHidden && h >= 462 ? 44+gap : 0
        let contentH = max(1,h - head - gap - dockH - statusH)
        status.frame = NSRect(x:0,y:h-dockH-statusH,width:w,height:statusH > 0 ? 44 : 0)
        status.layer?.masksToBounds = true
        sizeActivity()
        let mainX = sideWidth > 0 ? sideWidth + gap : 0
        let mainW = max(1,w - mainX)
        let sideMode = detail?.mode == .side && mainW >= 819
        let detailW = sideMode ? min(388, max(285, (mainW*0.35).rounded())) : mainW
        let mainWidth = max(1, sideMode ? mainW-detailW-gap : mainW)
        let hide = detail != nil && !sideMode
        top.isHidden = full
        top.frame = NSRect(x:0,y:0,width:w,height:44)
        side.isHidden = sideWidth == 0
        if !side.isHidden { side.frame = NSRect(x:0,y:head,width:sideWidth,height:contentH) }
        line.isHidden = side.isHidden
        if !line.isHidden { line.frame = NSRect(x:sideWidth,y:head,width:gap,height:contentH) }
        main.isHidden = hide
        browser?.isHidden = hide
        if !hide { main.frame = NSRect(x:mainX,y:head,width:mainWidth,height:contentH) }
        detail?.frame = NSRect(x:w-detailW,y:head,width:detailW,height:contentH)
        bottom.frame = NSRect(x:0,y:h-dockH,width:w,height:dockH)
        if w != lastWidth {
            lastWidth = w
            layoutHeader(w)
        }
        library.selected = !single
        if isNarrow != single { isNarrow = single; onNarrowChange?(single) }
    }
    private func layoutHeader(_ w: CGFloat) {
        let showTitle = w >= 785, arrows = w >= 600
        let named = w >= 825
        brand.isHidden = !showTitle
        brand.frame = NSRect(x:4,y:5,width:107,height:33)
        previous.isHidden = !arrows
        next.isHidden = !arrows
        let ax: CGFloat = showTitle ? 119 : 0
        previous.frame = NSRect(x:ax,y:0,width:44,height:44)
        next.frame = NSRect(x:ax+48,y:0,width:44,height:44)
        let tail = w >= 550 ? 141.0 : 94.0
        let available = max(60,w - (arrows ? ax+96 : 0) - 98 - tail)
        let width = min(492,available)
        let center = max(arrows ? ax+96 : 0, (w-width-48)*0.5-42)
        let left = min(center, w-tail-width-98)
        library.frame = NSRect(x: left.rounded(), y:0,width:44,height:44)
        home.frame = NSRect(x: (left+47).rounded(), y:0,width:44,height:44)
        searchBG.frame = NSRect(x:(left+96).rounded(),y:0,width:width,height:44)
        searchIcon.frame = NSRect(x:10,y:11,width:22,height:22)
        search.frame = NSRect(x:39,y:10,width:max(48,width-81),height:23)
        search.placeholderAttributedString = NSAttributedString(string:named ? "Что хочешь включить?" : "Трек или ссылка",
            attributes:[.foregroundColor:MusicStyle.secondary, .font:NSFont.systemFont(ofSize:15)])
        shortcut.frame = NSRect(x:width-30,y:11,width:22,height:21)
        add.frame = NSRect(x:w-44,y:0,width:44,height:44)
        transfer.frame = NSRect(x:w-91,y:0,width:44,height:44)
        lyrics.isHidden = w < 550
        lyrics.frame = NSRect(x:w-138,y:0,width:44,height:44)
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor); self.keyMonitor = nil }
        guard window != nil else { onHidden?(); return }
        onVisible?()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let window = self.window, window.isKeyWindow, event.window === window,
                  !self.isHiddenOrHasHiddenAncestor, self.visibleRect.width > 0, !AppLock.shared.isLocked,
                  !(window.firstResponder is NSTextView), event.modifierFlags.intersection([.command, .control, .option]).isEmpty
            else { return event }
            if let editor = self.editor {
                if event.keyCode == 53 { editor.cancelOperation(nil); return nil }
                return event
            }
            if event.charactersIgnoringModifiers == "/", !self.top.isHidden {
                window.makeFirstResponder(self.search)
                return nil
            }
            if let pane = self.detail, event.keyCode == 53 || event.keyCode == 3 {
                pane.keyDown(with: event)
                return nil
            }
            return event
        }
    }
}

private final class MusicDivider: NSView {
    var adjust: ((CGFloat, Bool) -> Void)?
    override var mouseDownCanMoveWindow: Bool { false }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeLeftRight) }
    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { adjust?(0, true) }
    }
    override func mouseDragged(with event: NSEvent) {
        guard let superview else { return }
        adjust?(superview.convert(event.locationInWindow, from: nil).x - bounds.midX, false)
    }
    override func mouseUp(with event: NSEvent) {
        guard event.clickCount == 1, let superview else { return }
        adjust?(superview.convert(event.locationInWindow, from: nil).x - bounds.midX, true)
    }
}
