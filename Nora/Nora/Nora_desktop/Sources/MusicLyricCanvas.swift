import AppKit
import CoreText
import Accelerate

/// Only a small window around the playhead is typeset. Inactive lines use cached,
/// softened glyphs. No blur filters on a scrolling document or full-window snapshots.
final class MusicLyricCanvas: NSView {
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    var onSeek: ((Double) -> Void)?
    var onKey: ((NSEvent) -> Bool)?
    var onBrowse: ((Bool) -> Void)?
    var fontSize: CGFloat = 32 { didSet { if fontSize != oldValue { invalidateRows() } } }
    var offset = 0.0
    var voiceOverText: String? { lyrics?.lines[safeLyric: index]?.text }
    private(set) var index = -1
    private(set) var lyrics: TimedLyrics?
    private var position = 0.0, duration = 0.0
    private var epoch = 0.0, displacement: CGFloat = 0
    private var origin: CGFloat = 0, browseUntil = 0.0
    private var oldWidth: CGFloat = 0
    private var hover: Int?
    private var tracker: NSTrackingArea?
    private var hitAreas: [(Int, CGRect)] = []
    private var anchor = 0
    private var rows: [Int: Row] = [:]
    private var lineSpacing: CGFloat { max(12, (fontSize * 0.69).rounded()) }
    private var reduce: Bool { Motion.off || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    private var legible: Bool { NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast }
    var renderingCost: Int { rows.count }
    var animated: Bool { epoch > 0 || browseUntil > 0 }
    var visibleRange: [Int] { hitAreas.map(\.0) }

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("Текст песни")
        setAccessibilityHelp("Стрелки выбирают строку. Нажмите Return, чтобы перейти к ней.")
    }
    required init?(coder: NSCoder) { nil }

    private struct Fragment {
        let line: CTLine
        let range: CFRange
        let base: CGFloat
        let width: CGFloat
    }
    private final class Row {
        let height: CGFloat
        let fragments: [Fragment]
        let dots: Bool
        var frosted: [Int: CGImage] = [:]

