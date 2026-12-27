import AppKit
import UniformTypeIdentifiers

final class AvatarCodeWindow: NSWindowController, NSWindowDelegate, NSTextViewDelegate {
    private static var current: AvatarCodeWindow?
    private let editor = NSTextView()
    private let preview = NSImageView()
    private var previewTimer: Timer?
    private var previewDelay: DispatchWorkItem?
    private var renderTask: Task<RenderedPreview, Error>?
    private var previewRequest = UUID()
    private var saveTask: Task<AvatarPreparedOutfit, Error>?
    private weak var createButton: NSButton?
    private let counts = makeLabel("", font: DesignSystem.Text.caption.font, color: Theme.textMuted)
    private let empty = makeLabel("Вставьте JSON или откройте пример", font: DesignSystem.Text.body.font,
                                  color: Theme.textMuted, align: .center)
    private lazy var lineNumbers = AvatarLineNumbers(editor: editor, scroll: scroll)
    private lazy var scroll = avatarCodeEditorScroll(editor, font: DesignSystem.Text.code.font)

    private struct RenderedPreview {
        let scene: AvatarCode.Scene
        let images: [CGImage]
    }
    private var previewFrames: [NSImage] = []
    private var previewIndex = 0
    private var lastScene: AvatarCode.Scene?
    private var lastImages: [CGImage] = []
    private var lastShapes: [[AvatarCode.Shape]] = []
    private let status = NSTextField(wrappingLabelWithString: "Фигуры рисуются по порядку. Фон прозрачный.")
    static func show() {
        if let current { current.showWindow(nil); current.window?.makeKeyAndOrderFront(nil); return }
        let controller = AvatarCodeWindow(); current = controller
        controller.showWindow(nil); controller.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
    init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 650), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = "Аватар из JSON"
        window.contentMinSize = NSSize(width: 680, height: 450)
        window.center()
        super.init(window: window)
        window.delegate = self
        guard let host = window.contentView else { return }

        let root = NSStackView.vertical(spacing: DesignSystem.Spacing.control, alignment: .leading)
        let pad = DesignSystem.Spacing.section
        root.edgeInsets = NSEdgeInsets(top: pad, left: pad, bottom: pad, right: pad)
        host.addSubview(root)
        root.pin(to: host)
        root.addArrangedSubview(makeLabel("Аватар из JSON", font: DesignSystem.Text.title.font))

        editor.delegate = self
        editor.string = AvatarCode.example
        scroll.verticalRulerView = lineNumbers
        scroll.hasVerticalRuler = true
        scroll.rulersVisible = true

        let canvas = AvatarCheckerboard()
        canvas.translatesAutoresizingMaskIntoConstraints = false
        canvas.styleAsCard()
        preview.translatesAutoresizingMaskIntoConstraints = false
        preview.imageScaling = .scaleProportionallyUpOrDown
        preview.setAccessibilityLabel("Предпросмотр аватара")
        canvas.addSubview(preview)
        preview.pin(to: canvas, insets: NSEdgeInsets(top: 12, left: 12, bottom: 12, right: 12))
        canvas.addSubview(empty)
        empty.centerXAnchor.constraint(equalTo: canvas.centerXAnchor).isActive = true
        empty.centerYAnchor.constraint(equalTo: canvas.centerYAnchor).isActive = true

        let row = NSStackView.horizontal(spacing: DesignSystem.Spacing.control)
        row.alignment = .top
        row.addArrangedSubview(scroll)
        row.addArrangedSubview(canvas)
        let previewWidth = canvas.widthAnchor.constraint(equalTo: row.widthAnchor, multiplier: 0.36)
        previewWidth.priority = .defaultHigh
        NSLayoutConstraint.activate([
            previewWidth, canvas.widthAnchor.constraint(greaterThanOrEqualToConstant: 220),
            scroll.heightAnchor.constraint(equalTo: row.heightAnchor),
            canvas.heightAnchor.constraint(equalTo: row.heightAnchor),
            row.heightAnchor.constraint(greaterThanOrEqualToConstant: 200),
        ])
        root.addArrangedSubview(row)
        row.setContentHuggingPriority(.defaultLow, for: .vertical)
        root.addArrangedSubview(counts)
        status.font = DesignSystem.Text.caption.font
        status.maximumNumberOfLines = 3
        root.addArrangedSubview(status)
        [row, counts, status].forEach { $0.widthAnchor.constraint(equalTo: root.widthAnchor, constant: -2 * pad).isActive = true }

