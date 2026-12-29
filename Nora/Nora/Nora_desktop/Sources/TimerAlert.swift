import AppKit

// MARK: - Таймер сработал — как на iPhone

/// Тёмная скруглённая плашка выезжает сверху экрана пружиной: значок таймера, название,
/// «Время вышло» и две капсулы — оранжевая «Остановить» и серая «Повторить».
/// Звонок повторяется, пока не нажмут кнопку (не дольше минуты).
@MainActor
final class TimerAlert: NSObject {

    private static var shown: [TimerAlert] = []

    private let panel: NSPanel
    private let timerID: String
    private let kind: Ringtones.Kind

    /// Таймер — «Повторить / Остановить»; будильник — «Отложить / Выключить».
    static func show(title: String, timerID: String, kind: Ringtones.Kind = .timer) {
        let alert = TimerAlert(title: title, timerID: timerID, kind: kind)
        shown.append(alert)
        alert.present()
    }

    private init(title: String, timerID: String, kind: Ringtones.Kind) {
        self.timerID = timerID
        self.kind = kind
        let isAlarm = kind == .alarm
        let size = NSSize(width: 380, height: 132)
        panel = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        super.init()
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .statusBar
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let glass = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
        glass.material = .hudWindow
        glass.blendingMode = .behindWindow
        glass.state = .active
        glass.appearance = NSAppearance(named: .darkAqua)
        glass.wantsLayer = true
        glass.layer?.cornerRadius = 28
        glass.layer?.cornerCurve = .continuous
        glass.layer?.masksToBounds = true
        panel.contentView = glass

        let orange = NSColor.systemOrange
        let icon = NSView()
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.wantsLayer = true
        icon.layer?.backgroundColor = orange.cgColor
        icon.layer?.cornerRadius = 9
        let clock = makeSymbol(isAlarm ? "alarm.fill" : "timer", size: 15, weight: .bold, color: .white)
        icon.addSubview(clock)

        let app = makeLabel(isAlarm ? "БУДИЛЬНИК" : "ТАЙМЕР", font: Theme.text(11.5, .semibold), color: NSColor(white: 1, alpha: 0.55))
        let now = makeLabel("сейчас", font: Theme.text(11.5), color: NSColor(white: 1, alpha: 0.45))
        let name = makeLabel(title, font: Theme.text(15, .semibold), color: .white)
        name.lineBreakMode = .byTruncatingTail
        let done = makeLabel(isAlarm ? "Пора!" : "Время вышло", font: Theme.rounded(22, .bold), color: .white)

        let stop = capsule(isAlarm ? "Выключить" : "Остановить", role: .primary, action: #selector(stopTapped))
        let again = capsule(isAlarm ? "Через 9 мин" : "Повторить", role: .secondary,
                            action: #selector(repeatTapped))

        for view in [icon, app, now, name, done, stop, again] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            glass.addSubview(view)
        }
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: glass.leadingAnchor, constant: 18),
            icon.topAnchor.constraint(equalTo: glass.topAnchor, constant: 16),
            icon.widthAnchor.constraint(equalToConstant: 26),
            icon.heightAnchor.constraint(equalToConstant: 26),
            clock.centerXAnchor.constraint(equalTo: icon.centerXAnchor),
            clock.centerYAnchor.constraint(equalTo: icon.centerYAnchor),
            app.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 10),
            app.centerYAnchor.constraint(equalTo: icon.centerYAnchor),
            now.trailingAnchor.constraint(equalTo: glass.trailingAnchor, constant: -20),
            now.centerYAnchor.constraint(equalTo: icon.centerYAnchor),
            done.leadingAnchor.constraint(equalTo: icon.leadingAnchor),
            done.topAnchor.constraint(equalTo: icon.bottomAnchor, constant: 10),
            name.leadingAnchor.constraint(equalTo: icon.leadingAnchor),
            name.topAnchor.constraint(equalTo: done.bottomAnchor, constant: 2),
            name.trailingAnchor.constraint(lessThanOrEqualTo: again.leadingAnchor, constant: -12),
            stop.trailingAnchor.constraint(equalTo: glass.trailingAnchor, constant: -18),
            stop.bottomAnchor.constraint(equalTo: glass.bottomAnchor, constant: -18),
            stop.widthAnchor.constraint(equalToConstant: 112),
            stop.heightAnchor.constraint(equalToConstant: 38),
            again.trailingAnchor.constraint(equalTo: stop.leadingAnchor, constant: -10),
            again.bottomAnchor.constraint(equalTo: stop.bottomAnchor),
            again.widthAnchor.constraint(equalToConstant: 104),
            again.heightAnchor.constraint(equalToConstant: 38),
        ])
    }

    private func capsule(_ title: String, role: DesignSystem.ButtonRole, action: Selector) -> NSButton {
        let button = PillButton(title: title, target: self, action: action)
        button.isBordered = false
        button.wantsLayer = true
        button.role = role
        button.toolTip = title
        button.setAccessibilityLabel(title)
        let colors = role.colors(light: Theme.isLight)
        button.layer?.backgroundColor = colors.fill.cgColor
        button.layer?.cornerRadius = DesignSystem.Radius.control
        button.attributedTitle = NSAttributedString(string: title, attributes: [
            .font: Theme.text(14, .semibold), .foregroundColor: colors.ink,
        ])
        return button
    }

    // MARK: Показ

    private func present() {
        guard let screen = NSScreen.main?.frame else { return }
        let size = panel.frame.size
        let index = CGFloat(Self.shown.count - 1)
        let top = screen.maxY - 44 - index * (size.height + 10)
        let final = NSRect(x: screen.midX - size.width / 2, y: top - size.height, width: size.width, height: size.height)
        panel.setFrame(final.offsetBy(dx: 0, dy: size.height + 60), display: false)
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        // Выезд сверху: быстро и мягко, как баннер на iPhone.
        NSAnimationContext.runAnimationGroup { context in
            context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.45
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 1.1, 0.3, 1)
            panel.animator().setFrame(final, display: true)
            panel.animator().alphaValue = 1
        }
        // Своя мелодия (или системный звук) — по кругу, будильник дольше, таймер — минуту.
        Ringtones.start(kind, limit: kind == .alarm ? 300 : 60)
    }

    private func dismiss() {
        Ringtones.stop()
        let frame = panel.frame.offsetBy(dx: 0, dy: panel.frame.height + 60)
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = Motion.off ? 0 : 0.18
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().setFrame(frame, display: true)
            panel.animator().alphaValue = 0
        }, completionHandler: {
            MainActor.assumeIsolated {
                self.panel.orderOut(nil)
                Self.shown.removeAll { $0 === self }
            }
        })
    }

    @objc private func stopTapped() {
        if kind == .alarm { Monitor.shared.stopAlarm() }
        dismiss()
    }

    @objc private func repeatTapped() {
        if kind == .alarm {
            Monitor.shared.snoozeAlarm()
        } else {
            Monitor.shared.restartTimer(id: timerID)
        }
        dismiss()
    }
}

