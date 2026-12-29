import AppKit
import SwiftUI

// Keep the macOS 12 property wrapper when newer SDKs also offer a State macro.
private typealias NoraLocalState<Value> = SwiftUI.State<Value>

// SwiftUI shares the workspace spacing, radii, and accent with the AppKit screens.
enum NoraUI {
    typealias Space = DesignSystem.Spacing
    enum Radius {
        static let control = DesignSystem.Radius.control
        static let card = DesignSystem.Radius.card + Space.half
        static let panel = DesignSystem.Radius.panel + Space.half
        static let toolbar = DesignSystem.Radius.toolbar + Space.half

        static func inset(from outer: CGFloat, padding: CGFloat) -> CGFloat {
            DesignSystem.Radius.inset(from: outer, padding: padding)
        }
    }

    static let title = Font.largeTitle.weight(.semibold)
    static let headline = Font.headline
    static let body = Font.body
    static let caption = Font.caption
    static let metric = Font.title2.weight(.semibold).monospacedDigit()
    static let icon = Font.system(size: DesignSystem.IconSize.inline, weight: .medium)

    private static func dynamic(_ token: DesignSystem.SemanticColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            token.resolve(appearance.bestMatch(from: [.darkAqua, .aqua]) != .darkAqua)
        })
    }

    static let canvas = dynamic(DesignSystem.canvas)
    static let surface = dynamic(DesignSystem.surface)
    static let raised = dynamic(DesignSystem.raised)
    static let rule = dynamic(DesignSystem.separator)
    static let secondaryInk = dynamic(DesignSystem.secondaryInk)
    static let focus = Color(nsColor: .keyboardFocusIndicatorColor)
    static let hover = Color.primary.opacity(DesignSystem.hover)
    static let frameWidth: CGFloat = 0.5
    static let contrastFrameWidth: CGFloat = 1
    static let windowRadius = Radius.toolbar + Space.small
    static let controlHeight = DesignSystem.ControlSize.regular.rawValue
    static let voiceHeight = DesignSystem.minimumTarget
    static let motion = Animation.spring(response: 0.32, dampingFraction: 0.85)
    static let levelMotion = Animation.spring(response: 0.25, dampingFraction: 0.9)
    static let levelPulse = 0.20

    static func ink(_ scheme: ColorScheme) -> Color {
        Color(nsColor: DesignSystem.ink.resolve(scheme == .light))
    }

    static func accent(_ scheme: ColorScheme) -> Color {
        Color(nsColor: DesignSystem.accent.resolve(scheme == .light))
    }

    static func accentInk(_ scheme: ColorScheme) -> Color {
        Color(nsColor: DesignSystem.accentInk.resolve(scheme == .light))
    }

    static func success(_ scheme: ColorScheme) -> Color {
        Color(nsColor: DesignSystem.success.resolve(scheme == .light))
    }

    static func warning(_ scheme: ColorScheme) -> Color {
        Color(nsColor: DesignSystem.warning.resolve(scheme == .light))
    }

    static func danger(_ scheme: ColorScheme) -> Color {
        Color(nsColor: DesignSystem.danger.resolve(scheme == .light))
    }

}

private struct NoraGlassEnabledKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    var noraGlassEnabled: Bool {
        get { self[NoraGlassEnabledKey.self] }
        set { self[NoraGlassEnabledKey.self] = newValue }
    }
}

struct PageScaffold<Action: View, Tools: View, Content: View>: View {
    let title: String
    let subtitle: String
    private let action: Action
    private let tools: Tools
    private let content: Content

    init(title: String, subtitle: String = "",
         @ViewBuilder action: () -> Action,
         @ViewBuilder tools: () -> Tools,
         @ViewBuilder content: () -> Content) {
        self.title = title
        self.subtitle = subtitle
        self.action = action()
        self.tools = tools()
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: NoraUI.Space.section) {
            PageHeader(title: title, subtitle: subtitle) { action }
            tools
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(NoraUI.Space.page)
    }
}

struct PageHeader<Action: View>: View {
    let title: String
    let subtitle: String
    @ViewBuilder let action: () -> Action

