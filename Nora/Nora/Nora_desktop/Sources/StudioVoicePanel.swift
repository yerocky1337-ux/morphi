import AppKit

final class StudioVoicePanel: NSView {
    private let orbit = OrbitView()
    private let title = makeLabel("Я на связи", font: Theme.text(23, .semibold), color: Theme.text)
    private let event = makeFlowLabel("", font: DesignSystem.Text.caption.font, color: Theme.textDim, lines: 2)
    private let voiceButton: NSButton

    init(target: AnyObject, voice: Selector, overview: Selector, timer: Selector, tasks: Selector, notes: Selector) {
        voiceButton = makePillButton("Голос", symbol: "mic.fill", style: .accent, target: target, action: voice)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.backgroundColor = Theme.card.cgColor
        layer?.cornerRadius = DesignSystem.Radius.card
        layer?.borderColor = Theme.stroke.cgColor
        layer?.borderWidth = 1

        let intro = NSStackView.vertical(spacing: 4, alignment: .leading)
        intro.addArrangedSubview(makeLabel("Голосовой помощник", font: DesignSystem.Text.caption.font, color: Theme.textDim))
        intro.addArrangedSubview(title)
        let actions = NSStackView.horizontal(spacing: 6)
        actions.addArrangedSubview(voiceButton)
        actions.addArrangedSubview(makePillButton("Сводка дня", symbol: "calendar", target: target, action: overview))
        intro.addArrangedSubview(actions)

        let shortcuts = NSStackView.vertical(spacing: 4, alignment: .leading)
        shortcuts.addArrangedSubview(makeLabel("Быстрые действия", font: DesignSystem.Text.caption.font, color: Theme.textDim))
        shortcuts.addArrangedSubview(makePillButton("Таймер на 5 минут", symbol: "timer", target: target, action: timer))
        shortcuts.addArrangedSubview(makePillButton("Дела", symbol: "checklist", target: target, action: tasks))
        shortcuts.addArrangedSubview(makePillButton("Заметки", symbol: "note.text", target: target, action: notes))
        shortcuts.addArrangedSubview(event)

        let row = NSStackView.horizontal(spacing: 12)
        row.alignment = .centerY
        row.addArrangedSubview(intro)
        row.addArrangedSubview(orbit)
        row.addArrangedSubview(shortcuts)
        addSubview(row)
        row.pin(to: self, insets: NSEdgeInsets(top: 10, left: 14, bottom: 10, right: 14))
        // Резервируем место для самого длинного состояния и двух строк события
        // до первого показа, чтобы окно не меняло размер во время записи.
        let titleFont = title.font ?? Theme.text(23, .semibold)
        let titleWidth = ("Микрофон выключен" as NSString).size(withAttributes: [.font: titleFont]).width
        let eventFont = DesignSystem.Text.caption.font
        let lineHeight = ceil(eventFont.ascender - eventFont.descender + eventFont.leading)
        NSLayoutConstraint.activate([
            intro.widthAnchor.constraint(greaterThanOrEqualToConstant: ceil(titleWidth) + 4),
            orbit.heightAnchor.constraint(equalToConstant: 128),
            orbit.widthAnchor.constraint(greaterThanOrEqualToConstant: 128),
            event.widthAnchor.constraint(equalToConstant: 200),
            event.heightAnchor.constraint(greaterThanOrEqualToConstant: 2 * lineHeight + 4),
        ])
    }

    required init?(coder: NSCoder) { nil }

    static func voiceHint(_ monitor: Monitor) -> String {
        if monitor.isComposerDictating { return "Идёт диктовка черновика" }
        if monitor.isFinalizingSpeech { return "Распознаю фразу…" }
        if monitor.canInterruptSpeech { return "Остановить озвучку и начать слушать" }
        if monitor.isListening && (!monitor.wakeMode || monitor.conversationMode) {
            return "Завершить запись и обработать фразу"
        }
        return "Начать голосовой ввод"
    }

