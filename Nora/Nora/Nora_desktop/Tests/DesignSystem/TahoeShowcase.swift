import AppKit
import SwiftUI

private typealias GalleryState<Value> = SwiftUI.State<Value>

private struct TahoeComponentGallery: View {
    private enum Period: String, CaseIterable {
        case today = "Сегодня"
        case week = "7 дней"
        case month = "30 дней"
    }

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GalleryState private var view: GalleryPage
    @GalleryState private var removedTask = false
    @GalleryState private var completedTask = false
    @GalleryState private var showDetails = false

    @ScaledMetric(relativeTo: .body) private var itemColumnWidth = 336.0
    @GalleryState private var period = Period.today
    @GalleryState private var important = false
    @GalleryState private var sounds = true
    @GalleryState private var expanded: Bool
    @GalleryState private var draft = ""
    @GalleryState private var voice = VoiceOrb.State.idle
    @GalleryState private var showUndo = false

    init(expanded: Bool = false, components: Bool = false) {
        _view = GalleryState(initialValue: components ? .components : .overview)
        _expanded = GalleryState(initialValue: expanded)
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            ScrollView {
                switch view {
                case .overview: overview
                case .components: page
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                HStack(alignment: .center, spacing: DesignSystem.Spacing.control) {
                    if showUndo {
                        Toast(message: "Дело удалено", symbol: "checkmark.circle") {
                            showUndo = false
                            removedTask = false
                        }
                            .frame(maxWidth: NoraGalleryPalette.toastWidth)
                    }
                    Spacer(minLength: 0)
                    FloatingCommandBar(isExpanded: $expanded, text: $draft, state: voice, level: 0.58) {
                        voice = voice == .listening ? .idle : .listening
                    } onSend: {
                        draft.removeAll()
                        expanded = false
                        voice = .idle
                    }
                    .frame(maxWidth: NoraGalleryPalette.composerWidth, alignment: .trailing)
                }
                .padding(.horizontal, DesignSystem.Spacing.page)
                .padding(.bottom, DesignSystem.Spacing.section)
            }
        }
        .background(NoraGalleryWallpaper())
        .sheet(isPresented: $showDetails) {
            SolidCard {
                VStack(alignment: .leading, spacing: NoraUI.Space.medium) {
                    Label("Планирование недели", systemImage: "calendar")
                        .font(NoraUI.title)
                    Text("18:00–18:30 · Сегодня")
                        .font(NoraUI.body)
                        .foregroundStyle(NoraUI.secondaryInk)
                    Button("Готово") { showDetails = false }
                        .keyboardShortcut(.defaultAction)
                }
                .padding(NoraUI.Space.control)
            }
            .frame(minWidth: 320)
            .padding(NoraUI.Space.control)
        }
    }

    private enum GalleryPage: CaseIterable {
        case overview, components

        var title: String {
            switch self {
            case .overview: return "Обзор"
            case .components: return "Компоненты"
            }
        }

        var symbol: String {
            switch self {
            case .overview: return "square.grid.2x2"
            case .components: return "slider.horizontal.3"
            }
        }
    }