    var body: some View {
        Group {
            if #available(macOS 13, *) {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: NoraUI.Space.control) {
                        heading.fixedSize(horizontal: true, vertical: false)
                        Spacer(minLength: NoraUI.Space.small)
                        action().fixedSize()
                    }
                    VStack(alignment: .leading, spacing: NoraUI.Space.small) {
                        heading
                        action()
                    }
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: NoraUI.Space.control) {
                    heading.layoutPriority(1)
                    Spacer(minLength: NoraUI.Space.small)
                    action()
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(NoraUI.Space.control)
        .background(NoraUI.surface, in: RoundedRectangle(cornerRadius: NoraUI.Radius.card))
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: NoraUI.Space.half) {
            Text(title)
                .font(NoraUI.title)
                .accessibilityAddTraits(.isHeader)
            if !subtitle.isEmpty {
                Text(subtitle)
                    .font(NoraUI.body)
                    .foregroundStyle(NoraUI.secondaryInk)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

}

extension PageScaffold where Action == EmptyView, Tools == EmptyView {
    init(title: String, subtitle: String = "", @ViewBuilder content: () -> Content) {
        self.init(title: title, subtitle: subtitle, action: { EmptyView() }, tools: { EmptyView() }, content: content)
    }
}

struct GlassToolbar<Content: View>: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.noraGlassEnabled) private var glassEnabled
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        if #available(macOS 26, *), glassEnabled, !reduceTransparency, contrast == .standard {
            GlassEffectContainer(spacing: NoraUI.Space.half) {
                content
            }
        } else {
            content
        }
    }
}

struct GlassCard<Content: View>: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.isEnabled) private var enabled
    @Environment(\.noraGlassEnabled) private var glassEnabled
    private let radius: CGFloat
    private let padding: CGFloat
    private let interactive: Bool
    private let glassIdentity: (Namespace.ID, String)?
    private let tint: Color?
    private let content: Content

    init(radius: CGFloat = NoraUI.Radius.panel, padding: CGFloat = NoraUI.Space.medium,
         interactive: Bool = false, glassIdentity: (Namespace.ID, String)? = nil, tint: Color? = nil,
         @ViewBuilder content: () -> Content) {
        self.radius = radius
        self.padding = padding
        self.interactive = interactive
        self.glassIdentity = glassIdentity
        self.tint = tint
        self.content = content()
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: radius) }

    var body: some View {
        let foreground = content.padding(padding)
        if !glassEnabled || reduceTransparency || contrast == .increased {
            foreground
                .background(NoraUI.surface, in: shape)
                .overlay(border)
        } else if #available(macOS 26, *) {
            let regular: SwiftUI.Glass = tint.map { .regular.tint($0) } ?? .regular
            let surface = foreground.glassEffect(
                regular.interactive(interactive && enabled && !reduceMotion),
                in: .rect(cornerRadius: radius)
            )
            if let (namespace, id) = glassIdentity, !reduceMotion {
                surface.glassEffectID(id, in: namespace)
            } else {
                surface
            }
        } else {
            foreground.background(.regularMaterial, in: shape).overlay(border)
        }
    }

    private var border: some View {
        shape.strokeBorder(contrast == .increased ? .primary : NoraUI.rule,
                           lineWidth: contrast == .increased ? NoraUI.contrastFrameWidth : NoraUI.frameWidth)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

struct SolidCard<Content: View>: View {
    @Environment(\.colorSchemeContrast) private var contrast
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: NoraUI.Radius.card)
        content
            .padding(NoraUI.Space.control)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(NoraUI.surface, in: shape)
            .overlay {
                shape.strokeBorder(contrast == .increased ? .primary : NoraUI.rule,
                                   lineWidth: contrast == .increased ? NoraUI.contrastFrameWidth : NoraUI.frameWidth)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
    }
}

struct MetricTile: View {
    let title: String
    let value: String
    let symbol: String
    var detail: String? = nil
    var valueColor: Color? = nil

    var body: some View {
        SolidCard {
            VStack(alignment: .leading, spacing: NoraUI.Space.small) {
                Label(title, systemImage: symbol)
                    .font(NoraUI.caption.weight(.medium))
                    .foregroundStyle(NoraUI.secondaryInk)
                Text(value)
                    .font(NoraUI.metric)
                    .foregroundStyle(valueColor ?? .primary)
                if let detail {
                    Text(detail)
                        .font(NoraUI.caption)
                        .foregroundStyle(NoraUI.secondaryInk)
                }
            }
            .accessibilityElement(children: .combine)
        }
    }
}

