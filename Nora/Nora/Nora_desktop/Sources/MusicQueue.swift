import AppKit

// MARK: - Очередь воспроизведения

/// Всплывающая очередь «Дальше играет»: включить трек сразу, переставить, убрать, очистить.
enum QueuePopover {
    private static var current: NSPopover?

    static func show(relativeTo view: NSView) {
        current?.close()
        let controller = QueueController()
        let popover = NSPopover()
        popover.behavior = .transient
        popover.appearance = NSAppearance(named: Theme.isLight ? .aqua : .darkAqua)
        popover.contentViewController = controller
        popover.show(relativeTo: view.bounds, of: view, preferredEdge: .maxY)
        current = popover
    }

    private final class QueueController: NSViewController {
        private let list = NSStackView.vertical(spacing: NoraUI.Space.half, alignment: .leading)
        private let contentWidth = NoraUI.Space.page * 13
        private lazy var clear = ClosureButton(symbol: "trash", tip: "Очистить очередь") {
            let monitor = Monitor.shared
            monitor.editQueueWithUndo("Очередь очищена") { monitor.clearUpNext() }
        }

        private let viewport = MusicViewport(pitch: 64)
        private func historyMenu(_ source: NSView) {
            let monitor = Monitor.shared
            let menu = NSMenu()
            for path in monitor.recentMusic {
                let item = NSMenuItem(title: monitor.track(at:path)?.displayName ?? URL(fileURLWithPath:path).lastPathComponent,
                                      action:#selector(queueRecent(_:)),keyEquivalent:"")
                item.target = self
                item.representedObject = path
                menu.addItem(item)
            }
            if menu.items.isEmpty { menu.addItem(withTitle:"История сеанса пуста",action:nil,keyEquivalent:"") }
            menu.popUp(positioning:nil,at:.zero,in:source)
        }

        @objc private func queueRecent(_ item: NSMenuItem) {
            if let path = item.representedObject as? String { Monitor.shared.toast(Monitor.shared.playNext(path)) }
        }

        private func add(_ track: Monitor.PlaylistTrack) {
            let monitor = Monitor.shared
            let choices = monitor.playlists.filter { !$0.isImported }
            guard !choices.isEmpty else { monitor.toast("Сначала создайте плейлист."); return }
            let alert = NSAlert()
            alert.messageText = "Добавить в плейлист"
            let picker = NSPopUpButton(frame:NSRect(x:0,y:0,width:260,height:26))
            for list in choices { picker.menu?.addItem(withTitle:list.name,action:nil,keyEquivalent:"") }
            picker.selectItem(at:0)
            alert.accessoryView = picker
            alert.addButton(withTitle:"Добавить")
            alert.addButton(withTitle:"Отмена")
            guard alert.runModal() == .alertFirstButtonReturn, !AppLock.shared.isLocked,
                  choices.indices.contains(picker.indexOfSelectedItem),
                  let i = monitor.playlists.firstIndex(where:{ $0.id == choices[picker.indexOfSelectedItem].id }) else { return }
            monitor.toast(monitor.copyTrackToPlaylist(track,at:i))
        }

        override func loadView() {
            let column = NSStackView.vertical(spacing: NoraUI.Space.medium, alignment: .leading)
            let inset = NoraUI.Space.control
            column.edgeInsets = NSEdgeInsets(top: inset, left: inset, bottom: inset, right: inset)
            let head = NSStackView.horizontal(spacing: NoraUI.Space.small)
            head.alignment = .centerY
            head.addArrangedSubview(makeLabel("Дальше играет", font: DesignSystem.Text.heading.font))
            head.addArrangedSubview(NSView())
            head.addArrangedSubview(ClosureButton(symbol:"clock",tip:"История сеанса · играть следующим") { [weak self] in
                guard let self else { return }
                self.historyMenu(self.clear)
            })
            head.addArrangedSubview(ClosureButton(symbol:"shuffle",tip:"Перемешать оставшиеся") { Monitor.shared.shuffleUpcoming() })
            head.addArrangedSubview(ClosureButton(symbol:"repeat",tip:"Сменить режим повтора") { Monitor.shared.toast(Monitor.shared.cycleRepeat()) })
            head.addArrangedSubview(clear)
            column.addArrangedSubview(head)
            head.widthAnchor.constraint(equalToConstant: contentWidth).isActive = true

            let document = FlippedView()
            document.translatesAutoresizingMaskIntoConstraints = false
            list.translatesAutoresizingMaskIntoConstraints = false
            document.addSubview(list)
            list.pin(to: document)
            let scroll = NSScrollView()
            scroll.translatesAutoresizingMaskIntoConstraints = false
            scroll.drawsBackground = false
            scroll.hasVerticalScroller = true
            scroll.documentView = document
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor).isActive = true
            NSLayoutConstraint.activate([scroll.widthAnchor.constraint(equalToConstant: contentWidth),
                                         scroll.heightAnchor.constraint(equalToConstant: NoraUI.Space.page * 10)])
            column.addArrangedSubview(scroll)
            column.addArrangedSubview(makeNote("Правый щелчок по треку в плейлисте → «Играть следующим» или «В очередь»."))
            view = column
            render()
            Monitor.shared.subscribe { [weak self] _ in self?.renderIfChanged() }
        }

