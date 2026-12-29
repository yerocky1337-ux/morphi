import AppKit

/// Keyboard, VoiceOver and pointer users all activate the whole artwork or row.
final class MusicCard: NSButton {
    enum Content { case shortcut, album, create, station }
    private var type: Content
    private var fullName: String
    private let name: NSTextField
    private let detail: NSTextField
    private let picture = MusicArtworkTile()
    private var tracker: NSTrackingArea?
    private var hot = false
    private var activate: () -> Void
    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override var intrinsicContentSize: NSSize { .init(width: NSView.noIntrinsicMetric, height: NSView.noIntrinsicMetric) }

    init(_ type: Content, _ name: String, _ detail: String, symbol: String,
         colors: [NSColor], perform: @escaping () -> Void) {
        self.type = type
        self.name = NSTextField(labelWithString: name)
        self.fullName = name
        self.detail = NSTextField(labelWithString: detail)
        self.activate = perform
        super.init(frame: .zero)
        isBordered = false
        title = ""
        setButtonType(.momentaryPushIn)
        target = self
        action = #selector(pressCard)
        picture.colors = colors
        picture.symbol = symbol
        self.name.font = .systemFont(ofSize: 15, weight: .semibold)
        self.name.textColor = MusicStyle.ink
        self.detail.font = .systemFont(ofSize: 12.5)
        self.detail.textColor = MusicStyle.secondary
        for field in [self.name,self.detail] {
            field.lineBreakMode = .byTruncatingTail
            field.setAccessibilityElement(false)
            addSubview(field)
        }
        picture.setAccessibilityElement(false)
        addSubview(picture)
        let tip = [name, detail].filter { !$0.isEmpty }.joined(separator: ", ")
        setAccessibilityLabel(tip)
        toolTip = tip
    }

    required init?(coder: NSCoder) { nil }
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) != nil ? self : nil }
    @objc private func pressCard() { activate() }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracker { removeTrackingArea(tracker) }
        let area = NSTrackingArea(rect:.zero, options:[.inVisibleRect,.activeInKeyWindow,.mouseEnteredAndExited], owner:self)
        tracker = area
        addTrackingArea(area)
    }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
    override func mouseEntered(with event: NSEvent) { hot = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { hot = false; needsDisplay = true }
    func reuse(_ type: Content, title: String, subtitle: String, symbol: String,
               colors: [NSColor], perform: @escaping () -> Void) {
        self.type = type
        activate = perform
        fullName = title
        name.stringValue = title
        detail.stringValue = subtitle
        picture.symbol = symbol
        picture.colors = colors
        picture.image = nil
        picture.tiles.removeAll()
        toolTip = title + ", " + subtitle
        setAccessibilityLabel(toolTip)
        needsLayout = true
        needsDisplay = true
    }
    func artwork(local: String?, links: [String]) { picture.loadArtwork(local:local,links:links) }
    override func layout() {
        super.layout()
        let w = bounds.width, h = bounds.height
        guard w > 0 else { return }
        if type == .shortcut {
            let compact = w < 220
            let label = compact && fullName == "Под настроение" ? "Настроение" : fullName
            if name.stringValue != label { name.stringValue = label }
            name.font = .systemFont(ofSize:compact ? 13 : 15, weight:.semibold)
            let side: CGFloat = min(compact ? 38 : 48, h - 10)
            picture.frame = NSRect(x: 7, y: (h - side) / 2, width: side, height: side)
            let x = picture.frame.maxX + 12
            let only = w < 220 || detail.stringValue.isEmpty
            name.frame = NSRect(x:x, y:h/2 - (only ? 10 : 20), width:max(0,w-x-5), height:21)
            detail.isHidden = only
            detail.frame = NSRect(x:x,y:h/2+2,width:max(0,w-x-5),height:17)
            return
        }
        let size = max(1,min(w - 12, h - 59))
        picture.frame = NSRect(x:6, y:6, width:size, height:size)
        picture.radius = type == .station ? size/2 : 11
        let y = picture.frame.maxY+8
        name.frame = NSRect(x:6,y:y,width:max(0,w-12),height:19)
        detail.frame = NSRect(x:6,y:y+21,width:max(0,w-12),height:17)
    }
    override func draw(_ dirty: NSRect) {
        let opacity: CGFloat = isHighlighted ? 0.13 : hot ? 0.085 : type == .shortcut ? 0.049 : 0
        MusicStyle.ink.withAlphaComponent(opacity).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 10, yRadius: 10).fill()
        if type == .create {
            let frame = picture.frame.insetBy(dx: 1, dy: 1)
            let edge = NSBezierPath(roundedRect:frame,xRadius:10,yRadius:10)
            edge.setLineDash([5,4], count:2, phase:0)
            MusicStyle.accent.withAlphaComponent(0.7).setStroke()
            edge.stroke()
        }
    }
}

