import AppKit

enum DesignSystem {
    struct Tone {
        let light: NSColor
        let dark: NSColor
        private let studio: NSColor?
        private let pistachio: (NSColor, NSColor)?

        init(_ light: UInt32, _ dark: UInt32, studio: UInt32? = nil, pistachio: (UInt32, UInt32)? = nil) {
            self.light = Self.color(light)
            self.dark = Self.color(dark)
            self.studio = studio.map(Self.color)
            self.pistachio = pistachio.map { (Self.color($0.0), Self.color($0.1)) }
        }

        func resolve(_ isLight: Bool) -> NSColor {
            if InterfaceLayout.active == .pistachio, let pistachio { return isLight ? pistachio.0 : pistachio.1 }
            if isLight { return light }
            if InterfaceLayout.active == .studio, let studio { return studio }
            return dark
        }

        private static func color(_ rgb: UInt32) -> NSColor {
            NSColor(srgbRed: CGFloat((rgb >> 16) & 255) / 255,
                    green: CGFloat((rgb >> 8) & 255) / 255,
                    blue: CGFloat(rgb & 255) / 255, alpha: 1)
        }
    }

    struct SemanticColor {
        private let normalLight: NSColor
        private let normalDark: NSColor
        private let tone: Tone?
        private let contrastLight: NSColor
        private let contrastDark: NSColor

        init(color: NSColor, minimumOpacity: CGFloat? = nil, tone: Tone? = nil) {
            func token(_ appearance: NSAppearance.Name) -> NSColor {
                let resolved = Self.resolve(color, in: appearance)
                guard let minimumOpacity, resolved.alphaComponent < minimumOpacity else { return resolved }
                return resolved.withAlphaComponent(minimumOpacity)
            }
            self.tone = tone
            normalLight = tone?.light ?? token(.aqua)
            normalDark = tone?.dark ?? token(.darkAqua)
            contrastLight = token(.accessibilityHighContrastAqua)
            contrastDark = token(.accessibilityHighContrastDarkAqua)
        }

        var light: NSColor { resolve(true) }
        var dark: NSColor { resolve(false) }

        func resolve(_ isLight: Bool) -> NSColor {
            if DesignSystem.increasedContrast { return isLight ? contrastLight : contrastDark }
            return tone?.resolve(isLight) ?? (isLight ? normalLight : normalDark)
        }

        private static func resolve(_ color: NSColor, in name: NSAppearance.Name) -> NSColor {
            guard let appearance = NSAppearance(named: name) else { return color }
            var resolved = color
            appearance.performAsCurrentDrawingAppearance {
                resolved = color.usingColorSpace(.sRGB) ?? color
            }
            return resolved
        }
    }

    static let canvas = SemanticColor(color: .windowBackgroundColor, tone: Tone(0xF4F3EF, 0x151719, studio: 0x171C2A, pistachio: (0xFAFCF7, 0x151E1A)))
    static let canvasHighlight = SemanticColor(color: .underPageBackgroundColor, tone: Tone(0xFAF9F6, 0x1C1F22, studio: 0x1D2231, pistachio: (0xEAF2E4, 0x1C2A23)))
    static let surface = SemanticColor(color: .controlBackgroundColor, tone: Tone(0xFFFEFC, 0x202327, studio: 0x212635, pistachio: (0xFFFFFF, 0x202E27)))
    static let raised = SemanticColor(color: .textBackgroundColor, tone: Tone(0xEFEFEB, 0x2B3035, studio: 0x2A3040, pistachio: (0xEAF2E4, 0x2A3930)))
    static let ink = SemanticColor(color: .labelColor, tone: Tone(0x222724, 0xF3F4EF))
    // Keep the system's secondary tone legible on opaque panels in light and dark appearances.
    static let secondaryInk = SemanticColor(color: .secondaryLabelColor, minimumOpacity: 0.85, tone: Tone(0x484F4C, 0xCFD5D1))
    static let separator = SemanticColor(color: .separatorColor)
    static let accent = Tone(0x135C66, 0x91D2E0, studio: 0xCDBEF1, pistachio: (0x245B38, 0xA5DF99))
    static let accentInk = Tone(0xFFFFFF, 0x172C32, studio: 0x21153D, pistachio: (0xFFFFFF, 0x203015))