    private var sidebar: some View {
        GlassCard(radius: NoraUI.Radius.toolbar, padding: NoraUI.Space.medium) {
            VStack(alignment: .leading, spacing: NoraUI.Space.section) {
                HStack(spacing: NoraUI.Space.small) {
                    Image(systemName: "waveform")
                        .font(.title2.weight(.medium))
                        .foregroundStyle(NoraUI.ink(colorScheme))
                        .padding(NoraUI.Space.small)
                        .background(NoraUI.raised, in: Circle())
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: NoraUI.Space.half) {
                        Text("Нора").font(.title3.weight(.semibold))
                        Text("Рабочее пространство")
                            .font(NoraUI.caption)
                            .foregroundStyle(NoraUI.secondaryInk)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .padding(NoraUI.Space.medium)
                .background(NoraUI.surface, in: RoundedRectangle(cornerRadius: NoraUI.Radius.panel))

                VStack(spacing: NoraUI.Space.half) {
                    ForEach(GalleryPage.allCases, id: \.self) { item in
                        Button {
                            view = item
                        } label: {
                            Label(item.title, systemImage: item.symbol)
                                .font(.body.weight(view == item ? .semibold : .regular))
                                .foregroundStyle(view == item ? NoraUI.accent(colorScheme) : NoraUI.ink(colorScheme))
                                .padding(.horizontal, NoraUI.Space.medium)
                                .padding(.vertical, NoraUI.Space.small)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(view == item ? NoraUI.raised : NoraUI.surface,
                                            in: RoundedRectangle(cornerRadius: NoraUI.Radius.card))
                        }
                        .buttonStyle(NoraControlStyle(radius: NoraUI.Radius.card))
                        .accessibilityAddTraits(view == item ? .isSelected : [])
                    }
                }
                Spacer()
            }
            .foregroundStyle(NoraUI.ink(colorScheme))
            .frame(width: NoraGalleryPalette.sidebarContentWidth)
            .frame(maxHeight: .infinity)
        }
        .padding(.leading, NoraUI.Space.control)
        .padding(.vertical, NoraUI.Space.control)
    }

    private var overview: some View {
        VStack(alignment: .leading, spacing: NoraUI.Space.section) {
            hero

            VStack(alignment: .leading, spacing: NoraUI.Space.medium) {
                sectionTitle("Сегодня")
                LazyVGrid(columns: [GridItem(.adaptive(minimum: itemColumnWidth), spacing: NoraUI.Space.control)],
                          alignment: .leading, spacing: NoraUI.Space.control) {
                    tasks
                    calendar
                }
            }

            VStack(alignment: .leading, spacing: NoraUI.Space.medium) {
                HStack {
                    sectionTitle("Состояние Mac")
                    Spacer()
                    Label("Сейчас", systemImage: "clock")
                        .font(NoraUI.caption)
                        .foregroundStyle(NoraUI.secondaryInk)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: NoraGalleryPalette.metricWidth),
                                             spacing: NoraUI.Space.medium)],
                          alignment: .leading, spacing: NoraUI.Space.medium) {
                    metric("Процессор", value: "28 %", symbol: "cpu", detail: "Загрузка",
                           samples: [0.16, 0.19, 0.18, 0.36, 0.31, 0.46, 0.29, 0.36, 0.28])
                    metric("Память", value: "8,2 ГБ", symbol: "memorychip", detail: "Из 16 ГБ",
                           samples: [0.48, 0.47, 0.50, 0.51, 0.55, 0.56, 0.51, 0.54, 0.52])
                    metric("Диск", value: "124 ГБ", symbol: "internaldrive", detail: "Свободно",
                           samples: [0.58, 0.58, 0.56, 0.56, 0.55, 0.50, 0.51, 0.50, 0.49])
                    metric("Сеть", value: "2,4 МБ/с", symbol: "wifi", detail: "Входящий трафик",
                           samples: [0.16, 0.38, 0.24, 0.58, 0.68, 0.30, 0.36, 0.49, 0.39])
                }
            }
        }
        .padding(.horizontal, NoraUI.Space.page)
        .padding(.vertical, NoraUI.Space.section)
    }

    private var hero: some View {
        VStack(alignment: .leading, spacing: NoraUI.Space.small) {
            Label("Понедельник, 30 ноября", systemImage: "moon.stars")
                .font(.callout.weight(.medium))
                .foregroundStyle(.white.opacity(0.9))
            Text("Добрый вечер")
                .font(.system(.largeTitle).weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            Text("Запланировано на сегодня")
                .font(NoraUI.body)
                .foregroundStyle(.white.opacity(0.9))
        }
        .foregroundStyle(.white)
        .padding(NoraUI.Space.page)
        .frame(maxWidth: .infinity, minHeight: NoraGalleryPalette.heroHeight, alignment: .leading)
        .background {
            ZStack {
                Color(red: 0.16, green: 0.12, blue: 0.19)
                if contrast != .increased {
                    GalleryWallpaperImage()
                    LinearGradient(colors: [.black.opacity(0.68), .black.opacity(0.40),
                                            .black.opacity(0.04)], startPoint: .leading, endPoint: .trailing)
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: NoraUI.Radius.panel))
    }

    private var tasks: some View {
        SolidCard {
            VStack(alignment: .leading, spacing: NoraUI.Space.small) {
                Label("Делишки", systemImage: "checkmark.circle")
                    .font(NoraUI.headline)
                if !removedTask {
                    ListRow(title: "Проверить заметки", subtitle: "16:00", symbol: "note.text") {
                        Button(role: .destructive) {
                            removedTask = true
                            showUndo = true
                        } label: {
                            Label("Удалить дело", systemImage: "trash")
                        }
                        .help("Удалить дело")
                    }
                }
                Toggle(isOn: $completedTask) {
                    VStack(alignment: .leading, spacing: NoraUI.Space.half) {
                        Text("Разобрать входящие")
                            .strikethrough(completedTask)
                        Text("До конца дня")
                            .font(NoraUI.caption)
                            .foregroundStyle(NoraUI.secondaryInk)
                    }
                }
                .toggleStyle(.checkbox)
                .padding(.horizontal, NoraUI.Space.medium)
                .padding(.vertical, NoraUI.Space.half)
            }
            .frame(minHeight: NoraGalleryPalette.scheduleHeight, alignment: .topLeading)
        }
    }

    private var calendar: some View {
        SolidCard {
            VStack(alignment: .leading, spacing: NoraUI.Space.medium) {
                Label("Календарь", systemImage: "calendar")
                    .font(NoraUI.headline)
                Button {
                    showDetails = true
                } label: {
                    HStack(alignment: .top, spacing: NoraUI.Space.medium) {
                        VStack(spacing: NoraUI.Space.half) {
                            Text("18:00").font(.callout.weight(.semibold).monospacedDigit())
                            Text("30 мин").font(NoraUI.caption).foregroundStyle(NoraUI.secondaryInk)
                        }
                        .padding(NoraUI.Space.small)
                        .background(NoraUI.raised, in: RoundedRectangle(cornerRadius: NoraUI.Radius.control))
                        VStack(alignment: .leading, spacing: NoraUI.Space.half) {
                            Text("Планирование недели").font(.body.weight(.medium))
                            Text("Личный календарь").font(NoraUI.caption).foregroundStyle(NoraUI.secondaryInk)
                        }
                        Spacer(minLength: NoraUI.Space.small)
                        Image(systemName: "chevron.right")
                            .font(NoraUI.caption.weight(.semibold))
                            .foregroundStyle(NoraUI.secondaryInk)
                            .accessibilityHidden(true)
                    }
                    .padding(NoraUI.Space.half)
                }
                .buttonStyle(NoraControlStyle())
                .help("Открыть событие")
            }
            .frame(minHeight: NoraGalleryPalette.scheduleHeight, alignment: .topLeading)
        }
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.title3.weight(.semibold))
            .foregroundStyle(NoraUI.ink(colorScheme))
            .accessibilityAddTraits(.isHeader)
    }

    private func metric(_ title: String, value: String, symbol: String, detail: String,
                        samples: [Double]) -> some View {
        SolidCard {
            VStack(alignment: .leading, spacing: NoraUI.Space.small) {
                Label(title, systemImage: symbol).font(NoraUI.caption.weight(.medium))
                    .foregroundStyle(NoraUI.secondaryInk)
                Text(value).font(NoraUI.metric)
                GallerySparkline(samples: samples)
                    .stroke(NoraUI.secondaryInk, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                    .frame(height: NoraGalleryPalette.sparklineHeight)
                    .accessibilityHidden(true)
                Text(detail).font(NoraUI.caption).foregroundStyle(NoraUI.secondaryInk)
            }
            .accessibilityElement(children: .combine)
        }
    }

    private var page: some View {
        PageScaffold(title: "Компоненты", subtitle: "Управление, данные и голосовые состояния") {
            Button {
                withAnimation(reduceMotion ? nil : NoraUI.motion) { expanded.toggle() }
            } label: {
                Label("Спросить Нору", systemImage: "waveform")
                    .padding(.horizontal, NoraUI.Space.medium)
                    .frame(minHeight: NoraUI.controlHeight)
            }
            .buttonStyle(NoraControlStyle(prominent: true))
        } tools: {
            GlassToolbar {
                HStack(spacing: DesignSystem.Spacing.medium) {
                    SegmentedControl(options: Period.allCases, selection: $period, title: "Период") { $0.rawValue }
                    ChipButton(title: "Важное", symbol: "star", isSelected: important, help: "Показать важные дела") {
                        important.toggle()
                    }
                }
            }
        } content: {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: itemColumnWidth), spacing: DesignSystem.Spacing.control)],
                      alignment: .leading, spacing: DesignSystem.Spacing.control) {
                MetricTile(title: "Процессор", value: "28 %", symbol: "cpu", detail: "Сейчас")
                MetricTile(title: "Память", value: "8,2 ГБ", symbol: "memorychip", detail: "Из 16 ГБ")
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: itemColumnWidth), spacing: DesignSystem.Spacing.control)],
                      alignment: .leading, spacing: DesignSystem.Spacing.control) {
                SolidCard {
                    VStack(alignment: .leading, spacing: DesignSystem.Spacing.small) {
                        Text("Сегодня").font(.headline)
                        ListRow(title: "Проверить заметки", subtitle: "Сегодня, 16:00", symbol: "checkmark.circle") {
                            Button(role: .destructive) { showUndo = true } label: {
                                Label("Удалить", systemImage: "trash").labelStyle(.iconOnly)
                            }
                            .help("Удалить дело")
                        }
                        Divider()
                        SettingsRow(title: "Звуки", subtitle: "О завершении таймера", symbol: "speaker.wave.2") {
                            Toggle("Звуки", isOn: $sounds).toggleStyle(.switch).labelsHidden()
                        }
                    }
                }
                EmptyState(title: "Запланируйте неделю", message: "Добавьте событие в календарь.",
                           symbol: "calendar", actionTitle: "Добавить событие") {
                    showUndo = false
                }
            }
            SolidCard {
                VStack(alignment: .leading, spacing: DesignSystem.Spacing.medium) {
                    Text("Голосовые состояния").font(.headline)
                    GlassToolbar {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: NoraGalleryPalette.voiceColumnWidth))],
                                  spacing: DesignSystem.Spacing.medium) {
                            voiceSample(.idle)
                            voiceSample(.listening, level: 0.64)
                            voiceSample(.thinking)
                            voiceSample(.speaking)
                            voiceSample(.error)
                        }
                    }
                }
            }
        }
    }

    private func voiceSample(_ state: VoiceOrb.State, level: Double = 0) -> some View {
        VoiceOrb(state: state, level: level) {
            voice = state
            expanded = true
        }
    }
}