        let actions = NSStackView.horizontal(spacing: DesignSystem.Spacing.small)
        actions.addArrangedSubview(makePillButton("Пример анимации", style: .ghost,
                                                 target: self, action: #selector(animationExample)))
        actions.addArrangedSubview(makePillButton("Проверить", target: self, action: #selector(checkScene)))
        let png = makePillButton("PNG", style: .ghost, target: self, action: #selector(exportPNG))
        png.toolTip = "Сохранить текущий кадр прозрачным PNG"
        actions.addArrangedSubview(png)
        let svg = makePillButton("SVG", style: .ghost, target: self, action: #selector(exportSVG))
        svg.toolTip = "Сохранить текущий кадр вектором"
        actions.addArrangedSubview(svg)
        let save = makePillButton("Создать образ", style: .accent, target: self, action: #selector(saveScene))
        createButton = save
        save.keyEquivalent = "\r"
        save.keyEquivalentModifierMask = .command
        actions.addArrangedSubview(save)
        root.addArrangedSubview(actions)
        window.initialFirstResponder = editor
        checkScene()
    }

    required init?(coder: NSCoder) { nil }

    func windowWillClose(_ notification: Notification) {
        saveTask?.cancel()
        saveTask = nil
        previewRequest = UUID()
        previewDelay?.cancel()
        renderTask?.cancel()
        stopPreview()
        Self.current = nil
    }

    func textDidChange(_ notification: Notification) {
        lineNumbers.refresh()
        previewRequest = UUID()
        renderTask?.cancel()
        previewDelay?.cancel()
        let request = DispatchWorkItem { [weak self] in self?.checkScene() }
        previewDelay = request
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: request)
    }

    private func stopPreview() {
        previewTimer?.invalidate()
        previewTimer = nil
        previewFrames.removeAll()
        previewIndex = 0
    }

    @objc private func animationExample() {
        guard var object = (try? JSONSerialization.jsonObject(with: Data(AvatarCode.example.utf8))) as? [String: Any],
              let first = object.removeValue(forKey: "shapes") as? [[String: Any]] else { return }
        var blink = first
        for index in [3, 4] where blink.indices.contains(index) {
            blink[index]["height"] = 3
            blink[index]["y"] = 113
        }
        object["frames"] = [first, blink]; object["fps"] = 2
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]), let text = String(data: data, encoding: .utf8) else { return }
        editor.string = text
        lineNumbers.refresh()
        checkScene()
    }
    @objc private func checkScene() {
        previewDelay?.cancel()
        renderTask?.cancel()
        stopPreview()
        let input = editor.string
        let request = UUID()
        previewRequest = request
        if input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            preview.image = nil
            empty.isHidden = false
            counts.stringValue = "Фигур: 0 / \(AvatarCode.maximumShapes) · Название: 0 / \(AvatarCode.maximumNameLength)"
            showStatus("Можно начать с примера анимации.")
            return
        }
        empty.isHidden = true
        let task = Task.detached(priority: .userInitiated) {
            let scene = try AvatarCode.parse(input)
            let images = try (scene.frames ?? [scene.firstFrame]).map { shapes in
                try Task.checkCancellation()
                guard let image = AvatarCode.render(scene, shapes: shapes) else {
                    throw AvatarCode.Failure.invalid("Не удалось нарисовать кадр.")
                }
                return image
            }
            return RenderedPreview(scene: scene, images: images)
        }
        renderTask = task
        Task { @MainActor [weak self] in
            do {
                let result = try await task.value
                guard let self, self.previewRequest == request else { return }
                self.present(result)
            } catch is CancellationError {
            } catch {
                guard let self, self.previewRequest == request else { return }
                self.counts.stringValue = "Фигур: — / \(AvatarCode.maximumShapes) · Название: — / \(AvatarCode.maximumNameLength)"
                self.showStatus(error.localizedDescription, failed: true)
            }
        }
    }

    private func present(_ result: RenderedPreview) {
        let scene = result.scene
        lastScene = scene
        lastImages = result.images
        lastShapes = scene.frames ?? [scene.firstFrame]
        let size = NSSize(width: scene.width, height: scene.height)
        previewFrames = result.images.map { NSImage(cgImage: $0, size: size) }
        preview.image = previewFrames.first
        let figures = scene.frames?.map(\.count).max() ?? scene.firstFrame.count
        counts.stringValue = "Фигур в кадре: \(figures) / \(AvatarCode.maximumShapes) · Название: \(scene.name.count) / \(AvatarCode.maximumNameLength)"
        if previewFrames.count > 1, let fps = scene.fps {
            let timer = Timer(timeInterval: 1 / fps, repeats: true) { [weak self] _ in
                guard let self, !self.previewFrames.isEmpty else { return }
                self.previewIndex = (self.previewIndex + 1) % self.previewFrames.count
                self.preview.image = self.previewFrames[self.previewIndex]
            }
            RunLoop.main.add(timer, forMode: .common)
            previewTimer = timer
        }
        if saveTask == nil {
            showStatus("Кадров: \(previewFrames.count) · Фон прозрачный", warning: scene.nameWarning)
        }
    }

    @objc private func exportPNG() {
        guard let scene = lastScene, !lastImages.isEmpty, let window else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "\(scene.name).png"
        panel.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .OK, let url = panel.url else { return }
            let index = min(self.previewIndex, self.lastImages.count - 1)
            guard let data = NSBitmapImageRep(cgImage: self.lastImages[index])
                .representation(using: .png, properties: [:]) else { return }
            do {
                try data.write(to: url)
                self.showStatus("PNG сохранён: \(url.lastPathComponent)")
            } catch {
                self.showStatus("Не удалось сохранить PNG: \(error.localizedDescription)", failed: true)
            }
        }
    }

    @objc private func exportSVG() {
        guard let scene = lastScene, !lastShapes.isEmpty, let window else { return }
        let panel = NSSavePanel()
        if let svgType = UTType(filenameExtension: "svg") { panel.allowedContentTypes = [svgType] }
        panel.nameFieldStringValue = "\(scene.name).svg"
        panel.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .OK, let url = panel.url else { return }
            let index = min(self.previewIndex, self.lastShapes.count - 1)
            let svg = AvatarCode.svg(scene, shapes: self.lastShapes[index])
            do {
                try Data(svg.utf8).write(to: url)
                self.showStatus("SVG сохранён: \(url.lastPathComponent)")
            } catch {
                self.showStatus("Не удалось сохранить SVG: \(error.localizedDescription)", failed: true)
            }
        }
    }

