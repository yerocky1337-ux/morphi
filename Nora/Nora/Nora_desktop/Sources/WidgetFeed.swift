import AppKit
import WidgetKit

// MARK: - Данные для виджета

/// Виджет Норы на рабочем столе живёт в отдельной программе-расширении под песочницей macOS.
/// Нора кладёт для него маленький файл: что играет, что дальше, таймер сна и обложку.
/// Виджет читает только эту папку (исключение песочницы в Resources/Widget.entitlements).
enum WidgetFeed {

    static var folder: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Nora/Widget", isDirectory: true)
    }

    struct Snapshot: Codable, Equatable {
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
    }

    private static var last: Snapshot?
    private static var lastCoverTitle: String?
    private static var pendingReload = false

    static func start() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        Monitor.shared.subscribe { monitor in update(monitor) }
        update(Monitor.shared)
    }

    static func snapshot(_ monitor: Monitor) -> Snapshot {
        let hasTrack = monitor.nowPlayingSource != nil && !monitor.trackTitle.isEmpty
        let next = monitor.upNext.prefix(3).map { path -> String in
            guard let track = monitor.track(at: path) else { return URL(fileURLWithPath: path).lastPathComponent }
            return [track.displayName, track.artist ?? ""].filter { !$0.isEmpty }.joined(separator: " — ")
        }
        return Snapshot(title: hasTrack ? monitor.trackTitle : "", artist: hasTrack ? monitor.trackArtist : "",
                        playing: hasTrack && monitor.isPlaying, position: monitor.trackPosition,
                        duration: monitor.trackDuration, upNext: hasTrack ? Array(next) : [],
                        sleep: monitor.sleepTimerLeft, hasCover: hasTrack && monitor.trackArtwork != nil,
                        playlist: monitor.playlistName, updated: Date())
    }

    /// Изменилось то, что видно в виджете, — переписать файл и попросить систему перерисовать.
    /// Время трека само по себе не повод: полоса в виджете едет сама от отметки начала.
    private static func update(_ monitor: Monitor) {
        var fresh = snapshot(monitor)
        if let last, same(last, fresh) { return }
        if fresh.title != lastCoverTitle {
            lastCoverTitle = fresh.title
            writeCover(monitor.trackArtwork)
        }
        fresh.updated = Date()
        last = fresh
        guard let data = try? JSONEncoder().encode(fresh) else { return }
        try? data.write(to: folder.appendingPathComponent("now.json"), options: .atomic)
        scheduleReload()
    }

    private static func same(_ a: Snapshot, _ b: Snapshot) -> Bool {
        guard a.title == b.title, a.artist == b.artist, a.playing == b.playing, a.upNext == b.upNext,
              a.sleep == b.sleep, a.hasCover == b.hasCover, abs(a.duration - b.duration) < 1 else { return false }
        // Перемотка: позиция ушла от ожидаемой больше чем на 3 секунды.
        let expected = a.position + (a.playing ? Date().timeIntervalSince(a.updated) : 0)
        return abs(expected - b.position) < 3
    }

    private static func writeCover(_ image: NSImage?) {
        let url = folder.appendingPathComponent("cover.png")
        guard let image, let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            try? FileManager.default.removeItem(at: url)
            return
        }
        // Виджету хватает 300 точек: файл маленький, читается мгновенно.
        let side = 300
        guard let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        context.interpolationQuality = .high
        let scale = max(CGFloat(side) / CGFloat(cg.width), CGFloat(side) / CGFloat(cg.height))
        let w = CGFloat(cg.width) * scale, h = CGFloat(cg.height) * scale
        context.draw(cg, in: CGRect(x: (CGFloat(side) - w) / 2, y: (CGFloat(side) - h) / 2, width: w, height: h))
        guard let small = context.makeImage(),
              let png = NSBitmapImageRep(cgImage: small).representation(using: .png, properties: [:]) else { return }
        try? png.write(to: url, options: .atomic)
    }

    /// Перерисовка не чаще раза в секунду: при смене трека состояние меняется несколько раз подряд.
    private static func scheduleReload() {
        guard !pendingReload else { return }
        pendingReload = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            pendingReload = false
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    /// Ссылки из виджета: nora://toggle, nora://next, nora://previous, nora://music, nora://ask.
    static func handle(_ url: URL) {
        guard !AppLock.shared.blocksExternalInput, url.scheme == "nora" else { return }
        let monitor = Monitor.shared
        switch url.host ?? "" {
        // Кнопки плеера только управляют музыкой — окно Норы не выскакивает.
        case "toggle": monitor.togglePlay(); return
        case "next": monitor.nextTrack(); return
        case "previous": monitor.previousTrack(); return
        case "ask": QuickNora.show(); return
        case "music": break
        default: return
        }
        NotificationCenter.default.post(name: .noraOpenScreen, object: 1)
        NSApp.activate(ignoringOtherApps: true)
        NSApp.windows.first { $0.className.contains("Nora") || $0.title.contains("Nora") }?.makeKeyAndOrderFront(nil)
    }
}