private enum NoraGalleryPalette {
    static let voiceColumnWidth: CGFloat = 240
    static let toastWidth: CGFloat = 340
    static let composerWidth: CGFloat = 460
    static let sidebarContentWidth: CGFloat = 174
    static let heroHeight: CGFloat = 190
    static let scheduleHeight: CGFloat = 114
    static let metricWidth: CGFloat = 176
    static let sparklineHeight: CGFloat = 24
    static let canvasSize = CGSize(width: 1152, height: 792)
}

private struct GallerySparkline: Shape {
    let samples: [Double]

    func path(in rect: CGRect) -> Path {
        Path { path in
            for (index, value) in samples.enumerated() {
                let x = rect.width * Double(index) / Double(max(samples.count - 1, 1))
                let point = CGPoint(x: x, y: rect.height * (1 - value))
                if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
        }
    }
}

private struct GalleryWallpaperImage: View {
    private static let image: NSImage? = {
        let candidates = [
            Bundle.main.url(forResource: "TahoeWallpaper", withExtension: "jpg"),
            ProcessInfo.processInfo.environment["NORA_GALLERY_WALLPAPER"].map { URL(fileURLWithPath: $0) },
            URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("TahoeWallpaper.jpg")
        ]
        return candidates.compactMap { $0 }.lazy.compactMap { NSImage(contentsOf: $0) }.first
    }()