        init(_ value: String, width: CGFloat, size: CGFloat) {
            dots = value.isEmpty
            var parts: [Fragment] = []
            let font = NSFont.systemFont(ofSize: size, weight: .bold)
            let sample = NSAttributedString(string: String(value.prefix(2048)),
                attributes: [.font: font, .kern: -0.011 * size, .foregroundColor: NSColor.white])
            let setter = CTTypesetterCreateWithAttributedString(sample)
            let advance = ceil(size * 1.215)
            var cursor = 0
            while cursor < sample.length {
                let count = CTTypesetterSuggestLineBreak(setter, cursor, Double(max(44, width)))
                guard count > 0 else { break }
                let range = CFRange(location: cursor, length: count)
                let line = CTTypesetterCreateLine(setter, range)
                let y = CGFloat(parts.count) * advance + ceil(size * 0.94)
                parts.append(Fragment(line: line, range: range, base: y, width: CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))))
                cursor += count
            }
            fragments = parts
            height = dots ? ceil(size * 0.63) : max(advance, CGFloat(parts.count) * advance)
        }

        func paint(_ ctx: CGContext, fill: CGFloat? = nil, alpha: CGFloat = 1) {
            ctx.saveGState()
            defer { ctx.restoreGState() }
            ctx.setAlpha(alpha)
            ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
            for fragment in fragments {
                ctx.saveGState()
                defer { ctx.restoreGState() }
                if let fill {
                    let end = fragment.range.location + fragment.range.length
                    guard fill > CGFloat(fragment.range.location) else { continue }
                    if fill < CGFloat(end) {
                        let head = Int(fill)
                        let x0 = CTLineGetOffsetForStringIndex(fragment.line, head, nil)
                        let x1 = CTLineGetOffsetForStringIndex(fragment.line, head + 1, nil)
                        let x = x0 + (x1 - x0) * (fill - CGFloat(head))
                        let rtl = CTLineGetOffsetForStringIndex(fragment.line, fragment.range.location, nil) > fragment.width / 2
                        ctx.clip(to: CGRect(x: rtl ? x : -3, y: -2, width: rtl ? max(0, fragment.width - x + 3) : x + 3, height: height + 4))
                    }
                }
                ctx.textPosition = CGPoint(x: 0, y: fragment.base)
                CTLineDraw(fragment.line, ctx)
            }
        }

        func soften(_ radius: Int, width: CGFloat) -> CGImage? {
            guard radius > 0, width >= 40, height < 560 else { return nil }
            if let cached = frosted[radius] { return cached }
            let w = min(2240, Int(width.rounded(.up)) + 16)
            let h = Int(height.rounded(.up)) + 16
            let flags = CGImageAlphaInfo.premultipliedLast.rawValue
            guard let src = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w*4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: flags),
                  let dest = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w*4,
                                       space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: flags),
                  let a = src.data, let b = dest.data else { return nil }
            src.translateBy(x: 8, y: CGFloat(h - 8))
            src.scaleBy(x: 1, y: -1)
            paint(src)
            var input = vImage_Buffer(data: a, height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: src.bytesPerRow)
            var target = vImage_Buffer(data: b, height: input.height, width: input.width, rowBytes: dest.bytesPerRow)
            let k = UInt32(1 + 2 * min(radius, 3))
            guard vImageBoxConvolve_ARGB8888(&input, &target, nil, 0, 0, k, k, nil, vImage_Flags(kvImageEdgeExtend)) == kvImageNoError,
                  let image = dest.makeImage() else { return nil }
            frosted[radius] = image
            return image
        }
    }

    private func row(_ i: Int) -> Row {
        if let hit = rows[i] { return hit }
        let text = lyrics?.lines[safeLyric: i]?.text ?? ""
        let item = Row(text, width: bounds.width - 8, size: fontSize)
        rows[i] = item
        return item
    }
    private func invalidateRows() {
        rows.removeAll(keepingCapacity: true)
        epoch = 0
        displacement = 0
        needsDisplay = true
    }
    override func layout() {
        super.layout()
        if oldWidth != bounds.width { oldWidth = bounds.width; invalidateRows() }
    }

    func setLyrics(_ value: TimedLyrics?, duration: Double) {
        lyrics = value
        self.duration = duration.isFinite ? duration : 0
        index = -1
        anchor = 0
        hover = nil
        hitAreas = []
        browseUntil = 0
        invalidateRows()
        setAccessibilityValue("")
    }

    func follow() {
        browseUntil = 0
        reposition(to: max(0, index), moving: true)
        onBrowse?(false)
    }
    func update(position seconds: Double, moving: Bool, now: Double = CACurrentMediaTime()) {
        guard let lyrics, !lyrics.lines.isEmpty, seconds.isFinite else { return }
        let t = max(0, seconds + offset)
        let active = lyrics.activeIndex(at: t) ?? -1
        let changed = index != active
        let jumped = abs(t - position) > 1 || t < position - 0.14
        if changed {
            index = active
            if browseUntil == 0 { setAccessibilityValue(voiceOverText ?? "") }
        }
        let moved = abs(t - position) > 0.001
        position = t
        if browseUntil > 0, browseUntil <= now { follow() }
        if browseUntil == 0, changed || jumped {
            reposition(to: max(0, active), moving: moving && !jumped, now: now)
        }
        if epoch > 0 {
            let progress = min(1, max(0, (now - epoch) / 0.39))
            displacement = origin * CGFloat(pow(1 - progress, 3))
            if progress >= 1 { displacement = 0; epoch = 0 }
            needsDisplay = true
        } else if moved || changed {
            // Fixed surroundings can stay in the backing store while a word fills.
            if let rect = hitAreas.first(where: { $0.0 == index })?.1, !changed {
                setNeedsDisplay(rect.insetBy(dx: 0, dy: -7))
            } else { needsDisplay = true }
        }
    }

    private func reposition(to next: Int, moving: Bool, now: Double = CACurrentMediaTime()) {
        guard let lines = lyrics?.lines, lines.indices.contains(next) else { return }
        let delta = next - anchor
        if moving, !reduce, delta != 0, abs(delta) <= 3 {
            var distance: CGFloat = 0
            for i in min(anchor, next)..<max(anchor, next) { distance += row(i).height + lineSpacing }
            origin = displacement + (delta > 0 ? distance : -distance)
            displacement = origin
            epoch = now
        } else {
            epoch = 0
            displacement = 0
        }
        anchor = next
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let lyrics, lyrics.lines.indices.contains(anchor), bounds.width >= 44, bounds.height > 0,
              let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.clip(to: bounds)
        let focus = min(bounds.height * 0.34, max(0, bounds.height * 0.84 - row(anchor).height))
        var y = focus + displacement
        var i = anchor
        while i > 0, y > -6 { i -= 1; y -= row(i).height + lineSpacing }
        let low = i
        hitAreas.removeAll(keepingCapacity: true)
        let contrast = legible
        while i < lyrics.lines.count, y < bounds.height + 4 {
            let item = row(i)
            let rect = CGRect(x: 0, y: y, width: bounds.width, height: item.height)
            defer { y += item.height + lineSpacing; i += 1 }
            hitAreas.append((i, rect))
            guard rect.insetBy(dx: 0, dy: -8).intersects(dirtyRect) else { continue }
            let chosen = i == index, hot = i == hover || (browseUntil > 0 && i == anchor)
            let d = abs(i - anchor)
            let edge = min(1, min(rect.maxY, bounds.height - rect.minY) / max(30, bounds.height * 0.19))
            let alpha = max(0.02, edge * (hot || chosen ? 1 : (contrast ? 0.88 : max(0.26, 0.59 - CGFloat(d)*0.062))))
            ctx.saveGState()
            defer { ctx.restoreGState() }
            ctx.translateBy(x: 4, y: rect.minY.rounded())
            if item.dots {
                let side = fontSize * 0.32
                for n in 0..<3 {
                    let filled = chosen && (position - lyrics.lines[i].time) * 3 / max(0.1, lyrics.lineEnd(i, fallbackDuration: duration) - lyrics.lines[i].time) >= Double(n)
                    ctx.setFillColor(NSColor.white.withAlphaComponent(alpha * (filled ? 1 : 0.55)).cgColor)
                    ctx.addPath(CGPath(roundedRect: CGRect(x: CGFloat(n) * side * 1.56, y: side * 0.32, width: side, height: side), cornerWidth: side/4, cornerHeight: side/4, transform: nil))
                    ctx.fillPath()
                }
            } else if chosen {
                let line = lyrics.lines[i]
                let amount = line.highlight(at: position, until: lyrics.lineEnd(i, fallbackDuration: duration))
                item.paint(ctx, alpha: contrast ? 1 : 0.52)
                if !contrast { item.paint(ctx, fill: amount) }
            } else if !contrast, !hot, browseUntil == 0, let image = item.soften(min(3, d), width: rect.width) {
                ctx.setAlpha(alpha)
                ctx.translateBy(x: -8, y: item.height + 8)
                ctx.scaleBy(x: 1, y: -1)
                ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            } else {
                item.paint(ctx, alpha: hot ? 1 : alpha)
            }
        }
        if rows.count > i - low + 6 { rows = rows.filter { (low-2...i+2).contains($0.key) } }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracker { removeTrackingArea(tracker) }
        let area = NSTrackingArea(rect: .zero, options: [.inVisibleRect, .mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow], owner: self)
        addTrackingArea(area)
        tracker = area
    }
    override func resetCursorRects() {
        if onSeek != nil { addCursorRect(bounds, cursor: .pointingHand) }
    }
    private func hit(_ event: NSEvent) -> Int? {
        let point = convert(event.locationInWindow, from: nil)
        return hitAreas.first { $0.1.insetBy(dx: 0, dy: -lineSpacing/2).contains(point) }?.0
    }
    override func mouseMoved(with event: NSEvent) {
        let line = hit(event)
        if hover != line { hover = line; needsDisplay = true }
    }
    override func mouseExited(with event: NSEvent) { hover = nil; needsDisplay = true }
    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        if let i = hit(event) { seek(i) }
    }
    private func seek(_ i: Int) {
        guard let value = lyrics?.lines[safeLyric: i] else { return }
        let target = max(0, value.time - offset)
        onSeek?(target)
        browseUntil = 0
        onBrowse?(false)
        update(position: target + 0.0001, moving: false)
    }
    private func browse(_ step: Int) {
        guard let lines = lyrics?.lines, !lines.isEmpty else { return }
        browseUntil = CACurrentMediaTime() + 3.5
        reposition(to: max(0, min(lines.count - 1, anchor + step)), moving: true)
        setAccessibilityValue(lines[anchor].text)
        onBrowse?(true)
    }
    private var wheel: CGFloat = 0
    override func scrollWheel(with event: NSEvent) {
        wheel -= event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 1 : 18)
        if abs(wheel) >= 30 { browse(min(3, max(-3, Int(wheel / 30)))); wheel = 0 }
    }
    override func accessibilityPerformPress() -> Bool { seek(anchor); return true }
    override func keyDown(with event: NSEvent) {
        if onKey?(event) == true { return }
        switch event.keyCode {
        case 125: browse(1)
        case 126: browse(-1)
        case 36, 76: seek(anchor)
        default: super.keyDown(with: event)
        }
    }
}

private extension Array where Element == TimedLyrics.Line {
    subscript(safeLyric index: Int) -> TimedLyrics.Line? { indices.contains(index) ? self[index] : nil }
}
