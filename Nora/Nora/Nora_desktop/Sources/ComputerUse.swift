import AppKit
import ApplicationServices

/// Screen actions from the explicitly enabled local mode of Quick Nora.
final class ComputerUseSession {
    struct Target {
        let pid: pid_t
        let window: CGWindowID
        let name: String
    }

    private(set) static var isRunning = false
    private static var worker: NoraAgent?
    private static var status: ComputerUseStatus?
    private static var invocation: UUID?

    let target: Target
    private var lastBounds: CGRect?

    init(target: Target) { self.target = target }

    static func target(for app: NSRunningApplication?) -> Target? {
        guard let app, let entry = topWindow(for: app.processIdentifier),
              let window = entry[kCGWindowNumber as String] as? NSNumber else { return nil }
        return Target(pid: app.processIdentifier, window: window.uint32Value, name: app.localizedName ?? "Приложение")
    }

    static func permissionMessage() -> String? {
        if !CGPreflightScreenCaptureAccess() {
            _ = CGRequestScreenCaptureAccess()
            return "Разрешите Норе запись экрана в системных настройках и повторите запрос."
        }
        if !AXIsProcessTrusted() {
            let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(options)
            return "Разрешите Норе управлять компьютером в разделе «Универсальный доступ»."
        }
        return nil
    }

    static func run(_ text: String, on target: Target) {
        guard !isRunning else { return }
        guard CGPreflightScreenCaptureAccess(), AXIsProcessTrusted(),
              NSWorkspace.shared.frontmostApplication?.processIdentifier == target.pid,
              ComputerUseSession(target: target).currentBounds() != nil else {
            Monitor.shared.toast("Выбранное окно больше недоступно. Откройте его и повторите запрос.")
            return
        }
        let provider = AIProviders.current
        guard AIProviders.isReady(provider) else {
            Monitor.shared.toast("Подключите модель в настройках ИИ.")
            return
        }
        let worker = NoraAgent(apiKey: AIProviders.key(of: provider) ?? "", confirmMode: .risky, provider: provider)
        worker.computerUse = ComputerUseSession(target: target)
        self.worker = worker
        let id = UUID()
        invocation = id
        isRunning = true
        let panel = ComputerUseStatus()
        status = panel
        panel.present("Нора смотрит окно «\(target.name)»", running: true)
        worker.onStep = { step in
            DispatchQueue.main.async {
                guard invocation == id else { return }
                status?.update(step)
            }
        }
        worker.run(request: text, context: "") { result in
            DispatchQueue.main.async {
                guard invocation == id else { return }
                invocation = nil
                self.worker = nil
                isRunning = false
                let reply: String
                switch result {
                case let .success(response): reply = Mood.split(response).1
                case let .failure(error): reply = error.localizedDescription
                }
                status?.present(reply.isEmpty ? "Работа завершена." : reply, running: false)
                Monitor.shared.logCommand("Управление окном: \(target.name)")
            }
        }
    }

    static func stop() {
        invocation = nil
        worker?.cancel()
        worker = nil
        isRunning = false
        status?.orderOut(nil)
        status = nil
    }

    static let schemas: [[String: Any]] = {
        let coordinate: [String: Any] = ["type": "number", "minimum": 0, "maximum": 1]
        func tool(_ name: String, _ description: String, _ props: [String: Any], _ required: [String]) -> [String: Any] {
            ["name": name, "description": description,
             "input_schema": ["type": "object", "properties": props, "required": required]]
        }
        return [
            tool("look_at_window", "Покажи текущее изображение выбранного окна. Получи его перед нажатием или прокруткой.", [:], []),
            tool("click_in_window", "Нажми один раз в выбранном окне. x и y — доли ширины и высоты от левого верхнего угла.",
                 ["x": coordinate, "y": coordinate], ["x", "y"]),
            tool("scroll_in_window", "Прокрути содержимое. Отрицательные строки — вниз, положительные — вверх.",
                 ["x": coordinate, "y": coordinate, "lines": ["type": "integer", "minimum": -8, "maximum": 8]], ["x", "y", "lines"]),
            tool("type_in_window", "Введи короткий текст в уже сфокусированное поле окна. Отдельно нажми на поле перед вводом.",
                 ["text": ["type": "string", "maxLength": 500]], ["text"]),
        ]
    }()

