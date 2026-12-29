import AppKit
import CoreText

/// Palette and sizes from the 1200 × 800 artwork. Text outside the new workspace
/// continues to use the user's existing theme.
@MainActor
enum Pistachio {
    static func color(_ rgb: Int) -> NSColor {
        NSColor(srgbRed: CGFloat(rgb >> 16 & 255) / 255, green: CGFloat(rgb >> 8 & 255) / 255,
                blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }
    static var paper: NSColor { DesignSystem.canvas.resolve(Theme.isLight) }
    static var sidebar: NSColor { DesignSystem.canvasHighlight.resolve(Theme.isLight) }
    static var ink: NSColor { DesignSystem.ink.resolve(Theme.isLight) }
    static var muted: NSColor { DesignSystem.muted.resolve(Theme.isLight) }
    static var line: NSColor { DesignSystem.increasedContrast ? muted : color(Theme.isLight ? 0xD9E5D6 : 0x35483D) }
    static var green: NSColor { DesignSystem.accent.resolve(Theme.isLight) }
    static var lime: NSColor { color(Theme.isLight ? 0xA8D475 : 0xAAD373) }
    static var onLime: NSColor { color(0x203216) }
    static var selection: NSColor { DesignSystem.selection.resolve(Theme.isLight) }
    static var bubble: NSColor { color(Theme.isLight ? 0xE2F2DB : 0x223D2D) }
    static var surface: NSColor { DesignSystem.surface.resolve(Theme.isLight) }

    private static let loadFaces: Void = {
        for name in ["Inter-Regular", "Inter-SemiBold", "Inter-Italic", "Inter-SemiBoldItalic"] {
            var url = Bundle.main.url(forResource: name, withExtension: "otf", subdirectory: "Fonts")
            if url == nil, Monitor.isDemo, let root = ProcessInfo.processInfo.environment["NORA_PREVIEW_RESOURCES"] {
                url = URL(fileURLWithPath: root).appendingPathComponent("Fonts/\(name).otf")
            }
            if let url { CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil) }
        }
    }()

    static func font(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
        _ = loadFaces
        let actualSize = (size * max(1, Theme.textScale / 1.2) * 2).rounded() / 2
        if weight <= .semibold, let inter = NSFont(name: weight >= .medium ? "Inter-SemiBold" : "Inter-Regular", size: actualSize) {
            return inter
        }
        return .systemFont(ofSize: actualSize, weight: weight)
    }

    static func label(_ text: String, _ size: CGFloat, _ weight: NSFont.Weight = .regular,
                      _ color: NSColor? = nil, alignment: NSTextAlignment = .left) -> NSTextField {
        let field = NSTextField(labelWithString: text)
        field.font = font(size, weight)
        field.textColor = color ?? ink
        field.alignment = alignment
        field.maximumNumberOfLines = 1
        field.lineBreakMode = .byTruncatingTail
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    static func open(_ index: Int) {
        guard !AppLock.shared.isLocked else { return }
        NotificationCenter.default.post(name: .noraOpenScreen, object: index)
    }

    static func selectStyle(_ style: PistachioStyle) {
        style.choose()
        open(0)
    }

    static func offerSwitch() {
        guard !AppLock.shared.isLocked else { return }
        guard !Monitor.isDemo else {
            Monitor.shared.toast("Изменить интерфейс можно в основной версии Норы.")
            return
        }
        let dialog = NSAlert()
        dialog.messageText = "Перейти на «Фисташку»?"
        dialog.informativeText = "Нора перезапустится и откроет новый Обзор. Вернуться к прежнему виду можно в разделе «Оформление»."
        dialog.addButton(withTitle: "Перезапустить")
        dialog.addButton(withTitle: "Отмена")
        guard dialog.runModal() == .alertFirstButtonReturn, !AppLock.shared.isLocked else { return }
        InterfaceLayout.pistachio.save()
        UserDefaults.standard.set(0, forKey: "nora_section")
        SettingsSync.relaunch()
    }

    static func styleMenu() -> NSMenu {
        let menu = NSMenu(title: "Вид обзора")
        for style in PistachioStyle.allCases {
            menu.pistachioAction(style.name, checked: style == .preferred()) { selectStyle(style) }
        }
        return menu
    }

    static func appearanceMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(withTitle: "Вид обзора", action: nil, keyEquivalent: "").submenu = styleMenu()
        let modes = NSMenu()
        for mode in [Theme.Mode.light, .dark, .system] {
            modes.pistachioAction(mode.title, checked: mode == Theme.mode) { Monitor.shared.themeMode = mode }
        }
        menu.addItem(withTitle: "Тема", action: nil, keyEquivalent: "").submenu = modes
        menu.pistachioAction("Оформление…") { open(18) }
        menu.addItem(.separator())
        menu.pistachioAction("Показать или скрыть панель") {
            NotificationCenter.default.post(name: .pistachioToggleSidebar, object: nil)
        }
        menu.pistachioAction("Поиск по Норе") { NotificationCenter.default.post(name: .pistachioFind, object: nil) }
        menu.pistachioAction("Голосовой режим") { NotificationCenter.default.post(name: .pistachioVoice, object: nil) }
        return menu
    }

