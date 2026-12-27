import AppKit

final class PetChatPanel: NSPanel {
    static let shared = PetChatPanel()

    private let scroll = NSScrollView()
    private let messages = NSStackView.vertical(spacing: 10, alignment: .leading)
    private let field = GrowingTextInput(placeholder: "Сообщение Норе…")
    private let filesRow = NSStackView.horizontal(spacing: 5)
    private lazy var filesStrip = ChatAttachmentInput.strip(for: filesRow)
    private let attachButton = NSButton()
    private let modelButton = NSButton()
    private let effortButton = NSButton()
    private let historyButton = NSButton()
    private let emptyState = NSStackView.vertical(spacing: 6, alignment: .centerX)
    private let emptyTitle = makeLabel("Чем помочь?", font: Theme.text(20, .semibold), align: .center)
    private let emptyHint = makeLabel("Напишите, продиктуйте или добавьте файл.", font: Theme.text(12), align: .center)
    private var attachments: [URL] = []
    private var managedFiles: Set<URL> = []
    private var selectedProvider: AIProvider?
    private var effort: AITextStream.Effort = .automatic
    private let status = makeLabel("", font: Theme.text(11), color: Theme.textDim)
    private let name = makeLabel("Нора", font: Theme.text(15, .semibold), color: Theme.text)
    private let closeButton = NSButton()
    private let micButton = NSButton()
    private let sendButton = NSButton()
    private let emblem = NSImageView()
    private var revision: Int?
    private var arrivalFrame = NSRect.zero
    private var onDismiss: (() -> Void)?
    private var isDismissing = false
    private var ownsDictation = false
    private var dictation = ComposerDictation()
    private var notice = ""

