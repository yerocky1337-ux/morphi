import Foundation

#if !DICTATION_TARGET_TEST
import AppKit
import ApplicationServices
import Carbon
#endif

// MARK: - Настройки и модель диктовки в активное приложение (F2)

struct DictationSettings: Codable, Equatable {
    static let durationRange = 10...300

    var enabled: Bool
    var maxDurationSeconds: Int
    var playSound: Bool
    var keepLastInClipboard: Bool

    init(
        enabled: Bool = false,
        maxDurationSeconds: Int = 60,
        playSound: Bool = true,
        keepLastInClipboard: Bool = false
    ) {
        self.enabled = enabled
        self.maxDurationSeconds = Self.clampDuration(maxDurationSeconds)
        self.playSound = playSound
        self.keepLastInClipboard = keepLastInClipboard
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        let rawDuration = try container.decodeIfPresent(Int.self, forKey: .maxDurationSeconds) ?? 60
        let playSound = try container.decodeIfPresent(Bool.self, forKey: .playSound) ?? true
        let keepLast = try container.decodeIfPresent(Bool.self, forKey: .keepLastInClipboard) ?? false
        self.init(
            enabled: enabled,
            maxDurationSeconds: rawDuration,
            playSound: playSound,
            keepLastInClipboard: keepLast
        )
    }

    static func clampDuration(_ seconds: Int) -> Int {
        min(max(seconds, durationRange.lowerBound), durationRange.upperBound)
    }
}

enum DictationSettingsStore {
    static let defaultsKey = "nora_dictation_settings"

    static func load(from defaults: UserDefaults = .standard) -> DictationSettings {
        guard let data = defaults.data(forKey: defaultsKey),
              let decoded = try? JSONDecoder().decode(DictationSettings.self, from: data) else {
            return DictationSettings()
        }
        return decoded
    }

    static func save(_ settings: DictationSettings, to defaults: UserDefaults = .standard) {
        let normalized = DictationSettings(
            enabled: settings.enabled,
            maxDurationSeconds: settings.maxDurationSeconds,
            playSound: settings.playSound,
            keepLastInClipboard: settings.keepLastInClipboard
        )
        if let data = try? JSONEncoder().encode(normalized) {
            defaults.set(data, forKey: defaultsKey)
        }
    }

    static var current: DictationSettings {
        get { load() }
        set { save(newValue) }
    }
}

enum DictationInsertionResult: Equatable {
    case insertedViaAccessibility
    case insertedViaClipboardFallback(restoredPreviousClipboard: Bool)
    case blockedSecureInput
    case unavailableNoTarget
    case cancelled
    case emptyTranscript
}

enum DictationPreviewState: Equatable {
    case idle
    case recording(partial: String)
    case preview(text: String, warning: String?)
    case permissionRequired
}

protocol DictationInsertionBackend {
    func isSecureInputActive() -> Bool
    func insertViaAccessibility(_ text: String) -> Bool
    func readClipboard() -> String?
    func writeClipboard(_ text: String?)
    func sendPasteShortcut() -> Bool
}

enum DictationInsertionEngine {
    static func commit(
        text: String,
        settings: DictationSettings,
        backend: DictationInsertionBackend
    ) -> DictationInsertionResult {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return .emptyTranscript
        }

        guard !backend.isSecureInputActive() else {
            return .blockedSecureInput
        }

        if backend.insertViaAccessibility(text) {
            if settings.keepLastInClipboard {
                backend.writeClipboard(text)
            }
            return .insertedViaAccessibility
        }

        let previousClipboard = backend.readClipboard()
        backend.writeClipboard(text)
        let pasted = backend.sendPasteShortcut()

        let shouldRestore = !settings.keepLastInClipboard
        if shouldRestore {
            backend.writeClipboard(previousClipboard)
        }

        guard pasted else {
            return .unavailableNoTarget
        }

        return .insertedViaClipboardFallback(restoredPreviousClipboard: shouldRestore)
    }

    static func cancel() -> DictationInsertionResult {
        .cancelled
    }
}

#if !DICTATION_TARGET_TEST

// MARK: - Живой бэкенд вставки (Accessibility + запасной путь через буфер)

final class LiveDictationBackend: DictationInsertionBackend {
    func isSecureInputActive() -> Bool {
        if Carbon.IsSecureEventInputEnabled() {
            return true
        }
        guard AXIsProcessTrusted(), let focused = focusedElement() else {
            return false
        }
        if let subrole = stringAttribute(focused, kAXSubroleAttribute), subrole == "AXSecureTextField" {
            return true
        }
        return false
    }

    func insertViaAccessibility(_ text: String) -> Bool {
        guard AXIsProcessTrusted(), !AppLock.shared.isLocked else {
            return false
        }
        guard let focused = focusedElement() else {
            return false
        }
        if let subrole = stringAttribute(focused, kAXSubroleAttribute), subrole == "AXSecureTextField" {
            return false
        }
        let status = AXUIElementSetAttributeValue(
            focused,
            kAXSelectedTextAttribute as CFString,
            text as CFTypeRef
        )
        return status == .success
    }

