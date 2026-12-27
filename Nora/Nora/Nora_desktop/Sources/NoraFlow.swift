import AppKit
import QuartzCore

extension NoraFlowState {
    @MainActor static func current(_ m: Monitor) -> Self {
        if m.isComposerDictating { return .listening }
        switch m.conversation {
        case .listening: return .listening
        case .thinking: return .thinking
        case .speaking: return .answering
        case .idle: return m.voiceHistory.last?.pending == true ? .thinking : .idle
        }
    }
}

/// Each lobe has the same Bézier topology as the submitted Nora SVG. Core Animation
/// interpolates its contour, with independent breathing, listening, thought and speech cycles.
struct NoraMark {
    private static let top: [CGPoint] = [
        .init(x:131,y:303), .init(x:104,y:255), .init(x:127,y:202), .init(x:186,y:175),
        .init(x:204,y:167), .init(x:220,y:164), .init(x:238,y:161),
        .init(x:283,y:154), .init(x:313,y:123), .init(x:313,y:86),
        .init(x:313,y:50), .init(x:287,y:29), .init(x:241,y:31),
        .init(x:144,y:35), .init(x:40,y:114), .init(x:40,y:211),
        .init(x:40,y:267), .init(x:78,y:306), .init(x:119,y:315),
        .init(x:130,y:318), .init(x:136,y:312), .init(x:131,y:303)
    ]
    private static let bottom: [CGPoint] = [
        .init(x:264,y:183), .init(x:277,y:159), .init(x:299,y:161), .init(x:313,y:176),
        .init(x:325,y:189), .init(x:331,y:208), .init(x:331,y:231),
        .init(x:331,y:288), .init(x:289,y:331), .init(x:230,y:331),
        .init(x:175,y:331), .init(x:138,y:302), .init(x:138,y:264),
        .init(x:138,y:232), .init(x:164,y:208), .init(x:201,y:214),
        .init(x:227,y:218), .init(x:247,y:219), .init(x:264,y:183)
    ]

    static func shape(in rect: CGRect, state: NoraFlowState = .idle, phase: CGFloat = 0, energy: CGFloat = 0) -> CGPath {
        let path = CGMutablePath()
        let unit = min(rect.width, rect.height) / 360
        let t = 2 * CGFloat.pi * phase
        let wave = sin(t)
        let swell = 0.5 - 0.5 * cos(t)
        for (i, points) in [top, bottom].enumerated() {
            let sign: CGFloat = i == 0 ? -1 : 1
            var sx: CGFloat = 1, sy: CGFloat = 1, x: CGFloat = 0, y: CGFloat = 0, rotation: CGFloat = 0
            switch state {
            case .idle:
                sx += 0.012 * wave
                sy += 0.018 * wave
                y = 5 * wave + sign * 2 * swell
            case .listening:
                let open = 0.5 * swell + 0.65 * min(1, energy)
                x = sign * (6 + 13 * open)
                y = sign * (7 + 11 * open)
                rotation = -sign * 0.045 * wave
                sy += 0.025 * open
            case .thinking:
                rotation = 0.19 * wave
                x = sign * (8 * cos(t) - 6)
                y = sign * (10 + 5 * wave)
                sx += 0.038 * sin(2 * t)
                sy -= 0.028 * sin(2 * t)
            case .answering:
                let beat = 0.55 * wave + 0.3 * sin(2 * t) + 0.15 * sin(3 * t)
                sx += 0.04 * beat
                sy -= 0.10 * beat
                y = sign * (9 + 12 * beat)
                x = sign * 4 * cos(2 * t)
                rotation = 0.04 * wave
            }
            let c = cos(rotation), s = sin(rotation)
            let anchor = CGPoint(x: i == 0 ? 173 : 235, y: i == 0 ? 171 : 248)
            func point(_ p: CGPoint) -> CGPoint {
                let dx = (p.x - anchor.x) * sx, dy = (p.y - anchor.y) * sy
                let lip = max(0, 1 - abs(p.y - 185) / 80) * max(0, 1 - abs(p.x - 212) / 140)
                let bend = state == .answering ? 6 * sign * lip * sin(t * 2) : 0
                return CGPoint(x: rect.midX + (anchor.x - 185 + x + dx * c - dy * s) * unit,
                               y: rect.midY + (anchor.y - 181 + y + dx * s + dy * c + bend) * unit)
            }
            path.move(to: point(points[0]))
            for index in stride(from: 1, to: points.count, by: 3) {
                path.addCurve(to: point(points[index + 2]), control1: point(points[index]), control2: point(points[index + 1]))
            }
            path.closeSubpath()
        }
        return path
    }

