import AppKit
import ImageIO
import UniformTypeIdentifiers

// MARK: - Выбор аватара

/// Своё окно выбора картинки для аватара: последние картинки с Рабочего стола, из Загрузок и Изображений,
/// вставка из буфера (⌘V) и перетаскивание файла в окно. Не зависит от системного окна «Открыть»:
/// у человека оно иногда не появлялось, и кнопка «Аватар…» ничего не делала.
final class AvatarPicker: NSWindowController, NSWindowDelegate {

    private static var current: AvatarPicker?
    private let grid = NSStackView.vertical(spacing: 8, alignment: .leading)
    private var files: [URL] = []

    /// Что делать с выбранной картинкой и что сказать потом. По умолчанию — аватар профиля.
    private var onPick: (URL) -> Bool = { Profile.setAvatar(from: $0) }
    private var doneText = "Аватар обновлён"

    /// Тем же окном выбирают и фото для фона Норы.
    static func show(title: String, done: String, onPick: @escaping (URL) -> Bool) {
        current?.close()
        let picker = AvatarPicker()
        picker.onPick = onPick
        picker.doneText = done
        picker.window?.title = title
        current = picker
        picker.window?.center()
        picker.showWindow(nil)
        picker.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    static func show() {
        if let current { current.window?.makeKeyAndOrderFront(nil); return }
        let picker = AvatarPicker()
        current = picker
        picker.window?.center()
        picker.showWindow(nil)
        picker.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    init() {
        let window = DropWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 520),
                                styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        window.title = "Аватар"
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.backgroundColor = Theme.customBackground ?? Theme.auroraBottom
        super.init(window: window)
        window.delegate = self
        window.onDrop = { [weak self] board in self?.importImage(from: board) ?? false }
        window.onPaste = { [weak self] in self?.paste() }

        let column = NSStackView.vertical(spacing: 12, alignment: .leading)
        column.translatesAutoresizingMaskIntoConstraints = false
        column.edgeInsets = NSEdgeInsets(top: 40, left: 24, bottom: 20, right: 24)
        column.addArrangedSubview(makeLabel("Выберите картинку", font: Theme.rounded(22, .bold)))
        let note = makeNote("Последние картинки с Рабочего стола, из Загрузок и Изображений. Можно перетащить сюда "
                            + "любую картинку или вставить из буфера (⌘V).")
        note.font = Theme.text(12)
        column.addArrangedSubview(note)
        note.widthAnchor.constraint(equalToConstant: 552).isActive = true

        let document = FlippedGrid()
        document.translatesAutoresizingMaskIntoConstraints = false
        grid.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(grid)
        grid.pin(to: document)
        let scroll = NSScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.documentView = document
        document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor).isActive = true
        column.addArrangedSubview(scroll)
        NSLayoutConstraint.activate([scroll.widthAnchor.constraint(equalToConstant: 552),
                                     scroll.heightAnchor.constraint(equalToConstant: 320)])

        let buttons = NSStackView.horizontal(spacing: 8)
        buttons.addArrangedSubview(makePillButton("Вставить из буфера", symbol: "doc.on.clipboard", height: 30,
                                                  target: self, action: #selector(pasteTapped)))
        buttons.addArrangedSubview(makePillButton("Другая картинка…", symbol: "folder", height: 30,
                                                  target: self, action: #selector(otherFile)))
        buttons.addArrangedSubview(NSView())
        buttons.addArrangedSubview(makePillButton("Закрыть", height: 30, target: self, action: #selector(closeTapped)))
        column.addArrangedSubview(buttons)
        buttons.widthAnchor.constraint(equalToConstant: 552).isActive = true

        let content = NSView()
        content.addSubview(column)
        column.pin(to: content)
        window.contentView = content
        window.registerForDraggedTypes(DropWindow.imageTypes)
        loadRecent()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    func windowWillClose(_ notification: Notification) {
        if Self.current === self { Self.current = nil }
    }

    // MARK: Последние картинки

    /// Картинки из обычных папок, новые сначала, и список папок без доступа.
    private static func recentImages(limit: Int = 30) -> (urls: [URL], denied: [String]) {
        var denied: [String] = []
        let home = FileManager.default.homeDirectoryForCurrentUser
        let folders = ["Desktop", "Downloads", "Pictures", "Pictures/Screenshots"].map { home.appendingPathComponent($0) }
        let extensions: Set<String> = ["jpg", "jpeg", "png", "heic", "heif", "webp", "gif", "tiff", "tif", "bmp"]
        var found: [(URL, Date)] = []
        for folder in folders {
            let items: [URL]
            do {
                items = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey],
                                                                    options: [.skipsHiddenFiles])
            } catch let error as NSError where error.code == NSFileReadNoPermissionError {
                denied.append(FileManager.default.displayName(atPath: folder.path))
                continue
            } catch {
                continue
            }
            for url in items where extensions.contains(url.pathExtension.lowercased()) {
                let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                found.append((url, date))
            }
        }
        return (found.sorted { $0.1 > $1.1 }.prefix(limit).map(\.0), denied)
    }

    private func loadRecent() {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let recent = Self.recentImages()
            let thumbs = recent.urls.map { Self.thumbnail($0) }
            DispatchQueue.main.async { self?.render(recent.urls, thumbs, denied: recent.denied) }
        }
    }

    /// Маленькая миниатюра без чтения всей картинки.
    static func thumbnail(_ url: URL, size: Int = 200) -> NSImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: size,
              ] as CFDictionary) else { return nil }
        return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
    }

    private func render(_ urls: [URL], _ thumbs: [NSImage?], denied: [String]) {
        files = urls
        grid.arrangedSubviews.forEach { $0.removeFromSuperview() }
        // macOS не пускает Нору в папки — объясняем и даём открыть нужные настройки.
        if !denied.isEmpty {
            let note = makeNote("Нет доступа к папкам: \(denied.joined(separator: ", ")). Разрешите Норе: "
                                + "Системные настройки → Конфиденциальность и безопасность → Файлы и папки. "
                                + "Пока можно вставить картинку из буфера (⌘V).")
            note.font = Theme.text(12)
            note.textColor = Theme.warn
            note.maximumNumberOfLines = 0
            grid.addArrangedSubview(note)
            note.widthAnchor.constraint(equalToConstant: 540).isActive = true
            grid.addArrangedSubview(makePillButton("Открыть настройки доступа", symbol: "lock.open", height: 28,
                                                   target: self, action: #selector(openPrivacy)))
        }
        guard !urls.isEmpty else {
            grid.addArrangedSubview(makeLabel("Картинок не нашлось. Перетащите картинку сюда или нажмите «Другая картинка…».",
                                              font: Theme.text(12.5), color: Theme.textMuted))
            return
        }
        var row: NSStackView?
        for (index, url) in urls.enumerated() {
            if index % 5 == 0 {
                let line = NSStackView.horizontal(spacing: 8)
                grid.addArrangedSubview(line)
                row = line
            }
            let button = NSButton(image: thumbs[index] ?? NSImage(compatSymbol: "photo", accessibilityDescription: nil)!,
                                  target: self, action: #selector(pick(_:)))
            button.isBordered = false
            button.imageScaling = .scaleProportionallyUpOrDown
            button.wantsLayer = true
            button.layer?.cornerRadius = 12
            button.layer?.masksToBounds = true
            button.layer?.backgroundColor = Theme.veil(0.06).cgColor
            button.tag = index
            button.toolTip = url.lastPathComponent
            button.setAccessibilityLabel(url.lastPathComponent)
            button.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([button.widthAnchor.constraint(equalToConstant: 102),
                                         button.heightAnchor.constraint(equalToConstant: 102)])
            row?.addArrangedSubview(button)
        }
    }

    // MARK: Выбор

    @objc private func pick(_ sender: NSButton) {
        guard files.indices.contains(sender.tag) else { return }
        choose(files[sender.tag])
    }

    @discardableResult
    private func choose(_ url: URL) -> Bool {
        guard onPick(url) else {
            let alert = NSAlert()
            alert.messageText = "Эту картинку не получилось открыть"
            alert.informativeText = FileManager.default.isReadableFile(atPath: url.path)
                ? "Попробуйте другую картинку в JPG, PNG или HEIC."
                : "macOS не даёт Норе прочитать этот файл. Разрешите доступ: Системные настройки → Конфиденциальность "
                    + "и безопасность → Файлы и папки. Или вставьте картинку из буфера (⌘V)."
            alert.runModal()
            return false
        }
        Monitor.shared.toast(doneText)
        close()
        return true
    }

    @objc private func pasteTapped() { paste() }

    @objc private func openPrivacy() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders") {
            NSWorkspace.shared.open(url)
        }
    }

    private func paste() {
        let board = NSPasteboard.general
        guard board.availableType(from: DropWindow.imageTypes) != nil else {
            Monitor.shared.toast("В буфере нет картинки")
            return
        }
        _ = importImage(from: board)
    }

    private func importImage(from board: NSPasteboard) -> Bool {
        if let urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           let url = urls.first {
            return choose(url)
        }
        guard let type = board.availableType(from: [.png, .tiff]), let bytes = board.data(forType: type) else {
            Monitor.shared.toast("Не удалось прочитать картинку")
            return false
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let file = folder.appendingPathComponent("Фото из буфера").appendingPathExtension(type == .png ? "png" : "tiff")
        defer { try? FileManager.default.removeItem(at: folder) }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false, attributes: nil)
            try bytes.write(to: file, options: .atomic)
            return choose(file)
        } catch {
            Monitor.shared.toast("Не удалось сохранить картинку из буфера")
            return false
        }
    }

    /// Запасной путь — системное окно «Открыть».
    @objc private func otherFile() {
        guard let window else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.message = "Выберите картинку для аватара"
        panel.beginSheetModal(for: window) { [weak self] response in
            if response == .OK, let url = panel.url { self?.choose(url) }
        }
    }

    @objc private func closeTapped() { close() }
}

/// Окно, в которое можно перетащить картинку и вставить её ⌘V.
private final class DropWindow: NSWindow, NSDraggingDestination {
    static let imageTypes: [NSPasteboard.PasteboardType] = [.fileURL, .tiff, .png]
    var onDrop: ((NSPasteboard) -> Bool)?
    var onPaste: (() -> Void)?

    func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        sender.draggingPasteboard.availableType(from: Self.imageTypes) == nil ? [] : .copy
    }

    func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        onDrop?(sender.draggingPasteboard) ?? false
    }

    override func keyDown(with event: NSEvent) {
        if event.modifierFlags.contains(.command), event.charactersIgnoringModifiers == "v" { onPaste?() }
        else { super.keyDown(with: event) }
    }

    @objc func paste(_ sender: Any?) { onPaste?() }
}

private final class FlippedGrid: NSView {
    override var isFlipped: Bool { true }
}
