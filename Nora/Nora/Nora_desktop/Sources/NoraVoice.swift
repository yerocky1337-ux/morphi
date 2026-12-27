import AppKit
import AVFoundation

// MARK: - Голос Silero

/// Нейроголос Silero: живой русский женский голос без интернета.
/// Модель грузится в отдельный процесс Python один раз (несколько секунд),
/// дальше каждая фраза синтезируется за доли секунды.
final class SileroSpeaker {

    static let shared = SileroSpeaker()

    private static var home: String { FileManager.default.homeDirectoryForCurrentUser.path }
    static var pythonPath: String { home + "/.nora/tts-venv/bin/python3" }
    static var modelPath: String { home + "/.nora/voices/v5_6_ru.pt" }
    static var scriptPath: String? { Bundle.main.path(forResource: "nora_tts_server", ofType: "py") }

    /// Установлены ли движок, модель и сам сервер речи.
    static var available: Bool {
        FileManager.default.isExecutableFile(atPath: pythonPath)
            && FileManager.default.fileExists(atPath: modelPath)
            && scriptPath != nil
    }

    private let queue = DispatchQueue(label: "nora.silero")
    private var process: Process?
    private var input: FileHandle?
    private var output: FileHandle?
    private var buffer = Data()

    /// Заранее загрузить модель, чтобы первая фраза не ждала.
    func warmUp() {
        queue.async { _ = self.ensureRunning() }
    }

    /// Синтезирует текст в WAV. completion — в фоновом потоке, true при успехе.
    /// voice — папка с записями человека: тогда Нора говорит его голосом.
    func synthesize(_ text: String, speaker: String, rate: String, to path: String, voice: String? = nil,
                    pitch: String? = nil, completion: @escaping (Bool) -> Void) {
        queue.async {
            guard self.ensureRunning(), let input = self.input else { completion(false); return }
            var request: [String: Any] = ["text": text, "speaker": speaker, "out": path, "rate": rate]
            if let voice { request["voice"] = voice }
            if let pitch { request["pitch"] = pitch }
            guard var line = try? JSONSerialization.data(withJSONObject: request) else { completion(false); return }
            line.append(0x0A)
            do { try input.write(contentsOf: line) } catch {
                self.stop()
                completion(false)
                return
            }
            let reply = self.readReply()
            completion(reply?["ok"] as? Bool == true)
        }
    }

    private func ensureRunning() -> Bool {
        if let process, process.isRunning { return true }
        guard Self.available, let script = Self.scriptPath else { return false }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: Self.pythonPath)
        process.arguments = [script, Self.modelPath]
        let stdin = Pipe()
        let stdout = Pipe()
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return false }
        self.process = process
        input = stdin.fileHandleForWriting
        output = stdout.fileHandleForReading
        buffer.removeAll()
        guard readReply()?["ready"] as? Bool == true else {
            stop()
            return false
        }
        return true
    }

    /// Строка ответа сервера. nil — сервер закрылся.
    private func readReply() -> [String: Any]? {
        guard let output else { return nil }
        while true {
            if let newline = buffer.firstIndex(of: 0x0A) {
                let line = buffer[buffer.startIndex..<newline]
                buffer.removeSubrange(buffer.startIndex...newline)
                if let json = try? JSONSerialization.jsonObject(with: line) as? [String: Any] { return json }
                continue  // посторонняя строка — читаем дальше
            }
            let chunk = output.availableData
            if chunk.isEmpty {
                stop()
                return nil
            }
            buffer.append(chunk)
        }
    }

    private func stop() {
        process?.terminate()
        process = nil
        input = nil
        output = nil
    }
}

enum NoraReplyTone: String, CaseIterable {
    case neutral, warm, playful

    var title: String {
        switch self {
        case .neutral: return "Нейтральная"
        case .warm: return "Тёплая"
        case .playful: return "Игривая"
        }
    }

    var instruction: String {
        switch self {
        case .neutral: return "Отвечай спокойно и нейтрально, без флирта."
        case .warm: return "Отвечай тепло и уважительно, без флирта."
        case .playful: return "В лёгком разговоре допускай мягкую игривость без откровенности и давления. В серьёзных вопросах, при болезни или переживаниях отвечай бережно и без флирта."
        }
    }

    static var current: NoraReplyTone {
        get { NoraReplyTone(rawValue: UserDefaults.standard.string(forKey: "nora_reply_tone") ?? "") ?? .neutral }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "nora_reply_tone") }
    }
}

// MARK: - Выбор голоса

/// Окно «Голос Норы»: все голоса по движкам, прослушивание и выбор, темп речи.
final class VoicePickerWindow: NSWindowController, NSWindowDelegate {