struct SegmentedControl<Option: Hashable>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @Binding var selection: Option
    let options: [Option]
    let title: String
    let label: (Option) -> String

    init(options: [Option], selection: Binding<Option>, title: String,
         label: @escaping (Option) -> String) {
        self.options = options
        self._selection = selection
        self.title = title
        self.label = label
    }

    var body: some View {
        // The system segmented picker supplies its own selection material on Tahoe.
        Picker(title, selection: $selection) {
            ForEach(options, id: \.self) { option in
                Text(label(option)).tag(option)
            }
        }
        .pickerStyle(.segmented)
        .frame(minHeight: DesignSystem.workspaceTarget)
        .tint(NoraUI.accent(scheme))
        .labelsHidden()
        .accessibilityLabel(title)
        .transaction { transaction in
            if reduceMotion { transaction.disablesAnimations = true }
        }
    }
}

struct NoraControlStyle: ButtonStyle {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var enabled
    @Environment(\.isFocused) private var focused
    @NoraLocalState private var hovered = false
    var radius: CGFloat = NoraUI.Radius.control
    var prominent = false
    var role: DesignSystem.ButtonRole = .ghost
    var loading = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let current: DesignSystem.ButtonRole = configuration.role == .destructive ? .danger : prominent ? .primary : role
        let paint = current.colors(light: scheme == .light, hovered: enabled && hovered,
                                   down: enabled && configuration.isPressed)
        let outlined = current == .danger || current == .secondary
        configuration.label
            .opacity(loading ? 0 : 1)
            .foregroundStyle(Color(nsColor: paint.ink))
            .frame(minWidth: DesignSystem.workspaceTarget, minHeight: DesignSystem.workspaceTarget)
            .background(shape.fill(Color(nsColor: paint.fill)))
            .overlay {
                if loading { ProgressView().controlSize(.small).tint(Color(nsColor: paint.ink)) }
                shape.strokeBorder(focused ? Color(nsColor: DesignSystem.focus.resolve(scheme == .light)) :
                    outlined ? Color(nsColor: paint.ink).opacity(DesignSystem.outlineOpacity) : .clear, lineWidth: focused ? 2 : 1)
                    .padding(focused ? -3 : 0)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .opacity(enabled || loading ? 1 : 0.55)
            .contentShape(shape)
            .animation(reduceMotion ? nil : .easeOut(duration: DesignSystem.duration), value: configuration.isPressed)
            .onHover { hovered = $0 }
    }
}

struct ChipButton: View {
    @Environment(\.colorScheme) private var scheme
    let title: String
    var symbol: String? = nil
    var isSelected = false
    var help: String? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Group {
                if isSelected {
                    Label(title, systemImage: "checkmark")
                } else if let symbol {
                    Label(title, systemImage: symbol)
                } else {
                    Text(title)
                }
            }
            .font(NoraUI.caption.weight(isSelected ? .semibold : .medium))
            .padding(.horizontal, NoraUI.Space.small)
            .frame(minHeight: NoraUI.controlHeight)
        }
        .buttonStyle(NoraControlStyle(role: isSelected ? .selected : .ghost))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .help(help ?? title)
    }
}

struct EmptyState: View {
    let title: String
    let message: String
    let symbol: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        SolidCard {
            VStack(spacing: NoraUI.Space.small) {
                Image(systemName: symbol)
                    .font(NoraUI.metric)
                    .foregroundStyle(NoraUI.secondaryInk)
                    .accessibilityHidden(true)
                Text(title)
                    .font(NoraUI.headline)
                    .accessibilityAddTraits(.isHeader)
                Text(message)
                    .font(NoraUI.body)
                    .foregroundStyle(NoraUI.secondaryInk)
                if let actionTitle, let action {
                    Button(action: action) {
                        Text(actionTitle)
                            .font(NoraUI.body.weight(.semibold))
                            .padding(.horizontal, NoraUI.Space.medium)
                            .frame(minHeight: NoraUI.controlHeight)
                    }
                    .buttonStyle(NoraControlStyle(prominent: true))
                    .padding(.top, NoraUI.Space.half)
                }
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.vertical, NoraUI.Space.small)
        }
    }
}