    static let muted = Tone(0x525A56, 0xBEC7C1)
    static let selection = Tone(0xDCECEE, 0x253D42, studio: 0x37334B, pistachio: (0xD5EDCE, 0x284530))
    static let success = Tone(0x245B39, 0x9EDBB5)
    static let warning = Tone(0x734807, 0xF6CA7C)
    static let danger = Tone(0x902824, 0xFFB2AC)
    static let info = Tone(0x225788, 0xABCEFA)
    static let focus = accent
    // Keep small text at full strength. Only the button face and outline are softened.
    static let buttonFace = Tone(0x246D76, 0x7CC4CF, studio: 0xBAABE8, pistachio: (0x407746, 0x94C98B))
    static var outlineOpacity: CGFloat { increasedContrast ? 1 : 0.62 }
    static let overlay = raised
    static let hover: CGFloat = 0.055
    static let pressed: CGFloat = 0.10

    enum ButtonRole {
        case primary, secondary, ghost, danger, selected

        func colors(light: Bool, hovered: Bool = false, down: Bool = false) -> (fill: NSColor, ink: NSColor) {
            let background: NSColor
            let label: NSColor
            switch self {
            case .primary:
                background = (increasedContrast ? accent : buttonFace).resolve(light)
                label = accentInk.resolve(light)
            case .secondary, .ghost:
                background = self == .ghost ? .clear : raised.resolve(light)
                label = ink.resolve(light)
            case .danger:
                background = surface.resolve(light)
                label = DesignSystem.danger.resolve(light)
            case .selected:
                background = selection.resolve(light)
                label = accent.resolve(light)
            }
            let amount = down ? pressed : hovered ? hover : 0
            guard amount > 0 else { return (background, label) }
            if self == .ghost { return (label.withAlphaComponent(amount), label) }
            // Keep the text opaque even over tinted glass.
            let shade = light ? NSColor.black : NSColor.white
            return (background.blended(withFraction: amount, of: shade) ?? background, label)
        }
    }

    enum Spacing {
        static let half: CGFloat = 4
        static let small: CGFloat = 8
        static let medium: CGFloat = 12
        static let control: CGFloat = 16
        static let section: CGFloat = 24
        static let page: CGFloat = 32
    }

    enum IconSize {
        static let inline: CGFloat = 15
        static let sidebar: CGFloat = 18
        static let sidebarSlot: CGFloat = 22
    }

    enum Radius {
        static let control: CGFloat = 12
        static let card: CGFloat = 16
        static let panel: CGFloat = 22
        static let sidebar: CGFloat = 22
        static let toolbar: CGFloat = 24

        static func capsule(height: CGFloat) -> CGFloat { height / 2 }
        static func inset(from outer: CGFloat, padding: CGFloat) -> CGFloat {
            max(0, outer - padding)
        }
    }

    enum ControlSize: CGFloat {
        case compact = 28
        case regular = 32
        case large = 40
    }

    enum Text {
        case title, heading, body, caption, code

        var font: NSFont {
            switch self {
            case .title: return Theme.text(26, .semibold)
            case .heading: return Theme.text(16, .semibold)
            case .body: return Theme.text(13)
            case .caption: return Theme.text(11, .medium)
            case .code: return Theme.mono(12, .regular)
            }
        }
    }

    enum GlassMaterial {
        case solid, visualEffect, liquid

        static func needsOpaque(disabled: Bool, reduceTransparency: Bool, increaseContrast: Bool) -> Bool {
            disabled || reduceTransparency || increaseContrast
        }

        static func resolve(enabled: Bool, opaque: Bool, supportsLiquid: Bool) -> Self {
            guard enabled, !opaque else { return .solid }
            return supportsLiquid ? .liquid : .visualEffect
        }
    }

    enum GlassRole { case decoration, sidebar, toolbar, composer }

    static func glassPanel(radius: CGFloat = Theme.radius, tint: NSColor? = nil, interactive: Bool = false,
                           grouped: Bool = false, content: NSView? = nil, role: GlassRole = .decoration) -> GlassPanel {
        GlassPanel(radius: radius, tint: tint, interactive: interactive, grouped: grouped,
                   content: content, role: role)
    }

