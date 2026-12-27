import AppKit
import SwiftUI

struct WorkspacePageHeader: View {
    struct Action {
        let title: String
        let symbol: String
        let run: () -> Void
    }

    let title: String
    let subtitle: String
    let action: Action?
    let width: CGFloat?

    var body: some View {
        PageHeader(title: title, subtitle: subtitle) {
            if let action {
                Button(action: action.run) {
                    Label(action.title, systemImage: action.symbol)
                        .padding(.horizontal, NoraUI.Space.medium)
                        .frame(minHeight: NoraUI.controlHeight)
                }
                .buttonStyle(NoraControlStyle(prominent: true))
                .help(action.title)
            }
        }
        .frame(width: width)
        .fixedSize(horizontal: false, vertical: true)
    }
}

extension Notification.Name {
    static let noraOpenVoiceDock = Notification.Name("noraOpenVoiceDock")
}

@MainActor
final class WorkspaceVoiceModel: ObservableObject {
    @Published var expanded = false
    @Published var draft = ""
    @Published private(set) var state = VoiceOrb.State.idle
    @Published private(set) var level = 0.0
    @Published private(set) var glassEnabled = !Glass.prefersSolid

    func update(from monitor: Monitor) {
        let next: VoiceOrb.State
        switch monitor.conversation {
        case .listening: next = .listening
        case .thinking: next = .thinking
        case .speaking: next = .speaking
        case .idle:
            let status = monitor.voiceStatus.lowercased()
            let error = status.hasPrefix("нет доступа") || status.hasPrefix("нет разрешения")
                || status.hasPrefix("распознавание:") || status.contains("недоступ")
                || status.contains("микрофон не") || status.hasPrefix("не расслышала")
            next = error ? .error : .idle
        }
        if state != next { state = next }
        let nextLevel = next == .listening ? monitor.inputLevel : 0
        if abs(level - nextLevel) >= 0.015 || nextLevel == 0 && level != 0 { level = nextLevel }
        let nextGlass = !Glass.prefersSolid
        if glassEnabled != nextGlass { glassEnabled = nextGlass }
    }

    func open() {
        let animation = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : NoraUI.motion
        withAnimation(animation) { expanded = true }
    }

    func controlVoice() {
        guard !AppLock.shared.isLocked else { return }
        let monitor = Monitor.shared
        switch state {
        case .speaking: monitor.stopSpeaking()
        case .thinking:
            if monitor.agentRunning { monitor.cancelAgent() }
        case .idle, .listening, .error:
            if monitor.isComposerDictating {
                monitor.stopComposerDictation()
            } else {
                let message = monitor.toggleListening()
                if !message.isEmpty { monitor.toast(message) }
            }
        }
        update(from: monitor)
    }

    func takeText(using monitor: Monitor) -> String? {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !AppLock.shared.isLocked, !text.isEmpty else { return nil }
        guard !monitor.agentRunning, !monitor.isComposerDictating, monitor.conversation != .listening else {
            monitor.toast("Завершите текущий запрос или запись.")
            return nil
        }
        return text
    }

    func didSend() {
        draft = ""
        expanded = false
    }
}

struct WorkspaceVoiceDock: View {
    @ObservedObject var model: WorkspaceVoiceModel
    let onSend: () -> Void

    var body: some View {
        FloatingCommandBar(isExpanded: $model.expanded, text: $model.draft, state: model.state,
                           level: model.level, beginsListeningWhenOpened: false,
                           onVoice: model.controlVoice, onSend: onSend)
            .frame(maxWidth: NoraUI.Space.page * 14, alignment: .trailing)
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.horizontal, NoraUI.Space.section)
            .padding(.vertical, NoraUI.Space.half)
            .environment(\.noraGlassEnabled, model.glassEnabled)
    }
}

struct WorkspaceSwiftUI_Previews: PreviewProvider {
    static var previews: some View {
        Group {
            sample.preferredColorScheme(.light).previewDisplayName("Светлая")
            sample.preferredColorScheme(.dark).previewDisplayName("Тёмная")
        }
    }

