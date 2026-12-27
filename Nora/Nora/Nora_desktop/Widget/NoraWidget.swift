import SwiftUI
import WidgetKit

// MARK: - Виджет Норы для рабочего стола

/// Отдельная программа-расширение: macOS запускает её сама, когда виджет на экране.
/// Данные кладёт Нора (WidgetFeed) в ~/Library/Application Support/Nora/Widget.
struct NowPlaying: Codable {
    var title: String
    var artist: String
    var playing: Bool
    var position: Double
    var duration: Double
    var upNext: [String]
    var sleep: String?
    var hasCover: Bool
    var playlist: String?
    var updated: Date

    static let empty = NowPlaying(title: "", artist: "", playing: false, position: 0, duration: 0, upNext: [],
                                  sleep: nil, hasCover: false, playlist: nil, updated: Date())
}

enum Feed {
    /// Настоящая домашняя папка: в песочнице NSHomeDirectory() указывает внутрь контейнера.
    static var folder: URL {
        let home = getpwuid(getuid()).flatMap { String(validatingUTF8: $0.pointee.pw_dir) } ?? NSHomeDirectory()
        return URL(fileURLWithPath: home).appendingPathComponent("Library/Application Support/Nora/Widget")
    }

    static func load() -> (NowPlaying, NSImage?) {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("now.json")),
              let value = try? JSONDecoder().decode(NowPlaying.self, from: data) else { return (.empty, nil) }
        let cover = value.hasCover ? NSImage(contentsOf: folder.appendingPathComponent("cover.png")) : nil
        return (value, cover)
    }
}

struct NoraEntry: TimelineEntry {
    let date: Date
    let now: NowPlaying
    let cover: NSImage?
}

struct NoraProvider: TimelineProvider {
    func placeholder(in context: Context) -> NoraEntry {
        NoraEntry(date: Date(), now: NowPlaying(title: "Название трека", artist: "Исполнитель", playing: true,
                                                position: 40, duration: 180, upNext: ["Следующий трек"], sleep: nil,
                                                hasCover: false, playlist: nil, updated: Date()), cover: nil)
    }

    func getSnapshot(in context: Context, completion: @escaping (NoraEntry) -> Void) {
        let (now, cover) = Feed.load()
        completion(now.title.isEmpty && context.isPreview ? placeholder(in: context) : NoraEntry(date: Date(), now: now, cover: cover))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<NoraEntry>) -> Void) {
        let (now, cover) = Feed.load()
        // Нора сама просит перерисовать при каждой смене; запасной пересмотр — через 15 минут.
        completion(Timeline(entries: [NoraEntry(date: Date(), now: now, cover: cover)],
                            policy: .after(Date().addingTimeInterval(15 * 60))))
    }
}

// MARK: Вид

private let accent = Color(red: 0.11, green: 0.73, blue: 0.33)

struct NoraWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: NoraEntry

    private var now: NowPlaying { entry.now }

    var body: some View {
        Group {
            if now.title.isEmpty {
                idle
            } else if family == .systemSmall {
                small
            } else {
                medium
            }
        }
        .widgetURL(URL(string: "nora://music"))
        .containerBackground(for: .widget) { background }
    }

    @ViewBuilder private var background: some View {
        if let cover = entry.cover {
            Image(nsImage: cover).resizable().scaledToFill().blur(radius: 40).overlay(Color.black.opacity(0.55))
        } else {
            Color(red: 0.10, green: 0.07, blue: 0.08)
        }
    }

    private var idle: some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: "music.note").font(.system(size: 22, weight: .semibold)).foregroundStyle(accent)
            Spacer()
            Text("Нора").font(.system(size: 15, weight: .bold, design: .rounded)).foregroundStyle(.white)
            Text("Ничего не играет").font(.system(size: 12)).foregroundStyle(.white.opacity(0.65))
            if family != .systemSmall {
                Link(destination: URL(string: "nora://ask")!) {
                    Label("Спросить Нору", systemImage: "sparkles").font(.system(size: 12, weight: .semibold))
                }
                .foregroundStyle(.white)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var coverView: some View {
        Group {
            if let cover = entry.cover {
                Image(nsImage: cover).resizable().scaledToFill()
            } else {
                ZStack {
                    accent.opacity(0.25)
                    Text(String(now.title.prefix(1)).uppercased())
                        .font(.system(size: 26, weight: .bold, design: .rounded)).foregroundStyle(.white)
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    /// Полоса времени едет сама: от отметки начала трека до конца, без перерисовок каждую секунду.
    @ViewBuilder private var progress: some View {
        if now.duration > 1 {
            if now.playing {
                let start = now.updated.addingTimeInterval(-now.position)
                ProgressView(timerInterval: start...start.addingTimeInterval(now.duration), countsDown: false) {
                    EmptyView()
                } currentValueLabel: { EmptyView() }
                .progressViewStyle(.linear).tint(.white)
            } else {
                ProgressView(value: min(now.position, now.duration), total: now.duration)
                    .progressViewStyle(.linear).tint(.white.opacity(0.7))
            }
        }
    }

    private var titles: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(now.title).font(.system(size: 14, weight: .bold)).lineLimit(1).foregroundStyle(.white)
            Text(now.artist).font(.system(size: 12)).lineLimit(1).foregroundStyle(.white.opacity(0.7))
        }
    }

    /// Кнопка плеера: белый круг с тёмным значком — сразу видно, что её можно нажать.
    private func control(_ symbol: String, _ link: String, size: CGFloat = 14, main: Bool = false) -> some View {
        Link(destination: URL(string: "nora://\(link)")!) {
            Image(systemName: symbol).font(.system(size: size, weight: .bold))
                .foregroundStyle(main ? Color.black : Color.white)
                .frame(width: size * 2.3, height: size * 2.3)
                .background(Circle().fill(main ? Color.white : Color.white.opacity(0.28)))
                .widgetAccentable()
        }
    }

    private var small: some View {
        VStack(alignment: .leading, spacing: 6) {
            coverView.frame(width: 48, height: 48)
            Spacer(minLength: 0)
            titles
            HStack(spacing: 8) {
                control("backward.fill", "previous", size: 10)
                control(now.playing ? "pause.fill" : "play.fill", "toggle", size: 12, main: true)
                control("forward.fill", "next", size: 10)
            }
            .frame(maxWidth: .infinity)
        }
    }

    private var medium: some View {
        HStack(spacing: 14) {
            coverView.frame(width: 118, height: 118)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    titles
                    Spacer(minLength: 4)
                    if let sleep = now.sleep {
                        Label(sleep, systemImage: "moon.zzz.fill").font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.8)).lineLimit(1)
                    }
                }
                progress
                HStack(spacing: 10) {
                    control("backward.fill", "previous", size: 11)
                    control(now.playing ? "pause.fill" : "play.fill", "toggle", size: 13, main: true)
                    control("forward.fill", "next", size: 11)
                }
                Spacer(minLength: 0)
                if let next = now.upNext.first {
                    Text("Дальше: \(next)").font(.system(size: 11)).lineLimit(1).foregroundStyle(.white.opacity(0.65))
                }
            }
        }
    }
}

struct NoraMusicWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "NoraMusic", provider: NoraProvider()) { entry in
            NoraWidgetView(entry: entry)
        }
        .configurationDisplayName("Нора · Музыка")
        .description("Что играет в Норе, кнопки плеера и следующий трек.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

@main
struct NoraWidgets: WidgetBundle {
    var body: some Widget { NoraMusicWidget() }
}