    static func glassBackdrop(light: Bool, opaque: Bool, tint: NSColor? = nil) -> NSColor {
        let base = surface.resolve(light)
        let shaded = tint.flatMap { base.blended(withFraction: 0.06, of: $0.withAlphaComponent(1)) } ?? base
        return shaded.withAlphaComponent(opaque ? 1 : 0.92)
    }

    private static func contrast(_ foreground: NSColor, on background: NSColor) -> CGFloat {
        let flat = background.blended(withFraction: foreground.alphaComponent,
                                      of: foreground.withAlphaComponent(1)) ?? foreground
        let a = Theme.luminance(flat)
        let b = Theme.luminance(background)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    static func glassContrast(_ foreground: NSColor, light: Bool, opaque: Bool, tint: NSColor? = nil) -> CGFloat {
        let surface = glassBackdrop(light: light, opaque: opaque, tint: tint)
        return [NSColor.black, NSColor.white].map { wallpaper in
            let background = wallpaper.blended(withFraction: surface.alphaComponent,
                                               of: surface.withAlphaComponent(1)) ?? wallpaper
            return contrast(foreground, on: background)
        }.min() ?? 1
    }

    static func sidebarInk(_ requested: NSColor?, tint: NSColor?) -> NSColor {
        guard let requested, glassContrast(requested, light: Theme.isLight,
                                            opaque: Glass.prefersSolid, tint: tint) >= 4.5 else {
            return Theme.textDim
        }
        return requested
    }

    static let minimumTarget: CGFloat = 44
    static var workspaceTarget: CGFloat { InterfaceLayout.active.usesWorkspace ? minimumTarget : 0 }
    static var primaryTarget: CGFloat { max(minimumTarget, ceil(minimumTarget / ButtonSize.scale)) }

    static var duration: TimeInterval { Motion.off ? 0 : 0.18 }
    static let feedbackTiming = CAMediaTimingFunction(controlPoints: 0.2, 0.8, 0.3, 1)
    static var increasedContrast: Bool {
        accessibilityOverride("NORA_INCREASE_CONTRAST") ?? NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
    }
    static var reduceMotion: Bool {
        accessibilityOverride("NORA_REDUCE_MOTION") ?? NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }
    static var reduceTransparency: Bool {
        accessibilityOverride("NORA_REDUCE_TRANSPARENCY") ?? NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
    }

    private static func accessibilityOverride(_ key: String) -> Bool? {
        guard let raw = ProcessInfo.processInfo.environment[key] else { return nil }
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "1", "true", "yes", "on": return true
        case "0", "false", "no", "off": return false
        default: return nil
        }
    }

    static func scaled(_ size: CGFloat) -> CGFloat { (size * Theme.textScale * 2).rounded() / 2 }
}

/// Подложка со скруглением. Панели управления передают содержимое в материал,
/// чтобы AppKit адаптировал его к фону, а карточки могут использовать только подложку.
final class GlassPanel: NSView {

    private var backdrop = NSView()
    private let usesGlass: Bool
    private let panelRadius: CGFloat
    private let panelTint: NSColor?
    private let grouped: Bool
    private let embeddedContent: NSView?
    private let role: DesignSystem.GlassRole
    private let controlSurface = NSView()
    private var controlTint: NSColor?
    private weak var glassSurface: NSView?
    private var materialKind: DesignSystem.GlassMaterial?
    private var hoverTracking: NSTrackingArea?
    private var hovered = false

