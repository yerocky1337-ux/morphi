import AppKit
import AVFoundation
import UniformTypeIdentifiers

// MARK: - Мелодии будильника и таймеров

/// Мелодия для таймера и для будильника — отдельно: системный звук macOS или свой файл
/// (mp3, m4a, wav, aiff). Свой файл копируется в Nora/sounds и играет по кругу, пока не выключат.
enum Ringtones {

    enum Kind: String { case timer, alarm }

    static var folder: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Nora/sounds", isDirectory: true)
    }

    /// Системные звуки macOS по имени файла.
    static var systemSounds: [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: "/System/Library/Sounds")) ?? []
        return names.filter { $0.hasSuffix(".aiff") }.map { ($0 as NSString).deletingPathExtension }.sorted()
    }

    /// «system:Glass» или «file:имя.mp3».
    static func choice(_ kind: Kind) -> String {
        UserDefaults.standard.string(forKey: "nora_ringtone_\(kind.rawValue)") ?? (kind == .alarm ? "system:Hero" : "system:Glass")
    }

    static func setChoice(_ value: String, for kind: Kind) {
        UserDefaults.standard.set(value, forKey: "nora_ringtone_\(kind.rawValue)")
    }

    static func title(_ choice: String) -> String {
        let name = String(choice.split(separator: ":", maxSplits: 1).last ?? "")
        return choice.hasPrefix("file:") ? (name as NSString).deletingPathExtension : name
    }

    /// Свои мелодии, уже добавленные в Нору.
    static var ownFiles: [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { !$0.hasPrefix(".") }.sorted()
    }

    /// Выбрать свой файл: копируется в папку Норы и сразу становится мелодией.
    static func addOwn(for kind: Kind) -> Bool {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio, .mp3, .mpeg4Audio, .wav, .aiff]
        panel.message = "Мелодия для \(kind == .alarm ? "будильника" : "таймера"): mp3, m4a, wav или aiff"
        panel.prompt = "Выбрать"
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let target = folder.appendingPathComponent(url.lastPathComponent)
        try? FileManager.default.removeItem(at: target)
        guard (try? FileManager.default.copyItem(at: url, to: target)) != nil else { return false }
        setChoice("file:" + url.lastPathComponent, for: kind)
        return true
    }

    // MARK: Звучание

    private static var player: AVAudioPlayer?
    private static var system: NSSound?
    private static var repeatTimer: Timer?
    private static var stopTimer: Timer?

    /// Звонит по кругу, пока не вызовут stop() (но не дольше limit секунд).
    static func start(_ kind: Kind, limit: TimeInterval = 60, choice override: String? = nil) {
        stop()
        let value = override ?? choice(kind)
        let volume = Float(min(max(Monitor.shared.responseVolume, 0.4), 1))
        if value.hasPrefix("file:"),
           let player = try? AVAudioPlayer(contentsOf: folder.appendingPathComponent(String(value.dropFirst(5)))) {
            player.numberOfLoops = -1
            player.volume = volume
            player.play()
            Self.player = player
        } else {
            let name = value.hasPrefix("system:") ? String(value.dropFirst(7)) : "Glass"
            func ring() {
                system?.stop()
                system = NSSound(named: name) ?? NSSound(named: "Glass")
                system?.volume = volume
                system?.play()
            }
            ring()
            let timer = Timer(timeInterval: max(1.2, (system?.duration ?? 1) + 0.6), repeats: true) { _ in ring() }
            RunLoop.main.add(timer, forMode: .common)
            repeatTimer = timer
        }
        let end = Timer(timeInterval: limit, repeats: false) { _ in stop() }
        RunLoop.main.add(end, forMode: .common)
        stopTimer = end
    }

    /// Послушать мелодию 4 секунды.
    static func preview(_ kind: Kind) {
        start(kind, limit: 4)
    }

    static func stop() {
        repeatTimer?.invalidate()
        repeatTimer = nil
        stopTimer?.invalidate()
        stopTimer = nil
        player?.stop()
        player = nil
        system?.stop()
        system = nil
    }
}

// MARK: - Выбор мелодии

/// «Мелодия: Glass ▾  ▶» — системные звуки, свои файлы, «Свой файл…».
final class RingtonePicker: NSView {

    private let kind: Ringtones.Kind
    private let popup = NSPopUpButton()

    init(kind: Ringtones.Kind) {
        self.kind = kind
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        let row = NSStackView.horizontal(spacing: 8)
        row.alignment = .centerY
        row.translatesAutoresizingMaskIntoConstraints = false
        let label = makeLabel("Мелодия", font: Theme.text(12.5, .medium), color: Theme.textDim)
        popup.translatesAutoresizingMaskIntoConstraints = false
        sizeWorkspaceControl(popup)
        popup.setAccessibilityLabel("Мелодия")
        popup.target = self
        popup.action = #selector(changed)
        popup.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let play = makeCircleButton("play.fill", diameter: 26, title: "Послушать", target: self, action: #selector(listen))
        row.addArrangedSubview(label)
        row.addArrangedSubview(popup)
        row.addArrangedSubview(play)
        addSubview(row)
        row.pin(to: self)
        rebuild()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    private var values: [String] = []

    private func rebuild() {
        popup.removeAllItems()
        values = []
        let own = Ringtones.ownFiles
        if !own.isEmpty {
            for file in own {
                popup.addItem(withTitle: "♪ " + (file as NSString).deletingPathExtension)
                values.append("file:" + file)
            }
            popup.menu?.addItem(.separator())
            values.append("")
        }
        for name in Ringtones.systemSounds {
            popup.addItem(withTitle: name)
            values.append("system:" + name)
        }
        popup.menu?.addItem(.separator())
        values.append("")
        popup.addItem(withTitle: "Свой файл…")
        values.append("add")
        let current = Ringtones.choice(kind)
        if let index = values.firstIndex(of: current) { popup.selectItem(at: index) }
    }

    @objc private func changed() {
        let index = popup.indexOfSelectedItem
        guard values.indices.contains(index) else { return }
        let value = values[index]
        if value == "add" {
            if Ringtones.addOwn(for: kind) { Monitor.shared.toast("Своя мелодия добавлена") }
            rebuild()
            return
        }
        guard !value.isEmpty else { return }
        Ringtones.setChoice(value, for: kind)
        Ringtones.preview(kind)
    }

    @objc private func listen() { Ringtones.preview(kind) }
}