    static func draw(in rect: NSRect, ink: NSColor, state: NoraFlowState = .idle, phase: CGFloat = 0) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.setFillColor(ink.cgColor)
        ctx.addPath(shape(in: rect, state: state, phase: phase))
        ctx.fillPath()
    }
}

final class NoraFlowLogo: PistachioCanvas {
    private let mark = CAShapeLayer()
    private var state: NoraFlowState = .idle
    private var energy: CGFloat = 0
    private var lastBounds: NSRect = .zero
    private var notices: NotificationSubscriptions?
    private var accessibilityNotices: NotificationSubscriptions?
    var ink = Pistachio.green { didSet { mark.fillColor = ink.cgColor; needsDisplay = true } }
    var showsGlow = false { didSet { needsDisplay = true } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        mark.fillColor = ink.cgColor
        mark.actions = ["path": NSNull(), "bounds": NSNull(), "position": NSNull(), "hidden": NSNull(), "fillColor": NSNull()]
        layer?.addSublayer(mark)
        setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { nil }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func update(_ next: NoraFlowState, level: Double = 0) {
        let nextEnergy = next == .listening ? CGFloat(min(1, max(level, 0))) : 0
        guard next != state || abs(nextEnergy - energy) > 0.16 else { return }
        state = next
        energy = nextEnergy
        animate()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        notices = nil
        accessibilityNotices = nil
        if let window {
            let changes = NotificationSubscriptions()
            changes.observe(NSWindow.didChangeOcclusionStateNotification, object: window) { [weak self] in self?.animate() }
            notices = changes
            let access = NotificationSubscriptions(center: NSWorkspace.shared.notificationCenter)
            access.observe(NSWorkspace.accessibilityDisplayOptionsDidChangeNotification) { [weak self] in self?.animate() }
            accessibilityNotices = access
        }
        animate()
    }

    override func viewDidHide() { super.viewDidHide(); animate() }
    override func viewDidUnhide() { super.viewDidUnhide(); animate() }
    override func layout() {
        super.layout()
        if lastBounds != bounds {
            lastBounds = bounds
            mark.frame = bounds
            animate()
        }
    }

    private func animate() {
        let prior = mark.presentation()?.path
        mark.removeAnimation(forKey: "flow")
        mark.removeAnimation(forKey: "entry")
        let visible = window?.occlusionState.contains(.visible) == true && !isHiddenOrHasHiddenAncestor && bounds.width > 1
        mark.isHidden = !visible
        needsDisplay = true
        guard visible else { return }
        let base = NoraMark.shape(in: bounds, state: state, energy: energy)
        mark.path = base
        guard !Motion.off else { return }
        let cycle = CAKeyframeAnimation(keyPath: "path")
        cycle.values = (0...32).map { NoraMark.shape(in: bounds, state: state, phase: CGFloat($0) / 32, energy: energy) }
        cycle.duration = state.period
        cycle.repeatCount = .infinity
        cycle.calculationMode = .linear
        if let prior, abs(prior.boundingBox.width - base.boundingBox.width) < bounds.width * 0.3 {
            let entry = CABasicAnimation(keyPath: "path")
            entry.fromValue = prior
            entry.toValue = base
            entry.duration = 0.18
            entry.timingFunction = DesignSystem.feedbackTiming
            mark.add(entry, forKey: "entry")
            cycle.beginTime = mark.convertTime(CACurrentMediaTime(), from: nil) + entry.duration
        }
        mark.add(cycle, forKey: "flow")
    }

    override func draw(_ dirtyRect: NSRect) {
        if showsGlow && !DesignSystem.increasedContrast {
            NSGradient(starting: ink.withAlphaComponent(0.65), ending: ink.withAlphaComponent(0))?.draw(in: bounds, relativeCenterPosition: .zero)
        }
        if mark.isHidden || window == nil { NoraMark.draw(in: bounds, ink: ink, state: state) }
    }
}

/// A live voice session. Opening the panel does not request microphone permission.
final class PistachioVoicePanel: PistachioCanvas {
    private let logo = NoraFlowLogo(frame: .zero)
    private let brand = Pistachio.label("N O R A", 11, .semibold, alignment: .center)
    private let status = Pistachio.label("Ожидание", 18, .medium, alignment: .center)
    private let transcript = NSTextField(wrappingLabelWithString: "")
    private let control = PistachioButton("Начать слушать", icon: "Mic", kind: .round)
    private let model = WorkspaceVoiceModel()
    private var current: NoraFlowState = .idle

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 360, height: 480))
        logo.ink = Pistachio.color(Theme.isLight ? 0x6C913F : 0xA9D476)
        transcript.alignment = .center
        transcript.font = Pistachio.font(13)
        transcript.textColor = Pistachio.muted
        transcript.maximumNumberOfLines = 2
        mount(brand, logo, status, transcript, control)
        control.run = { [weak self] _ in self?.toggle() }
        refresh(Monitor.shared)
    }
    required init?(coder: NSCoder) { nil }

    func toggle() {
        guard !AppLock.shared.isLocked else { return }
        let monitor = Monitor.shared
        if NoraFlowState.current(monitor) == .thinking && monitor.agentRunning {
            monitor.cancelAgent()
            refresh(monitor)
            return
        }
        model.update(from: monitor)
        model.controlVoice()
        refresh(monitor)
    }

    func refresh(_ monitor: Monitor) {
        let next = NoraFlowState.current(monitor)
        if current != next {
            current = next
            status.stringValue = next.title
            needsDisplay = true
            NSAccessibility.post(element: status, notification: .valueChanged)
        }
        logo.update(next, level: monitor.inputLevel)
        let note = next == .listening && !monitor.heardText.isEmpty ? monitor.heardText : monitor.voiceStatus
        transcript.stringValue = next == .idle && note == "готова слушать" ? "" : note
        control.glyph = next == .idle ? "Mic" : (next == .listening ? "Check" : "stop.fill")
        control.isEnabled = !monitor.isFinalizingSpeech && (next != .thinking || monitor.agentRunning)
        let hint = next == .answering ? "Остановить речь" : (next == .thinking ? "Отменить запрос" : StudioVoicePanel.voiceHint(monitor))
        control.toolTip = hint
        control.setAccessibilityLabel(hint)
    }
    override func layout() {
        super.layout()
        brand.place(20, 33, bounds.width - 40, 20)
        logo.place(bounds.midX - 115, 79, 230, 230)
        status.place(20, 313, bounds.width - 40, 28)
        transcript.place(23, 369, bounds.width - 46, 38)
        control.place(bounds.midX - 22, 415, 44, 44)
    }
    override func draw(_ dirtyRect: NSRect) {
        Pistachio.color(Theme.isLight ? 0xF5F6ED : 0x1C291C).setFill()
        bounds.fill()
        for i in 0..<4 {
            logo.ink.withAlphaComponent(current.rawValue == i ? 1 : 0.32).setFill()
            NSBezierPath(ovalIn: NSRect(x: bounds.midX - 20 + CGFloat(i * 12), y: 354, width: 5, height: 5)).fill()
        }
    }
}