struct LoadingState: View {
    let title: String

    var body: some View {
        SolidCard {
            HStack(spacing: NoraUI.Space.medium) {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityHidden(true)
                Text(title).font(NoraUI.body)
            }
        }
    }
}

struct ErrorState: View {
    let title: String
    let message: String
    let retry: () -> Void

    var body: some View {
        EmptyState(title: title, message: message, symbol: "exclamationmark.triangle",
                   actionTitle: "Повторить", action: retry)
    }
}

struct ListRow<Actions: View>: View {
    @NoraLocalState private var hovered = false
    @Environment(\.colorSchemeContrast) private var contrast
    let title: String
    let subtitle: String?
    let symbol: String
    private let actions: Actions

    init(title: String, subtitle: String? = nil, symbol: String,
         @ViewBuilder actions: () -> Actions) {
        self.title = title
        self.subtitle = subtitle
        self.symbol = symbol
        self.actions = actions()
    }

    var body: some View {
        HStack(spacing: NoraUI.Space.medium) {
            NoraRowLabel(title: title, subtitle: subtitle, symbol: symbol)
            actions
                .labelStyle(.iconOnly)
                .opacity(hovered || contrast == .increased ? 1 : 0.76)
        }
        .padding(.horizontal, NoraUI.Space.medium)
        .padding(.vertical, NoraUI.Space.small)
        .background(hovered ? NoraUI.hover : .clear, in: RoundedRectangle(cornerRadius: NoraUI.Radius.control))
        .onHover { hovered = $0 }
    }
}

struct SettingsRow<Control: View>: View {
    let title: String
    let subtitle: String?
    let symbol: String
    private let control: Control

    init(title: String, subtitle: String? = nil, symbol: String,
         @ViewBuilder control: () -> Control) {
        self.title = title
        self.subtitle = subtitle
        self.symbol = symbol
        self.control = control()
    }

    var body: some View {
        HStack(spacing: NoraUI.Space.medium) {
            NoraRowLabel(title: title, subtitle: subtitle, symbol: symbol)
            control
        }
        .padding(.vertical, NoraUI.Space.small)
    }
}

private struct NoraRowLabel: View {
    let title: String
    let subtitle: String?
    let symbol: String

    var body: some View {
        HStack(spacing: NoraUI.Space.medium) {
            Image(systemName: symbol)
                .font(NoraUI.icon)
                .foregroundStyle(NoraUI.secondaryInk)
                .frame(width: NoraUI.Space.section)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: NoraUI.Space.half) {
                Text(title).font(NoraUI.body)
                if let subtitle {
                    Text(subtitle).font(NoraUI.caption).foregroundStyle(NoraUI.secondaryInk)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }
}

struct Toast: View {
    let message: String
    var symbol = "checkmark.circle"
    var onUndo: (() -> Void)? = nil

    var body: some View {
        SolidCard {
            HStack(spacing: NoraUI.Space.medium) {
                Label(message, systemImage: symbol)
                    .font(NoraUI.body)
                if let onUndo {
                    Spacer(minLength: NoraUI.Space.small)
                    Button("Отменить", action: onUndo)
                        .buttonStyle(.bordered)
                }
            }
        }
        .onAppear { announce(message) }
        .onChange(of: message) { updatedMessage in announce(updatedMessage) }
    }

    private func announce(_ message: String) {
        if #available(macOS 14, *) {
            AccessibilityNotification.Announcement(message).post()
        } else if let app = NSApp {
            NSAccessibility.post(element: app, notification: .announcementRequested, userInfo: [
                .announcement: message,
                .priority: NSAccessibilityPriorityLevel.medium.rawValue
            ])
        }
    }
}

struct VoiceOrb: View {
    enum State: CaseIterable, Hashable {
        case idle, listening, thinking, speaking, error

        var text: String {
            switch self {
            case .idle: return "Спросить Нору"
            case .listening: return "Слушаю"
            case .thinking: return "Думаю"
            case .speaking: return "Отвечаю"
            case .error: return "Ошибка голосового ввода"
            }
        }

