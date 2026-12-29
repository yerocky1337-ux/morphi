import AppKit
import AVFoundation

// MARK: - Окно «Жесты»

/// Общение жестами: камера видит руки, знакомые жесты складываются во фразу,
/// 👍 — отправить Норе, 👎 — стереть слово. Жестам человек учит Нору сам —
/// словам языка жестов и буквам дактиля. Ответ Норы — крупным текстом.
final class GesturesWindow: NSWindowController, NSWindowDelegate, NSTextViewDelegate {

    private static var current: GesturesWindow?

    static func show() {
        if current == nil { current = GesturesWindow() }
        current?.showWindow(nil)
        current?.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        current?.startCamera()
    }

    private let camera = GestureCamera()
    private let recognizer = GestureRecognizer()
    private let cameraView = NSView()
    private let cameraMirror = CALayer()
    private var preview: AVCaptureVideoPreviewLayer?
    private let skeleton = CAShapeLayer()
    private let seeing = makeLabel("Покажите руку в кадре", font: Theme.text(14, .semibold), color: .white, align: .center)
    private let countdown = makeLabel("", font: Theme.rounded(64, .bold), color: .white, align: .center)
    /// Нет доступа к камере — кнопка, как в «Ассистенте»: спросить разрешение или открыть настройки.
    private lazy var allowCamera = makePillButton("Разрешить камеру", symbol: "video.fill", style: .accent, height: 34,
                                                  target: self, action: #selector(allowCameraTapped))
    private let phraseStatus = makeNote()
    private let phrase = NSTextView()
    private var phraseBuilder = GesturePhrase()
    private var recognitionPaused = false
    private var pauseButton: NSButton?
    private let answer = makeFlowLabel("Покажите жест, и слова появятся во фразе выше.", font: Theme.rounded(20, .semibold),
                                       color: PetBubbleView.speechColor)
    private let signsList = NSStackView.vertical(spacing: 4, alignment: .leading)
    private let catalogSearch = NSSearchField()
    private let catalogResults = NSStackView.vertical(spacing: 4, alignment: .leading)
    private var catalogMatches: [String] = []
    private let precision = NSSlider(value: 0.4, minValue: 0.2, maxValue: 0.7, target: nil, action: nil)

    /// Обучение: какое слово записываем и собранные образцы.
    private var teaching: String?
    private var teachingUntil: TimeInterval = 0
    private var teachingSamples: [[Double]] = []
    private var sentPhrase: String?
    /// Что показано внизу и как читаются жесты: «Мои жесты» и «Словарь» — фраза, «Команды» — сразу действие.
    private enum Tab: Int {
        case mine = 0, dictionary = 1, commands = 2, sentence = 3
        static let order: [Tab] = [.sentence, .mine, .dictionary, .commands]
    }
    private var tab: Tab {
        get {
            // Служебно: NORA_GESTURES_TAB=2 — снимок нужной вкладки, не трогая выбор человека.
            if let forced = ProcessInfo.processInfo.environment["NORA_GESTURES_TAB"].flatMap(Int.init) { return Tab(rawValue: forced) ?? .sentence }
            return (UserDefaults.standard.object(forKey: "nora_gestures_tab") as? Int).flatMap(Tab.init(rawValue:)) ?? .sentence
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "nora_gestures_tab") }
    }
    private let tabs = NSSegmentedControl(labels: ["Предложения", "Буквы", "Слова", "Команды"], trackingMode: .selectOne,
                                          target: nil, action: nil)
    private let precisionRow = NSStackView.horizontal(spacing: 8)
    private var answerTimer: Timer?

    private static var speaks: Bool {
        get { UserDefaults.standard.bool(forKey: "nora_gestures_speak") }
        set { UserDefaults.standard.set(newValue, forKey: "nora_gestures_speak") }
    }