    func refresh(_ monitor: Monitor) {
        let state = monitor.conversation
        orbit.state = state
        let label: String
        switch state {
        case .idle: label = monitor.micEnabled ? "Я на связи" : "Микрофон выключен"
        case .listening: label = "Слушаю…"
        case .thinking: label = "Обрабатываю…"
        case .speaking: label = "Отвечаю…"
        }
        if title.stringValue != label {
            title.stringValue = label
            if window?.isKeyWindow == true {
                NSAccessibility.post(element: title, notification: .valueChanged)
            }
        }
        let finishing = monitor.isListening && !monitor.canInterruptSpeech && (!monitor.wakeMode || monitor.conversationMode)
        let buttonTitle = finishing ? "Готово" : "Голос"
        let hint = monitor.micEnabled ? Self.voiceHint(monitor) : "Микрофон выключен"
        if voiceButton.title != buttonTitle || voiceButton.toolTip != hint {
            voiceButton.title = buttonTitle
            voiceButton.toolTip = hint
            voiceButton.setAccessibilityLabel(buttonTitle + ". " + hint)
        }
        voiceButton.isEnabled = monitor.micEnabled && !monitor.isComposerDictating && !monitor.isFinalizingSpeech
        let now = Date()
        let next = monitor.events(on: now).first { !$0.allDay && $0.start >= now }
        if let next {
            let time = next.start.formatted(date: .omitted, time: .shortened)
            let upcoming = time + " · " + next.title
            if event.stringValue != upcoming {
                event.stringValue = upcoming
                event.toolTip = upcoming
            }
        } else if event.toolTip != nil || event.stringValue.isEmpty {
            event.stringValue = "Дальше сегодня без встреч"
            event.toolTip = nil
        }
    }
}

private final class OrbitView: NSView {
    var state = Monitor.Conversation.idle {
        didSet { if oldValue != state { needsDisplay = true } }
    }

    private struct Point {
        let x: CGFloat
        let y: CGFloat
        let z: CGFloat
        let color: NSColor
    }

    private static let shapes: [Monitor.Conversation: [Point]] = [
        .idle: points(radius: 0.39, wave: 0.06),
        .listening: points(radius: 0.30, wave: 0),
        .thinking: points(radius: 0.39, wave: 0.14),
        .speaking: points(radius: 0.39, wave: 0.06, spread: 1.10, flatten: 0.72),
    ]

    private static func points(radius: CGFloat, wave: CGFloat, spread: CGFloat = 1, flatten: CGFloat = 1) -> [Point] {
        let tilt: CGFloat = 0.64
        return (0..<56).flatMap { ringIndex -> [Point] in
            let a = CGFloat(ringIndex) * .pi / 28
            return (0..<18).map { tubeIndex in
                let b = CGFloat(tubeIndex) * .pi / 9
                let tube = radius + wave * sin(3 * a)
                let ring = (0.86 + tube * cos(b)) * spread
                let x = ring * cos(a), y = tube * sin(b) * flatten, z = ring * sin(a)
                let depth = y * sin(tilt) + z * cos(tilt)
                let perspective = 3.5 / (3.5 - depth)
                let color = NSColor(calibratedHue: (227 + 22 * (1 + sin(a))) / 360, saturation: 0.75,
                                    brightness: 0.83 + depth * 0.12, alpha: 0.67 + depth * 0.23)
                return Point(x: x * perspective, y: (y * cos(tilt) - z * sin(tilt)) * perspective,
                             z: depth, color: color)
            }
        }.sorted { $0.z < $1.z }
    }

    override func draw(_ dirtyRect: NSRect) {
        let size = min(bounds.width, bounds.height)
        let scale = size * 0.32
        if let glow = NSGradient(starting: Theme.accent.withAlphaComponent(0.20), ending: .clear) {
            let halo = NSRect(x: bounds.midX - size / 2, y: bounds.midY - size / 2, width: size, height: size)
            glow.draw(in: NSBezierPath(ovalIn: halo), relativeCenterPosition: .zero)
        }
        for point in Self.shapes[state] ?? [] {
            let radius = max(0.38, (0.8 + point.z * 0.35) * size / 106)
            point.color.setFill()
            NSBezierPath(ovalIn: NSRect(x: bounds.midX + point.x * scale - radius,
                                       y: bounds.midY + point.y * scale - radius,
                                       width: radius * 2, height: radius * 2)).fill()
        }
    }
}