        private var lookup = [String:Monitor.PlaylistTrack]()
        private var shown: [String] = []
        private var revision: UInt64 = .max

        private func renderIfChanged() {
            if revision != Monitor.shared.playlistRevision || Monitor.shared.upNext != shown { render() }
        }

        private func render() {
            let monitor = Monitor.shared
            if revision != monitor.playlistRevision {
                lookup.removeAll(keepingCapacity:true)
                for list in monitor.playlists {
                    for track in list.tracks where lookup[track.path] == nil { lookup[track.path] = track }
                }
            }
            revision = monitor.playlistRevision
            shown = monitor.upNext
            if shown.isEmpty || viewport.superview == nil { list.arrangedSubviews.forEach { $0.removeFromSuperview() } }
            clear.isEnabled = !shown.isEmpty
            guard !shown.isEmpty else {
                let empty = EmptyStateView(symbol: "list.bullet", title: "Очередь пуста",
                                           note: "Добавьте трек из меню плейлиста.")
                list.addArrangedSubview(empty)
                empty.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true
                return
            }
            if viewport.superview == nil { list.addArrangedSubview(viewport); viewport.fit(list) }
            let lookup = self.lookup
            let paths = shown
            viewport.update(paths.count,key:{ i in
                let track = lookup[paths[i]]
                return [paths[i],String(i == paths.count-1),track?.displayName ?? "",track?.artist ?? "",track?.album ?? ""]
            }, bind: { [weak self] view, offset in
                guard let cell = view as? QueueCell else { return }
                let path = paths[offset], track = lookup[path]
                let title = track?.displayName ?? URL(fileURLWithPath:path).lastPathComponent
                cell.row.titleLabel.stringValue = title
                cell.row.setSubtitle(track?.artist ?? "")
                cell.play.handler = { monitor.playFromQueue(offset) }
                cell.row.onTap = cell.play.handler
                cell.up.isEnabled = offset > 0
                cell.down.isEnabled = offset < paths.count - 1
                cell.next.isEnabled = offset > 0
                cell.up.handler = { monitor.moveInQueue(offset, by:-1) }
                cell.down.handler = { monitor.moveInQueue(offset, by:1) }
                cell.next.handler = { monitor.moveInQueue(offset, by:-offset) }
                cell.remove.handler = {
                    monitor.editQueueWithUndo("Трек убран из очереди") { monitor.removeFromQueue(offset) }
                }
                for button in [cell.artist,cell.album,cell.add] { button.isEnabled = track != nil }
                cell.artist.handler = { if let track { MusicPage.show(track) } }
                cell.album.handler = { if let track { MusicPage.show(track,album:true) } }
                cell.add.handler = { [weak self] in if let track { self?.add(track) } }
                cell.play.setAccessibilityLabel("Включить «\(title)»")
                cell.remove.setAccessibilityLabel("Убрать «\(title)»")
            }) { _ in QueueCell() }
        }