    init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1020, height: 660),
                              styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.title = "Жесты"
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 900, height: 600)
        super.init(window: window)
        window.delegate = self
        window.center()
        build()
        phrase.string = UserDefaults.standard.string(forKey: "nora_gesture_draft") ?? ""
        phraseBuilder.sync(phrase.string)
        phrase.setSelectedRange(NSRange(location: (phrase.string as NSString).length, length: 0))
        saveDraft()
        camera.onHands = { [weak self] hands, mirroredFrame in self?.handle(hands, mirroredFrame: mirroredFrame) }
        reloadSigns()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    // MARK: Сборка

    private func build() {
        let background = NSVisualEffectView()
        background.material = .sidebar
        background.blendingMode = .behindWindow
        background.state = .active
        window?.contentView = background

        let split = NSStackView.horizontal(spacing: 18)
        split.alignment = .top
        split.edgeInsets = NSEdgeInsets(top: 44, left: 22, bottom: 20, right: 22)
        split.translatesAutoresizingMaskIntoConstraints = false
        background.addSubview(split)
        split.pin(to: background)

        // Камера со скелетом рук.
        cameraView.translatesAutoresizingMaskIntoConstraints = false
        cameraView.wantsLayer = true
        cameraView.layer?.cornerRadius = 18
        cameraView.layer?.masksToBounds = true
        cameraView.layer?.backgroundColor = NSColor(calibratedWhite: 0.08, alpha: 1).cgColor
        let previewLayer = AVCaptureVideoPreviewLayer(session: camera.session)
        previewLayer.videoGravity = .resizeAspectFill
        cameraMirror.setAffineTransform(CGAffineTransform(scaleX: -1, y: 1))
        cameraView.layer?.addSublayer(cameraMirror)
        cameraMirror.addSublayer(previewLayer)
        preview = previewLayer
        skeleton.strokeColor = PetBubbleView.speechColor.cgColor
        skeleton.fillColor = NSColor.white.cgColor
        skeleton.lineWidth = 3
        skeleton.lineCap = .round
        cameraMirror.addSublayer(skeleton)

        let chip = NSStackView.horizontal(spacing: 0)
        chip.wantsLayer = true
        chip.layer?.cornerRadius = 12
        chip.layer?.backgroundColor = NSColor(calibratedWhite: 0, alpha: 0.55).cgColor
        chip.edgeInsets = NSEdgeInsets(top: 8, left: 14, bottom: 8, right: 14)
        chip.translatesAutoresizingMaskIntoConstraints = false
        chip.addArrangedSubview(seeing)
        cameraView.addSubview(chip)
        countdown.translatesAutoresizingMaskIntoConstraints = false
        cameraView.addSubview(countdown)
        allowCamera.isHidden = true
        cameraView.addSubview(allowCamera)
        allowCamera.centerXAnchor.constraint(equalTo: cameraView.centerXAnchor).isActive = true
        allowCamera.centerYAnchor.constraint(equalTo: cameraView.centerYAnchor).isActive = true
        NSLayoutConstraint.activate([
            cameraView.widthAnchor.constraint(greaterThanOrEqualToConstant: 420),
            cameraView.heightAnchor.constraint(equalTo: cameraView.widthAnchor, multiplier: 0.75),
            chip.centerXAnchor.constraint(equalTo: cameraView.centerXAnchor),
            chip.bottomAnchor.constraint(equalTo: cameraView.bottomAnchor, constant: -14),
            countdown.centerXAnchor.constraint(equalTo: cameraView.centerXAnchor),
            countdown.centerYAnchor.constraint(equalTo: cameraView.centerYAnchor),
        ])
        split.addArrangedSubview(cameraView)
        cameraView.setContentHuggingPriority(.defaultLow, for: .horizontal)

        // Правая колонка: фраза, ответ, мои жесты.
        let column = NSStackView.vertical(spacing: 10, alignment: .leading)
        let (rightScroll, _) = makePanelScroll(column, insets: NSEdgeInsetsZero)
        rightScroll.translatesAutoresizingMaskIntoConstraints = false
        split.addArrangedSubview(rightScroll)
        rightScroll.widthAnchor.constraint(equalToConstant: 360).isActive = true
        rightScroll.heightAnchor.constraint(equalTo: split.heightAnchor, constant: -64).isActive = true

        column.addArrangedSubview(makeLabel("Общение жестами", font: Theme.rounded(24, .bold)))
        let language = NSPopUpButton()
        language.addItems(withTitles: ["РЖЯ · свои образцы", "ASL · пока недоступен"])
        language.item(at: 1)?.isEnabled = false
        language.selectItem(at: 0)
        language.toolTip = "Встроенной модели перевода РЖЯ пока нет. Обучите нужные жесты сами."
        column.addArrangedSubview(language)
        let guide = makeFlowLabel("В «Предложениях» слова и буквы складываются в общий текст. Его можно исправить, сохранить в заметки или отправить кнопкой. Для повторения знака уберите руки из кадра.",
                                  font: Theme.text(11.5), color: Theme.textMuted, lines: 3)
        column.addArrangedSubview(guide)
        guide.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        let pause = makePillButton("Пауза распознавания", symbol: "pause.fill", height: 28,
                                   target: self, action: #selector(toggleRecognition))
        pauseButton = pause
        column.addArrangedSubview(pause)
        column.addArrangedSubview(makeCapsLabel("Текст", size: 10.5))
        phrase.font = Theme.text(17)
        phrase.textColor = Theme.text
        phrase.drawsBackground = true
        phrase.backgroundColor = Theme.cardStrong
        phrase.isRichText = false
        phrase.isEditable = true
        phrase.allowsUndo = true
        phrase.delegate = self
        phrase.setAccessibilityLabel("Предложение из жестов")
        phrase.isVerticallyResizable = true
        phrase.isHorizontallyResizable = false
        phrase.autoresizingMask = [.width]
        phrase.minSize = NSSize(width: 0, height: 110)
        phrase.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        phrase.textContainerInset = NSSize(width: 8, height: 8)
        let textScroll = NSScrollView()
        textScroll.hasVerticalScroller = true
        textScroll.borderType = .bezelBorder
        textScroll.documentView = phrase
        textScroll.translatesAutoresizingMaskIntoConstraints = false
        phrase.textContainer?.widthTracksTextView = true
        column.addArrangedSubview(textScroll)
        textScroll.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        textScroll.heightAnchor.constraint(equalToConstant: 110).isActive = true
        let editing = NSStackView.horizontal(spacing: 6)
        editing.addArrangedSubview(makePillButton("Пробел", height: 28, target: self, action: #selector(insertSpace)))
        editing.addArrangedSubview(makePillButton(".", height: 28, target: self, action: #selector(insertPeriod)))
        editing.addArrangedSubview(makePillButton(",", height: 28, target: self, action: #selector(insertComma)))
        editing.addArrangedSubview(makePillButton("?", height: 28, target: self, action: #selector(insertQuestion)))
        editing.addArrangedSubview(makePillButton("↶", height: 28, target: self, action: #selector(undoPhrase)))
        column.addArrangedSubview(editing)
        let textActions = NSStackView.horizontal(spacing: 6)
        textActions.addArrangedSubview(makePillButton("Удалить слово", height: 28, target: self, action: #selector(deleteWord)))
        textActions.addArrangedSubview(makePillButton("В заметки", symbol: "note.text", height: 28, target: self, action: #selector(savePhraseAsNote)))
        column.addArrangedSubview(textActions)
        column.addArrangedSubview(phraseStatus)
        phraseStatus.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        let actions = NSStackView.horizontal(spacing: 6)
        actions.addArrangedSubview(makePillButton("Отправить", symbol: "paperplane.fill", style: .accent, height: 30,
                                                 target: self, action: #selector(send)))
        actions.addArrangedSubview(makePillButton("Копировать", height: 30, target: self, action: #selector(copyPhrase)))
        actions.addArrangedSubview(makePillButton("Очистить", height: 30, target: self, action: #selector(clearPhrase)))
        column.addArrangedSubview(actions)
        column.setCustomSpacing(16, after: actions)

        column.addArrangedSubview(makeCapsLabel("Нора отвечает", size: 10.5))
        let answerBox = NSStackView.vertical(spacing: 0, alignment: .leading)
        answerBox.wantsLayer = true
        answerBox.layer?.cornerRadius = 14
        answerBox.layer?.backgroundColor = NSColor(srgbRed: 0.11, green: 0.09, blue: 0.16, alpha: 0.85).cgColor
        answerBox.edgeInsets = NSEdgeInsets(top: 14, left: 16, bottom: 14, right: 16)
        answerBox.addArrangedSubview(answer)
        answer.widthAnchor.constraint(equalTo: answerBox.widthAnchor, constant: -32).isActive = true
        column.addArrangedSubview(answerBox)
        answerBox.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        let speak = ToggleRow(title: "Отвечать ещё и голосом", symbol: "speaker.wave.2", isOn: Self.speaks) { on in
            GesturesWindow.speaks = on
            Monitor.shared.quietReplies = !on
        }
        column.addArrangedSubview(speak)
        speak.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        column.setCustomSpacing(16, after: speak)

        let signsHead = NSStackView.horizontal(spacing: 8)
        signsHead.alignment = .centerY
        tabs.selectedSegment = Tab.order.firstIndex(of: tab) ?? 0
        tabs.target = self
        tabs.action = #selector(tabChanged)
        tabs.segmentStyle = .rounded
        signsHead.addArrangedSubview(tabs)
        signsHead.addArrangedSubview(NSView())
        let teach = makePillButton("Научить…", symbol: "hand.raised.fill", height: 28, target: self, action: #selector(teach))
        teach.toolTip = "Научить Нору своему жесту: слову, букве или команде"
        column.addArrangedSubview(signsHead)
        column.addArrangedSubview(teach)
        signsHead.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        precisionRow.alignment = .centerY
        precisionRow.addArrangedSubview(makeLabel("Строже", font: Theme.text(11), color: Theme.textMuted))
        precision.translatesAutoresizingMaskIntoConstraints = false
        precision.doubleValue = UserDefaults.standard.object(forKey: "nora_gestures_threshold") as? Double ?? 0.4
        precision.target = self
        precision.action = #selector(precisionChanged)
        precision.toolTip = "Насколько похожим должен быть жест на выученный"
        precisionRow.addArrangedSubview(precision)
        precisionRow.addArrangedSubview(makeLabel("Мягче", font: Theme.text(11), color: Theme.textMuted))
        column.addArrangedSubview(precisionRow)
        precision.widthAnchor.constraint(equalToConstant: 220).isActive = true

        let (scroll, _) = makePanelScroll(signsList, insets: NSEdgeInsets(top: 2, left: 0, bottom: 4, right: 0))
        column.addArrangedSubview(scroll)
        scroll.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 90).isActive = true
        scroll.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .vertical)

        let hint = makeFlowLabel("В режиме «Команды» жест может сразу выполнить действие. Видео не сохраняется, только образцы положения рук.",
                                 font: Theme.text(11.5), color: Theme.textMuted)
        column.addArrangedSubview(hint)
        hint.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
    }

    override func windowDidLoad() { super.windowDidLoad() }

    func windowDidResize(_ notification: Notification) { layoutCamera() }

    private func layoutCamera() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        cameraMirror.bounds = CGRect(origin: .zero, size: cameraView.bounds.size)
        cameraMirror.position = CGPoint(x: cameraView.bounds.midX, y: cameraView.bounds.midY)
        preview?.frame = cameraMirror.bounds
        skeleton.frame = cameraMirror.bounds
        CATransaction.commit()
    }

    // MARK: Камера

    func startCamera() {
        guard let preview else { return }
        Monitor.shared.quietReplies = !Self.speaks
        layoutCamera()
        camera.start(preview: preview) { [weak self] problem in
            guard let self else { return }
            self.layoutCamera()
            let denied = problem?.contains("камер") == true
            self.allowCamera.isHidden = !denied
            // Короткая надпись: длинная подсказка не помещалась в плашку под кадром.
            if let problem { self.seeing.stringValue = denied ? "Нет доступа к камере" : problem }
        }
    }

    @objc private func allowCameraTapped() {
        if AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined {
            AVCaptureDevice.requestAccess(for: .video) { [weak self] _ in
                DispatchQueue.main.async { [weak self] in self?.startCamera() }
            }
        } else if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") {
            NSWorkspace.shared.open(url)
        }
    }

    func windowWillClose(_ notification: Notification) {
        saveDraft()
        camera.stop()
        answerTimer?.invalidate()
        Monitor.shared.quietReplies = false
        Self.current = nil
    }

    private func handle(_ hands: [Hand], mirroredFrame: Bool) {
        layoutCamera()
        drawSkeleton(hands, mirroredFrame: mirroredFrame)
        guard !recognitionPaused else { return }
        let now = CACurrentMediaTime()

        // Обучение: копим образцы, пока идёт запись.
        if let word = teaching {
            if now < teachingUntil - 2.5 { return }  // ещё идёт отсчёт
            if !hands.isEmpty {
                teachingSamples.append(GestureFeatures.vector(hands, motion: recognizer.motion(for: hands, time: now)))
            }
            if now >= teachingUntil { finishTeaching(word) }
            return
        }

        let (event, current) = recognizer.feed(hands, time: now, mirroredFrame: mirroredFrame)
        seeing.stringValue = hands.isEmpty ? "Покажите руку в кадре" : (current ?? "Жест незнаком. Научите ему Нору")
        switch event {
        case .word(let word, let letter):
            // В «Командах» выученный жест — это просьба целиком: «открой ютуб» выполняется сразу.
            if tab == .commands {
                if !letter {
                    Monitor.shared.handleTranscript(word)
                    flash("✋ " + word)
                }
            } else if tab == .sentence || (tab == .mine && letter) || (tab == .dictionary && !letter) {
                append(word, letter: letter)
            }
        case .control(.thumbsUp):
            if tab == .commands { send() }
        case .control(.thumbsDown):
            if tab == .commands { deleteWord() }
        case .shape(let shape):
            if tab == .commands {
                let action = GestureCommands.action(for: shape)
                if action != .none { flash(shape.emoji + " " + action.run()) }
            } else {
                append(shape.word, letter: shape.isLetter)
            }
        case nil:
            break
        }
    }

    /// Точки руки рисуем поверх зеркального видео.
    private func drawSkeleton(_ hands: [Hand], mirroredFrame: Bool) {
        guard let preview else { return }
        let path = CGMutablePath()
        for hand in hands {
            let points = hand.points.map {
                preview.layerPointConverted(fromCaptureDevicePoint: GestureCamera.captureDevicePoint(for: $0, mirroredFrame: mirroredFrame))
            }
            for (a, b) in Hand.bones {
                path.move(to: points[a])
                path.addLine(to: points[b])
            }
            for point in points { path.addEllipse(in: CGRect(x: point.x - 3, y: point.y - 3, width: 6, height: 6)) }
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        skeleton.path = path
        CATransaction.commit()
    }

    // MARK: Фраза

    private func updatePhrase(caret: Int? = nil) {
        phrase.string = phraseBuilder.text
        let position = min(caret ?? (phrase.string as NSString).length, (phrase.string as NSString).length)
        phrase.setSelectedRange(NSRange(location: max(0, position), length: 0))
        phrase.scrollRangeToVisible(phrase.selectedRange())
        saveDraft()
    }
    private func saveDraft() {
        UserDefaults.standard.set(phrase.string, forKey: "nora_gesture_draft")
        phraseStatus.stringValue = "\(phrase.string.split(whereSeparator: { $0.isWhitespace }).count) слов · Черновик сохраняется"
    }
    func textDidChange(_ notification: Notification) {
        phraseBuilder.sync(phrase.string)
        saveDraft()
    }
    private func append(_ word: String, letter: Bool) {
        phraseBuilder.sync(phrase.string)
        let caret = phraseBuilder.insert(word, letter: letter, at: phrase.selectedRange())
        updatePhrase(caret: caret)
    }
    @objc private func insertSpace() {
        phraseBuilder.sync(phrase.string)
        let caret = phraseBuilder.insertLiteral(" ", at: phrase.selectedRange())
        updatePhrase(caret: caret)
    }
    private func insertPunctuation(_ mark: String) {
        phraseBuilder.sync(phrase.string)
        let caret = phraseBuilder.insertPunctuation(mark, at: phrase.selectedRange())
        updatePhrase(caret: caret)
    }
    @objc private func insertPeriod() { insertPunctuation(".") }
    @objc private func insertComma() { insertPunctuation(",") }
    @objc private func insertQuestion() { insertPunctuation("?") }
    @objc private func deleteWord() {
        phraseBuilder.sync(phrase.string)
        let caret = phraseBuilder.deleteWord(at: phrase.selectedRange())
        updatePhrase(caret: caret)
    }
    @objc private func undoPhrase() {
        phraseBuilder.sync(phrase.string)
        phraseBuilder.undo()
        updatePhrase()
    }
    @objc private func clearPhrase() {
        phraseBuilder.sync(phrase.string)
        phraseBuilder.clear()
        updatePhrase()
    }
    @objc private func savePhraseAsNote() {
        let text = phrase.string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        Monitor.shared.addNote(text)
        flash(Monitor.shared.noteSaveError == nil ? "Предложение сохранено в заметках" : "Не удалось сохранить заметку")
    }

    @objc private func copyPhrase() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(phrase.string, forType: .string)
    }

    @objc private func toggleRecognition() {
        recognitionPaused.toggle()
        if recognitionPaused { teaching = nil; teachingSamples.removeAll(); countdown.stringValue = "" }
        recognizer.requireNeutral()
        pauseButton?.title = recognitionPaused ? "Продолжить распознавание" : "Пауза распознавания"
        seeing.stringValue = recognitionPaused ? "Распознавание на паузе" : "Уберите руки из кадра"
    }

    /// Отправить Норе — тем же путём, что голос: команды, память, ИИ-помощник.
    @objc private func send() {
        let text = phrase.string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        sentPhrase = text
        answer.stringValue = "Думаю…"
        Monitor.shared.handleTranscript(text)
        phraseBuilder = GesturePhrase()
        updatePhrase()
        watchAnswer()
    }

    /// Ответ появляется в истории разговора (у помощника — не сразу).
    private func watchAnswer() {
        answerTimer?.invalidate()
        answerTimer = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { [weak self] timer in
            guard let self, let sent = self.sentPhrase else { timer.invalidate(); return }
            guard let exchange = Monitor.shared.voiceHistory.last(where: { $0.said == sent }) else { return }
            self.answer.stringValue = exchange.pending ? "Думаю… " + (exchange.steps.last ?? "") : exchange.reply
            if !exchange.pending { timer.invalidate() }
        }
    }

    // MARK: Мои жесты

    @objc private func teach() {
        guard !recognitionPaused else {
            Monitor.shared.toast("Продолжите распознавание перед обучением")
            return
        }
        let alert = NSAlert()
        alert.messageText = "Научить жест"
        alert.informativeText = "Какое слово, фразу или букву вы покажете? После «Начать» пойдёт отсчёт 3-2-1, "
            + "затем покажите жест и держите (или повторяйте движение) две с половиной секунды."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        field.placeholderString = "Например: привет, спасибо, открой ютуб, а"
        alert.accessoryView = field
        alert.addButton(withTitle: "Начать")
        alert.addButton(withTitle: "Отмена")
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let word = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !word.isEmpty else { return }
        startTeaching(word)
    }

    private func startTeaching(_ word: String) {
        guard !recognitionPaused else {
            Monitor.shared.toast("Продолжите распознавание перед обучением")
            return
        }
        teaching = word
        teachingSamples = []
        teachingUntil = CACurrentMediaTime() + 5.5
        for (index, text) in ["3", "2", "1", "Показывайте!"].enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(index)) { [weak self] in
                guard self?.teaching == word else { return }
                self?.countdown.stringValue = text
            }
        }
    }

    private func finishTeaching(_ word: String) {
        teaching = nil
        recognizer.requireNeutral()
        countdown.stringValue = ""
        guard teachingSamples.count >= 8 else {
            Monitor.shared.toast("Руку почти не было видно. Попробуйте ещё раз ближе к камере")
            return
        }
        GestureBook.shared.teach(word, samples: teachingSamples)
        reloadSigns()
        Monitor.shared.toast("Запомнила жест «\(word)». Покажите его ещё раз, так я буду узнавать точнее.")
    }

    @objc private func precisionChanged() {
        UserDefaults.standard.set(precision.doubleValue, forKey: "nora_gestures_threshold")
        recognizer.threshold = precision.doubleValue
    }

    /// Выполненная команда — крупно в кадре на секунду.
    private func flash(_ text: String) {
        countdown.stringValue = text
        countdown.font = Theme.rounded(30, .bold)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            guard self?.countdown.stringValue == text else { return }
            self?.countdown.stringValue = ""
            self?.countdown.font = Theme.rounded(64, .bold)
        }
    }

    @objc private func tabChanged() {
        guard Tab.order.indices.contains(tabs.selectedSegment) else { return }
        tab = Tab.order[tabs.selectedSegment]
        recognizer.requireNeutral()
        reloadSigns()
    }

    /// Словарь: встроенные жесты и как они читаются во фразе.
    private func reloadDictionary() {
        let note = makeFlowLabel("Нора узнаёт эти жесты без обучения. Остальные слова и буквы дактиля добавьте кнопкой «Научить…».",
                                 font: Theme.text(11.5), color: Theme.textMuted)
        signsList.addArrangedSubview(note)
        note.widthAnchor.constraint(equalTo: signsList.widthAnchor).isActive = true
        for shape in Handshape.allCases {
            let line = NSStackView.horizontal(spacing: 10)
            line.alignment = .centerY
            let emoji = makeLabel(shape.emoji, font: NSFont.systemFont(ofSize: 20))
            emoji.widthAnchor.constraint(equalToConstant: 28).isActive = true
            let text = NSStackView.vertical(spacing: 1, alignment: .leading)
            text.addArrangedSubview(makeLabel("«\(shape.word)»" + (shape.isLetter ? " · буква" : ""), font: Theme.text(13.5, .semibold)))
            let title = makeLabel(shape.title, font: Theme.text(11), color: Theme.textMuted)
            title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            text.addArrangedSubview(title)
            line.addArrangedSubview(emoji)
            line.addArrangedSubview(text)
            signsList.addArrangedSubview(line)
            line.widthAnchor.constraint(equalTo: signsList.widthAnchor).isActive = true
        }
    }

    /// Команды: жест → действие, каждую строку можно поменять.
    private func reloadCommands() {
        let note = makeFlowLabel("Покажите жест, и Нора сразу сделает действие. Свои жесты из «Моих жестов» здесь "
                                 + "тоже работают. Научите жест фразе «открой ютуб», и он будет открывать ютуб.",
                                 font: Theme.text(11.5), color: Theme.textMuted)
        signsList.addArrangedSubview(note)
        note.widthAnchor.constraint(equalTo: signsList.widthAnchor).isActive = true
        for (index, shape) in Handshape.allCases.enumerated() {
            let line = NSStackView.horizontal(spacing: 8)
            line.alignment = .centerY
            let emoji = makeLabel(shape.emoji, font: NSFont.systemFont(ofSize: 20))
            emoji.widthAnchor.constraint(equalToConstant: 28).isActive = true
            emoji.toolTip = shape.title
            let popup = NSPopUpButton(frame: .zero, pullsDown: false)
            popup.addItems(withTitles: GestureAction.allCases.map(\.title))
            popup.selectItem(at: GestureAction.allCases.firstIndex(of: GestureCommands.action(for: shape)) ?? 0)
            popup.tag = index
            popup.target = self
            popup.action = #selector(commandPicked(_:))
            popup.controlSize = .small
            let name = makeLabel(shape.title, font: Theme.text(11.5), color: Theme.textDim)
            name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            line.addArrangedSubview(emoji)
            line.addArrangedSubview(name)
            line.addArrangedSubview(NSView())
            line.addArrangedSubview(popup)
            popup.widthAnchor.constraint(equalToConstant: 168).isActive = true
            signsList.addArrangedSubview(line)
            line.widthAnchor.constraint(equalTo: signsList.widthAnchor).isActive = true
        }
        signsList.addArrangedSubview(makePillButton("Вернуть подборку Норы", symbol: "arrow.counterclockwise", height: 26,
                                                    target: self, action: #selector(resetCommands)))
    }

    @objc private func commandPicked(_ sender: NSPopUpButton) {
        guard Handshape.allCases.indices.contains(sender.tag),
              GestureAction.allCases.indices.contains(sender.indexOfSelectedItem) else { return }
        GestureCommands.set(GestureAction.allCases[sender.indexOfSelectedItem], for: Handshape.allCases[sender.tag])
    }

    @objc private func resetCommands() {
        GestureCommands.reset()
        reloadSigns()
    }

    private func reloadSigns() {
        recognizer.threshold = precision.doubleValue
        recognizer.builtInShapes = tab == .commands
        signsList.arrangedSubviews.forEach { $0.removeFromSuperview() }
        switch tab {
        case .commands: reloadCommands(); return
        case .dictionary, .mine, .sentence: break
        }
        if tab == .dictionary || tab == .sentence {
            let note = makeFlowLabel("Каталог РЖЯ: ai-forever/easy_sign · CC BY-SA 4.0. Это названия, без видео и модели. Выберите слово и обучите свой жест.",
                                     font: Theme.text(11.5), color: Theme.textMuted, lines: 4)
            signsList.addArrangedSubview(note)
            note.widthAnchor.constraint(equalTo: signsList.widthAnchor).isActive = true
            configurePanelSearch(catalogSearch, placeholder: "Поиск в каталоге РЖЯ", target: self, action: #selector(catalogChanged))
            catalogSearch.sendsSearchStringImmediately = true
            signsList.addArrangedSubview(catalogSearch)
            catalogSearch.widthAnchor.constraint(equalTo: signsList.widthAnchor).isActive = true
            signsList.addArrangedSubview(catalogResults)
            catalogResults.widthAnchor.constraint(equalTo: signsList.widthAnchor).isActive = true
            renderCatalog()
            signsList.addArrangedSubview(makeCapsLabel("Обученные слова", size: 10))
        }
        let signs = GestureBook.shared.signs.filter { tab == .sentence || (tab == .mine ? $0.isLetter : !$0.isLetter) }
        if signs.isEmpty {
            let note = makeFlowLabel("Пока ни одного. Нажмите «Научить…» и покажите, например, букву «а», слово «спасибо» "
                                     + "или команду «открой ютуб».",
                                     font: Theme.text(12), color: Theme.textMuted)
            signsList.addArrangedSubview(note)
            note.widthAnchor.constraint(equalTo: signsList.widthAnchor).isActive = true
            return
        }
        for sign in signs.sorted(by: { $0.phrase < $1.phrase }) {
            let row = HoverRowView()
            row.onTap = { [weak self] in self?.append(sign.phrase, letter: sign.isLetter) }
            row.toolTip = "Добавить в предложение: " + sign.phrase
            let title = makeLabel(sign.phrase, font: Theme.text(13.5, .semibold))
            let meta = makeLabel(sign.isLetter ? "буква · \(sign.samples.count) образцов" : "\(sign.samples.count) образцов",
                                 font: Theme.text(11), color: Theme.textMuted)
            let remove = makeCircleButton("xmark", diameter: 22, title: "Забыть жест", tint: Theme.textDim, style: .ghost,
                                          target: self, action: #selector(removeSign(_:)))
            remove.identifier = NSUserInterfaceItemIdentifier(sign.id)
            row.revealOnHover = [remove]
            let line = NSStackView.horizontal(spacing: 10)
            line.alignment = .centerY
            line.addArrangedSubview(makeRoundIcon(sign.isLetter ? "character" : "hand.raised.fill",
                                                  tint: sign.isLetter ? Theme.accentAlt : Theme.accent, size: 24))
            line.addArrangedSubview(title)
            line.addArrangedSubview(meta)
            line.addArrangedSubview(NSView())
            line.addArrangedSubview(remove)
            row.addSubview(line)
            line.pin(to: row, insets: NSEdgeInsets(top: 5, left: 8, bottom: 5, right: 8))
            signsList.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: signsList.widthAnchor).isActive = true
        }
    }

    @objc private func catalogChanged() { renderCatalog() }

    private func renderCatalog() {
        catalogResults.arrangedSubviews.forEach { $0.removeFromSuperview() }
        catalogMatches = GestureLibrary.search(catalogSearch.stringValue)
        if GestureLibrary.labels.isEmpty {
            catalogResults.addArrangedSubview(makeLabel("Каталог не найден в приложении", font: Theme.text(11), color: Theme.textMuted))
        } else if catalogMatches.isEmpty && !catalogSearch.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            catalogResults.addArrangedSubview(makeLabel("Совпадений нет", font: Theme.text(11), color: Theme.textMuted))
        }
        for (index, name) in catalogMatches.enumerated() {
            let button = makePillButton(name, symbol: "plus", height: 26, target: self, action: #selector(teachCatalogItem(_:)))
            button.tag = index
            button.toolTip = "Обучить свой жест: " + name
            catalogResults.addArrangedSubview(button)
            button.widthAnchor.constraint(lessThanOrEqualTo: catalogResults.widthAnchor).isActive = true
        }
    }

    @objc private func teachCatalogItem(_ sender: NSButton) {
        guard catalogMatches.indices.contains(sender.tag) else { return }
        let name = catalogMatches[sender.tag]
        let alert = NSAlert()
        alert.messageText = "Обучить жест «\(name)»?"
        alert.informativeText = "Каталог содержит только название. После отсчёта покажите свой жест и держите его перед камерой."
        alert.addButton(withTitle: "Начать")
        alert.addButton(withTitle: "Отмена")
        if alert.runModal() == .alertFirstButtonReturn { startTeaching(name) }
    }

    @objc private func removeSign(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue else { return }
        GestureBook.shared.remove(id)
        DispatchQueue.main.async { [weak self] in self?.reloadSigns() }
    }
}