        var actionTitle: String {
            switch self {
            case .idle: return text
            case .listening: return "Остановить запись"
            case .thinking: return "Остановить ответ"
            case .speaking: return "Остановить озвучку"
            case .error: return "Повторить голосовой ввод"
            }
        }

        var icon: String {
            switch self {
            case .idle: return "mic.fill"
            case .listening: return "waveform"
            case .thinking: return "ellipsis"
            case .speaking: return "speaker.wave.2.fill"
            case .error: return "exclamationmark"
            }
        }
    }

    @Environment(\.colorScheme) private var scheme
    let state: State
    var level: Double = 0
    var usesGlass = true
    var help: String? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            if usesGlass {
                GlassCard(radius: NoraUI.Radius.toolbar, padding: NoraUI.Space.half, interactive: true) { label }
            } else {
                label
            }
        }
        .buttonStyle(NoraControlStyle(radius: NoraUI.Radius.toolbar))
        .accessibilityLabel(state.actionTitle)
        .accessibilityValue(state == .idle ? "" : state.text)
        .help(help ?? state.actionTitle)
    }

    private var label: some View {
        HStack(spacing: NoraUI.Space.small) {
            VoiceIndicator(state: state, level: level)
            Text(state.text)
                .font(NoraUI.body.weight(.semibold))
                .foregroundStyle(NoraUI.ink(scheme))
                .padding(.horizontal, NoraUI.Space.small)
                .padding(.vertical, NoraUI.Space.half)
                .background(
                    NoraUI.surface,
                    in: RoundedRectangle(cornerRadius: NoraUI.Radius.inset(
                        from: NoraUI.Radius.toolbar, padding: NoraUI.Space.small
                    ))
                )
                .padding(.trailing, NoraUI.Space.half)
        }
        .contentShape(Rectangle())
    }
}

private struct VoiceIndicator: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    let state: VoiceOrb.State
    let level: Double

    private var activity: Double {
        guard state == .listening, level.isFinite else { return 0 }
        return min(max(level, 0), 1)
    }

    var body: some View {
        let isError = state == .error
        let color = isError ? NoraUI.danger(scheme) : NoraUI.accent(scheme)
        let shape = Circle()
        Image(systemName: state.icon)
            .font(NoraUI.icon)
            .foregroundStyle(NoraUI.accentInk(scheme))
            .frame(width: NoraUI.controlHeight, height: NoraUI.controlHeight)
            .background {
                shape.fill(color)
                    .scaleEffect(reduceMotion ? 1 : 1 + activity * NoraUI.levelPulse)
                    .animation(reduceMotion ? nil : NoraUI.levelMotion, value: activity)
            }
            .frame(width: NoraUI.voiceHeight, height: NoraUI.voiceHeight)
            .accessibilityHidden(true)
    }
}

struct CommandBar: View {
    @FocusState private var textFocused: Bool
    @Binding var text: String
    let state: VoiceOrb.State
    var level: Double = 0
    let onVoice: () -> Void
    let onSend: () -> Void
    let onClose: () -> Void

    private var canSend: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        HStack(spacing: NoraUI.Space.small) {
            Button(action: onVoice) {
                VoiceIndicator(state: state, level: level)
                    .contentShape(Circle())
            }
            .buttonStyle(NoraControlStyle(radius: NoraUI.Radius.toolbar))
            .accessibilityLabel(state.actionTitle)
            .accessibilityValue(state == .idle ? "" : state.text)
            .help(state.actionTitle)

            TextField("Спросить Нору", text: $text)
                .font(NoraUI.body)
                .textFieldStyle(.plain)
                .padding(.horizontal, NoraUI.Space.small)
                .frame(minHeight: NoraUI.controlHeight)
                .background(NoraUI.raised, in: RoundedRectangle(cornerRadius: NoraUI.Radius.control))
                .overlay {
                    RoundedRectangle(cornerRadius: NoraUI.Radius.control)
                        .strokeBorder(textFocused ? NoraUI.focus : .clear, lineWidth: NoraUI.contrastFrameWidth)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                .focused($textFocused)
                .onSubmit { if canSend { onSend() } }

            Button(action: onSend) {
                Label("Отправить", systemImage: "arrow.up")
                    .font(NoraUI.icon)
                    .frame(width: NoraUI.controlHeight, height: NoraUI.controlHeight)
            }
            .buttonStyle(NoraControlStyle(prominent: true))
            .labelStyle(.iconOnly)
            .help("Отправить (↩)")
            .disabled(!canSend)

            Button(action: onClose) {
                Label("Закрыть", systemImage: "xmark")
                    .font(NoraUI.icon)
                    .frame(width: NoraUI.controlHeight, height: NoraUI.controlHeight)
            }
            .buttonStyle(NoraControlStyle())
            .labelStyle(.iconOnly)
            .keyboardShortcut(.cancelAction)
            .help("Закрыть (Esc)")
        }
        .task { textFocused = true }
    }
}

