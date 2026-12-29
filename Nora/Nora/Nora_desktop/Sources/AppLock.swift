import AppKit
import LocalAuthentication

// MARK: - Вход в Нору по Touch ID или паролю Mac

/// Защита окна Норы средствами Apple: Touch ID, Apple Watch или пароль от Mac — то, что macOS
/// разрешает на этом компьютере. Пароль Нора не видит и не хранит: проверяет сама система.
/// Окно закрыто при запуске и после сна или блокировки экрана.
final class AppLock: NSObject {

    static let shared = AppLock()
    private weak var window: NSWindow?
    var blocksExternalInput: Bool { isLocked || (Self.enabled && window == nil) }
    var isLocked: Bool { cover != nil }

    private var cover: NSView?
    private var checking = false

    static var enabled: Bool {
        get { UserDefaults.standard.bool(forKey: "nora_app_lock") }
        set { UserDefaults.standard.set(newValue, forKey: "nora_app_lock") }
    }

    /// Через сколько секунд без дела Нора запирается сама; 0 — никогда (только при запуске и сне Mac).
    static let timeouts: [(seconds: Int, title: String)] = [
        (5, "5 секунд"), (20, "20 секунд"), (60, "1 минута"), (300, "5 минут"), (600, "10 минут"),
        (1200, "20 минут"), (3600, "1 час"), (0, "Никогда"),
    ]

    static var timeout: Int {
        get { UserDefaults.standard.object(forKey: "nora_app_lock_after") as? Int ?? 0 }
        set {
            UserDefaults.standard.set(newValue, forKey: "nora_app_lock_after")
            shared.lastActivity = Date()
        }
    }

    /// Последнее действие человека в Норе: щелчок, клавиша, прокрутка. Пока Нора в фоне — время ухода.
    private var lastActivity = Date()
    private var idleTimer: Timer?

    /// Что умеет этот Mac: «Touch ID» или «пароль Mac».
    static var methodTitle: String {
        let context = LAContext()
        _ = context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil)
        return context.biometryType == .touchID ? "Touch ID или пароль Mac" : "пароль Mac"
    }

    func attach(to window: NSWindow) {
        self.window = window
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(systemLocked), name: NSWorkspace.screensDidSleepNotification, object: nil)
        center.addObserver(self, selector: #selector(systemLocked), name: NSWorkspace.willSleepNotification, object: nil)
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(systemLocked),
                                                            name: Notification.Name("com.apple.screenIsLocked"), object: nil)
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil,
                                               queue: .main) { [weak self] _ in
            if self?.cover != nil { self?.unlock() }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil,
                                               queue: .main) { [weak self] _ in self?.lastActivity = Date() }
        NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown, .scrollWheel, .mouseMoved]) {
            [weak self] event in
            if event.window === self?.window || event.window == nil || NSApp.isActive { self?.lastActivity = Date() }
            return event
        }
        idleTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.checkIdle() }
        if Self.enabled { lock() }
    }

    /// Прошло выбранное время без дела — запираем. Touch ID спросим, когда человек вернётся к Норе.
    private func checkIdle() {
        guard Self.enabled, Self.timeout > 0, cover == nil, !checking,
              Self.idle(since: lastActivity, now: Date(), timeout: Self.timeout) else { return }
        lock(prompt: false)
    }

    static func idle(since last: Date, now: Date, timeout: Int) -> Bool {
        timeout > 0 && now.timeIntervalSince(last) >= Double(timeout)
    }

    @objc private func systemLocked() {
        if Self.enabled { DispatchQueue.main.async { self.lock(prompt: false) } }
    }

    /// Закрыть окно заслонкой и сразу спросить Touch ID / пароль.
    /// prompt — сразу спросить; при сне и блокировке экрана — спросим, когда к Норе вернутся.
    func lock(prompt: Bool = true) {
        guard cover == nil, let content = window?.contentView else { return }
        NotificationCenter.default.post(name: Notification.Name("noraWillLock"), object: nil)
        let veil = LockCover()
        veil.translatesAutoresizingMaskIntoConstraints = false
        veil.wantsLayer = true
        veil.layer?.backgroundColor = (Theme.customBackground ?? Theme.auroraBottom).cgColor
        let icon = makeSymbol("lock.fill", size: 34, weight: .semibold, color: Theme.text)
        let title = makeLabel("Нора заблокирована", font: Theme.rounded(24, .bold), align: .center)
        let note = makeLabel("Войдите: \(Self.methodTitle)", font: Theme.text(13), color: Theme.textMuted, align: .center)
        let button = makePillButton("Разблокировать", symbol: "touchid", style: .accent, height: 34,
                                    target: self, action: #selector(unlock))
        let stack = NSStackView.vertical(spacing: 10, alignment: .centerX)
        stack.translatesAutoresizingMaskIntoConstraints = false
        [icon, title, note].forEach { stack.addArrangedSubview($0) }
        stack.setCustomSpacing(18, after: note)
        stack.addArrangedSubview(button)
        veil.addSubview(stack)
        content.placeOverlay(veil)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: veil.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: veil.centerYAnchor),
        ])
        cover = veil
        if prompt, NSApp.isActive { unlock() }
    }

    @objc func unlock() {
        guard cover != nil, !checking else { return }
        checking = true
        let context = LAContext()
        context.localizedCancelTitle = "Отмена"
        var error: NSError?
        // Ни Touch ID, ни пароля на этом Mac нет — запирать нечем, открываем.
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            checking = false
            open()
            return
        }
        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "открыть Нору") { [weak self] ok, _ in
            DispatchQueue.main.async {
                self?.checking = false
                if ok { self?.open() }
            }
        }
    }

    private func open() {
        guard let veil = cover else { return }
        cover = nil
        lastActivity = Date()
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.25; veil.animator().alphaValue = 0 },
                                             completionHandler: { veil.removeFromSuperview() })
    }

    /// Включение защиты подтверждаем той же проверкой — чтобы её не включил кто-то посторонний за ключ.
    static func setEnabled(_ on: Bool, completion: @escaping (Bool) -> Void) {
        let context = LAContext()
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else {
            Monitor.shared.toast("На этом Mac нет ни Touch ID, ни пароля, поэтому защиту включить нельзя")
            completion(false)
            return
        }
        context.evaluatePolicy(.deviceOwnerAuthentication,
                               localizedReason: on ? "включить вход в Нору по паролю" : "выключить вход в Нору по паролю") { ok, _ in
            DispatchQueue.main.async {
                if ok { enabled = on }
                completion(ok)
            }
        }
    }
}

/// Заслонка: щелчки и прокрутка не доходят до Норы под ней.
private final class LockCover: NSView {
    override func mouseDown(with event: NSEvent) {}
    override func scrollWheel(with event: NSEvent) {}
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit == nil ? nil : (hit is NSButton ? hit : self)
    }
}