// MARK: - Идущий таймер — капсула сверху, как Live Activity на iPhone

/// Пока идёт таймер, сверху по центру экрана висит чёрная капсула: значок, название
/// и оранжевые цифры обратного отсчёта. Появляется — выезжает вниз, таймеров нет — уезжает.
/// Щелчок открывает «Таймеры», кнопка справа — пауза.
@MainActor
final class TimerIsland: NSObject {

    static let shared = TimerIsland()

    private let panel: NSPanel
    private let title = makeLabel("", font: Theme.text(13, .semibold), color: .white)
    private let time = makeLabel("", font: Theme.digits(17, .bold),
                                 color: NSColor.systemOrange)
    private let pause = NSButton()
    private var ticker: Timer?
    private var visible = false
    private var shownID: String?
    private static let size = NSSize(width: 300, height: 44)

    private override init() {
        panel = NSPanel(contentRect: NSRect(origin: .zero, size: Self.size),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        super.init()
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .statusBar
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]

        let pill = ClickView(frame: NSRect(origin: .zero, size: Self.size))
        pill.wantsLayer = true
        pill.layer?.backgroundColor = NSColor.black.cgColor
        pill.layer?.cornerRadius = Self.size.height / 2
        pill.layer?.cornerCurve = .continuous
        pill.onClick = {
            NSApp.activate(ignoringOtherApps: true)
            NotificationCenter.default.post(name: .noraOpenScreen, object: 12)
        }
        panel.contentView = pill

        let icon = makeSymbol("timer", size: 15, weight: .bold, color: NSColor.systemOrange)
        title.lineBreakMode = .byTruncatingTail
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        pause.isBordered = false
        pause.bezelStyle = .regularSquare
        pause.wantsLayer = true
        pause.layer?.backgroundColor = NSColor.systemOrange.withAlphaComponent(0.25).cgColor
        pause.layer?.cornerRadius = 14
        pause.image = NSImage(compatSymbol: "pause.fill", accessibilityDescription: "Пауза")
        pause.contentTintColor = NSColor.systemOrange
        pause.target = self
        pause.action = #selector(togglePause)
        let row = NSStackView.horizontal(spacing: 10)
        row.alignment = .centerY
        row.translatesAutoresizingMaskIntoConstraints = false
        for view in [icon, title, NSView(), time, pause] as [NSView] { row.addArrangedSubview(view) }
        pill.addSubview(row)
        row.pin(to: pill, insets: NSEdgeInsets(top: 8, left: 16, bottom: 8, right: 8))
        NSLayoutConstraint.activate([pause.widthAnchor.constraint(equalToConstant: 28),
                                     pause.heightAnchor.constraint(equalToConstant: 28)])
    }

