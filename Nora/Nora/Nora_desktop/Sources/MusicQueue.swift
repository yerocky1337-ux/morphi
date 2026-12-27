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

        override func loadView() {
            let column = NSStackView.vertical(spacing: NoraUI.Space.medium, alignment: .leading)
            let inset = NoraUI.Space.control
            column.edgeInsets = NSEdgeInsets(top: inset, left: inset, bottom: inset, right: inset)
            let head = NSStackView.horizontal(spacing: NoraUI.Space.small)
            head.alignment = .centerY
            head.addArrangedSubview(makeLabel("Дальше играет", font: DesignSystem.Text.heading.font))
            head.addArrangedSubview(NSView())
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

        private var shown: [String] = []

        private func renderIfChanged() {
            if Monitor.shared.upNext != shown { render() }
        }

        private func render() {
            let monitor = Monitor.shared
            shown = monitor.upNext
            list.arrangedSubviews.forEach { $0.removeFromSuperview() }
            clear.isEnabled = !shown.isEmpty
            guard !shown.isEmpty else {
                let empty = EmptyStateView(symbol: "list.bullet", title: "Очередь пуста",
                                           note: "Добавьте трек из меню плейлиста.")
                list.addArrangedSubview(empty)
                empty.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true
                return
            }
            for (offset, path) in shown.enumerated().prefix(200) {
                let track = monitor.track(at: path)
                let title = track?.displayName ?? URL(fileURLWithPath: path).lastPathComponent
                let play = ClosureButton(symbol: "play.fill", tip: "Включить «\(title)»") { monitor.playFromQueue(offset) }
                let row = ListRowView(title: title, subtitle: track?.artist ?? "", leading: play)
                row.onTap = { monitor.playFromQueue(offset) }
                let up = ClosureButton(symbol: "chevron.up", tip: "Переместить выше") { monitor.moveInQueue(offset, by: -1) }
                up.isEnabled = offset > 0
                let down = ClosureButton(symbol: "chevron.down", tip: "Переместить ниже") { monitor.moveInQueue(offset, by: 1) }
                down.isEnabled = offset < shown.count - 1
                row.trailing.addArrangedSubview(up)
                row.trailing.addArrangedSubview(down)
                row.trailing.addArrangedSubview(ClosureButton(symbol: "xmark", tip: "Убрать «\(title)» из очереди") {
                    monitor.editQueueWithUndo("Трек убран из очереди") { monitor.removeFromQueue(offset) }
                })
                list.addArrangedSubview(row)
                row.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true
            }
        }
    }

    private final class FlippedView: NSView {
        override var isFlipped: Bool { true }
    }
}

/// Маленькая кнопка-значок с замыканием — для строк во всплывающих окнах.
final class ClosureButton: NSButton {
    private var handler: (() -> Void)?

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