struct FloatingCommandBar: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var namespace
    @Binding var isExpanded: Bool
    @Binding var text: String
    let state: VoiceOrb.State
    var level: Double = 0
    var beginsListeningWhenOpened = true
    let onVoice: () -> Void
    let onSend: () -> Void

    var body: some View {
        GlassToolbar {
            if isExpanded {
                GlassCard(radius: NoraUI.Radius.toolbar, padding: NoraUI.Space.small, glassIdentity: (namespace, "voice-command-bar")) {
                    CommandBar(text: $text, state: state, level: level,
                               onVoice: onVoice, onSend: onSend, onClose: { setExpanded(false) })
                }
            } else {
                GlassCard(radius: NoraUI.Radius.toolbar, padding: NoraUI.Space.half,
                          interactive: true, glassIdentity: (namespace, "voice-orb")) {
                    VoiceOrb(state: state, level: level, usesGlass: false) {
                        setExpanded(true)
                        if beginsListeningWhenOpened || state != .idle { onVoice() }
                    }
                }
            }

        }
    }

    private func setExpanded(_ value: Bool) {
        withAnimation(reduceMotion ? nil : NoraUI.motion) { isExpanded = value }
    }
}

// The production target owns these previews so Xcode can render the same views the app uses.
private struct NoraComponentPreviews: PreviewProvider {
    static var previews: some View {
        ForEach([ColorScheme.light, .dark], id: \.self) { scheme in
            Group {
                PageScaffold(title: "Делишки", subtitle: "Список на сегодня") {
                    Button("Добавить") {}
                } tools: {
                    GlassToolbar {
                        HStack {
                            SegmentedControl(options: ["Сегодня", "Предстоящие"], selection: .constant("Сегодня"),
                                             title: "Список") { $0 }
                            ChipButton(title: "Важное", symbol: "star", isSelected: true) {}
                        }
                    }
                } content: {
                    MetricTile(title: "Выполнено", value: "3 из 5", symbol: "checkmark.circle")
                    SolidCard {
                        ListRow(title: "Купить билеты", subtitle: "Сегодня", symbol: "ticket") {
                            Button {} label: { Label("Удалить дело", systemImage: "trash") }
                        }
                        Divider()
                        SettingsRow(title: "Напоминания", subtitle: nil, symbol: "bell") {
                            Toggle("Напоминания", isOn: .constant(true)).labelsHidden()
                        }
                    }
                }
                .previewDisplayName("Страница и управление")

                VStack(spacing: NoraUI.Space.medium) {
                    LoadingState(title: "Загружаем события…")
                    ErrorState(title: "Не удалось загрузить события", message: "Проверьте подключение.") {}
                    EmptyState(title: "Запланируйте событие", message: "Выберите дату и время встречи.",
                               symbol: "calendar", actionTitle: "Добавить событие", action: {})
                    Toast(message: "Событие удалено", onUndo: {})
                }
                .padding(NoraUI.Space.control)
                .previewDisplayName("Состояния и отмена")

                VStack(alignment: .leading, spacing: NoraUI.Space.small) {
                    ForEach(VoiceOrb.State.allCases, id: \.self) { state in
                        VoiceOrb(state: state, level: 0.5) {}
                    }
                    FloatingCommandBar(isExpanded: .constant(true), text: .constant("Добавь заметку"),
                                       state: .idle, onVoice: {}, onSend: {})
                }
                .padding(NoraUI.Space.control)
                .previewDisplayName("Голос и композер")
            }
            .frame(width: 540)
            .background(NoraUI.canvas)
            .preferredColorScheme(scheme)
            .previewLayout(.sizeThatFits)
        }
    }
}
