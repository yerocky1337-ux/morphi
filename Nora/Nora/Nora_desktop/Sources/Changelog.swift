import AppKit

// MARK: - Что нового: заметки к выпускам

/// Заметки «Nora(v X).md» вшиваются в сборку (Resources/Changelog). После обновления Нора
/// один раз показывает плашку по центру экрана — что добавилось и что исправлено;
/// все версии — в «Устройство» → «Что нового».
enum Changelog {

    struct Entry {
        let version: String
        let date: String
        /// Разделы: заголовок («Музыка», «Исправления») и пункты.
        let sections: [(title: String, items: [String])]
    }

    static var currentVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
    }

    /// Все версии, новые сверху. Читаются один раз при запуске: если папку приложения в это время
    /// пересобирают, история не пропадает.
    static func entries() -> [Entry] { cached }

    private static let cached: [Entry] = load()

    private static func load() -> [Entry] {
        guard let folder = Bundle.main.resourceURL?.appendingPathComponent("Changelog"),
              let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return [] }
        return files.compactMap { file -> Entry? in
            let name = file.deletingPathExtension().lastPathComponent
            guard name.hasPrefix("Nora(v "), name.hasSuffix(")"),
                  let text = try? String(contentsOf: file, encoding: .utf8) else { return nil }
            let version = String(name.dropFirst(7).dropLast())
            return parse(text, version: version)
        }.sorted { $0.version.compare($1.version, options: .numeric) == .orderedDescending }
    }

    static func entry(for version: String) -> Entry? {
        entries().first { $0.version == version }
    }

    /// Markdown заметки → разделы и пункты. Продолжение пункта (строка с отступом) склеивается с ним.
    /// Чистая функция — её проверяет самотест.
    static func parse(_ text: String, version: String) -> Entry {
        var date = ""
        var sections: [(title: String, items: [String])] = []
        func clean(_ line: String) -> String {
            line.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "")
                .trimmingCharacters(in: .whitespaces)
        }
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("# ") { continue }
            if line.hasPrefix("Дата:") {
                date = clean(String(line.dropFirst(5))).components(separatedBy: ".").first ?? ""
                continue
            }
            if line.hasPrefix("## ") {
                sections.append((clean(String(line.dropFirst(3))), []))
                continue
            }
            if sections.isEmpty { sections.append(("Изменения", [])) }
            if line.hasPrefix("- ") || line.hasPrefix("* ") {
                sections[sections.count - 1].items.append(clean(String(line.dropFirst(2))))
            } else if raw.hasPrefix(" "), !sections[sections.count - 1].items.isEmpty {
                let last = sections[sections.count - 1].items.count - 1
                sections[sections.count - 1].items[last] += " " + clean(line)
            } else {
                sections[sections.count - 1].items.append(clean(line))
            }
        }
        return Entry(version: version, date: date, sections: sections.filter { !$0.items.isEmpty })
    }

    /// Текст версии с разделами и пунктами — для плашки и истории.
    static func attributed(_ entry: Entry, size: CGFloat = 13) -> NSAttributedString {
        let out = NSMutableAttributedString()
        let bullet = NSMutableParagraphStyle()
        bullet.headIndent = 16
        bullet.firstLineHeadIndent = 0
        bullet.paragraphSpacing = 5
        bullet.tabStops = [NSTextTab(textAlignment: .left, location: 16)]
        for (index, section) in entry.sections.enumerated() {
            let style = NSMutableParagraphStyle()
            style.paragraphSpacing = 4
            style.paragraphSpacingBefore = index == 0 ? 0 : 12
            out.append(NSAttributedString(string: section.title + "\n", attributes: [
                .font: Theme.text(size + 1, .semibold), .foregroundColor: Theme.text, .paragraphStyle: style]))
            for item in section.items {
                out.append(NSAttributedString(string: "•\t" + item + "\n", attributes: [
                    .font: Theme.text(size), .foregroundColor: Theme.textDim, .paragraphStyle: bullet]))
            }
        }
        return out
    }

    // MARK: Плашка после обновления

    private static let seenKey = "nora_whatsnew_seen"
    private static var panel: NSWindow?

    /// Первая версия после обновления — показать, что нового. При первой установке не показываем.
    static func showIfUpdated(hadSavedSection: Bool) {
        let defaults = UserDefaults.standard
        let current = currentVersion
        // До 0.2.0 версию не запоминали: если Норой уже пользовались (есть сохранённый раздел) — это обновление.
        let seen = defaults.string(forKey: seenKey) ?? (hadSavedSection ? "0.1" : nil)
        defaults.set(current, forKey: seenKey)
        guard let seen, seen != current, let entry = entry(for: current) else { return }
        show(entry)
    }

    /// Плашка по центру экрана: версия, разделы и «Отлично».
    static func show(_ entry: Entry) {
        panel?.close()
        let showStyle = entry.version == "0.9.4" && InterfaceLayout.active != .pistachio && !Monitor.isDemo
        let width: CGFloat = showStyle ? 620 : 520
        let window = WhatsNewWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 480),
                                    styleMask: [.borderless], backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.level = .floating
        window.isReleasedWhenClosed = false

        let box = NSView()
        box.wantsLayer = true
        box.layer?.cornerRadius = 22
        box.layer?.backgroundColor = (Theme.customBackground ?? Theme.auroraBottom).cgColor
        box.layer?.borderWidth = 1
        box.layer?.borderColor = Theme.hairline.cgColor

        let icon = makeRoundIcon("sparkles", tint: Theme.accent, size: 44)
        let title = makeLabel("Что нового в \(entry.version)", font: Theme.rounded(24, .bold))
        let date = makeLabel(entry.date.isEmpty ? "Нора обновилась" : "Нора обновилась · \(entry.date)",
                             font: Theme.text(12.5), color: Theme.textMuted)
        let head = NSStackView.vertical(spacing: 4, alignment: .leading)
        head.addArrangedSubview(title)
        head.addArrangedSubview(date)
        let top = NSStackView.horizontal(spacing: 14)
        top.alignment = .centerY
        top.translatesAutoresizingMaskIntoConstraints = false
        top.addArrangedSubview(icon)
        top.addArrangedSubview(head)

        let text = NSTextView()
        text.isEditable = false
        text.isSelectable = true
        text.drawsBackground = false
        text.textContainerInset = NSSize(width: 0, height: 4)
        text.textStorage?.setAttributedString(attributed(entry))
        text.isVerticallyResizable = true
        text.autoresizingMask = [.width]
        let scroll = NSScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = text

        let ok = makePillButton("Отлично", style: .accent, height: 34, target: WhatsNewCloser.shared,
                                action: #selector(WhatsNewCloser.close))
        let all = makePillButton("Все версии", symbol: "clock.arrow.circlepath", height: 34,
                                 target: WhatsNewCloser.shared, action: #selector(WhatsNewCloser.openHistory))
        let buttons = NSStackView.horizontal(spacing: 10)
        buttons.translatesAutoresizingMaskIntoConstraints = false
        buttons.addArrangedSubview(all)
        buttons.addArrangedSubview(NSView())
        if showStyle {
            buttons.addArrangedSubview(makePillButton("Включить «Фисташку»…", height: 44,
                target: WhatsNewCloser.shared, action: #selector(WhatsNewCloser.changeLayout)))
        }
        buttons.addArrangedSubview(ok)

        for view in [top, scroll, buttons] as [NSView] { box.addSubview(view) }
        NSLayoutConstraint.activate([
            top.topAnchor.constraint(equalTo: box.topAnchor, constant: 26),
            top.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 28),
            top.trailingAnchor.constraint(lessThanOrEqualTo: box.trailingAnchor, constant: -28),
            scroll.topAnchor.constraint(equalTo: top.bottomAnchor, constant: 18),
            scroll.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 28),
            scroll.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -20),
            buttons.topAnchor.constraint(equalTo: scroll.bottomAnchor, constant: 16),
            buttons.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 28),
            buttons.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -28),
            buttons.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -22),
            ok.widthAnchor.constraint(greaterThanOrEqualToConstant: 120),
        ])
        window.contentView = box

        // Высота — по тексту, но не выше 70% экрана.
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let textWidth = width - 48 - 16
        text.frame = NSRect(x: 0, y: 0, width: textWidth, height: 10)
        text.minSize = NSSize(width: 0, height: 0)
        text.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        text.textContainer?.widthTracksTextView = true
        text.textContainer?.containerSize = NSSize(width: textWidth, height: CGFloat.greatestFiniteMagnitude)
        let textHeight = ceil(text.textContainer.flatMap { container -> CGFloat? in
            text.layoutManager?.ensureLayout(for: container)
            return text.layoutManager?.usedRect(for: container).height
        } ?? 200) + 16
        text.frame.size.height = textHeight
        let height = min(screen.height * 0.7, textHeight + 190)
        window.setFrame(NSRect(x: screen.midX - width / 2, y: screen.midY - height / 2, width: width, height: height),
                        display: true)
        panel = window
        WhatsNewCloser.shared.window = window

        // Появляется мягко: проявляется и чуть всплывает.
        window.alphaValue = 0
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        box.layer?.setAffineTransform(CGAffineTransform(translationX: 0, y: -12))
        NSAnimationContext.runAnimationGroup { context in
            context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0.1 : 0.32
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1)
            context.allowsImplicitAnimation = true
            window.animator().alphaValue = 1
            box.layer?.setAffineTransform(.identity)
        }
    }
}

extension Notification.Name {
    /// Открыть «Устройство» → «Что нового».
    static let noraShowChangelog = Notification.Name("noraShowChangelog")
}

/// Плашка «Что нового»: принимает клавиатуру (Esc и Enter закрывают).
private final class WhatsNewWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { WhatsNewCloser.shared.close() }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 36 { WhatsNewCloser.shared.close() } else { super.keyDown(with: event) }
    }
}

private final class WhatsNewCloser: NSObject {
    static let shared = WhatsNewCloser()
    weak var window: NSWindow?

    @objc func close() {
        guard let window else { return }
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.18; window.animator().alphaValue = 0 },
                                             completionHandler: { window.orderOut(nil) })
    }

    @MainActor @objc func changeLayout() {
        close()
        Pistachio.offerSwitch()
    }

    @objc func openHistory() {
        close()
        NotificationCenter.default.post(name: .noraShowChangelog, object: nil)
    }
}