    private static var current: VoicePickerWindow?

    static func show() {
        if current == nil { current = VoicePickerWindow() }
        current?.rebuild()
        current?.showWindow(nil)
        current?.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        if Monitor.shared.voiceChoice.hasPrefix("silero:") || Monitor.shared.voiceChoice == PersonVoice.choice {
            SileroSpeaker.shared.warmUp()
        }
    }

    private let list = NSStackView.vertical(spacing: 6, alignment: .leading)
    private let ratePopup = NSPopUpButton()

    init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 640),
                              styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.title = "Голос Норы"
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 460, height: 480)
        super.init(window: window)
        window.delegate = self
        window.center()

        let background = NSVisualEffectView()
        background.material = .sidebar
        background.blendingMode = .behindWindow
        background.state = .active
        window.contentView = background

        let column = NSStackView.vertical(spacing: 12, alignment: .leading)
        column.edgeInsets = NSEdgeInsets(top: 40, left: 22, bottom: 18, right: 22)
        column.translatesAutoresizingMaskIntoConstraints = false
        background.addSubview(column)
        column.pin(to: background)

        column.addArrangedSubview(makeLabel("Голос Норы", font: Theme.rounded(26, .bold)))
        let note = makeFlowLabel("Нажмите «▶», чтобы послушать, и «Выбрать», чтобы Нора отвечала этим голосом.",
                                 font: Theme.text(12.5), color: Theme.textMuted)
        column.addArrangedSubview(note)
        note.widthAnchor.constraint(equalTo: column.widthAnchor, constant: -44).isActive = true

        let rateRow = NSStackView.horizontal(spacing: 8)
        rateRow.alignment = .centerY
        rateRow.addArrangedSubview(makeLabel("Темп речи", font: Theme.text(13, .medium)))
        for (title, _) in Monitor.speechRates { ratePopup.addItem(withTitle: title) }
        ratePopup.target = self
        ratePopup.action = #selector(rateChanged)
        rateRow.addArrangedSubview(ratePopup)
        column.addArrangedSubview(rateRow)
        let soft = makePillButton("Мягкий женский голос", symbol: "waveform", style: .accent, height: 30,
                                  target: self, action: #selector(applySoftVoice))
        column.addArrangedSubview(soft)
        let softNote = makeFlowLabel("Выбирает доступный русский женский голос macOS. Новую модель голоса не создаёт.",
                                     font: Theme.text(12), color: Theme.textMuted)
        column.addArrangedSubview(softNote)
        softNote.widthAnchor.constraint(equalTo: column.widthAnchor, constant: -44).isActive = true

        let (scroll, _) = makePanelScroll(list, insets: NSEdgeInsets(top: 4, left: 0, bottom: 10, right: 0))
        column.addArrangedSubview(scroll)
        scroll.widthAnchor.constraint(equalTo: column.widthAnchor, constant: -44).isActive = true
        scroll.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .vertical)
        scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 300).isActive = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    func windowWillClose(_ notification: Notification) {
        Monitor.shared.stopSpeaking()
    }

    private func rebuild() {
        let monitor = Monitor.shared
        let rateIndex = Monitor.speechRates.firstIndex { $0.value == monitor.speechRate } ?? 1
        ratePopup.selectItem(at: rateIndex)
        list.arrangedSubviews.forEach { $0.removeFromSuperview() }
        var lastEngine = ""
        for option in monitor.voiceOptions {
            if option.engine != lastEngine {
                lastEngine = option.engine
                addCaption(option.engine)
            }
            addRow(option, selected: option.id == monitor.voiceChoice)
        }
        addCaption("Ещё голоса")
        let extras = NSStackView.horizontal(spacing: 8)
        extras.addArrangedSubview(makePillButton("Ключ Яндекса…", symbol: "key.fill", height: 28,
                                                 target: self, action: #selector(yandexKey)))
        extras.addArrangedSubview(makePillButton("Голоса macOS…", symbol: "arrow.down.circle", height: 28,
                                                 target: self, action: #selector(systemVoices)))
        extras.addArrangedSubview(makePillButton("Папка с видео…", symbol: "folder", height: 28,
                                                 target: self, action: #selector(personFolder)))
        list.addArrangedSubview(extras)
    }

    private func addCaption(_ text: String) {
        let holder = NSStackView.vertical(spacing: 0, alignment: .leading)
        holder.edgeInsets = NSEdgeInsets(top: 12, left: 4, bottom: 2, right: 0)
        holder.addArrangedSubview(makeCapsLabel(text, size: 10.5))
        list.addArrangedSubview(holder)
    }

    private func addRow(_ option: Monitor.VoiceOption, selected: Bool) {
        let row = NSStackView.horizontal(spacing: 10)
        row.alignment = .centerY
        row.wantsLayer = true
        row.layer?.cornerRadius = 12
        row.layer?.backgroundColor = (selected ? Theme.selectionTint(0.18) : Theme.veil(0.05)).cgColor
        row.layer?.borderWidth = selected ? 1 : 0
        row.layer?.borderColor = Theme.accent.withAlphaComponent(0.5).cgColor
        row.edgeInsets = NSEdgeInsets(top: 10, left: 12, bottom: 10, right: 10)

        let play = makeCircleButton("play.fill", diameter: 32, title: "Послушать",
                                    tint: option.available ? .white : Theme.textMuted,
                                    style: option.available ? .accent : .plain,
                                    target: self, action: #selector(preview(_:)))
        play.identifier = NSUserInterfaceItemIdentifier(option.id)
        play.isEnabled = option.available
        let text = NSStackView.vertical(spacing: 2, alignment: .leading)
        text.addArrangedSubview(makeLabel(option.title, font: Theme.text(14, .semibold)))
        let note = makeLabel(option.available ? option.note : option.missing, font: Theme.text(11.5),
                             color: option.available ? Theme.textMuted : Theme.warn)
        note.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        text.addArrangedSubview(note)
        text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        row.addArrangedSubview(play)
        row.addArrangedSubview(text)
        row.addArrangedSubview(NSView())
        if selected {
            row.addArrangedSubview(makeChip("выбран", tint: Theme.good, symbol: "checkmark"))
        } else {
            let choose = makePillButton("Выбрать", height: 28, target: self, action: #selector(choose(_:)))
            choose.identifier = NSUserInterfaceItemIdentifier(option.id)
            choose.isEnabled = option.available
            row.addArrangedSubview(choose)
        }
        list.addArrangedSubview(row)
        row.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true
    }

    @objc private func preview(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue else { return }
        if id == PersonVoice.choice, !PersonVoice.confirmConsent() { return }
        Monitor.shared.previewVoice(id)
    }

    @objc private func choose(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue else { return }
        if id == PersonVoice.choice, !PersonVoice.confirmConsent() { return }
        Monitor.shared.voiceChoice = id
        Monitor.shared.previewVoice(id)
        DispatchQueue.main.async { [weak self] in self?.rebuild() }
    }

    @objc private func applySoftVoice() {
        guard let name = Monitor.shared.applySoftFemaleVoice() else {
            Monitor.shared.toast("Русский женский голос не найден. Добавьте его в настройках macOS.")
            return
        }
        Monitor.shared.toast("Выбран голос «\(name)». Проверьте звучание кнопкой воспроизведения.")
        rebuild()
    }

    @objc private func rateChanged() {
        let index = ratePopup.indexOfSelectedItem
        guard Monitor.speechRates.indices.contains(index) else { return }
        Monitor.shared.speechRate = Monitor.speechRates[index].value
        Monitor.shared.previewVoice(Monitor.shared.voiceChoice)
    }

    /// Ключ SpeechKit: облачные голоса Яндекса (Алёна, Джейн, Даша…).
    @objc private func yandexKey() {
        let alert = NSAlert()
        alert.messageText = "Голоса Яндекса"
        alert.informativeText = "Нужны API-ключ и каталог Yandex Cloud с доступом к SpeechKit. "
            + "Синтез платный, но копеечный. Ключи хранятся в ~/.nora/speechkit.json."
        let key = NSSecureTextField(frame: NSRect(x: 0, y: 30, width: 300, height: 24))
        key.placeholderString = "API-ключ"
        let folder = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        folder.placeholderString = "ID каталога (folder id)"
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 54))
        box.addSubview(key)
        box.addSubview(folder)
        alert.accessoryView = box
        alert.addButton(withTitle: "Сохранить")
        alert.addButton(withTitle: "Отмена")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        Monitor.shared.toast(Monitor.shared.saveSpeechkitCredentials(apiKey: key.stringValue,
                                                                    folder: folder.stringValue))
        rebuild()
    }

    @objc private func personFolder() { PersonFolderWatcher.reveal() }

    /// Premium-голоса macOS скачиваются в «Системных настройках» → «Универсальный доступ» → «Устный контент».
    @objc private func systemVoices() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.universalaccess?SpokenContent") {
            NSWorkspace.shared.open(url)
        }
        Monitor.shared.toast("«Системный голос» → «Управлять голосами» → Русский → Милена (премиум)")
    }
}