    static let landscape: NSImage? = resource("Hills", ext: "png").flatMap { NSImage(contentsOf: $0) }
    private static func resource(_ name: String, ext: String) -> URL? {
        if let file = Bundle.main.url(forResource: name, withExtension: ext, subdirectory: "Pistachio") { return file }
        // The layout test executable is run outside the application bundle.
        guard Monitor.isDemo, let root = ProcessInfo.processInfo.environment["NORA_PREVIEW_RESOURCES"] else { return nil }
        return URL(fileURLWithPath: root).appendingPathComponent("Pistachio/\(name).\(ext)")
    }

    static func drawHills(in rect: NSRect, strip: Bool = false) {
        guard let image = landscape, rect.width > 0, rect.height > 0 else { return }
        let size = image.size
        let scale = max(rect.width / size.width, rect.height / size.height)
        let w = rect.width / scale, h = rect.height / scale
        let source = NSRect(x: (size.width - w) / 2, y: (size.height - h) * (strip ? 0.32 : 0.5), width: w, height: h)
        image.draw(in: rect, from: source, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }

    private static var icons: [String: NSImage] = [:]
    static func icon(_ name: String) -> NSImage? {
        guard !name.isEmpty else { return nil }
        if let cached = icons[name] { return cached }
        let file = resource(name, ext: "svg").flatMap { NSImage(contentsOf: $0) }
        let value = file ?? NSImage(systemSymbolName: name, accessibilityDescription: nil)
        value?.isTemplate = true
        icons[name] = value
        return value
    }

    static func paint(_ image: NSImage, color: NSColor, in rect: NSRect) {
        let ratio = min(rect.width / max(image.size.width, 1), rect.height / max(image.size.height, 1))
        let size = NSSize(width: image.size.width * ratio, height: image.size.height * ratio)
        let fit = NSRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2, width: size.width, height: size.height)
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        image.draw(in: fit, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        if image.isTemplate {
            color.setFill()
            fit.fill(using: .sourceIn)
        }
        context.endTransparencyLayer()
    }

    static func fill(_ rect: NSRect, radius: CGFloat, color: NSColor, border: NSColor? = nil) {
        guard rect.width > 0, rect.height > 0 else { return }
        let path = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: radius, yRadius: radius)
        color.setFill()
        path.fill()
        if let border { border.setStroke(); path.lineWidth = 1; path.stroke() }
    }

    static func drawText(_ text: String, in rect: NSRect, font: NSFont, ink: NSColor,
                         alignment: NSTextAlignment = .left, strike: Bool = false) {
        guard !text.isEmpty, rect.width > 0 else { return }
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = alignment
        paragraph.lineBreakMode = .byTruncatingTail
        var attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: ink, .paragraphStyle: paragraph]
        if strike { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        let h = ceil(("Ау" as NSString).size(withAttributes: [.font: font]).height)
        let box = NSRect(x: rect.minX.rounded(), y: (rect.midY - h / 2).rounded(), width: rect.width, height: h + 2)
        (text as NSString).draw(in: box, withAttributes: attributes)
    }
}