    func execute(_ name: String, id: String, input: [String: Any], cancelled: () -> Bool) -> [String: Any] {
        func result(_ message: String, error: Bool = false) -> [String: Any] {
            ["type": "tool_result", "tool_use_id": id, "content": message, "is_error": error]
        }
        guard !cancelled() else { return result("Действие остановлено.", error: true) }
        if name == "look_at_window" {
            lastBounds = nil
            let initialBounds = DispatchQueue.main.sync { activeBounds(cancelled: cancelled) }
            guard let bounds = initialBounds, let image = capture(cancelled: cancelled),
                  DispatchQueue.main.sync(execute: { activeBounds(cancelled: cancelled) }) == bounds else {
                return result("Выбранное окно больше недоступно.", error: true)
            }
            lastBounds = bounds
            return ["type": "tool_result", "tool_use_id": id, "content": [
                ["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": image]],
                ["type": "text", "text": "Текущее окно приложения «\(target.name)». Указатель задаётся координатами от 0 до 1."]
            ]]
        }
        guard let bounds = lastBounds else { return result("Сначала посмотри на окно.", error: true) }
        let (message, success) = DispatchQueue.main.sync { () -> (String, Bool) in
            guard activeBounds(cancelled: cancelled) == bounds else {
                return ("Фокус или окно сменились. Действие остановлено.", false)
            }
            switch name {
            case "click_in_window", "scroll_in_window":
                guard let point = Self.point(input, in: bounds), Self.foregroundWindow(at: point) == target.window else {
                    return ("Указанная точка перекрыта или находится за пределами окна.", false)
                }
                if name == "scroll_in_window" {
                    guard let lines = input["lines"] as? Int, (-8...8).contains(lines), lines != 0,
                          let event = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1,
                                              wheel1: Int32(lines), wheel2: 0, wheel3: 0) else {
                        return ("Укажи число строк от −8 до 8.", false)
                    }
                    event.location = point
                    event.post(tap: .cghidEventTap)
                } else {
                    guard let down = CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: point, mouseButton: .left),
                          let up = CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: point, mouseButton: .left)
                    else { return ("Не удалось нажать в окне.", false) }
                    down.post(tap: .cghidEventTap)
                    up.post(tap: .cghidEventTap)
                }
                ComputerUseStatus.indicate(point)
                return (name == "click_in_window" ? "Нажала в окне." : "Прокрутила окно.", true)
            case "type_in_window":
                guard let text = input["text"] as? String, !text.isEmpty, text.utf16.count <= 500,
                      !text.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
                      hasEditableFocus(in: bounds),
                      let down = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: true),
                      let up = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: false)
                else { return ("Сначала выбери доступное текстовое поле. Пароли ввести нельзя.", false) }
                let units = Array(text.utf16)
                units.withUnsafeBufferPointer { buffer in
                    down.keyboardSetUnicodeString(stringLength: buffer.count, unicodeString: buffer.baseAddress)
                    up.keyboardSetUnicodeString(stringLength: buffer.count, unicodeString: buffer.baseAddress)
                }
                down.postToPid(target.pid)
                up.postToPid(target.pid)
                return ("Ввела текст в активное поле.", true)
            default:
                return ("Действие недоступно в этом режиме.", false)
            }
        }
        if success { lastBounds = nil }
        return result(message, error: !success)
    }

    static func point(_ input: [String: Any], in bounds: CGRect) -> CGPoint? {
        guard let x = input["x"] as? Double, let y = input["y"] as? Double,
              x.isFinite, y.isFinite, (0..<1).contains(x), (0..<1).contains(y), !bounds.isEmpty else { return nil }
        return CGPoint(x: bounds.minX + x * bounds.width, y: bounds.minY + y * bounds.height)
    }

    private static func windows() -> [[String: Any]] {
        (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []).filter { $0[kCGWindowLayer as String] as? Int == 0 }
    }

    private static func bounds(of entry: [String: Any]) -> CGRect? {
        guard let dictionary = entry[kCGWindowBounds as String] as? NSDictionary else { return nil }
        return CGRect(dictionaryRepresentation: dictionary)
    }

    private static func topWindow(for pid: pid_t) -> [String: Any]? {
        windows().first { entry in
            guard entry[kCGWindowOwnerPID as String] as? Int32 == pid, let bounds = bounds(of: entry) else { return false }
            return bounds.width >= 160 && bounds.height >= 100
        }
    }

    func currentBounds() -> CGRect? {
        guard let entry = Self.topWindow(for: target.pid),
              (entry[kCGWindowNumber as String] as? NSNumber)?.uint32Value == target.window else { return nil }
        return Self.bounds(of: entry)
    }

    static func foregroundWindow(at point: CGPoint) -> CGWindowID? {
        guard let entry = windows().first(where: { bounds(of: $0)?.contains(point) == true }) else { return nil }
        return (entry[kCGWindowNumber as String] as? NSNumber)?.uint32Value
    }

    // The modal permission dialog temporarily activates Nora. Never switch
    // away from a third app. execute() rechecks the exact window and bounds.
    func restoreFocusAfterApproval() -> Bool {
        let requested = DispatchQueue.main.sync {
            guard !AppLock.shared.isLocked, Self.worker?.computerUse === self,
                  let app = NSRunningApplication(processIdentifier: target.pid) else { return false }
            return app.isActive || (NSApp.isActive && app.activate(options: []))
        }
        guard requested else { return false }
        for _ in 0..<20 {
            if DispatchQueue.main.sync(execute: { NSWorkspace.shared.frontmostApplication?.processIdentifier == target.pid }) {
                return true
            }
            Thread.sleep(forTimeInterval: 0.025)
        }
        return false
    }

    private func activeBounds(cancelled: () -> Bool) -> CGRect? {
        guard !cancelled(), Self.worker?.computerUse === self, !AppLock.shared.isLocked,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == target.pid else { return nil }
        return currentBounds()
    }

    static func value(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &raw) == .success else { return nil }
        return raw
    }

    static func element(_ parent: AXUIElement, _ attribute: String) -> AXUIElement? {
        guard let raw = value(parent, attribute), CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
        return unsafeBitCast(raw, to: AXUIElement.self)
    }

    static func sameBounds(_ a: CGRect, _ b: CGRect) -> Bool {
        !a.isEmpty && !b.isEmpty && [a.minX - b.minX, a.minY - b.minY,
                                    a.width - b.width, a.height - b.height].allSatisfy { abs($0) <= 2 }
    }

    static func canType(role: String, subrole: String?, focusedBounds: CGRect, targetBounds: CGRect,
                        fieldInFocusedWindow: Bool, matchingWindows: Int) -> Bool {
        fieldInFocusedWindow && matchingWindows == 1 && sameBounds(focusedBounds, targetBounds)
            && [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole].contains(role)
            && subrole != kAXSecureTextFieldSubrole
    }

    private func hasEditableFocus(in bounds: CGRect) -> Bool {
        let app = AXUIElementCreateApplication(target.pid)
        guard let focused = Self.element(app, kAXFocusedUIElementAttribute),
              let focusedWindow = Self.element(app, kAXFocusedWindowAttribute),
              let fieldWindow = Self.element(focused, kAXWindowAttribute),
              let rawPosition = Self.value(focusedWindow, kAXPositionAttribute),
              let rawSize = Self.value(focusedWindow, kAXSizeAttribute),
              CFGetTypeID(rawPosition) == AXValueGetTypeID(),
              CFGetTypeID(rawSize) == AXValueGetTypeID() else { return false }
        let position = unsafeBitCast(rawPosition, to: AXValue.self)
        let size = unsafeBitCast(rawSize, to: AXValue.self)
        var origin = CGPoint.zero
        var dimensions = CGSize.zero
        guard AXValueGetValue(position, .cgPoint, &origin), AXValueGetValue(size, .cgSize, &dimensions) else { return false }
        let matches = Self.windows().filter { entry in
            guard entry[kCGWindowOwnerPID as String] as? Int32 == target.pid, let frame = Self.bounds(of: entry) else { return false }
            return Self.sameBounds(bounds, frame)
        }.count
        return Self.canType(role: Self.value(focused, kAXRoleAttribute) as? String ?? "",
                            subrole: Self.value(focused, kAXSubroleAttribute) as? String,
                            focusedBounds: CGRect(origin: origin, size: dimensions), targetBounds: bounds,
                            fieldInFocusedWindow: CFEqual(focusedWindow, fieldWindow), matchingWindows: matches)
    }

    private func capture(cancelled: () -> Bool) -> String? {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("nora-window-\(UUID().uuidString).jpg")
        defer { try? FileManager.default.removeItem(at: file) }
        let (code, _) = NoraAgent.runProcess("/usr/sbin/screencapture", ["-x", "-o", "-l", "\(target.window)", "-t", "jpg", file.path],
                                            timeout: 10, cancelled: cancelled)
        guard code == 0, !cancelled() else { return nil }
        _ = NoraAgent.runProcess("/usr/bin/sips", ["-Z", "1568", "-s", "formatOptions", "75", file.path], timeout: 8, cancelled: cancelled)
        return (try? Data(contentsOf: file))?.base64EncodedString()
    }
}