    private init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 364, height: 492),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        title = "Чат с Норой"
        isFloatingPanel = true
        level = .floating
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        contentView = makeContent()
        Monitor.shared.subscribe { [weak self] monitor in self?.refresh(monitor) }
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    private func makeContent() -> NSView {
        let root = ChatAttachmentDropView()
        root.onAttachments = { [weak self] urls, imported in self?.addAttachments(urls, imported: imported) ?? false }
        root.onTargeted = { [weak root] active in root?.layer?.borderColor = (active ? Theme.accent : Theme.stroke).cgColor }
        root.wantsLayer = true
        root.layer?.cornerRadius = 23
        root.layer?.cornerCurve = .continuous
        root.layer?.borderWidth = 0.75
        root.layer?.masksToBounds = true

        styleButton(closeButton, symbol: "xmark", label: "Закрыть мини-чат", action: #selector(dismiss))
        styleButton(micButton, symbol: "mic", label: "Диктовать сообщение", action: #selector(toggleDictation))
        styleButton(attachButton, symbol: "paperclip", label: "Прикрепить файлы", action: #selector(chooseFiles))
        styleButton(historyButton, symbol: "clock.arrow.circlepath", label: "История чатов в Норе", action: #selector(openHistory))
        styleMenuButton(modelButton, symbol: "cpu", label: "Модель ИИ", action: #selector(showModels(_:)))
        styleMenuButton(effortButton, symbol: "bolt", label: "Глубина рассуждения", action: #selector(showEffort(_:)))
        styleButton(sendButton, symbol: "arrow.up", label: "Отправить сообщение", action: #selector(send))
        emblem.image = NSImage(systemSymbolName: "waveform", accessibilityDescription: nil)
        emblem.imageScaling = .scaleProportionallyUpOrDown
        emblem.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 15, weight: .medium)
        emblem.setAccessibilityElement(false)
        emblem.wantsLayer = true
        emblem.layer?.cornerRadius = 9
        emblem.widthAnchor.constraint(equalToConstant: 38).isActive = true
        emblem.heightAnchor.constraint(equalToConstant: 38).isActive = true
        let header = NSStackView.horizontal(spacing: 9)
        header.alignment = .centerY
        name.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let heading = NSStackView.vertical(spacing: 1, alignment: .leading)
        heading.addArrangedSubview(name)
        let titleSpacer = NSView()
        [emblem, heading, titleSpacer, historyButton, closeButton].forEach(header.addArrangedSubview)
        let chrome = DesignSystem.glassPanel(radius: 17, interactive: true, content: header, role: .toolbar)
        header.edgeInsets = NSEdgeInsets(top: 4, left: 7, bottom: 4, right: 4)

        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.setAccessibilityLabel("Переписка с Норой")
        let document = PetChatDocument()
        document.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = document
        messages.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(messages)
        messages.pin(to: document, insets: NSEdgeInsets(top: 15, left: 15, bottom: 12, right: 15))

        field.editor.font = Theme.text(13)
        field.onChange = { [weak self] in
            guard let self else { return }
            self.dictation.reset()
            self.notice = ""
            self.refresh(Monitor.shared)
        }
        field.onSubmit = { [weak self] in self?.send() }
        field.onCancel = { [weak self] in self?.dismiss(); return true }
        field.editor.onPasteAttachments = { [weak self] board in
            guard let self, ChatAttachmentInput.canRead(board) else { return false }
            let attached = ChatAttachmentInput.read(board) { self.addAttachments($0, imported: $1) }
            if !attached, self.attachments.count < ChatAttachmentInput.maximum {
                self.notice = "Не удалось вставить вложение."
                self.refresh(Monitor.shared)
            }
            return true
        }
        let tools = NSStackView.horizontal(spacing: 4)
        tools.alignment = .centerY
        [attachButton, modelButton, effortButton, NSView(), micButton, sendButton].forEach(tools.addArrangedSubview)
        let input = NSStackView.vertical(spacing: 4, alignment: .leading)
        input.edgeInsets = NSEdgeInsets(top: 8, left: 8, bottom: 5, right: 5)
        [filesStrip, field, tools].forEach(input.addArrangedSubview)
        for view in [filesStrip, field, tools] {
            view.widthAnchor.constraint(equalTo: input.widthAnchor, constant: -13).isActive = true
        }
        filesStrip.heightAnchor.constraint(equalToConstant: 27).isActive = true
        filesStrip.isHidden = true
        let composer = DesignSystem.glassPanel(radius: 18, interactive: true, content: input, role: .composer)

        let greetingIcon = makeSymbol("sparkles", size: 23, color: Theme.accent)
        greetingIcon.setAccessibilityElement(false)
        [greetingIcon, emptyTitle, emptyHint].forEach(emptyState.addArrangedSubview)
        emptyState.setCustomSpacing(11, after: greetingIcon)
        emptyState.translatesAutoresizingMaskIntoConstraints = false
        status.maximumNumberOfLines = 0
        status.isHidden = true

        let footer = NSStackView.vertical(spacing: 6, alignment: .leading)
        [status, composer].forEach(footer.addArrangedSubview)
        [chrome, scroll, emptyState, footer].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview($0)
        }
        NSLayoutConstraint.activate([
            chrome.topAnchor.constraint(equalTo: root.topAnchor, constant: 12),
            chrome.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 12),
            chrome.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -12),
            scroll.topAnchor.constraint(equalTo: chrome.bottomAnchor, constant: 5),
            emptyState.centerXAnchor.constraint(equalTo: scroll.centerXAnchor),
            emptyState.centerYAnchor.constraint(equalTo: scroll.centerYAnchor),
            scroll.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -4),
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            footer.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 12),
            footer.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -12),
            footer.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -12),
            composer.widthAnchor.constraint(equalTo: footer.widthAnchor),
            status.widthAnchor.constraint(equalTo: footer.widthAnchor),
        ])
        return root
    }

    private func styleButton(_ button: NSButton, symbol: String, label: String, action: Selector) {
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        button.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
        button.wantsLayer = true
        button.layer?.cornerRadius = 10
        button.layer?.cornerCurve = .continuous
        button.isBordered = false
        button.target = self
        button.action = action
        button.toolTip = label
        button.setAccessibilityLabel(label)
        button.widthAnchor.constraint(equalToConstant: 32).isActive = true
        button.heightAnchor.constraint(equalToConstant: 32).isActive = true
    }

    private func styleMenuButton(_ button: NSButton, symbol: String, label: String, action: Selector) {
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        button.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 10, weight: .medium)
        button.imagePosition = .imageLeading
        button.imageHugsTitle = true
        button.font = Theme.text(11, .medium)
        button.isBordered = false
        button.target = self
        button.action = action
        button.toolTip = label
        button.cell?.lineBreakMode = .byTruncatingTail
        button.widthAnchor.constraint(lessThanOrEqualToConstant: 111).isActive = true
        button.heightAnchor.constraint(equalToConstant: 30).isActive = true
        button.wantsLayer = true
        button.layer?.cornerRadius = 9
        button.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    }

    private var provider: AIProvider { selectedProvider ?? AIProviders.current }

    @objc private func showModels(_ sender: NSButton) {
        let menu = NSMenu()
        for (index, option) in AIProviders.saved.enumerated() {
            let item = NSMenuItem(title: option.title, action: #selector(pickModel(_:)), keyEquivalent: "")
            item.tag = index
            item.target = self
            item.state = option == provider ? .on : .off
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let settings = NSMenuItem(title: "Настроить модели…", action: #selector(showModelSettings), keyEquivalent: "")
        settings.target = self
        menu.addItem(settings)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
    }

    @objc private func pickModel(_ sender: NSMenuItem) {
        let models = AIProviders.saved
        guard models.indices.contains(sender.tag) else { return }
        selectedProvider = models[sender.tag]
        notice = ""
        refresh(Monitor.shared)
    }

    @objc private func showModelSettings() {
        AIProviders.showSettings { [weak self] in
            self?.selectedProvider = nil
            self?.refresh(Monitor.shared)
        }
    }

    @objc private func showEffort(_ sender: NSButton) {
        let menu = NSMenu()
        for (index, option) in AITextStream.Effort.allCases.enumerated() {
            let item = NSMenuItem(title: option.title, action: #selector(pickEffort(_:)), keyEquivalent: "")
            item.tag = index
            item.target = self
            item.state = option == effort ? .on : .off
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
    }

    @objc private func pickEffort(_ sender: NSMenuItem) {
        effort = AITextStream.Effort.allCases[sender.tag]
        refresh(Monitor.shared)
    }

    @objc private func openHistory() {
        dismiss()
        NotificationCenter.default.post(name: .noraOpenAssistant, object: nil)
    }

    @objc private func chooseFiles() {
        let picker = NSOpenPanel()
        picker.allowsMultipleSelection = true
        picker.canChooseDirectories = false
        picker.prompt = "Прикрепить"
        picker.beginSheetModal(for: self) { [weak self] response in
            if response == .OK { _ = self?.addAttachments(picker.urls, imported: nil) }
        }
    }

    private func addAttachments(_ urls: [URL], imported: URL?) -> Bool {
        let newFiles = urls.reduce(into: [URL]()) { files, url in
            if !attachments.contains(url), !files.contains(url) { files.append(url) }
        }
        let available = ChatAttachmentInput.maximum - attachments.count
        if newFiles.count > available { notice = "Можно прикрепить до 10 файлов." }
        let accepted = newFiles.prefix(available)
        attachments += accepted
        if let imported, accepted.contains(imported) { managedFiles.insert(imported) }
        updateFiles()
        refresh(Monitor.shared)
        return !accepted.isEmpty
    }

    @objc private func removeFile(_ sender: NSButton) {
        guard attachments.indices.contains(sender.tag) else { return }
        let url = attachments.remove(at: sender.tag)
        if managedFiles.remove(url) != nil { ChatAttachmentInput.removeManaged(url) }
        notice = ""
        updateFiles()
        refresh(Monitor.shared)
    }

    private func updateFiles() {
        filesRow.arrangedSubviews.forEach { $0.removeFromSuperview() }
        filesStrip.isHidden = attachments.isEmpty
        for (index, url) in attachments.enumerated() {
            let file = ChatAttachment(url: url)
            let button = makePillButton(file.name, symbol: "xmark", height: 24, target: self, action: #selector(removeFile(_:)))
            button.tag = index
            button.cell?.lineBreakMode = .byTruncatingMiddle
            button.widthAnchor.constraint(lessThanOrEqualToConstant: 170).isActive = true
            button.toolTip = "Убрать «\(file.name)»"
            button.setAccessibilityLabel(button.toolTip)
            filesRow.addArrangedSubview(button)
        }
        if !attachments.isEmpty { filesRow.addArrangedSubview(NSView()) }
    }

    func show(from avatar: NSRect, on screen: NSScreen?, onDismiss: @escaping () -> Void) {
        guard !isVisible, !isDismissing else { return }
        self.onDismiss = onDismiss
        notice = ""
        arrivalFrame = avatar
        appearance = NSAppearance(named: Theme.isLight ? .aqua : .darkAqua)
        let base = DesignSystem.canvas.resolve(Theme.isLight)
        contentView?.layer?.backgroundColor = base.withAlphaComponent(Glass.prefersSolid ? 1 : 0.96).cgColor
        contentView?.layer?.borderColor = Theme.stroke.cgColor
        emblem.image = PetAccessory.shared.selectedImage ?? NSImage(systemSymbolName: "waveform", accessibilityDescription: nil)
        emblem.layer?.backgroundColor = Theme.cardStrong.withAlphaComponent(0.7).cgColor
        emblem.contentTintColor = Theme.accent
        field.editor.textColor = Theme.text
        field.editor.insertionPointColor = Theme.accent
        emptyTitle.textColor = Theme.text
        emptyHint.textColor = Theme.textDim
        attachButton.contentTintColor = Theme.textDim
        historyButton.contentTintColor = Theme.textDim
        name.textColor = Theme.text
        status.textColor = Theme.textDim
        closeButton.contentTintColor = Theme.textDim
        if let bounds = (screen ?? NSScreen.main)?.visibleFrame.insetBy(dx: 12, dy: 12) {
            let size = NSSize(width: min(364, bounds.width), height: min(492, bounds.height))
            let x = min(max(avatar.midX - size.width / 2, bounds.minX), bounds.maxX - size.width)
            let y = min(max(avatar.minY, bounds.minY), bounds.maxY - size.height)
            setFrame(NSRect(origin: NSPoint(x: x, y: y), size: size), display: false)
        }
        revision = nil
        alphaValue = Motion.off ? 1 : 0
        makeKeyAndOrderFront(nil)
        makeFirstResponder(field.editor)
        refresh(Monitor.shared, scrollToLatest: true)
        if !Motion.off { transition(opening: true) {} }
    }

    private func transition(opening: Bool, completion: @escaping () -> Void) {
        let duration = opening ? 0.25 : 0.18
        let scale = 0.48
        let collapsed = CGAffineTransform(translationX: arrivalFrame.midX - frame.midX,
                                          y: arrivalFrame.midY - frame.midY).scaledBy(x: scale, y: scale)
        let animation = CABasicAnimation(keyPath: "transform")
        let current = contentView?.layer?.presentation()?.transform ?? CATransform3DIdentity
        animation.fromValue = NSValue(caTransform3D: opening ? CATransform3DMakeAffineTransform(collapsed) : current)
        animation.toValue = NSValue(caTransform3D: CATransform3DMakeAffineTransform(opening ? .identity : collapsed))
        animation.timingFunction = CAMediaTimingFunction(name: opening ? .easeOut : .easeIn)
        animation.duration = duration
        animation.fillMode = .forwards
        animation.isRemovedOnCompletion = opening
        contentView?.layer?.add(animation, forKey: "petChatTransition")
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = duration
            animator().alphaValue = opening ? 1 : 0
        }, completionHandler: completion)
    }

    @objc func dismiss() {
        guard isVisible, !isDismissing else { return }
        isDismissing = true
        if ownsDictation {
            Monitor.shared.cancelComposerDictation()
            ownsDictation = false
        }
        let finish = { [weak self] in
            guard let self else { return }
            self.orderOut(nil)
            self.contentView?.layer?.removeAnimation(forKey: "petChatTransition")
            self.isDismissing = false
            let restore = self.onDismiss
            self.onDismiss = nil
            restore?()
        }
        if Motion.off { finish() } else { transition(opening: false, completion: finish) }
    }

    override func close() { dismiss() }
    override func cancelOperation(_ sender: Any?) { dismiss() }

    private var draft: String { field.stringValue }

    @objc private func toggleDictation() {
        let monitor = Monitor.shared
        if ownsDictation {
            monitor.stopComposerDictation()
        } else {
            notice = ""
            ownsDictation = true
            notice = monitor.startComposerDictation { [weak self] transcript in
                guard let self, self.ownsDictation else { return }
                let updated = self.dictation.apply(transcript, to: self.draft)
                self.field.stringValue = updated
                self.field.editor.selectedRange = NSRange(location: (updated as NSString).length, length: 0)
                self.ownsDictation = false
            }
            if !notice.isEmpty { ownsDictation = false }
        }
        refresh(monitor)
    }

    @objc private func send() {
        let monitor = Monitor.shared
        let message = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (!message.isEmpty || !attachments.isEmpty), !monitor.agentRunning, !ownsDictation else { return }
        if !attachments.isEmpty || !monitor.handleTypedLocalCommand(message) {
            guard AIProviders.isReady(provider) else {
                notice = "Подключите модель в разделе «Устройство»."
                refresh(monitor)
                return
            }
            monitor.startTextChat(message.isEmpty ? "Посмотри, что я прикрепил" : message,
                                  attachments: attachments.map(ChatAttachment.init), provider: provider, effort: effort)
        }
        field.stringValue = ""
        attachments.removeAll()
        managedFiles.removeAll()
        updateFiles()
        dictation.reset()
        notice = ""
        refresh(monitor, scrollToLatest: true)
    }

    private func refresh(_ monitor: Monitor, scrollToLatest: Bool = false) {
        guard isVisible, !isDismissing else { return }
        if ownsDictation, !monitor.isComposerDictating {
            ownsDictation = false
            notice = monitor.voiceStatus
        }
        let micLabel = ownsDictation ? "Закончить диктовку" : "Диктовать сообщение"
        micButton.isEnabled = !monitor.isFinalizingSpeech && (!monitor.isComposerDictating || ownsDictation && monitor.isListening)
        micButton.image = NSImage(systemSymbolName: ownsDictation ? "stop.fill" : "mic", accessibilityDescription: nil)
        micButton.toolTip = micLabel
        micButton.setAccessibilityLabel(micLabel)
        micButton.contentTintColor = ownsDictation ? Theme.accentInk : Theme.textDim
        micButton.layer?.backgroundColor = ownsDictation ? Theme.accent.cgColor : nil
        modelButton.title = provider.modelDisplayName
        modelButton.setAccessibilityLabel("Модель ИИ. \(provider.title)")
        modelButton.contentTintColor = Theme.text
        modelButton.layer?.backgroundColor = Theme.cardHover.cgColor
        effortButton.isEnabled = AITextStream.Effort.supports(provider)
        effortButton.title = effortButton.isEnabled ? effort.title : "Авто"
        effortButton.setAccessibilityLabel("Глубина рассуждения. \(effortButton.title)")
        effortButton.contentTintColor = effortButton.isEnabled ? Theme.text : Theme.textDim
        effortButton.layer?.backgroundColor = Theme.cardHover.cgColor
        let hasDraft = !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !attachments.isEmpty
        sendButton.isEnabled = hasDraft && !monitor.agentRunning && !ownsDictation
        sendButton.layer?.backgroundColor = (sendButton.isEnabled ? Theme.accent : Theme.cardHover).cgColor
        sendButton.contentTintColor = sendButton.isEnabled ? Theme.accentInk : Theme.textDim
        let line = ownsDictation ? (monitor.isFinalizingSpeech ? "Распознаю речь…" : monitor.isListening ? "Слушаю…" : "Подключаю микрофон…") : notice
        if status.stringValue != line { status.stringValue = line }
        status.isHidden = line.isEmpty

        guard let document = scroll.documentView else { return }
        if revision != monitor.voiceHistoryRevision {
            revision = monitor.voiceHistoryRevision
            let previousOffset = scroll.contentView.bounds.origin.y
            let followLatest = scroll.contentView.bounds.maxY >= document.bounds.maxY - 30
            messages.arrangedSubviews.forEach { $0.removeFromSuperview() }
            for exchange in monitor.voiceHistory.suffix(24) {
                let files = exchange.attachments.map { $0.lastPathComponent }
                let content = files.isEmpty ? exchange.said : ([exchange.said] + files.map { "↳ " + $0 }).joined(separator: "\n")
                append(content, outgoing: true)
                let reply = exchange.chatError ?? (exchange.reply.isEmpty && exchange.pending ? "Нора думает…" : exchange.reply)
                if !reply.isEmpty { append(reply, pending: exchange.pending) }
            }
            emptyState.isHidden = !messages.arrangedSubviews.isEmpty
            contentView?.layoutSubtreeIfNeeded()
            scrollTranscript(to: followLatest || scrollToLatest ? document.bounds.height : previousOffset)
        } else if scrollToLatest {
            scrollTranscript(to: document.bounds.height)
        }
    }

    private func scrollTranscript(to y: CGFloat) {
        let maximum = max(0, (scroll.documentView?.bounds.height ?? 0) - scroll.contentView.bounds.height)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: min(maximum, y)))
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    private func append(_ text: String, outgoing: Bool = false, pending: Bool = false) {
        let row = NSView()
        row.translatesAutoresizingMaskIntoConstraints = false
        let balloon = NSView()
        balloon.translatesAutoresizingMaskIntoConstraints = false
        balloon.wantsLayer = true
        balloon.layer?.cornerRadius = 14
        balloon.layer?.cornerCurve = .continuous
        balloon.layer?.backgroundColor = (outgoing ? Theme.accent.withAlphaComponent(0.17) : Theme.cardStrong).cgColor
        let label = makeLabel(text, font: Theme.text(13), color: pending ? Theme.textDim : Theme.text)
        label.maximumNumberOfLines = 0
        label.lineBreakMode = .byCharWrapping
        label.isSelectable = true
        label.setAccessibilityLabel((outgoing ? "Вы. " : "Нора. ") + text)
        let limit = max(60, frame.width - 92)
        let textBounds = (text as NSString).boundingRect(with: NSSize(width: limit, height: .greatestFiniteMagnitude),
                                                         options: [.usesLineFragmentOrigin, .usesFontLeading],
                                                         attributes: [.font: Theme.text(13)])
        let width = min(limit, max(24, ceil(textBounds.width) + 1))
        label.preferredMaxLayoutWidth = width
        balloon.addSubview(label)
        label.pin(to: balloon, insets: NSEdgeInsets(top: 8, left: 12, bottom: 8, right: 12))
        row.addSubview(balloon)
        messages.addArrangedSubview(row)
        NSLayoutConstraint.activate([
            row.widthAnchor.constraint(equalTo: messages.widthAnchor),
            balloon.topAnchor.constraint(equalTo: row.topAnchor),
            balloon.bottomAnchor.constraint(equalTo: row.bottomAnchor),
            outgoing ? balloon.trailingAnchor.constraint(equalTo: row.trailingAnchor)
                : balloon.leadingAnchor.constraint(equalTo: row.leadingAnchor),
            label.widthAnchor.constraint(equalToConstant: width),
        ])
    }
}

private final class PetChatDocument: NSView {
    override var isFlipped: Bool { true }
}
