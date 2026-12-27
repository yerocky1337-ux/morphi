import AppKit

enum PistachioFileSearch {
    static func results(for raw: String, in home: URL) -> [PistachioFileResult] {
        let term = PistachioFileRequest.query(raw)
        guard !term.isEmpty else { return [] }
        // A designer's “макет” can be named “Nora Desktop.fig”. Keep an explicitly named query literal.
        let formats: Set<String> = ["макет", "макеты"].contains(term.lowercased()) ? ["fig", "sketch", "xd", "penpot", "afdesign"] : []
        let hits = PaletteSearch.files(matching: term, in: home, resultLimit: 8_000, matchingExtensions: formats) { Task.isCancelled }
        let found = hits.compactMap { hit -> PistachioFileResult? in
            guard !Task.isCancelled, case let .file(url) = hit.target else { return nil }
            let keys: Set<URLResourceKey> = [.contentModificationDateKey, .isDirectoryKey, .isSymbolicLinkKey, .isAliasFileKey]
            guard let item = try? url.resourceValues(forKeys: keys), item.isSymbolicLink != true, item.isAliasFile != true else { return nil }
            return PistachioFileResult(url: url, modified: item.contentModificationDate, folder: item.isDirectory == true)
        }
        let sorted = found.sorted { a, b in
            if a.modified == b.modified { return a.url.path < b.url.path }
            return (a.modified ?? .distantPast) > (b.modified ?? .distantPast)
        }
        return Array(sorted.prefix(5))
    }

    /// Cards reveal a result. Only the explicit, confirmed follow-up opens a document.
    @MainActor static func reveal(_ result: PistachioFileResult, open: Bool = false) -> Bool {
        guard !Monitor.isDemo, !AppLock.shared.isLocked, !RemoteContext.fromTelegram else { return false }
        let url = result.url
        guard url.isFileURL, let info = try? url.resourceValues(forKeys: [.isSymbolicLinkKey, .isAliasFileKey, .isRegularFileKey, .isDirectoryKey, .isExecutableKey]),
              info.isSymbolicLink != true, info.isAliasFile != true else { return false }
        if open {
            guard info.isDirectory == true || (info.isRegularFile == true && info.isExecutable != true),
                  !["app", "command", "workflow", "scpt", "scptd", "pkg", "dmg", "action", "terminal", "webloc", "url"].contains(url.pathExtension.lowercased()) else { return false }
            return NSWorkspace.shared.open(url)
        }
        NSWorkspace.shared.activateFileViewerSelecting([url])
        return true
    }
}

final class PistachioFileButton: PistachioButton {
    private let subtitle: String
    private let last: Bool

    init(result: PistachioFileResult, last: Bool) {
        self.last = last
        let parent = result.url.deletingLastPathComponent()
        let folder = parent.lastPathComponent
        let ancestor = parent.deletingLastPathComponent().lastPathComponent
        let location = [ancestor, folder].filter { !$0.isEmpty && $0 != "/" }.joined(separator: " / ")
        let time: String
        if let date = result.modified {
            time = Calendar.current.isDateInToday(date) ? "Сегодня, " + PistachioDate.time(date) : PistachioDate.due(date)
        } else { time = "" }
        subtitle = [location, time].filter { !$0.isEmpty }.joined(separator: " · ")
        super.init(result.url.lastPathComponent, icon: result.folder ? "folder" : "FileText") { _ in
            guard PistachioFileSearch.reveal(result) else {
                Monitor.shared.toast(Monitor.isDemo ? "В деморежиме файлы не открываются." : "Файл недоступен. Повторите поиск.")
                return
            }
        }
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: 65).isActive = true
        toolTip = "Показать в Finder · " + result.url.path
        setAccessibilityLabel(toolTip)
    }
    required init?(coder: NSCoder) { nil }

    override func draw(_ dirtyRect: NSRect) {
        let w = bounds.width, h = bounds.height
        if hovering || isHighlighted {
            Pistachio.fill(bounds.insetBy(dx: 4, dy: 3), radius: 11, color: Pistachio.ink.withAlphaComponent(0.06))
        }
        Pistachio.fill(NSRect(x: 14, y: h / 2 - 20, width: 40, height: 40), radius: 11, color: Pistachio.bubble)
        if let icon = Pistachio.icon(glyph) {
            Pistachio.paint(icon, color: Pistachio.green, in: NSRect(x: 24, y: h / 2 - 10, width: 20, height: 20))
        }
        Pistachio.drawText(title, in: NSRect(x: 67, y: h / 2 - 24, width: w - 123, height: 22),
                           font: Pistachio.font(15, .semibold), ink: Pistachio.ink)
        Pistachio.drawText(subtitle, in: NSRect(x: 67, y: h / 2, width: w - 123, height: 20),
                           font: Pistachio.font(12), ink: Pistachio.muted)
        if let arrow = Pistachio.icon("ArrowUpRight") {
            Pistachio.paint(arrow, color: Pistachio.muted, in: NSRect(x: w - 37, y: h / 2 - 9, width: 18, height: 18))
        }
        if !last {
            Pistachio.line.setFill()
            NSRect(x: 18, y: h - 1, width: w - 36, height: 1).fill()
        }
    }
}

final class PistachioChatTimer: PistachioButton {
    private let timerID: String
    private var countdown = ""
    private var timerLabel = ""
    init(id: String) {
        timerID = id
        super.init("Таймер", icon: "Clock3") { _ in Pistachio.open(12) }
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: 44).isActive = true
        refresh(Monitor.shared)
    }
    required init?(coder: NSCoder) { nil }
    override var intrinsicContentSize: NSSize { NSSize(width: 290, height: 44) }
    func refresh(_ monitor: Monitor) {
        let timer = monitor.timers.first { $0.id == timerID }
        let seconds = Int(ceil(min(31_536_000, max(0, timer?.remaining ?? 0))))
        let value = seconds >= 3600 ? String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
            : String(format: "%02d:%02d", seconds / 60, seconds % 60)
        let text = timer.map { $0.fired ? "Время вышло" : !$0.running ? "Пауза · " + $0.title : $0.title } ?? "Таймер удалён"
        guard countdown != value || timerLabel != text else { return }
        countdown = value
        timerLabel = text
        setAccessibilityLabel(text + " · " + value)
        toolTip = "Открыть таймеры"
        needsDisplay = true
    }
    override func draw(_ dirtyRect: NSRect) {
        if hovering || isHighlighted { Pistachio.fill(bounds, radius: 9, color: Pistachio.green.withAlphaComponent(0.08)) }
        if let icon = Pistachio.icon(glyph) {
            Pistachio.paint(icon, color: Pistachio.green, in: NSRect(x: 1, y: 12, width: 20, height: 20))
        }
        let font = NSFont.monospacedDigitSystemFont(ofSize: 19, weight: .semibold)
        let width = ceil((countdown as NSString).size(withAttributes: [.font: font]).width) + 6
        Pistachio.drawText(countdown, in: NSRect(x: 30, y: 0, width: width, height: 44), font: font, ink: Pistachio.green)
        Pistachio.drawText(timerLabel, in: NSRect(x: width + 40, y: 0, width: bounds.width - width - 43, height: 44),
                           font: Pistachio.font(14), ink: Pistachio.muted)
    }
}

final class PistachioBadge: PistachioCanvas {
    override init(frame: NSRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([widthAnchor.constraint(equalToConstant: 32), heightAnchor.constraint(equalToConstant: 32)])
        setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { nil }
    override func draw(_ dirtyRect: NSRect) { NoraMark.draw(in: bounds, ink: Pistachio.green) }
}
