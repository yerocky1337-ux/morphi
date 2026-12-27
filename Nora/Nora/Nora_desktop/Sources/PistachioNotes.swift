import AppKit

final class PistachioNoteRow: PistachioButton {
    private var preview = ""
    var pinned = false
    init(_ title: String, target: AnyObject, action: Selector) {
        super.init(title)
        self.target = target
        self.action = action
        heightAnchor.constraint(equalToConstant: max(80, Pistachio.font(15).pointSize * 4.6)).isActive = true
    }
    required init?(coder: NSCoder) { nil }

    func display(_ note: NoteDocument, selected: Bool) {
        title = note.title
        pinned = note.pinned && note.deleted == nil
        let excerpt = note.text.split(whereSeparator: \.isNewline).dropFirst().first
        preview = excerpt.map { String($0.prefix(130)) } ?? PistachioDate.day(note.deleted ?? note.modified)
        active = selected
        toolTip = title + "\n" + preview
        setAccessibilityLabel(title)
        setAccessibilityValue((selected ? "Выбрана. " : "") + preview)
        needsDisplay = true
    }
    override func draw(_ dirtyRect: NSRect) {
        let w = bounds.width, h = bounds.height
        if active || hovering || isHighlighted {
            Pistachio.fill(bounds.insetBy(dx: 0, dy: 2), radius: 13,
                           color: active ? Pistachio.bubble : Pistachio.ink.withAlphaComponent(0.06))
        } else {
            Pistachio.line.setFill()
            NSRect(x: 12, y: h - 1, width: w - 24, height: 1).fill()
        }
        let line = max(24, Pistachio.font(15).pointSize * 1.5)
        Pistachio.drawText(title, in: NSRect(x: 13, y: h / 2 - line, width: w - 26, height: line),
                           font: Pistachio.font(15, .semibold), ink: Pistachio.ink)
        Pistachio.drawText(preview, in: NSRect(x: 13, y: h / 2 + 1, width: w - 26, height: line),
                           font: Pistachio.font(13), ink: Pistachio.muted)
    }
}

final class PistachioNoteGroup: PistachioCanvas {
    private let title: NSTextField
    private let pinned: Bool
    init(_ text: String, pinned: Bool) {
        self.pinned = pinned
        title = Pistachio.label(text, 13, .semibold, Pistachio.muted)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        mount(title)
        heightAnchor.constraint(equalToConstant: 40).isActive = true
    }
    required init?(coder: NSCoder) { nil }
    override func layout() { super.layout(); title.place(12, 10, bounds.width - 52, 22) }
    override func draw(_ dirtyRect: NSRect) {
        if pinned, let icon = Pistachio.icon("Pin") {
            Pistachio.paint(icon, color: Pistachio.muted, in: NSRect(x: bounds.width - 31, y: 12, width: 16, height: 16))
        }
    }
}