extension Notification.Name {
    static let pistachioFind = Notification.Name("nora.pistachio.find")
    static let pistachioVoice = Notification.Name("nora.pistachio.voice")
    static let pistachioToggleSidebar = Notification.Name("nora.pistachio.toggleSidebar")
}

@MainActor
private final class PistachioMenuAction: NSMenuItem {
    private let handler: () -> Void
    init(_ title: String, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(choose), keyEquivalent: "")
        target = self
    }
    required init(coder: NSCoder) { handler = {}; super.init(coder: coder) }
    @objc private func choose() { handler() }
}

@MainActor
extension NSMenu {
    @discardableResult
    func pistachioAction(_ title: String, checked: Bool = false, perform: @escaping () -> Void) -> NSMenuItem {
        let item = PistachioMenuAction(title, handler: perform)
        item.state = checked ? .on : .off
        addItem(item)
        return item
    }
    func presentPistachio(from button: NSView) {
        Localizer.shared.apply(to: self)
        popUp(positioning: nil, at: NSPoint(x: button.bounds.minX, y: button.isFlipped ? button.bounds.maxY : button.bounds.minY), in: button)
    }
}

extension NSView {
    func place(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) {
        let box = NSRect(x: x.rounded(), y: y.rounded(), width: max(0, w.rounded()), height: max(0, h.rounded()))
        if frame != box { frame = box }
    }
}

class PistachioCanvas: NSView {
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }
    override var mouseDownCanMoveWindow: Bool { true }
    func mount(_ children: NSView...) {
        for child in children {
            child.translatesAutoresizingMaskIntoConstraints = true
            addSubview(child)
        }
    }
}

/// Native keyboard and accessibility behavior with a separate visible shape and 44 pt hit area.
class PistachioButton: NSButton {
    enum Kind { case icon, action, primary, round, nav, quiet }
    var kind: Kind
    var glyph: String { didSet { needsDisplay = true } }
    var glyphSize: CGFloat = 19
    var foreground: NSColor?
    var fill: NSColor?
    var active = false { didSet { needsDisplay = true } }
    var alignLeading = false
    var leading: CGFloat = 12
    var glyphColor: NSColor?
    var run: ((PistachioButton) -> Void)?
    var alternateIcon: NSImage?
    var detail = ""
    var caption = "" { didSet { needsDisplay = true } }
    private var hoverArea: NSTrackingArea?
    private(set) var hovering = false
    override var isFlipped: Bool { true }

    init(_ label: String, icon: String = "", kind: Kind = .icon, action: ((PistachioButton) -> Void)? = nil) {
        self.kind = kind
        glyph = icon
        run = action
        super.init(frame: .zero)
        isBordered = false
        title = label
        font = Pistachio.font(kind == .primary ? 13 : 14, kind == .primary ? .semibold : .regular)
        setAccessibilityLabel(label)
        toolTip = label
        target = self
        self.action = #selector(pressed)
        focusRingType = .exterior
    }

    required init?(coder: NSCoder) { nil }
    @objc private func pressed() { run?(self) }

    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() {
        let r = kind == .round ? bounds.width / 2 : DesignSystem.Radius.control
        NSBezierPath(roundedRect: bounds, xRadius: r, yRadius: r).fill()
    }

    override var intrinsicContentSize: NSSize {
        let text = (title as NSString).size(withAttributes: [.font: font ?? Pistachio.font(14)]).width
        return NSSize(width: kind == .icon || kind == .round ? 44 : max(44, ceil(text) + (glyph.isEmpty ? 24 : 52)), height: 44)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area = hoverArea { removeTrackingArea(area) }
        let area = NSTrackingArea(rect: .zero, options: [.activeInKeyWindow, .mouseEnteredAndExited, .inVisibleRect], owner: self)
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseEntered(with event: NSEvent) { hovering = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { hovering = false; needsDisplay = true }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); hovering = false }
    override func resetCursorRects() { if isEnabled { addCursorRect(bounds, cursor: .pointingHand) } }