    @objc private func saveScene() {
        guard saveTask == nil else { return }
        let input = editor.string
        createButton?.isEnabled = false
        showStatus("Готовлю образ…")
        let task = Task.detached(priority: .userInitiated) { try AvatarPreparedOutfit.prepare(input) }
        saveTask = task
        Task { @MainActor [weak self] in
            do {
                let prepared = try await task.value
                defer { prepared.discard() }
                guard let self, self.saveTask != nil else { return }
                try self.install(prepared)
                self.finishSaving()
            } catch {
                guard let self, self.saveTask != nil else { return }
                self.finishSaving()
                if !(error is CancellationError) {
                    self.showStatus(error.localizedDescription, failed: true)
                }
            }
        }
    }

    private func finishSaving() {
        saveTask = nil
        createButton?.isEnabled = true
    }

    private func install(_ prepared: AvatarPreparedOutfit) throws {
        guard var outfit = CustomOutfit.add(from: prepared.poster) else {
            throw AvatarCode.Failure.invalid("Не удалось сохранить образ.")
        }
        var completed = false
        defer {
            if !completed {
                try? FileManager.default.removeItem(at: CustomOutfit.folder.appendingPathComponent(outfit.key, isDirectory: true))
                CustomOutfit.remove(outfit.key)
            }
        }
        let scene = prepared.scene
        outfit.title = scene.name
        if let frames = scene.frames {
            let folder = CustomOutfit.folder.appendingPathComponent(outfit.key, isDirectory: true)
            try prepared.moveAnimation(to: folder)
            outfit.frameCount = frames.count
            outfit.idleCount = frames.count
            outfit.fps = scene.fps
            outfit.generatedSceneFrames = true
            outfit.faceChecked = true
        }
        CustomOutfit.update(outfit)
        completed = true
        showStatus("Образ «\(scene.name)» создан.", warning: scene.nameWarning)
        AvatarEditorWindow.show(outfit) { PetAccessory.select(outfit.key); PetWindowController.reloadOutfit() }
    }