/// Keep the text representation of checklists portable. Only a click on the mark
/// toggles it. The native text system still handles undo, selection and pasted RTFD.
final class PistachioTextView: NSTextView {
    private func markers(in area: NSRect, _ visit: (NSRange, String, NSRect) -> Void) {
        guard let layout = layoutManager, let container = textContainer, !string.isEmpty else { return }
        let origin = textContainerOrigin
        let glyphs = layout.glyphRange(forBoundingRect: area.offsetBy(dx: -origin.x, dy: -origin.y), in: container)
        let range = layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        let value = string as NSString
        guard range.length > 0, NSMaxRange(range) <= value.length else { return }
        var index = value.lineRange(for: NSRange(location: range.location, length: 0)).location
        while index < NSMaxRange(range) {
            let line = value.lineRange(for: NSRange(location: index, length: 0))
            guard line.length > 0 else { break }
            let mark = NSRange(location: index, length: 1)
            let ch = value.substring(with: mark)
            if ch == "☐" || ch == "☑" || ch == "▎" {
                let span = layout.glyphRange(forCharacterRange: mark, actualCharacterRange: nil)
                let rect = layout.boundingRect(forGlyphRange: span, in: container).offsetBy(dx: origin.x, dy: origin.y)
                visit(mark, ch, rect)
            }
            index = NSMaxRange(line)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        markers(in: dirtyRect) { index, ch, rect in
            guard NSIntersectionRange(selectedRange(), index).length == 0 else { return }
            if ch == "▎" {
                Pistachio.paper.setFill()
                rect.fill()
                Pistachio.fill(NSRect(x: rect.minX + 1, y: rect.minY - 1, width: 5, height: rect.height + 2),
                               radius: 2, color: Pistachio.lime)
            } else {
                let d = min(19, max(15, rect.width))
                let box = NSRect(x: rect.minX, y: (rect.midY - d / 2).rounded(), width: d, height: d)
                Pistachio.paper.setFill()
                rect.fill()
                let done = ch == "☑"
                Pistachio.fill(box, radius: 4, color: done ? Pistachio.lime : Pistachio.paper, border: done ? nil : Pistachio.muted)
                if done, let check = Pistachio.icon("Check") {
                    Pistachio.paint(check, color: Pistachio.onLime, in: box.insetBy(dx: 3, dy: 3))
                }
            }
        }
    }
    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if isEditable, event.clickCount == 1, !AppLock.shared.isLocked {
            var replacement: (NSRange, String)?
            markers(in: visibleRect) { span, mark, rect in
                if mark != "▎", rect.insetBy(dx: -4, dy: -3).contains(point) { replacement = (span, mark == "☑" ? "☐" : "☑") }
            }
            if let (range, value) = replacement {
                let attrs = textStorage?.attributes(at: range.location, effectiveRange: nil)
                insertText(NSAttributedString(string: value, attributes: attrs), replacementRange: range)
                return
            }
        }
        super.mouseDown(with: event)
    }
}

final class PistachioNotesPanel: PistachioCanvas {
    private let search: NSSearchField
    private let results: NSScrollView
    private let writing: NSScrollView
    private let stats: NSTextField
    private let empty: NSView
    private let tools: [PistachioButton]
    private var divider: CGFloat { min(324, max(260, (bounds.width * 0.307).rounded())) }
    init(search: NSSearchField, list: NSStackView, writing: NSScrollView, stats: NSTextField,
         empty: NSView, tools: [PistachioButton]) {
        self.search = search
        self.writing = writing
        self.stats = stats
        self.empty = empty
        self.tools = tools
        results = makePanelScroll(list).0
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        stats.font = Pistachio.font(13)
        stats.textColor = Pistachio.muted
        stats.alignment = .right
        stats.maximumNumberOfLines = 1
        stats.lineBreakMode = .byTruncatingTail
        search.font = Pistachio.font(14)
        search.isBordered = false
        search.isBezeled = false
        search.drawsBackground = false
        search.focusRingType = .exterior
        search.textColor = Pistachio.ink
        search.placeholderAttributedString = NSAttributedString(string: "Поиск заметок",
            attributes: [.font: Pistachio.font(14), .foregroundColor: Pistachio.muted])
        mount(search, results, writing, stats)
        for tool in tools { mount(tool) }
        empty.translatesAutoresizingMaskIntoConstraints = false
        addSubview(empty)
        NSLayoutConstraint.activate([
            empty.leadingAnchor.constraint(equalTo: writing.leadingAnchor),
            empty.trailingAnchor.constraint(equalTo: writing.trailingAnchor),
            empty.centerYAnchor.constraint(equalTo: writing.centerYAnchor)
        ])
    }
    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        let w = bounds.width, h = bounds.height
        guard w > 0 else { return }
        search.place(23, 15, divider - 45, 44)
        results.place(12, 68, divider - 24, h - 81)
        let inset = w > 890 ? CGFloat(40) : 26
        let first = divider + inset - 12
        for (i, button) in tools.enumerated() {
            button.place(first + CGFloat(i * 44), 15, 44, 44)
        }
        let offset = first + CGFloat(tools.count * 44) + 10
        stats.place(offset, 27, w - offset - inset, 21)
        writing.place(divider + inset - 5, 71, w - divider - inset * 2 + 10, h - 87)
    }

    override func draw(_ dirtyRect: NSRect) {
        Pistachio.line.setFill()
        NSRect(x: divider, y: 0, width: 1, height: bounds.height).fill()
        NSRect(x: writing.frame.minX + 5, y: 69, width: writing.frame.width - 10, height: 1).fill()
        Pistachio.fill(NSRect(x: 16, y: 19, width: divider - 32, height: 37), radius: 11,
                       color: Pistachio.sidebar)
    }
}