        private final class QueueCell: NSView {
            let play = ClosureButton(symbol:"play.fill",tip:"Слушать") {}
            let artist = ClosureButton(symbol:"person.crop.circle",tip:"Исполнитель") {}
            let album = ClosureButton(symbol:"opticaldisc",tip:"Альбом") {}
            let add = ClosureButton(symbol:"plus",tip:"В плейлист") {}
            let next = ClosureButton(symbol:"text.insert",tip:"Играть следующим") {}
            let up = ClosureButton(symbol:"chevron.up",tip:"Выше") {}
            let down = ClosureButton(symbol:"chevron.down",tip:"Ниже") {}
            let remove = ClosureButton(symbol:"xmark",tip:"Убрать из очереди") {}
            lazy var row = ListRowView(title:"",leading:play)
            init() {
                super.init(frame:.zero)
                addSubview(row)
                row.pin(to:self)
                for button in [artist,album,add,next,up,down,remove] { row.trailing.addArrangedSubview(button) }
            }
            required init?(coder:NSCoder) { nil }
        }
    }

    private final class FlippedView: NSView {
        override var isFlipped: Bool { true }
    }
}

/// Маленькая кнопка-значок с замыканием — для строк во всплывающих окнах.
final class ClosureButton: NSButton {
    fileprivate var handler: (() -> Void)?

    convenience init(symbol: String, tip: String, handler: @escaping () -> Void) {
        self.init(frame: .zero)
        image = NSImage(compatSymbol: symbol, accessibilityDescription: tip)
        symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        imagePosition = .imageOnly
        isBordered = false
        contentTintColor = Theme.textDim
        toolTip = tip
        setAccessibilityLabel(tip)
        self.handler = handler
        target = self
        action = #selector(fire)
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: 22).isActive = true
        heightAnchor.constraint(equalToConstant: 22).isActive = true
    }

    @objc private func fire() { handler?() }
}

// MARK: - Таймер сна

enum SleepTimerMenu {
    /// Меню таймера сна под кнопкой: через 15–90 минут, после трека или выключить.
    static func show(under view: NSView) {
        let menu = NSMenu()
        let monitor = Monitor.shared
        if let left = monitor.sleepTimerLeft {
            let info = NSMenuItem(title: "Музыка уснёт: \(left)", action: nil, keyEquivalent: "")
            info.isEnabled = false
            menu.addItem(info)
            menu.addItem(.separator())
        }
        for minutes in [15, 30, 45, 60, 90] {
            menu.addItem(item("Через \(minutes) мин") { monitor.setSleepTimer(minutes: minutes) })
        }
        menu.addItem(item("Когда закончится трек") { monitor.setSleepTimer(minutes: 0) })
        if monitor.sleepTimerActive {
            menu.addItem(.separator())
            menu.addItem(item("Выключить таймер") { monitor.setSleepTimer(minutes: nil) })
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: view.bounds.height + 4), in: view)
    }

    private static var handlers: [MenuHandler] = []

    private static func item(_ title: String, _ action: @escaping () -> Void) -> NSMenuItem {
        let handler = MenuHandler(action)
        handlers.append(handler)
        if handlers.count > 40 { handlers.removeFirst(handlers.count - 40) }
        let item = NSMenuItem(title: title, action: #selector(MenuHandler.fire), keyEquivalent: "")
        item.target = handler
        return item
    }

    private final class MenuHandler: NSObject {
        let action: () -> Void
        init(_ action: @escaping () -> Void) { self.action = action }
        @objc func fire() { action() }
    }
}