private final class ComputerUseStatus: NSPanel {
    private let titleLabel = makeFlowLabel("", font: Theme.text(13, .medium), lines: 5)
    private let button = NSButton()

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 360, height: 94),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        isFloatingPanel = true
        level = .floating
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        button.image = NSImage(systemSymbolName: "stop.circle", accessibilityDescription: "Остановить")
        button.isBordered = false
        button.target = self
        button.action = #selector(closeStatus)
        let row = NSStackView.horizontal(spacing: 10)
        row.alignment = .centerY
        row.edgeInsets = NSEdgeInsets(top: 12, left: 13, bottom: 12, right: 12)
        row.addArrangedSubview(makeSymbol("cursorarrow.rays", size: 15, color: Theme.accent))
        row.addArrangedSubview(titleLabel)
        row.addArrangedSubview(button)
        let glass = DesignSystem.glassPanel(radius: 17, interactive: true, content: row, role: .toolbar)
        contentView = glass
        button.widthAnchor.constraint(equalToConstant: 30).isActive = true
    }

    func update(_ text: String) { titleLabel.stringValue = text }

    func present(_ text: String, running: Bool) {
        update(text)
        let action = running ? "Остановить управление" : "Закрыть результат"
        button.image = NSImage(systemSymbolName: running ? "stop.circle" : "xmark", accessibilityDescription: action)
        button.toolTip = action
        button.setAccessibilityLabel(action)
        let visible = (NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main)?.visibleFrame ?? .zero
        if !visible.isEmpty { setFrameOrigin(NSPoint(x: visible.maxX - frame.width - 16, y: visible.maxY - frame.height - 16)) }
        orderFrontRegardless()
    }

    @objc private func closeStatus() { ComputerUseSession.stop() }

    static func indicate(_ quartzPoint: CGPoint) {
        guard let main = NSScreen.screens.first else { return }
        let point = NSPoint(x: quartzPoint.x, y: main.frame.maxY - quartzPoint.y)
        let marker = NSPanel(contentRect: NSRect(x: point.x + 3, y: point.y - 29, width: 74, height: 27),
                             styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        marker.backgroundColor = .clear
        marker.isOpaque = false
        marker.ignoresMouseEvents = true
        marker.hidesOnDeactivate = false
        marker.isReleasedWhenClosed = false
        marker.level = .floating
        marker.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        let label = makeLabel("Нора", font: Theme.text(11, .semibold), color: Theme.accentInk)
        let mark = NSStackView.horizontal(spacing: 4)
        mark.alignment = .centerY
        mark.edgeInsets = NSEdgeInsets(top: 4, left: 6, bottom: 4, right: 6)
        mark.addArrangedSubview(makeSymbol("cursorarrow", size: 11, color: Theme.accentInk))
        mark.addArrangedSubview(label)
        mark.wantsLayer = true
        mark.layer?.cornerRadius = 9
        mark.layer?.backgroundColor = Theme.accent.cgColor
        marker.contentView = mark
        marker.orderFrontRegardless()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.42) { marker.orderOut(nil) }
    }
}