    /// Запуск слежения — один раз при старте приложения.
    func start() {
        guard ticker == nil else { return }
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.update() } }
        RunLoop.main.add(timer, forMode: .common)
        ticker = timer
    }

    /// Ближайший к концу идущий таймер (или поставленный на паузу, если идущих нет).
    private var current: Monitor.TimerItem? {
        let timers = Monitor.shared.timers.filter { !$0.fired && $0.remaining > 0 }
        return timers.filter(\.running).min { $0.remaining < $1.remaining } ?? (visible ? timers.first { $0.id == shownID } : nil)
    }

    private func update() {
        guard let item = current else { hide(); return }
        shownID = item.id
        let more = Monitor.shared.timers.filter { $0.running && !$0.fired }.count - 1
        title.stringValue = item.title + (more > 0 ? " · ещё \(more)" : "")
        time.stringValue = Monitor.clock(item.remaining)
        time.textColor = item.running ? NSColor.systemOrange : NSColor(white: 1, alpha: 0.5)
        pause.setAccessibilityLabel(item.running ? "Приостановить таймер" : "Продолжить таймер")
        pause.image = NSImage(compatSymbol: item.running ? "pause.fill" : "play.fill", accessibilityDescription: nil)
        show()
    }

    private func frame(hidden: Bool) -> NSRect {
        let screen = NSScreen.main?.frame ?? .zero
        let visibleTop = NSScreen.main?.visibleFrame.maxY ?? screen.maxY
        let y = hidden ? screen.maxY + 10 : visibleTop - Self.size.height - 8
        return NSRect(x: screen.midX - Self.size.width / 2, y: y, width: Self.size.width, height: Self.size.height)
    }

    private func show() {
        guard !visible else { return }
        visible = true
        panel.setFrame(frame(hidden: true), display: false)
        panel.alphaValue = 1
        panel.orderFrontRegardless()
        // Выезжает вниз с лёгким «пружинным» доводом.
        NSAnimationContext.runAnimationGroup { context in
            context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.5
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 1.15, 0.3, 1)
            panel.animator().setFrame(frame(hidden: false), display: true)
        }
    }

    private func hide() {
        guard visible else { return }
        visible = false
        shownID = nil
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = Motion.off ? 0 : 0.18
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().setFrame(frame(hidden: true), display: true)
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated { if self?.visible == false { self?.panel.orderOut(nil) } }
        })
    }

    @objc private func togglePause() {
        guard let id = shownID, let index = Monitor.shared.timers.firstIndex(where: { $0.id == id }) else { return }
        Monitor.shared.toggleTimer(index)
        update()
    }
}

/// Вид, по щелчку которого что-то происходит (капсула таймера).
private final class ClickView: NSView {
    var onClick: (() -> Void)?
    override func mouseDown(with event: NSEvent) { onClick?() }
}