    func readClipboard() -> String? {
        NSPasteboard.general.string(forType: .string)
    }

    func writeClipboard(_ text: String?) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        if let text {
            pasteboard.setString(text, forType: .string)
        }
    }

    func sendPasteShortcut() -> Bool {
        guard AXIsProcessTrusted(), !AppLock.shared.isLocked else {
            return false
        }
        guard let source = CGEventSource(stateID: .hidSystemState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false) else {
            return false
        }
        down.flags = .maskCommand
        up.flags = .maskCommand
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
        return true
    }

    private func focusedElement() -> AXUIElement? {
        let systemWide = AXUIElementCreateSystemWide()
        var raw: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(
            systemWide,
            kAXFocusedUIElementAttribute as CFString,
            &raw
        )
        guard result == .success, let raw, CFGetTypeID(raw) == AXUIElementGetTypeID() else {
            return nil
        }
        return unsafeBitCast(raw, to: AXUIElement.self)
    }

    private func stringAttribute(_ element: AXUIElement, _ attribute: String) -> String? {
        var raw: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(element, attribute as CFString, &raw)
        guard result == .success else { return nil }
        return raw as? String
    }
}

// MARK: - Плавающее окно предпросмотра диктовки

private final class DictationFloatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class DictationOverlayController: NSObject {
    static let shared = DictationOverlayController()

    private let backend: DictationInsertionBackend
    private var panel: DictationFloatingPanel?
    private var state: DictationPreviewState = .idle

    private let titleLabel = NSTextField(labelWithString: "Диктовка Норы")
    private let statusLabel = NSTextField(wrappingLabelWithString: "")
    private let textScrollView = NSScrollView()
    private let textView = NSTextView()
    private let warningLabel = NSTextField(wrappingLabelWithString: "")

    private let insertButton = NSButton(title: "Вставить", target: nil, action: nil)
    private let copyButton = NSButton(title: "Скопировать", target: nil, action: nil)
    private let cancelButton = NSButton(title: "Отменить", target: nil, action: nil)
    private let openSettingsButton = NSButton(title: "Открыть настройки", target: nil, action: nil)
    private let recheckButton = NSButton(title: "Проверить снова", target: nil, action: nil)

    var onCommitResult: ((DictationInsertionResult) -> Void)?

    private override init() {
        self.backend = LiveDictationBackend()
        super.init()
    }

    func presentRecording(partial: String = "") {
        guard AXIsProcessTrusted() else {
            presentPermissionRequired()
            return
        }
        state = .recording(partial: partial)
        ensurePanel()
        applyState()
        showPanelWithoutStealingFocus()
    }

    func presentPreview(text: String, warning: String? = nil) {
        guard AXIsProcessTrusted() else {
            presentPermissionRequired()
            return
        }
        state = .preview(text: text, warning: warning)
        ensurePanel()
        applyState()
        showPanelWithoutStealingFocus()
    }

    func presentPermissionRequired() {
        state = .permissionRequired
        ensurePanel()
        applyState()
        showPanelWithoutStealingFocus()
    }

    func dismiss() {
        state = .idle
        panel?.orderOut(nil)
    }

