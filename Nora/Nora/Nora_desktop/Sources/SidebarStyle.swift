import AppKit
import UniformTypeIdentifiers

// MARK: - Свои значки вкладок и цвет меню

/// Значок вкладки — из набора или своя картинка; цвет значков и подписей меню — на выбор.
enum SidebarStyle {

    static let changed = Notification.Name("noraSidebarStyleChanged")

    // MARK: Цвет

    static let colors: [(key: String, title: String)] = [
        ("theme", "Как в теме"), ("white", "Белый"), ("gray", "Серый"), ("accent", "Акцент"),
        ("#4276FF", "Кобальт"), ("#E72D72", "Малина"), ("#159C75", "Нефрит"), ("#8952FF", "Фиолетовый"),
    ]

    /// «theme», «white», «gray», «accent» или цвет «#RRGGBB».
    static var colorKey: String {
        get { UserDefaults.standard.string(forKey: InterfaceLayout.active.appearanceKey("nora_sidebar_color")) ?? "theme" }
        set {
            UserDefaults.standard.set(newValue, forKey: InterfaceLayout.active.appearanceKey("nora_sidebar_color"))
            NotificationCenter.default.post(name: changed, object: nil)
        }
    }

    /// Цвет значков и подписей невыбранных вкладок; nil — как в теме.
    static var tint: NSColor? {
        switch colorKey {
        case "theme": return nil
        case "white": return .white
        case "gray": return NSColor(calibratedWhite: 0.62, alpha: 1)
        case "accent": return Theme.accent
        default: return colorKey.hasPrefix("#") ? ChatColors.color(hex: String(colorKey.dropFirst())) : nil
        }
    }

    // MARK: Значки

    /// Набор значков на выбор.
    static let symbols: [String] = [
        "house", "star", "heart", "bolt", "flame", "leaf", "sparkles", "moon", "sun.max", "cloud",
        "music.note", "headphones", "mic", "waveform", "speaker.wave.2", "play.circle", "film", "camera",
        "note.text", "doc.text", "book", "bookmark", "pencil", "paperclip", "folder", "tray",
        "bell", "alarm", "timer", "clock", "calendar", "checklist", "cart", "bag", "gift", "creditcard",
        "brain.head.profile", "person", "person.2", "face.smiling", "pawprint", "hare", "cat", "dog",
        "gamecontroller", "puzzlepiece", "paintpalette", "wand.and.stars", "globe", "map", "airplane", "car",
        "desktopcomputer", "laptopcomputer", "gearshape", "slider.horizontal.3", "command", "terminal",
        "chart.bar", "gauge.medium", "newspaper", "message", "envelope", "phone", "lock", "key",
    ]

    private static var iconsKey: String { InterfaceLayout.active.appearanceKey("nora_sidebar_icons") }

    /// Свой значок вкладки: «sf:имя» или «file:путь»; nil — стандартный.
    static func custom(for screen: Int) -> String? {
        (UserDefaults.standard.dictionary(forKey: iconsKey) as? [String: String])?[String(screen)]
    }

    static func setCustom(_ value: String?, for screen: Int) {
        var all = UserDefaults.standard.dictionary(forKey: iconsKey) as? [String: String] ?? [:]
        all[String(screen)] = value
        UserDefaults.standard.set(all, forKey: iconsKey)
        NotificationCenter.default.post(name: changed, object: nil)
    }