    override func draw(_ dirtyRect: NSRect) {
        let primary = kind == .primary || kind == .round
        let hasText = kind != .icon && kind != .round
        let role: DesignSystem.ButtonRole = primary ? .primary : active ? .selected : .ghost
        let colors = role.colors(light: Theme.isLight, hovered: hovering && isEnabled, down: isHighlighted)
        let ink = foreground ?? (kind == .quiet ? Pistachio.green : colors.ink)
        let tint = glyphColor ?? (primary ? ink : (kind == .nav && !active ? Pistachio.muted : ink))
        let radius: CGFloat = kind == .round ? bounds.width / 2 : DesignSystem.Radius.control
        let bg = fill ?? colors.fill
        let rect = bounds.insetBy(dx: kind == .icon ? 2 : 0, dy: kind == .round ? 0 : max(0, (bounds.height - 36) / 2))
        if bg != .clear { Pistachio.fill(rect, radius: radius, color: bg) }
        if active {
            let mark = NSRect(x: rect.minX + 3, y: rect.midY - 8, width: 3, height: 16)
            Pistachio.fill(mark, radius: 1.5, color: tint)
        }
        if fill != nil && isEnabled && (hovering || isHighlighted) {
            Pistachio.fill(rect, radius: radius, color: ink.withAlphaComponent(isHighlighted ? DesignSystem.pressed : DesignSystem.hover))
        }
        let alpha: CGFloat = isEnabled ? 1 : 0.5
        let icon = alternateIcon ?? Pistachio.icon(glyph)
        let theFont = font ?? Pistachio.font(14)
        let textWidth = (title as NSString).size(withAttributes: [.font: theFont]).width
        let offset = icon == nil ? 0 : glyphSize + 10
        let dx = alignLeading ? leading : max(4, ((bounds.width - textWidth - offset) / 2).rounded())
        if let icon {
            let frame = NSRect(x: hasText ? dx : (bounds.width - glyphSize) / 2, y: (bounds.height - glyphSize) / 2,
                               width: glyphSize, height: glyphSize)
            Pistachio.paint(icon, color: tint.withAlphaComponent(alpha), in: frame)
        }
        if hasText {
            let x = dx + offset
            let textBox = NSRect(x: x, y: 0, width: bounds.width - x - (detail.isEmpty ? 4 : 28), height: bounds.height)
            Pistachio.drawText(title, in: textBox, font: theFont, ink: ink.withAlphaComponent(alpha))
            if !detail.isEmpty {
                Pistachio.drawText(detail, in: bounds.insetBy(dx: 16, dy: 0), font: Pistachio.font(12),
                                   ink: tint, alignment: .right)
            }
        }
    }
}

/// A shared, draggable, non-scrolling title row for the four main pages.
final class PistachioHeader: PistachioCanvas {
    private let heading: NSTextField
    private let actions: [PistachioButton]
    var drawsRule = true
    init(_ title: String, actions: [PistachioButton]) {
        self.heading = Pistachio.label(title, 19, .bold)
        self.actions = actions
        super.init(frame: .zero)
        mount(heading)
        for action in actions { mount(action) }
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: 66).isActive = true
        setContentHuggingPriority(.required, for: .vertical)
    }
    required init?(coder: NSCoder) { nil }
    override func layout() {
        super.layout()
        var right = bounds.width - 32
        for button in actions.reversed() where !button.isHidden {
            let width = button.intrinsicContentSize.width
            right -= width
            button.place(right, 11, width, 44)
            right -= 8
        }
        heading.place(30, 20, right - 34, 26)
    }
    override func draw(_ dirtyRect: NSRect) {
        guard drawsRule else { return }
        Pistachio.line.setFill()
        NSRect(x: 0, y: bounds.height - 1, width: bounds.width, height: 1).fill()
    }
}

extension ScreenView {
    func preparePistachioPage() {
        useEmbeddedLayout()
        fillsWindowHeight = true
        fitsViewportHeight = true
        stack.spacing = 0
    }
}