    var body: some View {
        GeometryReader { geometry in
            if let image = Self.image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: geometry.size.width, height: geometry.size.height)
                    .clipped()
            }
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

private struct NoraGalleryWallpaper: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.noraGlassEnabled) private var glassEnabled
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        if reduceTransparency || !glassEnabled || contrast == .increased {
            NoraUI.canvas
        } else {
            ZStack {
                scheme == .dark
                    ? Color(red: 0.10, green: 0.09, blue: 0.12)
                    : Color(red: 0.96, green: 0.94, blue: 0.93)
                GalleryWallpaperImage()
                    .opacity(scheme == .dark ? 0.24 : 0.13)
                LinearGradient(colors: [.clear, scheme == .dark
                                        ? Color(red: 0.11, green: 0.10, blue: 0.13).opacity(0.96)
                                        : Color(red: 0.97, green: 0.95, blue: 0.94).opacity(0.96)],
                               startPoint: .topLeading, endPoint: .trailing)
            }
        }
    }
}

struct TahoeComponents_Previews: PreviewProvider {
    static var previews: some View {
        Group {
            TahoeComponentGallery()
                .preferredColorScheme(.light)
                .previewDisplayName("Nora · светлая")
            TahoeComponentGallery()
                .preferredColorScheme(.dark)
                .previewDisplayName("Nora · тёмная")
            TahoeComponentGallery(expanded: true)
                .preferredColorScheme(.light)
                .previewDisplayName("Композер · светлая")
            TahoeComponentGallery(expanded: true)
                .preferredColorScheme(.dark)
                .previewDisplayName("Композер · тёмная")
            TahoeComponentGallery(components: true)
                .preferredColorScheme(.light)
                .previewDisplayName("Компоненты · светлая")
            TahoeComponentGallery(components: true)
                .preferredColorScheme(.dark)
                .previewDisplayName("Компоненты · тёмная")
        }
        .frame(width: NoraGalleryPalette.canvasSize.width, height: NoraGalleryPalette.canvasSize.height)
        .previewLayout(.sizeThatFits)
    }
}