    static var iconsFolder: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Nora/SidebarIcons")
    }

    /// Картинка значка: своя (не перекрашивается) или символ (перекрашивается цветом меню).
    static func image(for screen: Int, standard: String) -> (image: NSImage?, template: Bool) {
        if let value = custom(for: screen) {
            if value.hasPrefix("sf:") {
                let name = SymbolCompat.resolve(String(value.dropFirst(3)))
                if name != "circle.dashed" || value == "sf:circle.dashed",
                   let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil) {
                    return (symbol, true)
                }
            }
            if value.hasPrefix("file:"), let picture = NSImage(contentsOfFile: String(value.dropFirst(5))) {
                return (picture, false)
            }
        }
        return (NSImage(compatSymbol: standard, accessibilityDescription: nil), true)
    }

    /// Своя картинка: копируется к Норе, 64×64 по центру.
    static func importPicture(_ file: URL, for screen: Int) -> Bool {
        guard let picture = NSImage(contentsOf: file),
              let source = picture.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return false }
        let side = min(source.width, source.height)
        guard let square = source.cropping(to: CGRect(x: (source.width - side) / 2, y: (source.height - side) / 2,
                                                      width: side, height: side)),
              let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 64, pixelsHigh: 64, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0) else { return false }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGraphicsContext.current?.imageInterpolation = .high
        NSImage(cgImage: square, size: NSSize(width: 64, height: 64)).draw(in: NSRect(x: 0, y: 0, width: 64, height: 64))
        NSGraphicsContext.restoreGraphicsState()
        try? FileManager.default.createDirectory(at: iconsFolder, withIntermediateDirectories: true)
        let target = iconsFolder.appendingPathComponent("tab-\(screen)-\(Int(Date().timeIntervalSince1970)).png")
        guard let png = rep.representation(using: .png, properties: [:]), (try? png.write(to: target)) != nil else { return false }
        setCustom("file:" + target.path, for: screen)
        return true
    }

    // MARK: Выбор значка

    private static var popover: NSPopover?

    /// Сетка значков рядом с вкладкой, внизу — «Своя картинка…» и «Стандартный».
    static func showPicker(for screen: Int, relativeTo view: NSView) {
        let controller = NSViewController()
        let picker = IconPicker(screen: screen)
        controller.view = picker
        let pop = NSPopover()
        pop.behavior = .transient
        pop.contentViewController = controller
        pop.contentSize = picker.fittingSize
        picker.onDone = { pop.close() }
        pop.show(relativeTo: view.bounds, of: view, preferredEdge: .maxX)
        popover = pop
    }
}

/// Сетка значков по 10 в ряд.
private final class IconPicker: NSView {
    let screen: Int
    var onDone: (() -> Void)?

    init(screen: Int) {
        self.screen = screen
        super.init(frame: .zero)
        let grid = NSStackView.vertical(spacing: 4, alignment: .leading)
        grid.translatesAutoresizingMaskIntoConstraints = false
        grid.edgeInsets = NSEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        grid.addArrangedSubview(makeLabel("Значок вкладки", font: Theme.text(13, .semibold)))
        var row: NSStackView?
        for (index, name) in SidebarStyle.symbols.enumerated() {
            if index % 10 == 0 {
                let line = NSStackView.horizontal(spacing: 4)
                grid.addArrangedSubview(line)
                row = line
            }
            let button = NSButton(image: NSImage(compatSymbol: name, accessibilityDescription: name) ?? NSImage(),
                                  target: self, action: #selector(pick(_:)))
            button.identifier = NSUserInterfaceItemIdentifier(name)
            button.isBordered = false
            button.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 15, weight: .medium)
            button.wantsLayer = true
            button.layer?.cornerRadius = 6
            button.toolTip = name
            if SidebarStyle.custom(for: screen) == "sf:" + name {
                button.layer?.backgroundColor = Theme.accent.withAlphaComponent(0.35).cgColor
            }
            button.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([button.widthAnchor.constraint(equalToConstant: 30),
                                         button.heightAnchor.constraint(equalToConstant: 30)])
            row?.addArrangedSubview(button)
        }
        let actions = NSStackView.horizontal(spacing: 8)
        actions.addArrangedSubview(makePillButton("Своя картинка…", symbol: "photo", height: 28,
                                                  target: self, action: #selector(ownPicture)))
        actions.addArrangedSubview(makePillButton("Стандартный", symbol: "arrow.uturn.backward", height: 28,
                                                  target: self, action: #selector(reset)))
        grid.setCustomSpacing(10, after: grid.arrangedSubviews.last!)
        grid.addArrangedSubview(actions)
        addSubview(grid)
        grid.pin(to: self)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    @objc private func pick(_ sender: NSButton) {
        guard let name = sender.identifier?.rawValue else { return }
        SidebarStyle.setCustom("sf:" + name, for: screen)
        onDone?()
    }

    @objc private func ownPicture() {
        onDone?()
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.message = "Картинка для значка вкладки, лучше квадратная"
        guard panel.runModal() == .OK, let file = panel.url else { return }
        if !SidebarStyle.importPicture(file, for: screen) { Monitor.shared.toast("Это не похоже на картинку") }
    }

    @objc private func reset() {
        SidebarStyle.setCustom(nil, for: screen)
        onDone?()
    }
}
