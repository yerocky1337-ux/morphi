import AppKit
import ApplicationServices

/// Режим подсказки никак не вызывает агент действий, захват экрана и синтез ввода.
@MainActor
final class WindowGuidePanel {
    static let shared = WindowGuidePanel()
    private var scan: Task<Void, Never>?
    private var marker: NSPanel?
    private var revision = UUID()

    @discardableResult
    func stop() -> Bool {
        let active = scan != nil || marker != nil
        revision = UUID()
        scan?.cancel()
        scan = nil
        marker?.orderOut(nil)
        marker = nil
        return active
    }

    private func current(_ target: ComputerUseSession.Target) -> CGRect? {
        guard !AppLock.shared.isLocked, !ComputerUseSession.isRunning,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == target.pid else { return nil }
        return ComputerUseSession(target: target).currentBounds()
    }

    func start(_ query: String, target: ComputerUseSession.Target) {
        stop()
        guard let bounds = current(target) else {
            if !AppLock.shared.isLocked { Monitor.shared.toast("Окно изменилось. Повторите поиск.") }
            return
        }
        let id = revision
        let pid = target.pid
        scan = Task {
            let worker = Task.detached(priority: .userInitiated) {
                WindowGuide.scan(query, pid: pid, in: bounds)
            }
            let match = await withTaskCancellationHandler(operation: { await worker.value }, onCancel: { worker.cancel() })
            guard revision == id, !Task.isCancelled else { return }
            scan = nil
            guard current(target) == bounds else { return }
            switch match {
            case .missing: Monitor.shared.toast("Элемент не найден. Назовите видимую кнопку точнее.")
            case .ambiguous: Monitor.shared.toast("Нашлось несколько элементов. Уточните полное название.")
            case .incomplete: Monitor.shared.toast("Не удалось прочитать это окно. Откройте нужную панель и повторите.")
            case .found(let rect):
                let point = CGPoint(x: rect.midX, y: rect.midY)
                guard ComputerUseSession.foregroundWindow(at: point) == target.window,
                      let screen = NSScreen.screens.first else { return }
                let area = WindowGuide.panelRect(rect, mainMaxY: screen.frame.maxY)
                guard NSScreen.screens.contains(where: { $0.frame.contains(CGPoint(x: area.midX, y: area.midY)) }) else { return }
                show(area)
                for _ in 0..<18 {
                    try? await Task.sleep(nanoseconds: 160_000_000)
                    guard revision == id else { return }
                    if current(target) != bounds || ComputerUseSession.foregroundWindow(at: point) != target.window { break }
                }
                stop()
            }
        }
    }

    private func show(_ rect: CGRect) {
        let panel = NSPanel(contentRect: rect.insetBy(dx: -8, dy: -8), styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.level = .floating
        panel.collectionBehavior = [.fullScreenAuxiliary, .ignoresCycle]
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.hasShadow = false
        let ring = NSView(frame: NSRect(origin: .zero, size: panel.frame.size))
        ring.wantsLayer = true
        ring.layer?.cornerRadius = min(14, rect.height / 2 + 6)
        ring.layer?.borderWidth = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast ? 5 : 3
        ring.layer?.borderColor = Theme.accent.cgColor
        ring.layer?.backgroundColor = Theme.accent.withAlphaComponent(0.10).cgColor
        panel.contentView = ring
        marker = panel
        panel.orderFrontRegardless()
        if !Motion.off {
            let pulse = CABasicAnimation(keyPath: "opacity")
            pulse.fromValue = 0.6
            pulse.toValue = 1
            pulse.autoreverses = true
            pulse.duration = 0.48
            pulse.repeatCount = 2
            ring.layer?.add(pulse, forKey: "guide")
        }
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: "Элемент найден и подсвечен", .priority: NSAccessibilityPriorityLevel.medium.rawValue])
    }
}

extension WindowGuide {
    private static func rect(_ node: AXUIElement) -> CGRect? {
        guard let p = ComputerUseSession.value(node, kAXPositionAttribute),
              let s = ComputerUseSession.value(node, kAXSizeAttribute),
              CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
        var position = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(unsafeBitCast(p, to: AXValue.self), .cgPoint, &position),
              AXValueGetValue(unsafeBitCast(s, to: AXValue.self), .cgSize, &size) else { return nil }
        return CGRect(origin: position, size: size)
    }

    static func scan(_ query: String, pid: pid_t, in bounds: CGRect) -> Match {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.15)
        guard let window = ComputerUseSession.element(app, kAXFocusedWindowAttribute),
              let extent = rect(window), ComputerUseSession.sameBounds(extent, bounds) else { return .incomplete }
        let deadline = CACurrentMediaTime() + 1.6
        var queue = [window]
        var cursor = 0
        var candidates = [Control]()
        var visited = Set<AXUIElement>()
        while cursor < queue.count {
            guard !Task.isCancelled, CACurrentMediaTime() < deadline else { return .incomplete }
            let node = queue[cursor]
            cursor += 1
            guard visited.insert(node).inserted else { continue }
            AXUIElementSetMessagingTimeout(node, 0.13)
            guard let role = ComputerUseSession.value(node, kAXRoleAttribute) as? String else { continue }
            if role == kAXTextAreaRole || role == kAXStaticTextRole || role == kAXImageRole { continue }
            if roles.contains(role) {
                guard ComputerUseSession.value(node, kAXSubroleAttribute) as? String != kAXSecureTextFieldSubrole,
                      ComputerUseSession.value(node, kAXEnabledAttribute) as? Bool != false,
                      let frame = rect(node), bounds.contains(frame) else { continue }
                let names = [kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute, kAXPlaceholderValueAttribute]
                    .compactMap { ComputerUseSession.value(node, $0) as? String }
                candidates.append(Control(labels: names, role: role, secure: false, enabled: true, frame: frame))
                continue
            }
            var children: CFArray?
            let allowance = 1000 - queue.count
            guard allowance > 0 else { return .incomplete }
            let status = AXUIElementCopyAttributeValues(node, kAXChildrenAttribute as CFString, 0, allowance + 1, &children)
            if status == .cannotComplete { return .incomplete }
            if let nodes = children as? [AXUIElement] {
                guard nodes.count <= allowance else { return .incomplete }
                queue.append(contentsOf: nodes)
            }
        }
        return match(query, candidates, in: bounds)
    }
}
