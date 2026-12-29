import AppKit
import AVFoundation

@MainActor
final class MeetingModeWindowController: NSWindowController {
    private let engine: MeetingModeEngine
    private let saveNote: (String, [String]) throws -> Void
    private let status = NSTextField(labelWithString: "Готово к записи")
    private let consent = NSButton(checkboxWithTitle: "Отправить текст в облако для конспекта", target: nil, action: nil)
    private let preview = NSTextView()
    private let start = NSButton(title: "Начать", target: nil, action: #selector(begin))
    private let stop = NSButton(title: "Остановить", target: nil, action: #selector(endRecording))
    private let save = NSButton(title: "Сохранить в заметки", target: nil, action: #selector(exportNote))
    private var active: (AVAudioRecorder, MeetingSession)?
    private var output: (String, [String])?

    init(engine: MeetingModeEngine, saveNote: @escaping (String, [String]) throws -> Void) {
        self.engine = engine
        self.saveNote = saveNote
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 540, height: 560),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        super.init(window: window)
        window.title = "Встреча"
        window.center()
        consent.state = .off
        consent.isEnabled = engine.cloud != nil
        stop.isEnabled = false
        save.isEnabled = false
        preview.isEditable = false
        preview.autoresizingMask = [.width]
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.documentView = preview
        let stack = NSStackView(views: [status, start, stop, consent, scroll, save])
        stack.orientation = .vertical
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        guard let content = window.contentView else { return }
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 20),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -20),
            scroll.widthAnchor.constraint(equalTo: stack.widthAnchor),
            scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 120)
        ])
        for button in [start, stop, consent, save] {
            button.target = self
            if button !== consent { button.bezelStyle = .regularSquare }
            button.heightAnchor.constraint(equalToConstant: 44).isActive = true
        }
    }

    required init?(coder: NSCoder) { nil }

    @objc private func begin() {
        start.isEnabled = false
        save.isEnabled = false
        output = nil
        preview.string = ""
        status.stringValue = "Проверка доступа к микрофону…"
        Task {
            guard await AVCaptureDevice.requestAccess(for: .audio), window?.isVisible == true else {
                status.stringValue = "Запись не начата. Проверьте доступ к микрофону."
                start.isEnabled = true
                return
            }
            let session = engine.session(title: "Встреча " + DateFormatter.localizedString(
                from: Date(), dateStyle: .short, timeStyle: .short))
            let folder = engine.directory.appendingPathComponent("." + session.id.uuidString)
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                        attributes: [.posixPermissions: 0o700])
                let recorder = try AVAudioRecorder(url: folder.appendingPathComponent("audio.wav"), settings: [
                    AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16000,
                    AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16
                ])
                guard recorder.prepareToRecord() else { throw CocoaError(.fileWriteUnknown) }
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: recorder.url.path)
                guard recorder.record() else { throw CocoaError(.fileWriteUnknown) }
                active = (recorder, session)
                window?.standardWindowButton(.closeButton)?.isEnabled = false
                stop.isEnabled = true
                status.stringValue = "Идёт локальная запись"
            } catch {
                try? FileManager.default.removeItem(at: folder)
                start.isEnabled = true
                status.stringValue = error.localizedDescription
            }
        }
    }

    @objc private func endRecording() {
        guard let (recorder, original) = active else { return }
        recorder.stop()
        active = nil
        window?.standardWindowButton(.closeButton)?.isEnabled = true
        stop.isEnabled = false
        var session = original
        session.allowCloudSummary = consent.state == .on
        consent.state = .off
        consent.isEnabled = false
        status.stringValue = "Обработка записи…"
        let url = recorder.url
        Task {
            defer {
                start.isEnabled = true
                consent.isEnabled = engine.cloud != nil
            }
            do {
                let completed = try await Task.detached { [engine, session] in
                    try engine.finish(session, recording: url)
                }.value
                try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
                let (segments, summary) = try await engine.analyze(completed)
                let note = summary.note(title: completed.title)
                output = (note, summary.actionItems)
                preview.string = note + "\n\nРасшифровка\n" + segments.map(\.text).joined(separator: "\n")
                save.isEnabled = true
                status.stringValue = "Запись сохранена"
            } catch { status.stringValue = error.localizedDescription }
        }
    }

    @objc private func exportNote() {
        guard let output else { return }
        do {
            try saveNote(output.0, output.1)
            save.isEnabled = false
            status.stringValue = "Заметка сохранена"
        } catch { status.stringValue = error.localizedDescription }
    }
}