    private func ensurePanel() {
        if panel != nil { return }

        let newPanel = DictationFloatingPanel(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 240),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        newPanel.isFloatingPanel = true
        newPanel.level = .floating
        newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        newPanel.hidesOnDeactivate = false
        newPanel.isReleasedWhenClosed = false
        newPanel.backgroundColor = .clear
        newPanel.isOpaque = false
        newPanel.hasShadow = true

        let effect = NSVisualEffectView()
        effect.material = .hudWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 14
        effect.layer?.masksToBounds = true
        effect.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        titleLabel.textColor = .labelColor

        statusLabel.font = .systemFont(ofSize: 12)
        statusLabel.textColor = .secondaryLabelColor

        warningLabel.font = .systemFont(ofSize: 12)
        warningLabel.textColor = .systemOrange

        textView.isEditable = true
        textView.isRichText = false
        textView.font = .systemFont(ofSize: 14)
        textView.textColor = .labelColor
        textView.drawsBackground = false
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.textContainerInset = NSSize(width: 6, height: 6)

        textScrollView.documentView = textView
        textScrollView.hasVerticalScroller = true
        textScrollView.drawsBackground = true
        textScrollView.backgroundColor = NSColor.textBackgroundColor.withAlphaComponent(0.55)
        textScrollView.wantsLayer = true
        textScrollView.layer?.cornerRadius = 8
        textScrollView.translatesAutoresizingMaskIntoConstraints = false

        insertButton.target = self
        insertButton.action = #selector(handleInsert)
        insertButton.keyEquivalent = "\r"
        insertButton.bezelStyle = .rounded

        copyButton.target = self
        copyButton.action = #selector(handleCopyFallback)
        copyButton.bezelStyle = .rounded

        cancelButton.target = self
        cancelButton.action = #selector(handleCancel)
        cancelButton.keyEquivalent = "\u{1b}"
        cancelButton.bezelStyle = .rounded

        openSettingsButton.target = self
        openSettingsButton.action = #selector(handleOpenSettings)
        openSettingsButton.bezelStyle = .rounded

        recheckButton.target = self
        recheckButton.action = #selector(handleRecheckPermission)
        recheckButton.bezelStyle = .rounded

        for button in [insertButton, copyButton, cancelButton, openSettingsButton, recheckButton] {
            button.translatesAutoresizingMaskIntoConstraints = false
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        }

        let actionRow = NSStackView(views: [cancelButton, copyButton, insertButton, openSettingsButton, recheckButton])
        actionRow.orientation = .horizontal
        actionRow.spacing = 8
        actionRow.alignment = .centerY
        actionRow.distribution = .fillEqually

        let stack = NSStackView(views: [titleLabel, statusLabel, textScrollView, warningLabel, actionRow])
        stack.orientation = .vertical
        stack.spacing = 10
        stack.alignment = .leading
        stack.translatesAutoresizingMaskIntoConstraints = false

        effect.addSubview(stack)
        newPanel.contentView = effect

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: effect.topAnchor, constant: 14),
            stack.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: effect.trailingAnchor, constant: -14),
            stack.bottomAnchor.constraint(equalTo: effect.bottomAnchor, constant: -14),
            textScrollView.widthAnchor.constraint(equalTo: stack.widthAnchor),
            textScrollView.heightAnchor.constraint(greaterThanOrEqualToConstant: 96),
            actionRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
            warningLabel.widthAnchor.constraint(equalTo: stack.widthAnchor),
            statusLabel.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])

        panel = newPanel
    }

    private func showPanelWithoutStealingFocus() {
        guard let panel else { return }
        if let screen = NSScreen.main ?? NSScreen.screens.first {
            let area = screen.visibleFrame
            let size = panel.frame.size
            let origin = NSPoint(
                x: area.midX - size.width / 2,
                y: area.minY + 90
            )
            panel.setFrameOrigin(origin)
        }
        panel.orderFrontRegardless()
    }

    private func applyState() {
        switch state {
        case .idle:
            break
        case .recording(let partial):
            titleLabel.stringValue = "Диктовка Норы — запись"
            statusLabel.stringValue = "Говорите. Нажмите «Вставить» (Enter) для подстановки или Esc для отмены."
            textView.string = partial
            textScrollView.isHidden = false
            warningLabel.isHidden = true
            insertButton.isHidden = false
            cancelButton.isHidden = false
            copyButton.isHidden = true
            openSettingsButton.isHidden = true
            recheckButton.isHidden = true
        case .preview(let text, let warning):
            titleLabel.stringValue = "Диктовка Норы — предпросмотр"
            statusLabel.stringValue = "Проверьте или отредактируйте текст перед вставкой в активное приложение."
            textView.string = text
            textScrollView.isHidden = false
            if let warning, !warning.isEmpty {
                warningLabel.stringValue = warning
                warningLabel.isHidden = false
            } else {
                warningLabel.isHidden = true
            }
            insertButton.isHidden = false
            cancelButton.isHidden = false
            copyButton.isHidden = (warning == nil)
            openSettingsButton.isHidden = true
            recheckButton.isHidden = true
        case .permissionRequired:
            titleLabel.stringValue = "Нужен доступ «Универсальный доступ»"
            statusLabel.stringValue = "Чтобы Нора могла вставлять надиктованный текст в активное приложение, включите её в «Системные настройки → Конфиденциальность и безопасность → Универсальный доступ»."
            textScrollView.isHidden = true
            warningLabel.isHidden = true
            insertButton.isHidden = true
            copyButton.isHidden = true
            cancelButton.isHidden = false
            openSettingsButton.isHidden = false
            recheckButton.isHidden = false
        }
    }

    @objc private func handleInsert() {
        let text = textView.string
        let settings = DictationSettingsStore.current
        panel?.orderOut(nil)
        let result = DictationInsertionEngine.commit(text: text, settings: settings, backend: backend)
        switch result {
        case .blockedSecureInput:
            presentPreview(
                text: text,
                warning: "Обнаружен защищённый ввод (поле пароля). Вставка заблокирована — вы можете скопировать текст вручную."
            )
            copyButton.isHidden = false
        case .unavailableNoTarget:
            presentPreview(
                text: text,
                warning: "Активное поле ввода недоступно. Текст сохранён в окне — используйте «Скопировать»."
            )
            copyButton.isHidden = false
        case .insertedViaAccessibility, .insertedViaClipboardFallback, .cancelled, .emptyTranscript:
            state = .idle
        }
        onCommitResult?(result)
    }

    @objc private func handleCopyFallback() {
        let text = textView.string
        backend.writeClipboard(text)
        dismiss()
    }

    @objc private func handleCancel() {
        let result = DictationInsertionEngine.cancel()
        dismiss()
        onCommitResult?(result)
    }

    @objc private func handleOpenSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func handleRecheckPermission() {
        if AXIsProcessTrusted() {
            presentPreview(text: textView.string)
        } else {
            presentPermissionRequired()
        }
    }
}

#endif
