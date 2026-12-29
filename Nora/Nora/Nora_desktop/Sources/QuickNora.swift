import AppKit
import Carbon.HIToolbox

// MARK: - Быстрый вызов Норы

/// Нора из любой программы, как Spotlight: сочетание клавиш открывает строку посередине экрана.
/// Просьба уходит туда же, куда и из «Ассистента», а ответ появляется прямо под строкой.
/// Сочетание ловит Carbon RegisterEventHotKey — ему не нужно разрешение «Универсальный доступ».
enum QuickNora {

    /// Варианты сочетания: ключ для настроек, подпись, код клавиши, модификаторы Carbon.
    struct Shortcut {
        let id: String, title: String, key: UInt32, modifiers: UInt32
    }

    static let shortcuts: [Shortcut] = [
        Shortcut(id: "option-space", title: "⌥ Пробел", key: UInt32(kVK_Space), modifiers: UInt32(optionKey)),
        Shortcut(id: "control-space", title: "⌃ Пробел", key: UInt32(kVK_Space), modifiers: UInt32(controlKey)),
        Shortcut(id: "command-shift-space", title: "⇧⌘ Пробел", key: UInt32(kVK_Space),
                 modifiers: UInt32(cmdKey | shiftKey)),
        Shortcut(id: "option-n", title: "⌥ N", key: UInt32(kVK_ANSI_N), modifiers: UInt32(optionKey)),
    ]

    private static let defaultsKey = "nora_quick_shortcut"

    /// Выбранное сочетание; "off" — быстрый вызов выключен.
    static var shortcutID: String {
        get { UserDefaults.standard.string(forKey: defaultsKey) ?? "option-space" }
        set {
            UserDefaults.standard.set(newValue, forKey: defaultsKey)
            register()
        }
    }

    static var shortcut: Shortcut? { shortcuts.first { $0.id == shortcutID } }

    private static var hotKey: EventHotKeyRef?
    private static var handlerInstalled = false

    /// Зарегистрировать сочетание заново (при запуске и после смены в настройках).
    static func register() {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = nil
        guard let shortcut else { return }
        installHandler()
        var ref: EventHotKeyRef?
        let id = EventHotKeyID(signature: OSType(0x4E4F5241), id: 1) // 'NORA'
        let status = RegisterEventHotKey(shortcut.key, shortcut.modifiers, id, GetApplicationEventTarget(), 0, &ref)
        if status == noErr { hotKey = ref }
        else { NSLog("Nora: сочетание %@ занято (%d)", shortcut.title, status) }
    }

    /// Один обработчик на все сочетания Норы: id 1 — быстрый вызов, остальные — действия (см. Hotkeys).
    static func installHandler() {
        guard !handlerInstalled else { return }
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &id)
            let number = id.id
            DispatchQueue.main.async {
                if number == 1 { QuickNora.toggle() }
                else if number == 2 { ToolsPanel.toggle() }
                else { Hotkeys.fire(id: number) }
            }
            return noErr
        }, 1, &type, nil, nil)
        handlerInstalled = true
    }

    static var isRegistered: Bool { hotKey != nil }

    private static var panel: QuickPanel?

    private static var pendingTelegramRequest: (request: TelegramWindowRequest, isPaired: () -> Bool)?

    static func queueTelegramWindowRequest(_ request: TelegramWindowRequest, isPaired: @escaping () -> Bool) -> Bool {
        guard telegramWindowRequest == nil else { return false }
        pendingTelegramRequest = (request, isPaired)
        panel?.refreshTelegramRequest()
        return true
    }

    static var telegramWindowRequest: TelegramWindowRequest? {
        guard let pending = pendingTelegramRequest, pending.request.isFresh(), pending.isPaired() else {
            pendingTelegramRequest = nil
            return nil
        }
        return pending.request
    }

    static func consumeTelegramWindowRequest(_ id: UUID) -> Bool {
        guard telegramWindowRequest?.id == id else { return false }
        cancelTelegramWindowRequest()
        return true
    }

    static func cancelTelegramWindowRequest() {
        pendingTelegramRequest = nil
        panel?.refreshTelegramRequest()
    }

    @MainActor static func toggle() {
        if ComputerUseSession.isRunning { ComputerUseSession.stop(); return }
        if WindowGuidePanel.shared.stop() { return }
        if let panel, panel.isVisible { panel.dismiss(); return }
        show()
    }

    static func show() {
        guard !AppLock.shared.isLocked else { return }
        let panel = self.panel ?? QuickPanel()
        self.panel = panel
        panel.present()
    }
}

