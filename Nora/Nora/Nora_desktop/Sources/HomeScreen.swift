import AppKit

/// Built lazily for navigation and search. Only a visible, unlocked page may poll.
final class HomeScreen: ScreenView {
    private let notices = NotificationSubscriptions()
    private let mixer = RoomAudioView()
    private var needsConfirmation = Set<String>()
    private let rooms = NSStackView.vertical(spacing: 14, alignment: .leading)
    private let status = makeFlowLabel("", font: Theme.text(13, .medium), color: Theme.textDim, lines: 3)
    private let signal = makeSymbol("house", size: 18)
    private lazy var reload = makeCircleButton("arrow.clockwise", diameter: 44, title: "Обновить состояние",
                                               target: self, action: #selector(retry))
    private var snapshot: HomeSnapshot?
    private var request: Task<Void, Never>?
    private var nextRead = Date.distantPast
    private var columns = 2
    private var tiles: [String: HomeLightTile] = [:]
    private var indicators: [String: HomeRoomIndicator] = [:]
    private var writes: [String: Task<Void, Never>] = [:]

    init() {
        super.init(title: "Умный дом", subtitle: "Свет, звук и состояние комнат", symbol: "house")
        let row = NSStackView.horizontal(spacing: 12)
        row.alignment = .centerY
        signal.widthAnchor.constraint(equalToConstant: 24).isActive = true
        row.addArrangedSubview(signal)
        status.setContentHuggingPriority(.init(1), for: .horizontal)
        status.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        row.addArrangedSubview(status)
        row.addArrangedSubview(reload)
        row.addArrangedSubview(makePillButton("Сервер", symbol: "slider.horizontal.3", height: 44,
                                             target: self, action: #selector(settings)))
        addRow(row)
        addRow(mixer)
        addRow(rooms)
        notices.observe(HomeSetup.changed) { [weak self] in
            self?.reset()
            self?.refresh(Monitor.shared)
        }
        notices.observe(Notification.Name("noraWillLock")) { [weak self] in self?.reset() }
        if Monitor.isDemo { show(Self.demo) } else { reset() }
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil { reset() }
        super.viewWillMove(toWindow: newWindow)
    }

    override func layout() {
        super.layout()
        let count = bounds.width < 630 ? 1 : (bounds.width > 1060 ? 3 : 2)
        if count != columns, bounds.width > 0 {
            columns = count
            arrange()
        }
    }

    private func reset() {
        request?.cancel()
        request = nil
        for task in writes.values { task.cancel() }
        writes.removeAll()
        needsConfirmation.removeAll()
        nextRead = .distantPast
        snapshot = nil
        mixer.isHidden = true
        mixer.clear()
        arrange()
        message("Подключите mini_Nora, чтобы увидеть комнаты и устройства.", connected: false)
        reload.isEnabled = false
    }

    private func message(_ text: String, connected: Bool, error: Bool = false) {
        status.stringValue = text
        status.invalidateIntrinsicContentSize()
        signal.image = NSImage(compatSymbol: error ? "exclamationmark.triangle" : (connected ? "checkmark.circle.fill" : "house"),
                               accessibilityDescription: nil)
        signal.contentTintColor = error ? Theme.warn : (connected ? Theme.good : Theme.textDim)
    }

    @objc private func settings() { HomeSetup.shared.present() }
    @objc private func retry() {
        mixer.refresh(force:true)
        nextRead = .distantPast
        refresh(Monitor.shared)
    }

    override func refresh(_ monitor: Monitor) {
        if Monitor.isDemo {
            if snapshot == nil { show(Self.demo) }
            return
        }
        if snapshot?.snapcast == true, monitor.visibleSection?() == WorkspaceNavigation.home { mixer.refresh() }
        guard request == nil, writes.isEmpty, Date() >= nextRead, !AppLock.shared.isLocked,
              monitor.visibleSection?() == WorkspaceNavigation.home else { return }
        nextRead = .distantFuture
        guard let connection = HomeSetup.shared.current else { return }
        reload.isEnabled = false
        if snapshot == nil { message("Запрашиваю устройства…", connected: false) }
        request = Task { [weak self] in
            do {
                let fresh = try await HomeClient(connection).snapshot()
                guard let self, !Task.isCancelled else { return }
                self.request = nil
                self.reload.isEnabled = true
                self.nextRead = Date().addingTimeInterval(fresh.pollInterval)
                guard !AppLock.shared.isLocked else { return }
                self.needsConfirmation.removeAll()
                self.show(fresh)
            } catch {
                guard let self, !Task.isCancelled else { return }
                self.request = nil
                self.reload.isEnabled = true
                self.nextRead = Date().addingTimeInterval(30)
                HomeSetup.shared.recordResponse(connected: false)
                self.snapshot = nil
                self.mixer.clear()
                self.mixer.isHidden = true
                self.arrange()
                self.message(error.localizedDescription, connected: false, error: true)
            }
        }
    }

    private func show(_ fresh: HomeSnapshot) {
        HomeSetup.shared.recordResponse(connected: fresh.relayReady)
        let old = snapshot
        snapshot = fresh
        mixer.isHidden = fresh.snapcast != true
        if !mixer.isHidden { mixer.refresh() }
        else if old?.snapcast == true { mixer.clear() }
        let empty = fresh.devices.isEmpty && fresh.rooms?.isEmpty != false && fresh.relayReady
        message(Monitor.isDemo ? "Демонстрация · Устройства не подключены" :
                    (empty ? "Комнаты и лампы пока не добавлены. Проверьте настройки сервера." : fresh.description),
                connected: fresh.relayReady && !Monitor.isDemo, error: !fresh.relayReady)
        if old?.devices.map(\.id) != fresh.devices.map(\.id) || old?.devices.map(\.room) != fresh.devices.map(\.room)
            || old?.rooms?.map(\.name) != fresh.rooms?.map(\.name) {
            arrange()
        } else {
            // Presence changes should never recreate an active brightness slider.
            if old?.mqtt != fresh.mqtt || old?.rooms != fresh.rooms {
                for room in fresh.rooms ?? [] {
                    indicators[room.name]?.apply(room, mqtt: fresh.mqtt)
                }
            }
            for item in fresh.devices where writes[item.id] == nil {
                tiles[item.id]?.apply(item, ready: fresh.relayReady && !needsConfirmation.contains(item.id))
            }
        }
    }

    private func arrange() {
        rooms.arrangedSubviews.forEach { $0.removeFromSuperview() }
        tiles.removeAll()
        indicators.removeAll()
        guard let snapshot else { return }
        let groups = Dictionary(grouping: snapshot.devices, by: \.room)
        let declared = snapshot.rooms ?? []
        let names = Set(groups.keys.compactMap { $0 }).union(declared.map(\.name))
        var sections = names.sorted().map(Optional.some)
        if groups[nil] != nil { sections.append(nil) }
        let slots = min(columns, max(2, groups.values.map(\.count).max() ?? 1))
        for name in sections {
            let lights = groups[name] ?? []
            let header = NSStackView.horizontal(spacing: 8)
            let title = makeLabel(name ?? "Без комнаты", font: Theme.text(16, .semibold))
            title.toolTip = name
            title.setContentCompressionResistancePriority(.init(500), for: .horizontal)
            header.addArrangedSubview(title)
            if lights.isEmpty {
                header.addArrangedSubview(makeLabel("Без ламп", font: Theme.text(12), color: Theme.textDim))
            }
            header.addArrangedSubview(NSView())
            if let room = declared.first(where: { $0.name == name }) {
                let indicator = HomeRoomIndicator(header)
                indicator.apply(room, mqtt: snapshot.mqtt)
                indicators[room.name] = indicator
            }
            rooms.addArrangedSubview(header)
            header.widthAnchor.constraint(equalTo: rooms.widthAnchor).isActive = true
            for start in stride(from: 0, to: lights.count, by: slots) {
                let row = NSStackView.horizontal(spacing: 12)
                row.distribution = .fillEqually
                row.alignment = .top
                for index in start..<(start + slots) {
                    guard index < lights.count else { row.addArrangedSubview(NSView()); continue }
                    let light = lights[index]
                    let tile = HomeLightTile(light, ready: snapshot.relayReady && writes[light.id] == nil && !needsConfirmation.contains(light.id))
                    tile.update = { [weak self] on, level in self?.change(light.id, on: on, level: level) }
                    tiles[light.id] = tile
                    row.addArrangedSubview(tile.card)
                }
                rooms.addArrangedSubview(row)
                row.widthAnchor.constraint(equalTo: rooms.widthAnchor).isActive = true
            }
        }
    }

    private func change(_ id: String, on: Bool, level: Int?) {
        guard let snapshot, snapshot.relayReady, writes[id] == nil, !needsConfirmation.contains(id),
              let light = snapshot.devices.first(where: { $0.id == id }), light.writable, light.available,
              !AppLock.shared.isLocked else { return }
        if Monitor.isDemo {
            let changed = HomeLight(id: id, name: light.name, state: on ? "on" : "off",
                                    brightness: level ?? light.brightness, dimmable: light.dimmable,
                                    writable: true, room: light.room)
            show(snapshot.replacing(changed))
            return
        }
        guard let connection = HomeSetup.shared.current else { reset(); return }
        request?.cancel()
        request = nil
        reload.isEnabled = false
        tiles[id]?.busy()
        writes[id] = Task { [weak self] in
            do {
                let api = HomeClient(connection)
                try await api.setLight(id, on: on, brightness: level)
                try await Task.sleep(nanoseconds: 350_000_000)
                let actual = try await api.state(id)
                guard let self, !Task.isCancelled, let latest = self.snapshot else { return }
                self.writes[id] = nil
                self.reload.isEnabled = self.writes.isEmpty
                self.nextRead = Date().addingTimeInterval(3)
                let pending = actual.state != (on ? "on" : "off")
                if pending { self.needsConfirmation.insert(id) }
                self.show(latest.replacing(actual))
                if pending {
                    self.message("Команда принята. Жду подтверждения лампы.", connected: false)
                }
            } catch {
                guard let self, !Task.isCancelled else { return }
                self.writes[id] = nil
                self.reload.isEnabled = self.writes.isEmpty
                self.nextRead = Date().addingTimeInterval(5)
                self.needsConfirmation.insert(id)
                self.tiles[id]?.apply(light, ready: false)
                self.message(error.localizedDescription, connected: false, error: true)
            }
        }
    }

    static let demo = HomeSnapshot(devices: [
        .init(id: "light.sofa", name: "Торшер", state: "on", brightness: 184, dimmable: true, writable: true, room: "Гостиная"),
        .init(id: "light.ceiling", name: "Верхний свет", state: "off", brightness: 90, dimmable: true, writable: true, room: "Гостиная"),
        .init(id: "light.desk", name: "Настольная лампа", state: "on", brightness: 245, dimmable: true, writable: true, room: "Кабинет"),
        .init(id: "light.book", name: "Подсветка полки", state: "unavailable", brightness: nil, dimmable: false, writable: false, room: "Кабинет")
    ], mqtt: "online", rooms: [
        .init(id: "living", name: "Гостиная", pi: "pi-living", speaker: "speaker-living", online: true, listening: true),
        .init(id: "study", name: "Кабинет", pi: "pi-study", speaker: "speaker-study", online: true, listening: false),
        .init(id: "hall", name: "Прихожая", pi: "pi-hall", speaker: "speaker-hall", online: false, listening: false)
    ], snapcast: true)

    static func check() -> Bool {
        guard RoomAudioView.check() else { return false }
        let tile = HomeLightTile(demo.devices[0], ready: true)
        guard tile.power.state == .on, tile.power.isEnabled, tile.slider.isEnabled else { return false }
        tile.apply(demo.devices[3], ready: true)
        guard !tile.power.isEnabled, !tile.slider.isEnabled else { return false }
        tile.apply(demo.devices[1], ready: false)
        guard !tile.power.isEnabled, !tile.slider.isEnabled else { return false }
        let screen = HomeScreen()
        screen.show(demo)
        guard screen.tiles.count == 4, let sofa = screen.tiles["light.sofa"],
              screen.indicators["Гостиная"]?.status.stringValue == "Pi слышит голос",
              screen.indicators["Кабинет"]?.status.stringValue == "Pi в сети",
              screen.indicators["Прихожая"]?.status.stringValue == "Pi не в сети" else { return false }
        screen.show(HomeSnapshot(devices: demo.devices, mqtt: "offline", rooms: demo.rooms))
        guard screen.tiles["light.sofa"] === sofa, !sofa.power.isEnabled,
              screen.indicators["Гостиная"]?.status.stringValue == "Статус Pi неизвестен" else { return false }
        screen.needsConfirmation.insert("light.sofa")
        screen.show(demo)
        guard screen.tiles["light.sofa"]?.power.isEnabled == false else { return false }
        screen.needsConfirmation.removeAll()
        screen.show(demo)
        guard screen.tiles["light.sofa"]?.power.isEnabled == true else { return false }
        screen.show(HomeSnapshot(devices: [], mqtt: "online", rooms: demo.rooms))
        guard screen.tiles.isEmpty, screen.indicators.count == 3, screen.rooms.arrangedSubviews.count == 3 else { return false }
        screen.show(HomeSnapshot(devices: demo.devices, mqtt: "online"))
        return screen.tiles.count == 4 && screen.indicators.isEmpty
    }
}

private final class HomeRoomIndicator {
    let status = makeLabel("", font: Theme.text(13, .medium))
    private let identifier = makeLabel("", font: Theme.text(12), color: Theme.textDim)
    private let icon = makeSymbol("waveform", size: 14)

    init(_ header: NSStackView) {
        identifier.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        icon.widthAnchor.constraint(equalToConstant: 18).isActive = true
        header.addArrangedSubview(identifier)
        header.addArrangedSubview(icon)
        header.addArrangedSubview(status)
    }

    func apply(_ room: HomeRoom, mqtt: String) {
        let info: (text: String, symbol: String, tint: NSColor)
        switch room.presence(mqtt: mqtt) {
        case .unconfigured: info = ("Pi не настроен", "minus.circle", Theme.textDim)
        case .unknown: info = ("Статус Pi неизвестен", "questionmark.circle", Theme.textDim)
        case .offline: info = ("Pi не в сети", "wifi.slash", Theme.warn)
        case .online: info = ("Pi в сети", "checkmark.circle.fill", Theme.good)
        case .heardVoice: info = ("Pi слышит голос", "waveform", Theme.accent)
        }
        identifier.stringValue = room.pi ?? ""
        identifier.isHidden = room.pi == nil
        identifier.toolTip = room.pi
        status.stringValue = info.text
        status.setAccessibilityLabel(room.name + ", " + info.text)
        status.toolTip = [room.pi, room.speaker.map { "Колонка · " + $0 }].compactMap { $0 }.joined(separator: "\n")
        icon.image = NSImage(compatSymbol: info.symbol, accessibilityDescription: nil)
        icon.contentTintColor = info.tint
    }
}

private final class HomeLightTile {
    let card = CardView()
    let power = NSSwitch()
    let slider = NSSlider()
    private let icon = makeSymbol("lightbulb", size: 20)
    private let name = makeLabel("", font: Theme.text(15, .semibold))
    private let state = makeLabel("", font: Theme.text(12), color: Theme.textDim)
    private var displayed: (light: HomeLight, ready: Bool)?
    var update: ((Bool, Int?) -> Void)?

    init(_ light: HomeLight, ready: Bool) {
        let head = NSStackView.horizontal(spacing: 12)
        let text = NSStackView.vertical(spacing: 4, alignment: .leading)
        for label in [name, state] {
            label.lineBreakMode = .byTruncatingTail
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            text.addArrangedSubview(label)
            label.widthAnchor.constraint(lessThanOrEqualTo: text.widthAnchor).isActive = true
        }
        text.setContentHuggingPriority(.init(1), for: .horizontal)
        text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        icon.widthAnchor.constraint(equalToConstant: 26).isActive = true
        head.alignment = .centerY
        head.addArrangedSubview(icon)
        head.addArrangedSubview(text)
        head.addArrangedSubview(power)
        power.target = self
        power.action = #selector(toggle)
        power.setContentHuggingPriority(.required, for: .horizontal)
        slider.minValue = 1
        slider.maxValue = 255
        slider.isContinuous = false
        slider.target = self
        slider.action = #selector(dim)
        for row in [head as NSView, slider] {
            card.content.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: card.content.widthAnchor).isActive = true
        }
        apply(light, ready: ready)
    }

    func apply(_ light: HomeLight, ready: Bool) {
        guard displayed?.light != light || displayed?.ready != ready else { return }
        displayed = (light, ready)
        let on = light.state == "on"
        icon.image = NSImage(compatSymbol: on ? "lightbulb.fill" : "lightbulb", accessibilityDescription: nil)
        icon.contentTintColor = on ? Theme.accent : Theme.textDim
        name.stringValue = light.name
        name.toolTip = light.name
        state.stringValue = light.available ? (on ? "Включено" : "Выключено") : "Нет связи"
        if light.available && !light.writable { state.stringValue += " · Только просмотр" }
        power.state = on ? .on : .off
        power.setAccessibilityLabel(light.name)
        power.isEnabled = light.writable && light.available && ready
        slider.setAccessibilityLabel("Яркость · " + light.name)
        slider.integerValue = max(1, min(255, light.brightness ?? 255))
        slider.isEnabled = light.dimmable && power.isEnabled && on
        slider.alphaValue = light.dimmable ? 1 : 0
        slider.setAccessibilityElement(light.dimmable)
        if on, light.dimmable, let level = light.brightness, (0...255).contains(level) {
            state.stringValue += " · " + String(Int((Double(level) / 2.55).rounded())) + " %"
        }
    }

    func busy() {
        displayed = nil
        power.isEnabled = false
        slider.isEnabled = false
        state.stringValue = "Отправляю…"
    }
    @objc private func toggle() { update?(power.state == .on, nil) }
    @objc private func dim() { update?(true, slider.integerValue) }
}
