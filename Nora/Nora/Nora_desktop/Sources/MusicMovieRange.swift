import AppKit

/// The usual player slider is also the keyboard playhead. The two trim
/// handles are real sliders so both boundaries can be set with VoiceOver.
final class MusicMovieRange: MusicWaveform {
    private let left = TrimHandle()
    private let right = TrimHandle()
    var edit: ((MusicMovie.Segment,Double) -> Void)?
    private var part = MusicMovie.Segment(from:0,to:1,duration:1)
    private var initial: (x: CGFloat, part: MusicMovie.Segment)?
    override var highlightedRange: ClosedRange<Double> { part.start...part.end }
    private var px: CGFloat { bounds.width/max(1,maxValue) }
    override init(frame: NSRect) {
        super.init(frame:frame)
        minValue = 0
        trackFillColor = MusicStyle.rose
        setAccessibilityLabel("Позиция в отрезке")
        toolTip = "Потяните границы или переместите весь отрезок. Стрелки меняют позицию."
        for item in [left,right] {
            item.target = self
            item.action = #selector(trim(_:))
            item.setAccessibilityLabel(item === left ? "Начало отрезка" : "Конец отрезка")
            item.side = item === left ? -1 : 1
            item.delta = { [weak self,weak item] dx in
                guard let self, let item else { return }
                self.move(item,by:Double(dx)/self.px)
            }
            addSubview(item)
        }
    }
    required init?(coder: NSCoder) { nil }

    func display(_ value: MusicMovie.Segment, position: Double) {
        part = value
        doubleValue = position
        left.minValue = 0
        left.maxValue = max(0,part.end-1)
        left.doubleValue = part.start
        right.minValue = min(maxValue,part.start+1)
        right.maxValue = maxValue
        right.doubleValue = part.end
        setAccessibilityValueDescription(Self.time(position))
        for item in [left,right] {
            item.setAccessibilityValueDescription(Self.time(item.doubleValue))
            item.toolTip = (item === left ? "Начало  " : "Конец  ") + Self.time(item.doubleValue)
        }
        needsDisplay = true
        needsLayout = true
    }

    static func time(_ seconds: Double) -> String {
        let n = Int((seconds*10).rounded())
        return String(format:"%d:%02d,%d",n/600,n/10%60,n%10)
    }

    override func layout() {
        super.layout()
        let x = part.start*px, y = part.end*px
        left.frame = NSRect(x:x-19,y:0,width:24,height:bounds.height)
        right.frame = NSRect(x:y-5,y:0,width:24,height:bounds.height)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, let parent = superview else { return nil }
        let p = convert(point,from:parent)
        if isEnabled, bounds.insetBy(dx:-10,dy:0).contains(p) {
            let a = abs(p.x-part.start*px), b = abs(p.x-part.end*px)
            if min(a,b) < 11 { return a <= b ? left : right }
        }
        return super.hitTest(point)
    }

    override func draw(_ dirty: NSRect) {
        let x = part.start*px, y = part.end*px
        let box = NSRect(x:x,y:2,width:max(1,y-x),height:bounds.height-4)
        let path = NSBezierPath(roundedRect:box,xRadius:6,yRadius:6)
        MusicStyle.rose.withAlphaComponent(0.13).setFill()
        path.fill()
        super.draw(dirty)
        for out in [NSRect(x:0,y:0,width:x,height:bounds.height),
                    NSRect(x:y,y:0,width:max(0,bounds.width-y),height:bounds.height)] {
            MusicStyle.rgb(0x0F0D10).withAlphaComponent(0.56).setFill()
            out.fill()
        }
        MusicStyle.rose.setStroke()
        path.lineWidth = 1.5
        path.stroke()
        NSColor.white.setFill()
        NSRect(x:(doubleValue*px).rounded()-1,y:0,width:2,height:bounds.height).fill()
    }

    private func move(_ handle: TrimHandle, by seconds: Double) {
        guard isEnabled, seconds.isFinite else { return }
        handle.doubleValue = min(handle.maxValue,max(handle.minValue,handle.doubleValue+seconds))
        trim(handle)
    }

    @objc private func trim(_ handle: TrimHandle) {
        guard isEnabled else { return }
        let value = MusicMovie.Segment(from:left.doubleValue,to:right.doubleValue,duration:maxValue)
        edit?(value,handle === left ? value.start : value.end-0.01)
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        window?.makeFirstResponder(self)
        let x = convert(event.locationInWindow,from:nil).x
        let t = value(at:x)
        let next = (part.start...part.end).contains(t) ? part : part.moved(to:t-part.length/2,duration:maxValue)
        initial = (x,next)
        edit?(next,min(next.end-0.01,max(next.start,t)))
    }

    override func mouseDragged(with event: NSEvent) {
        guard let initial, isEnabled, px > 0 else { return }
        let x = convert(event.locationInWindow,from:nil).x
        let next = initial.part.moved(to:initial.part.start+Double((x-initial.x)/px),duration:maxValue)
        let t = initial.part.length == maxValue ? value(at:x) : next.start
        edit?(next,min(next.end-0.01,max(next.start,t)))
    }
    override func mouseUp(with event: NSEvent) { initial = nil }

    override func keyDown(with event: NSEvent) {
        guard isEnabled else { return }
        let step = event.modifierFlags.contains(.option) ? 0.1 : 1.0
        switch event.keyCode {
        case 123,124,125,126:
            let delta = (event.keyCode == 123 || event.keyCode == 125) ? -step : step
            if event.modifierFlags.contains(.shift) {
                let next = part.moved(to:part.start+delta,duration:maxValue)
                edit?(next,next.start)
            } else {
                edit?(part,min(part.end-0.01,max(part.start,doubleValue+delta)))
            }
        case 115: edit?(part,part.start)
        case 119: edit?(part,part.end-0.01)
        default: super.keyDown(with:event)
        }
    }

    private final class TrimHandle: NSSlider {
        var side: CGFloat = -1
        var delta: ((CGFloat) -> Void)?
        private var last: CGFloat?
        override var mouseDownCanMoveWindow: Bool { false }
        override var acceptsFirstResponder: Bool { isEnabled }
        override var alignmentRectInsets: NSEdgeInsets { .init() }
        override func draw(_ dirty: NSRect) {
            (window?.firstResponder === self && window != nil ? MusicStyle.rose : .white).setFill()
            let rect = NSRect(x:side < 0 ? 14 : 1,y:4,width:9,height:bounds.height-8)
            NSBezierPath(roundedRect:rect,xRadius:4,yRadius:4).fill()
        }
        override func resetCursorRects() { addCursorRect(bounds,cursor:.resizeLeftRight) }
        override func mouseDown(with event: NSEvent) {
            guard isEnabled else { return }
            window?.makeFirstResponder(self)
            last = event.locationInWindow.x
        }
        override func mouseDragged(with event: NSEvent) {
            guard let last, isEnabled else { return }
            let x = event.locationInWindow.x
            delta?(x-last)
            self.last = x
        }
        override func mouseUp(with event: NSEvent) { last = nil }
        override func keyDown(with event: NSEvent) {
            guard [123,124,125,126].contains(event.keyCode) else { super.keyDown(with:event); return }
            let amount = event.modifierFlags.contains(.option) ? 0.1 : 1.0
            doubleValue = min(maxValue,max(minValue,doubleValue+([123,125].contains(event.keyCode) ? -amount : amount)))
            sendAction(action,to:target)
        }
    }
}