/// Keep a bounded set of rows, including recently visible neighbours.
final class MusicViewport: NSView {
    override var isFlipped: Bool { true }
    private var count = 0
    private let pitch: CGFloat
    private let grid:Bool
    private var key: (Int) -> [String] = { _ in [] }
    private var make: (Int) -> NSView = { _ in NSView() }
    private var bind: ((NSView,Int)->Void)?
    private var dirty = true
    private var lastRange = 0..<0
    private var observingScroll = false
    private var first:CGFloat = 0
    private var end:CGFloat = 0
    private var lastWidth: CGFloat = 0
    private var cache = [Int:([String],NSView)]()
    private lazy var extent = heightAnchor.constraint(equalToConstant:0)
    private weak var clip: NSClipView?
    init(pitch: CGFloat, grid:Bool = false) {
        self.grid = grid
        self.pitch = pitch
        super.init(frame:.zero)
        translatesAutoresizingMaskIntoConstraints = false
        extent.isActive = true
    }
    required init?(coder:NSCoder) { nil }
    func fit(_ stack:NSStackView) {
        widthAnchor.constraint(equalTo:stack.widthAnchor).isActive = true
    }
    func update(_ count:Int,key:@escaping (Int)->[String],bind: ((NSView,Int)->Void)? = nil, make:@escaping (Int)->NSView) {
        self.bind = bind
        dirty = true
        self.count = count
        self.key = key
        self.make = make
        if !grid || extent.constant == 0 { extent.constant = CGFloat(count)*pitch }
        needsLayout = true
    }
    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        NotificationCenter.default.removeObserver(self,name:NSView.boundsDidChangeNotification,object:clip)
        clip = nil
        observingScroll = false
    }
    @objc private func moved() {
        guard !needsLayout, !dirty, let clip else { return }
        let rect = clip.bounds
        // The extra row on either side absorbs small scrolls.
        if (rect.minY < first && lastRange.lowerBound > 0) || (rect.maxY > end && lastRange.upperBound < count) {
            needsLayout = true
        }
    }
    override func layout() {
        super.layout()
        guard let box = enclosingScrollView?.contentView, bounds.width > 0 else { return }
        let rect = convert(box.bounds,from:box)
        let columns = grid ? min(6,max(1,Int(bounds.width/161))) : 1
        let width = grid ? min(217,floor(bounds.width/CGFloat(columns))) : bounds.width
        let step = grid ? width + 47 : pitch
        let lines = (count+columns-1)/columns
        if grid && extent.constant != CGFloat(lines)*step { extent.constant = CGFloat(lines)*step }
        let visible = MusicImportPlan.visible(lines,top:rect.minY,bottom:rect.maxY,pitch:step)
        let range = min(count,visible.lowerBound*columns)..<min(count,visible.upperBound*columns)
        // Fully materialized lists need no scroll notifications.
        let observe = range.count < count
        if clip !== box || observe != observingScroll {
            if observingScroll { NotificationCenter.default.removeObserver(self,name:NSView.boundsDidChangeNotification,object:clip) }
            clip = box
            observingScroll = observe
            if observe {
                box.postsBoundsChangedNotifications = true
                NotificationCenter.default.addObserver(self,selector:#selector(moved),name:NSView.boundsDidChangeNotification,object:box)
            }
        }
        // Cache in clip coordinates so bounds notifications only compare offsets.
        let origin = box.bounds.minY - rect.minY
        first = origin + CGFloat(visible.lowerBound)*step
        end = origin + CGFloat(visible.upperBound)*step
        let changed = dirty
        guard changed || range != lastRange || lastWidth != bounds.width else { return }
        dirty = false
        lastRange = range
        lastWidth = bounds.width
        var spare = [NSView]()
        for (i,pair) in cache where !range.contains(i) {
            if bind != nil {
                spare.append(pair.1)
                cache[i] = nil
            } else if i >= count || i < range.lowerBound-8 || i >= range.upperBound+8 {
                pair.1.removeFromSuperview()
                cache[i] = nil
            } else { pair.1.isHidden = true }
        }
        defer { spare.forEach { $0.removeFromSuperview() } }
        for i in range {
            if changed || cache[i] == nil {
                let id = key(i)
                if cache[i]?.0 != id {
                    if let bind {
                        let view = cache[i]?.1 ?? spare.popLast() ?? make(i)
                        bind(view,i)
                        cache[i] = (id,view)
                    } else {
                        cache[i]?.1.removeFromSuperview()
                        cache[i] = (id,make(i))
                    }
                }
            }
            guard let row = cache[i]?.1 else { continue }
            if row.isHidden { row.isHidden = false }
            if row.superview == nil { row.translatesAutoresizingMaskIntoConstraints = true; addSubview(row) }
            let frame = NSRect(x:CGFloat(i%columns)*width,y:CGFloat(i/columns)*step,width:max(1,width-(grid ? 12 : 0)),height:step-(grid ? 12 : 4))
            if row.frame != frame { row.frame = frame }
        }
    }
}