    private static var sample: some View {
        VStack(spacing: NoraUI.Space.section) {
            WorkspacePageHeader(title: "Делишки", subtitle: "Дела на сегодня",
                                action: .init(title: "Новое дело", symbol: "plus", run: {}), width: nil)
            WorkspaceVoiceDock(model: WorkspaceVoiceModel(), onSend: {})
        }
        .padding(NoraUI.Space.section)
        .frame(width: NoraUI.Space.page * 20)
        .background(NoraUI.canvas)
    }
}

/// Resizes an existing AppKit column without replacing its editor or first responder.
final class WorkspaceColumnDivider: NSView {
    private let width: NSLayoutConstraint
    private let standard: CGFloat
    private let key: String
    private let leading: Bool
    private var startX: CGFloat = 0
    private var startWidth: CGFloat = 0

    init(panel: NSView, width: NSLayoutConstraint, key: String, leading: Bool = false) {
        self.width = width
        self.standard = width.constant
        self.key = "nora_column_width_" + key
        self.leading = leading
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        let owner = leading ? panel : (panel.superview ?? panel)
        owner.addSubview(self)
        let edge = leading ? leadingAnchor.constraint(equalTo: panel.leadingAnchor)
                           : leadingAnchor.constraint(equalTo: panel.trailingAnchor)
        NSLayoutConstraint.activate([edge, topAnchor.constraint(equalTo: panel.topAnchor),
                                     bottomAnchor.constraint(equalTo: panel.bottomAnchor),
                                     widthAnchor.constraint(equalToConstant: NoraUI.Space.small)])
        let saved = Monitor.isDemo ? nil : UserDefaults.standard.object(forKey: self.key) as? Double
        setWidth(saved ?? standard)
        toolTip = "Потяните для изменения ширины. Двойной щелчок вернёт исходный размер."
        setAccessibilityElement(true)
        setAccessibilityRole(.slider)
        setAccessibilityLabel("Ширина колонки")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }
    override var acceptsFirstResponder: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeLeftRight) }

    private func setWidth(_ value: CGFloat) {
        let minimum = standard - NoraUI.Space.section
        let maximum = standard + NoraUI.Space.page * 2
        width.constant = min(maximum, max(minimum, value))
        setAccessibilityValue(Int(width.constant.rounded()))
        setAccessibilityMinValue(Int(minimum))
        setAccessibilityMaxValue(Int(maximum))
    }

    private func saveWidth() {
        if !Monitor.isDemo { UserDefaults.standard.set(width.constant, forKey: key) }
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        if event.clickCount == 2 { setWidth(standard); saveWidth() }
        startX = event.locationInWindow.x
        startWidth = width.constant
    }

    override func mouseDragged(with event: NSEvent) {
        setWidth(startWidth + (leading ? -1 : 1) * (event.locationInWindow.x - startX))
    }

    override func mouseUp(with event: NSEvent) { saveWidth() }

    override func accessibilityPerformIncrement() -> Bool {
        setWidth(width.constant + NoraUI.Space.small)
        saveWidth()
        return true
    }

    override func accessibilityPerformDecrement() -> Bool {
        setWidth(width.constant - NoraUI.Space.small)
        saveWidth()
        return true
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 123: _ = leading ? accessibilityPerformIncrement() : accessibilityPerformDecrement()
        case 124: _ = leading ? accessibilityPerformDecrement() : accessibilityPerformIncrement()
        default: super.keyDown(with: event)
        }
    }
}

private struct PlanningScreenPreview: NSViewRepresentable {
    let makeScreen: () -> ScreenView
    let scheme: ColorScheme