    fileprivate init(radius: CGFloat, tint: NSColor?, interactive: Bool, grouped: Bool,
                     content: NSView?, role: DesignSystem.GlassRole) {
        usesGlass = interactive
        panelRadius = radius
        panelTint = tint
        self.grouped = grouped
        embeddedContent = content
        self.role = role
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = true
        autoresizingMask = [.width, .height]
        wantsLayer = true
        layer?.cornerRadius = radius
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.borderWidth = radius > 0 ? 0.5 : 0
        if role != .decoration, let content {
            controlSurface.wantsLayer = true
            controlSurface.translatesAutoresizingMaskIntoConstraints = false
            controlSurface.layer?.cornerRadius = radius
            controlSurface.layer?.cornerCurve = .continuous
            controlSurface.addSubview(content)
            content.translatesAutoresizingMaskIntoConstraints = false
            content.pin(to: controlSurface)
        }
        refreshAppearance()
        NotificationCenter.default.addObserver(self, selector: #selector(glassChanged),
                                               name: .noraGlassChanged, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(glassChanged),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    var hostFill: NSColor?

    @objc private func glassChanged() {
        refreshAppearance()
        if let hostFill, !usesGlass, !isHidden {
            superview?.layer?.backgroundColor = Glass.cardFill(hostFill).cgColor
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        refreshAppearance()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshAppearance()
    }

    func setControlTint(_ tint: NSColor?) {
        controlTint = tint
        refreshAppearance()
    }

    func refreshAppearance() {
        let hosted = role != .decoration && embeddedContent != nil ? controlSurface : embeddedContent
        let kind = DesignSystem.GlassMaterial.resolve(enabled: usesGlass, opaque: usesGlass && Glass.prefersSolid,
                                                      supportsLiquid: Glass.isAvailable)
        if kind != materialKind {
            // При смене материала сохраняем сам контрол и его состояние.
            if #available(macOS 26.0, *), let glass = glassSurface as? NSGlassEffectView {
                glass.contentView = nil
            } else {
                hosted?.removeFromSuperview()
            }
            backdrop.removeFromSuperview()
            glassSurface = nil
            if #available(macOS 26.0, *), kind == .liquid {
                let glass = NSGlassEffectView()
                glass.cornerRadius = panelRadius
                #if swift(>=6.4)
                if #available(macOS 27.0, *) { glass.effectIsInteractive = true }
                #endif
                glassSurface = glass
                if grouped {
                    let container = NSGlassEffectContainerView()
                    container.contentView = glass
                    backdrop = container
                } else {
                    backdrop = glass
                }
            } else if kind == .visualEffect {
                let material = NSVisualEffectView()
                material.material = .underWindowBackground
                material.blendingMode = .withinWindow
                material.state = .active
                backdrop = material
            } else {
                backdrop = NSView()
                backdrop.wantsLayer = true
            }
            materialKind = kind
            backdrop.translatesAutoresizingMaskIntoConstraints = false
            addSubview(backdrop)
            backdrop.pin(to: self)
            if let content = hosted {
                content.translatesAutoresizingMaskIntoConstraints = false
                if #available(macOS 26.0, *), let glass = glassSurface as? NSGlassEffectView {
                    glass.contentView = content
                } else {
                    backdrop.addSubview(content)
                    content.pin(to: backdrop)
                }
            }
        }
        if #available(macOS 26.0, *), let glass = glassSurface as? NSGlassEffectView {
            glass.style = Glass.level == .clear ? .clear : .regular
            glass.tintColor = panelTint ?? Glass.tint
            backdrop.alphaValue = embeddedContent == nil ? Glass.glassOpacity : 1
            layer?.backgroundColor = NSColor.clear.cgColor
        } else if kind == .visualEffect {
            backdrop.alphaValue = embeddedContent == nil ? Glass.glassOpacity : 1
            layer?.backgroundColor = (panelTint ?? Glass.tint ?? .clear).cgColor
        } else {
            backdrop.alphaValue = 1
            backdrop.layer?.backgroundColor = (role == .decoration && usesGlass ? Theme.widgetSurface : Theme.card).cgColor
            layer?.backgroundColor = NSColor.clear.cgColor
        }
        if role != .decoration {
            let surface = DesignSystem.glassBackdrop(light: Theme.isLight, opaque: kind == .solid, tint: controlTint)
            controlSurface.layer?.backgroundColor = surface.cgColor
        }
        layer?.borderColor = (hovered && usesGlass ? Glass.hoverEdge : Theme.hairline).cgColor
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard usesGlass else { return }
        _ = resetHoverTracking(&hoverTracking)
    }

    override func mouseEntered(with event: NSEvent) { setHovered(true) }
    override func mouseExited(with event: NSEvent) { setHovered(false) }

    func setHovered(_ on: Bool) {
        hovered = on
        CATransaction.begin()
        CATransaction.setAnimationDuration(Motion.off ? 0 : 0.18)
        layer?.borderColor = (on ? Glass.hoverEdge : Theme.hairline).cgColor
        CATransaction.commit()
    }
}