/// Wrap, without hiding overflow on small windows or constructing an unbounded grid.
final class MusicShelf: NSView {
    override var isFlipped: Bool { true }
    private let compact: Bool
    private var height: NSLayoutConstraint!
    private var cards: [MusicCard] = []
    private let columns: Int
    init(compact: Bool = false, columns: Int = 6) {
        self.compact = compact
        self.columns = columns
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        height = heightAnchor.constraint(equalToConstant: compact ? 60 : 204)
        height.isActive = true
    }
    required init?(coder: NSCoder) { nil }
    func add(_ card: MusicCard) {
        cards.append(card)
        addSubview(card)
        needsLayout = true
    }
    override func layout() {
        super.layout()
        let w = bounds.width.rounded(.down)
        guard w > 10, !cards.isEmpty else { return }
        let gap: CGFloat = compact ? 9 : 12
        let count = min(columns, max(1, Int((w+gap)/((compact ? 143 : 149)+gap))))
        let cols = compact ? min(cards.count, count) : count
        let width = min(compact ? w : 205, floor((w+gap)/CGFloat(cols))-gap)
        let h: CGFloat = compact ? 60 : width + 47
        let total = CGFloat((cards.count+cols-1)/cols)*(h+gap)-gap
        if height.constant != total { height.constant = total }
        for (i,card) in cards.enumerated() {
            card.frame = NSRect(x: CGFloat(i%cols)*(width+gap), y:CGFloat(i/cols)*(h+gap),width:width,height:h)
        }
    }
}


extension MusicArtworkTile {
    func loadArtwork(local: String?, links: [String]) {
        let picture = self
        artworkRequest = UUID()
        let request = artworkRequest
        if let local {
            MusicArtwork.shared.local(local, directory: Monitor.coversFolder) { [weak picture] image in
                if picture?.artworkRequest == request, let image { picture?.image = NSImage(cgImage: image, size: .zero) }
            }
        } else {
            let count = links.count >= 4 ? 4 : min(1, links.count)
            for (index, link) in links.prefix(count).enumerated() {
                MusicArtwork.shared.remote(link) { [weak picture] image in
                    guard let picture, picture.artworkRequest == request, let image else { return }
                    let ns = NSImage(cgImage:image,size:.zero)
                    if picture.image == nil { picture.image = ns }
                    if count > 1 { picture.tiles[index] = ns; picture.needsDisplay = true }
                }
            }
        }
    }
}

/// A sidebar item needs one height constraint. Lay out its fixed-size thumbnail,
/// title, pin and subtitle together rather than solving nested stack views.
final class MusicLibraryRow: HoverRowView {
    override var isFlipped: Bool { true }
    let title: NSTextField
    private let subtitle: NSTextField
    private let artwork = MusicArtworkTile()
    private let pin = NSImageView()
    private let count: String
    private let source: String
    private let isPinned: Bool

    init(_ list: Monitor.Playlist, count: String, tint: NSColor, branded: Bool) {
        title = NSTextField(labelWithString:list.name)
        subtitle = NSTextField(labelWithString:count)
        self.count = count
        source = list.service?.title ?? "Плейлист"
        isPinned = list.isPinned
        super.init()
        heightAnchor.constraint(equalToConstant:52).isActive = true
        title.font = .systemFont(ofSize:14,weight:.medium)
        title.textColor = MusicStyle.ink
        subtitle.font = .systemFont(ofSize:12)
        subtitle.textColor = MusicStyle.secondary
        pin.isHidden = !list.isPinned
        if list.isPinned {
            pin.image = NSImage(compatSymbol:"pin.fill",accessibilityDescription:nil)
            pin.contentTintColor = MusicStyle.accent
            pin.symbolConfiguration = .init(pointSize:9,weight:.semibold)
        }
        for item in [title,subtitle,pin,artwork] as [NSView] {
            item.setAccessibilityElement(false)
            addSubview(item)
        }
        for text in [title,subtitle] { text.lineBreakMode = .byTruncatingTail }
        artwork.radius = 8
        artwork.symbol = branded ? "heart.fill" : "music.note.list"
        artwork.colors = branded ? [MusicStyle.rose,MusicStyle.rgb(0xCE9EDC)] : [tint.highlighted,tint.shaded]
        artwork.loadArtwork(local:list.artImage,links:branded ? [] : list.coverLinks)
        let description = [list.name,source,count].joined(separator:", ")
        toolTip = description
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(list.isPinned ? description+", закреплён" : description)
    }
    required init?(coder: NSCoder) { nil }
    override var acceptsFirstResponder: Bool { true }
    override func accessibilityPerformPress() -> Bool { onTap?(); return true }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 36 || event.keyCode == 49 { onTap?() } else { super.keyDown(with:event) }
    }
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) != nil ? self : nil }
    override func layout() {
        super.layout()
        let w = bounds.width
        artwork.frame = NSRect(x:7,y:6,width:40,height:40)
        title.frame = NSRect(x:59,y:6,width:max(1,w-65),height:19)
        pin.frame = NSRect(x:59,y:29,width:11,height:12)
        let x: CGFloat = isPinned ? 74 : 59
        let text = w >= 220 ? source+" · "+count : count
        if subtitle.stringValue != text { subtitle.stringValue = text }
        subtitle.frame = NSRect(x:x,y:26,width:max(1,w-x-5),height:18)
    }
}