    func makeNSView(context: Context) -> NSView {
        setenv("NORA_DEMO", "1", 1)
        let previous = Theme.mode
        defer { Theme.mode = previous }
        Theme.mode = scheme == .light ? .light : .dark
        let screen = makeScreen()
        screen.appearance = NSAppearance(named: scheme == .light ? .aqua : .darkAqua)
        return screen
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

struct PlanningScreens_Previews: PreviewProvider {
    static var previews: some View {
        ForEach([ColorScheme.light, .dark], id: \.self) { scheme in
            Group {
                PlanningScreenPreview(makeScreen: { AssistantScreen() }, scheme: scheme).previewDisplayName("Говорилка")
                PlanningScreenPreview(makeScreen: { NotesScreen() }, scheme: scheme).previewDisplayName("Заметки")
                PlanningScreenPreview(makeScreen: { TodosScreen() }, scheme: scheme).previewDisplayName("Дела")
                PlanningScreenPreview(makeScreen: { CalendarScreen() }, scheme: scheme).previewDisplayName("Календарь")
            }
            .preferredColorScheme(scheme)
            .frame(width: 940, height: 720)
        }
    }
}

private typealias WorkspaceViewState<Value> = SwiftUI.State<Value>

struct WidgetGallery: View {
    struct Item: Identifiable {
        let id: String
        let title: String
        let symbol: String
        let size: WorkspaceLayout.WidgetSize
    }

    let items: [Item]
    var glassEnabled = true
    let add: (String, WorkspaceLayout.WidgetSize) -> Void
    @WorkspaceViewState private var query = ""
    @WorkspaceViewState private var sizes: [String: WorkspaceLayout.WidgetSize] = [:]
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var results: [Item] {
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return search.isEmpty ? items : items.filter { $0.title.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: NoraUI.Space.medium) {
            PageHeader(title: "Галерея виджетов", subtitle: "Выберите карточку и размер") { EmptyView() }
            GlassToolbar {
                GlassCard(radius: NoraUI.Radius.control, padding: NoraUI.Space.small) {
                    HStack(spacing: NoraUI.Space.small) {
                        Image(systemName: "magnifyingglass").foregroundStyle(NoraUI.secondaryInk).accessibilityHidden(true)
                        TextField("Поиск виджетов", text: $query)
                            .textFieldStyle(.plain)
                            .accessibilityLabel("Поиск виджетов")
                    }
                }
            }
            if items.isEmpty {
                EmptyState(title: "Все виджеты на столе", message: "Создайте новый стол, чтобы собрать другой набор.",
                           symbol: "square.grid.2x2")
            } else if results.isEmpty {
                EmptyState(title: "Виджет не найден", message: "Попробуйте другое название.",
                           symbol: "magnifyingglass", actionTitle: "Очистить поиск") { query = "" }
            } else {
                ScrollView {
                    SolidCard {
                        VStack(spacing: 0) {
                            ForEach(results) { item in
                                SettingsRow(title: item.title, symbol: item.symbol) {
                                    Picker("Размер", selection: Binding(
                                        get: { sizes[item.id] ?? item.size },
                                        set: { sizes[item.id] = $0 }
                                    )) {
                                        ForEach(WorkspaceLayout.WidgetSize.allCases, id: \.self) { size in
                                            Text(size.title).tag(size)
                                        }
                                    }
                                    .labelsHidden()
                                    .help("Размер виджета «\(item.title)»")
                                    .accessibilityLabel("Размер виджета «\(item.title)»")
                                    Button { add(item.id, sizes[item.id] ?? item.size) } label: {
                                        Label("Добавить «\(item.title)»", systemImage: "plus")
                                            .labelStyle(.iconOnly)
                                    }
                                    .buttonStyle(.bordered)
                                    .help("Добавить «\(item.title)»")
                                }
                                if item.id != results.last?.id { Divider() }
                            }
                        }
                    }
                }
                .frame(maxHeight: NoraUI.Space.page * 10)
            }
        }
        .environment(\.noraGlassEnabled, glassEnabled)
        .padding(NoraUI.Space.control)
        .frame(width: NoraUI.Space.page * 13)
        .background(reduceTransparency ? NoraUI.canvas : Color.clear)
    }
}

struct MediaScreens_Previews: PreviewProvider {
    static var previews: some View {
        ForEach([ColorScheme.light, .dark], id: \.self) { scheme in
            Group {
                PlanningScreenPreview(makeScreen: { WidgetsScreen() }, scheme: scheme).previewDisplayName("Виджеты")
                PlanningScreenPreview(makeScreen: { PlayerScreen() }, scheme: scheme).previewDisplayName("Музыка")
                PlanningScreenPreview(makeScreen: { NewsScreen() }, scheme: scheme).previewDisplayName("Новости")
                PlanningScreenPreview(makeScreen: { WeatherScreen() }, scheme: scheme).previewDisplayName("Погода")
                WidgetGallery(items: [.init(id: "clock", title: "Часы", symbol: "clock", size: .small)]) { _, _ in }
                    .previewDisplayName("Галерея виджетов")
            }
            .preferredColorScheme(scheme)
            .frame(width: 940, height: 720)
        }
    }
}