/// Плавающая строка просьбы с ответом под ней. Не крадёт активную программу целиком:
/// после Esc или щелчка мимо фокус возвращается туда, где человек работал.
final class QuickPanel: NSPanel, NSTextFieldDelegate {
    private let field = NSTextField()
    private let computerButton = NSButton()
    private let guideButton = NSButton()
    private var guiding = false
    private let voiceButton = NSButton()
    private lazy var telegramButton = makePillButton("Поручение из Telegram", symbol: "paperplane",
                                                     style: .plain, target: self, action: #selector(reviewTelegramRequest))
    private var reviewingTelegram = false
    private var targetWindow: ComputerUseSession.Target?
    private var ownsComputerDictation = false
    private static let screenModeKey = "nora_quick_computer_use"

    private var usesComputer: Bool {
        get { UserDefaults.standard.bool(forKey: Self.screenModeKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.screenModeKey) }
    }
    private let answer = makeLabel("", font: Theme.text(14), color: Theme.textDim)
    private let hint = makeLabel("", font: Theme.text(11), color: Theme.textMuted)
    private var asked: String?
    private var previousApp: NSRunningApplication?
    private var answerHeight: NSLayoutConstraint?

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 640, height: 74),
                   styleMask: [.nonactivatingPanel, .titled, .fullSizeContentView], backing: .buffered, defer: false)
        isFloatingPanel = true
        level = .floating
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        standardWindowButton(.closeButton)?.isHidden = true
        standardWindowButton(.miniaturizeButton)?.isHidden = true
        standardWindowButton(.zoomButton)?.isHidden = true
        isMovableByWindowBackground = true
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        isReleasedWhenClosed = false
        appearance = NSAppearance(named: Theme.isLight ? .aqua : .darkAqua)

        let card = NSVisualEffectView()
        card.material = .hudWindow
        card.state = .active
        card.blendingMode = .behindWindow
        card.wantsLayer = true
        card.layer?.cornerRadius = 18
        card.layer?.masksToBounds = true

        let badge = makeSymbol("sparkles", size: 18, color: Theme.accent)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = Theme.text(22)
        field.textColor = Theme.text
        field.placeholderString = "Спросите Нору или попросите что-нибудь…"
        field.delegate = self
        field.target = self
        field.action = #selector(submit)
        field.translatesAutoresizingMaskIntoConstraints = false
        field.cell?.isScrollable = true
        field.cell?.wraps = false

        let top = NSStackView.horizontal(spacing: 12)
        top.alignment = .centerY
        top.addArrangedSubview(badge)
        top.addArrangedSubview(field)
        for (button, icon, name, action) in [
            (guideButton, "scope", "Покажи где · локальная подсветка без нажатий", #selector(toggleGuide)),
            (computerButton, "cursorarrow.rays", "Управление окном", #selector(toggleComputer)),
            (voiceButton, "mic", "Продиктовать запрос", #selector(toggleComputerVoice)),
        ] {
            button.image = NSImage(systemSymbolName: icon, accessibilityDescription: name)
            button.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 16, weight: .medium)
            button.isBordered = false
            button.target = self
            button.action = action
            button.widthAnchor.constraint(equalToConstant: 44).isActive = true
            button.heightAnchor.constraint(equalToConstant: 44).isActive = true
            button.toolTip = name
            button.setAccessibilityLabel(name)
            top.addArrangedSubview(button)
        }

        answer.maximumNumberOfLines = 0
        answer.lineBreakMode = .byWordWrapping
        answer.isSelectable = true
        answer.isHidden = true
        answer.setContentCompressionResistancePriority(.required, for: .vertical)
        hint.stringValue = "↩ — спросить · Esc — закрыть"

        let column = NSStackView.vertical(spacing: 10, alignment: .leading)
        column.translatesAutoresizingMaskIntoConstraints = false
        column.edgeInsets = NSEdgeInsets(top: 18, left: 20, bottom: 14, right: 20)
        column.addArrangedSubview(top)
        column.addArrangedSubview(answer)
        column.addArrangedSubview(hint)
        telegramButton.isHidden = true
        column.addArrangedSubview(telegramButton)
        card.addSubview(column)
        column.pin(to: card)
        NSLayoutConstraint.activate([
            top.widthAnchor.constraint(equalTo: column.widthAnchor, constant: -40),
            answer.widthAnchor.constraint(equalTo: top.widthAnchor),
            column.widthAnchor.constraint(equalToConstant: 640),
        ])
        contentView = card

        Monitor.shared.subscribe { [weak self] monitor in
            guard let self, self.isVisible else { return }
            if self.ownsComputerDictation && !monitor.isComposerDictating {
                self.ownsComputerDictation = false
                self.updateComputerButtons()
                self.hint.stringValue = monitor.voiceStatus
                self.layoutToFit()
            }
            self.refreshAnswer(monitor)
        }
    }

    override var canBecomeKey: Bool { true }

    func present() {
        let foreground = NSWorkspace.shared.frontmostApplication
        targetWindow = ComputerUseSession.target(for: foreground)
        previousApp = NSApp.isActive ? nil : foreground
        field.stringValue = ""
        asked = nil
        answer.stringValue = ""
        answer.isHidden = true
        updateComputerButtons()
        refreshTelegramRequest()
        layoutToFit()
        // Посередине экрана с курсором, чуть выше центра — как Spotlight.
        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
        if let visible = screen?.visibleFrame {
            setFrameTopLeftPoint(NSPoint(x: visible.midX - frame.width / 2, y: visible.minY + visible.height * 0.72))
        }
        alphaValue = 0
        makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        makeFirstResponder(field)
        NSAnimationContext.runAnimationGroup { $0.duration = 0.14; animator().alphaValue = 1 }
        if !guiding, usesComputer, targetWindow != nil, QuickNora.telegramWindowRequest == nil { toggleComputerVoice() }
    }

    func dismiss(_ completion: (() -> Void)? = nil) {
        if ownsComputerDictation {
            ownsComputerDictation = false
            Monitor.shared.cancelComposerDictation()
        }
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.12; animator().alphaValue = 0 }) { [weak self] in
            self?.orderOut(nil)
            // Вернуть фокус программе, из которой вызвали Нору.
            if let app = self?.previousApp, app != NSRunningApplication.current { app.activate() }
            self?.previousApp = nil
            completion?()
        }
    }

    override func resignKey() {
        super.resignKey()
        // Щелчок мимо — строка прячется, если человек ничего не ждёт.
        if asked == nil, isVisible, !reviewingTelegram { dismiss() }
    }

    override func cancelOperation(_ sender: Any?) { dismiss() }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(NSResponder.cancelOperation(_:)) { dismiss(); return true }
        return false
    }

    private func updateComputerButtons() {
        guideButton.contentTintColor = guiding ? Theme.accent : Theme.textDim
        guideButton.setAccessibilityLabel(guiding ? "Выйти из подсветки" : "Покажи где")
        computerButton.contentTintColor = !guiding && usesComputer ? Theme.accent : Theme.textDim
        computerButton.setAccessibilityLabel(usesComputer ? "Выключить управление окном" : "Включить управление окном")
        voiceButton.image = NSImage(systemSymbolName: ownsComputerDictation ? "stop.fill" : "mic", accessibilityDescription: nil)
        voiceButton.contentTintColor = ownsComputerDictation ? Theme.accent : Theme.textDim
        voiceButton.setAccessibilityLabel(ownsComputerDictation ? "Закончить диктовку" : "Продиктовать запрос")
        field.placeholderString = usesComputer ? "Что сделать в этом окне?" : "Спросите Нору или попросите что-нибудь…"
        let shortcut = QuickNora.shortcut?.title ?? "Esc"
        hint.stringValue = usesComputer ? "Снимок окна будет передан выбранной модели. \(shortcut) — остановить." : "Попробуйте «Покажи, где кнопка Поиск» · Esc — закрыть"
        if guiding {
            field.placeholderString = "Какую кнопку или поле подсветить?"
            hint.stringValue = "Поиск на Mac по названиям элементов · Без кликов и отправки снимка"
        }
    }

    func refreshTelegramRequest() {
        telegramButton.isHidden = QuickNora.telegramWindowRequest == nil
        if isVisible { layoutToFit() }
    }

    @objc private func reviewTelegramRequest() {
        guard !reviewingTelegram, let request = QuickNora.telegramWindowRequest else {
            refreshTelegramRequest()
            return
        }
        guard let targetWindow else {
            hint.stringValue = "Откройте нужное окно и снова вызовите Нору."
            return
        }
        let provider = AIProviders.current
        guard AIProviders.isReady(provider) else {
            hint.stringValue = "Подключите модель в настройках ИИ."
            return
        }
        if ownsComputerDictation {
            ownsComputerDictation = false
            Monitor.shared.cancelComposerDictation()
            updateComputerButtons()
        }
        let alert = NSAlert()
        alert.messageText = "Выполнить поручение из Telegram?"
        alert.informativeText = """
        Окно: \(targetWindow.name)
        Модель: \(provider.title)

        \(request.text)

        Модель получит снимки выбранного окна. Ответ появится на Mac.
        """
        alert.addButton(withTitle: "Отмена")
        alert.addButton(withTitle: "Разрешить один запуск")
        reviewingTelegram = true
        let accepted = alert.runModal() == .alertSecondButtonReturn
        reviewingTelegram = false
        guard accepted, !AppLock.shared.isLocked else { return }
        guard QuickNora.telegramWindowRequest?.id == request.id else {
            hint.stringValue = "Поручение отменено или истекло."
            refreshTelegramRequest()
            return
        }
        if let issue = ComputerUseSession.permissionMessage() {
            hint.stringValue = issue
            return
        }
        let providerID = provider.id
        dismiss {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                guard AIProviders.current.id == providerID,
                      QuickNora.consumeTelegramWindowRequest(request.id) else { return }
                ComputerUseSession.run(request.text, on: targetWindow)
            }
        }
    }

    @objc private func toggleGuide() {
        guiding.toggle()
        if guiding { usesComputer = false }
        updateComputerButtons()
        makeFirstResponder(field)
        layoutToFit()
    }

    @objc private func toggleComputer() {
        guiding = false
        usesComputer.toggle()
        updateComputerButtons()
        layoutToFit()
    }

    @objc private func toggleComputerVoice() {
        let monitor = Monitor.shared
        if ownsComputerDictation {
            monitor.stopComposerDictation()
            return
        }
        ownsComputerDictation = true
        let issue = monitor.startComposerDictation { [weak self] transcript in
            guard let self, self.ownsComputerDictation, self.isVisible else { return }
            self.ownsComputerDictation = false
            self.field.stringValue = transcript
            self.updateComputerButtons()
            if self.usesComputer || self.guiding || WindowGuide.request(transcript) != nil { self.submit() }
        }
        if !issue.isEmpty { ownsComputerDictation = false }
        updateComputerButtons()
        if !issue.isEmpty { hint.stringValue = issue }
        layoutToFit()
    }

    @objc private func submit() {
        guard !AppLock.shared.isLocked else { return }
        let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let command = text.lowercased().trimmingCharacters(in: .punctuationCharacters)
        if !guiding && ["объясни что на экране", "объясни, что на экране", "объясни это окно", "распознай текст"].contains(command) {
            let region = command == "распознай текст"
            guard region || targetWindow != nil else { hint.stringValue = "Вызовите Нору поверх нужного окна."; return }
            let target = targetWindow
            dismiss {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                    if region { CapturePanel.shared.capture(); return }
                    guard let target, NSWorkspace.shared.frontmostApplication?.processIdentifier == target.pid,
                          ComputerUseSession(target: target).currentBounds() != nil else { return }
                    CapturePanel.shared.capture(window: target.window)
                }
            }
            return
        }
        if let name = WindowGuide.request(text, explicit: guiding) {
            guard !name.isEmpty else { hint.stringValue = "Уточните название, например «Сохранить»."; return }
            guard let targetWindow else { hint.stringValue = "Вызовите Нору поверх нужного окна."; return }
            guard AXIsProcessTrusted() || targetWindow.pid == ProcessInfo.processInfo.processIdentifier else {
                hint.stringValue = "Для подсветки разрешите Норе универсальный доступ в настройках macOS."
                return
            }
            dismiss {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
                    WindowGuidePanel.shared.start(name, target: targetWindow)
                }
            }
            return
        }
        if usesComputer {
            guard let targetWindow else {
                hint.stringValue = "Откройте нужное окно и снова вызовите Нору."
                return
            }
            if let issue = ComputerUseSession.permissionMessage() {
                hint.stringValue = issue
                return
            }
            guard AIProviders.ready else {
                hint.stringValue = "Подключите модель в настройках ИИ."
                return
            }
            dismiss {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { ComputerUseSession.run(text, on: targetWindow) }
            }
            return
        }
        asked = text
        field.stringValue = ""
        field.placeholderString = text
        answer.stringValue = "Нора думает…"
        answer.textColor = Theme.textMuted
        answer.isHidden = false
        hint.stringValue = "↩ — спросить ещё · Esc — закрыть"
        layoutToFit()
        let monitor = Monitor.shared
        if !monitor.handleTypedLocalCommand(text) { monitor.handleTranscript(text) }
        refreshAnswer(monitor)
    }

    private func refreshAnswer(_ monitor: Monitor) {
        guard let asked, isVisible,
              let exchange = monitor.voiceHistory.last(where: { $0.said == asked }) else { return }
        let reply = exchange.reply.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !reply.isEmpty, reply != answer.stringValue else { return }
        answer.stringValue = reply
        answer.textColor = exchange.pending ? Theme.textMuted : Theme.text
        layoutToFit()
    }

    /// Высота окна по ответу: длинный ответ раздвигает строку вниз, верх стоит на месте.
    private func layoutToFit() {
        guard let content = contentView else { return }
        content.layoutSubtreeIfNeeded()
        let height = min(max(content.fittingSize.height, 74), 520)
        let top = frame.maxY
        setFrame(NSRect(x: frame.minX, y: top - height, width: 640, height: height), display: true, animate: false)
    }
}