@MainActor
enum ComponentShowcase {
    private final class LivePreviewDelegate: NSObject, NSApplicationDelegate {
        func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    }

    static func run(output: URL) throws {
        let app = NSApplication.shared
        let size = NoraGalleryPalette.canvasSize
        let rect = CGRect(origin: .zero, size: size)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        if ProcessInfo.processInfo.environment["NORA_TAHOE_LIVE_PREVIEW"] == "1" {
            let window = NSWindow(contentRect: rect, styleMask: [.titled, .closable, .miniaturizable, .resizable],
                                  backing: .buffered, defer: false)
            window.title = "Нора — обзор и компоненты"
            window.minSize = NSSize(width: 780, height: 620)
            window.contentView = NSHostingView(rootView: TahoeComponentGallery())
            window.center()
            let delegate = LivePreviewDelegate()
            app.delegate = delegate
            app.setActivationPolicy(.regular)
            window.makeKeyAndOrderFront(nil)
            if #available(macOS 14, *) {
                app.activate()
            } else {
                app.activate(ignoringOtherApps: true)
            }
            withExtendedLifetime(delegate) { app.run() }
            return
        }

        for (filename, appearance, opaque, expanded, components) in [
            ("light", NSAppearance.Name.aqua, false, false, false),
            ("dark", .darkAqua, false, false, false),
            ("light-composer", .aqua, false, true, false),
            ("dark-composer", .darkAqua, false, true, false),
            ("light-opaque", .aqua, true, false, false),
            ("dark-opaque", .darkAqua, true, false, false),
            ("light-components", .aqua, false, false, true),
            ("dark-components", .darkAqua, false, false, true)
        ] {
            app.appearance = NSAppearance(named: appearance)
            let gallery = TahoeComponentGallery(expanded: expanded, components: components)
                .environment(\.noraGlassEnabled, !opaque)
            let host = NSHostingView(rootView: gallery)
            host.frame = rect
            let window = NSWindow(contentRect: rect, styleMask: [.borderless], backing: .buffered, defer: false)
            window.appearance = app.appearance
            window.contentView = host
            window.displayIfNeeded()
            host.layoutSubtreeIfNeeded()
            guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
                throw CocoaError(.fileWriteUnknown)
            }
            host.cacheDisplay(in: host.bounds, to: bitmap)
            guard let data = bitmap.representation(using: .png, properties: [:]) else {
                throw CocoaError(.fileWriteUnknown)
            }
            try data.write(to: output.appendingPathComponent(filename + ".png"), options: .atomic)
        }
        print("PASS: eight SwiftUI workspace and component snapshots")
    }
}
