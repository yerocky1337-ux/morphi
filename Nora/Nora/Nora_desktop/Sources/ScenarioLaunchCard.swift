import AppKit

/// A short title card for a confirmed scenario launch.
final class ScenarioLaunchCard: NSPanel {
    private static var current: ScenarioLaunchCard?

    static func show(name: String) {
        guard let screen = NSApp.mainWindow?.screen ?? NSScreen.main else { return }
        current?.orderOut(nil)
        let panel = ScenarioLaunchCard(name: name)
        current = panel
        let bounds = screen.visibleFrame
        panel.setFrameOrigin(NSPoint(x: bounds.midX - panel.frame.width / 2,
                                     y: bounds.midY - panel.frame.height / 2))
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        panel.animateAlpha(to: 1, duration: Motion.off ? 0.1 : 0.2)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.26) { [weak panel] in
            guard let panel, current === panel else { return }
            panel.animateAlpha(to: 0, duration: 0.18) {
                panel.orderOut(nil)
                if current === panel { current = nil }
            }
        }
    }

    private init(name: String) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 390, height: 130),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = true
        level = .floating
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        title = "Запуск сценария «\(name)»"

        let content = NSStackView.vertical(spacing: 8, alignment: .centerX)
        let caption = makeLabel("Запуск сценария", font: Theme.text(12, .medium), color: Theme.textDim, align: .center)
        let label = makeFlowLabel(name, font: Theme.text(26, .semibold), color: Theme.text, lines: 2)
        label.alignment = .center
        for view in [caption, label] { content.addArrangedSubview(view) }
        label.widthAnchor.constraint(lessThanOrEqualToConstant: 330).isActive = true
        let view = NSView()
        let frame = ScenarioTitleFrame()
        view.addSubview(frame)
        frame.translatesAutoresizingMaskIntoConstraints = false
        frame.pin(to: view)
        view.addSubview(content)
        content.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            content.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            content.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            content.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor, constant: -42),
        ])
        let surface = DesignSystem.glassPanel(radius: 25, interactive: true, content: view, role: .toolbar)
        surface.setControlTint(Theme.accent)
        contentView = surface
        if !Motion.off {
            // Animate the title group in place while the scenario starts underneath.
            content.wantsLayer = true
            let settle = CABasicAnimation(keyPath: "transform")
            settle.fromValue = NSValue(caTransform3D: CATransform3DMakeScale(0.94, 0.94, 1))
            settle.toValue = NSValue(caTransform3D: CATransform3DIdentity)
            settle.duration = 0.26
            settle.timingFunction = CAMediaTimingFunction(controlPoints: 0.23, 1, 0.32, 1)
            content.layer?.add(settle, forKey: "scenarioTitle")
            frame.reveal()
        }
    }

    private func animateAlpha(to opacity: CGFloat, duration: TimeInterval, completion: (() -> Void)? = nil) {
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = duration
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.23, 1, 0.32, 1)
            animator().alphaValue = opacity
        }, completionHandler: completion)
    }
}


/// Paired lines open outward from the title while its text settles in place.
private final class ScenarioTitleFrame: NSView {
    private let rails = CAShapeLayer()

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        rails.strokeColor = Theme.accent.withAlphaComponent(0.7).cgColor
        rails.fillColor = nil
        rails.lineWidth = 1.5
        rails.lineCap = .round
        layer?.addSublayer(rails)
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override func layout() {
        super.layout()
        let path = CGMutablePath()
        let x = bounds.midX
        let y = bounds.midY
        for side in [-1.0, 1.0] as [CGFloat] {
            path.move(to: CGPoint(x: x + side * 115, y: y + 37))
            path.addLine(to: CGPoint(x: x + side * 145, y: y + 37))
            path.addLine(to: CGPoint(x: x + side * 164, y: y + 18))
            path.addLine(to: CGPoint(x: x + side * 164, y: y - 18))
            path.addLine(to: CGPoint(x: x + side * 145, y: y - 37))
            path.addLine(to: CGPoint(x: x + side * 115, y: y - 37))
        }
        rails.frame = bounds
        rails.path = path
    }

    func reveal() {
        let draw = CABasicAnimation(keyPath: "strokeEnd")
        draw.fromValue = 0
        draw.toValue = 1
        draw.duration = 0.34
        draw.timingFunction = CAMediaTimingFunction(controlPoints: 0.23, 1, 0.32, 1)
        rails.add(draw, forKey: "scenarioRails")
    }
}