    private func showStatus(_ message: String, warning: String? = nil, failed: Bool = false) {
        status.textColor = failed ? Theme.bad : Theme.textMuted
        let text = warning.map { message + "\n" + $0 } ?? message
        status.stringValue = text
        status.toolTip = text
    }
}

func avatarCodeEditorScroll(_ editor: NSTextView, font: NSFont) -> NSScrollView {
    let scroll = NSScrollView()
    scroll.translatesAutoresizingMaskIntoConstraints = false
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    scroll.borderType = .noBorder
    scroll.backgroundColor = Theme.cardStrong

    editor.setAccessibilityLabel("JSON сцены аватара")
    editor.isRichText = false
    editor.importsGraphics = false
    editor.allowsUndo = true
    editor.isAutomaticQuoteSubstitutionEnabled = false
    editor.isAutomaticDashSubstitutionEnabled = false
    editor.isAutomaticTextReplacementEnabled = false
    editor.font = font
    editor.backgroundColor = Theme.cardStrong
    editor.textColor = Theme.text
    editor.insertionPointColor = Theme.accent
    editor.textContainerInset = NSSize(width: 8, height: 8)
    editor.minSize = .zero
    editor.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
    editor.isVerticallyResizable = true
    editor.isHorizontallyResizable = false
    editor.autoresizingMask = [.width]
    editor.frame = scroll.contentView.bounds
    editor.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
    editor.textContainer?.widthTracksTextView = true
    editor.textContainer?.heightTracksTextView = false
    scroll.documentView = editor
    return scroll
}

private final class AvatarLineNumbers: NSRulerView {
    private let editor: NSTextView
    private var starts: [Int] = []

    init(editor: NSTextView, scroll: NSScrollView) {
        self.editor = editor
        super.init(scrollView: scroll, orientation: .verticalRuler)
        clientView = editor
        ruleThickness = 44
        refresh()
    }

    required init(coder: NSCoder) { fatalError("init(coder:) не используется") }

    func refresh() {
        let text = editor.string as NSString
        starts = [0]
        var end = 0
        while end < text.length {
            end = NSMaxRange(text.lineRange(for: NSRange(location: end, length: 0)))
            if end < text.length { starts.append(end) }
        }
        if editor.string.last?.isNewline == true { starts.append(end) }
        needsDisplay = true
    }

    override func drawHashMarksAndLabels(in rect: NSRect) {
        guard let layout = editor.layoutManager, let container = editor.textContainer else { return }
        Theme.card.setFill()
        rect.fill()
        let origin = editor.textContainerOrigin
        let visible = editor.visibleRect.offsetBy(dx: -origin.x, dy: -origin.y)
        let visibleGlyphs = layout.glyphRange(forBoundingRect: visible, in: container)
        let visibleChars = layout.characterRange(forGlyphRange: visibleGlyphs, actualGlyphRange: nil)
        let font = DesignSystem.Text.code.font
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: Theme.textMuted]
        for (index, start) in starts.enumerated() where start >= visibleChars.location && start <= NSMaxRange(visibleChars) {
            let line = start == (editor.string as NSString).length
                ? layout.extraLineFragmentRect
                : layout.lineFragmentRect(forGlyphAt: layout.glyphIndexForCharacter(at: start), effectiveRange: nil)
            let location = convert(NSPoint(x: 0, y: origin.y + line.minY), from: editor)
            let number = String(index + 1) as NSString
            let size = number.size(withAttributes: attributes)
            let y = isFlipped ? location.y : location.y - size.height
            number.draw(at: NSPoint(x: ruleThickness - size.width - 8, y: y), withAttributes: attributes)
        }
    }
}

private final class AvatarCheckerboard: NSView {
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let size: CGFloat = 12
        let x0 = Int(floor(dirtyRect.minX / size))
        let y0 = Int(floor(dirtyRect.minY / size))
        let x1 = Int(ceil(dirtyRect.maxX / size))
        let y1 = Int(ceil(dirtyRect.maxY / size))
        Theme.card.setFill()
        dirtyRect.fill()
        Theme.veil(0.065).setFill()
        for y in y0..<y1 {
            let first = x0 + ((x0 + y).isMultiple(of: 2) ? 0 : 1)
            for x in stride(from: first, to: x1, by: 2) {
                NSRect(x: CGFloat(x) * size, y: CGFloat(y) * size, width: size, height: size).fill()
            }
        }
    }
}
