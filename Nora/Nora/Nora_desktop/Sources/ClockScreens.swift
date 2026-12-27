import AppKit

// MARK: - Таймеры

/// «Таймеры» как пульт: слева быстрый старт и своя длительность,
/// справа таблица таймеров — остаток моноширинными цифрами, шкала
/// и действия строками. Прежние кольца и плитки со значками убраны.
final class TimersScreen: ScreenView {

    private static let presets = [1, 5, 10, 25, 45, 60]

    /// Служебно: NORA_SNAPSHOT_DEMO=1 — показать примеры, не трогая настоящий список.
    private static let demo: [Monitor.TimerItem] = [
        Monitor.TimerItem(id: "demo-1", title: "Чай", total: 420, remaining: 283, running: true),
        Monitor.TimerItem(id: "demo-2", title: "До встречи", total: 1500, remaining: 1500, running: false),
        Monitor.TimerItem(id: "demo-3", title: "Печь", total: 2400, remaining: 0, running: false, fired: true),
    ]

    private let nameField = NSTextField()
    private let picker = DurationPicker(minutes: 10)
    private let countLabel = makeLabel("", font: Instrument.digits(12), color: Instrument.inkFaint, align: .right)
    private let list = NSStackView.vertical(spacing: 0, alignment: .leading)
    private let emptyState = NSStackView.vertical(spacing: 10, alignment: .leading)
    private var ticks: [(meter: InstrumentMeter, time: NSTextField, state: NSTextField)] = []
    private var signature = ""
    private let preview: [Monitor.TimerItem]?

    init() {
        preview = ProcessInfo.processInfo.environment["NORA_SNAPSHOT_DEMO"] != nil ? Self.demo : nil
        super.init(title: "Таймеры", subtitle: "Обратный отсчёт, пока Нора открыта",
                   symbol: "timer", useScaffold: true)
        configureScaffoldAction(title: "Новый таймер", symbol: "plus") { [weak self] in
            guard let self else { return }
            self.window?.makeFirstResponder(self.nameField)
        }
        useInstrumentHeader()

        let side = buildSide()
        let main = buildMain()
        main.heightAnchor.constraint(greaterThanOrEqualToConstant: 460).isActive = true
        fillsWindowHeight = true
        addColumns(left: side, leftWidth: 286, right: main)
        render(Monitor.shared)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    private var items: [Monitor.TimerItem] { preview ?? Monitor.shared.timers }

    // MARK: Сборка

    private func buildSide() -> NSView {
        let plate = Instrument.plateView()
        let column = NSStackView.vertical(spacing: 10, alignment: .leading)
        plate.addSubview(column)
        column.pin(to: plate, insets: NSEdgeInsets(top: 20, left: 16, bottom: 20, right: 16))

        let head = Instrument.sectionHeader("быстрый старт")
        column.addArrangedSubview(head)
        head.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true

        var pair: NSStackView?
        for (index, value) in Self.presets.enumerated() {
            if index % 2 == 0 {
                let row = NSStackView.horizontal(spacing: 8)
                row.distribution = .fillEqually
                column.addArrangedSubview(row)
                row.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
                pair = row
            }
            let box = Instrument.plateView(fill: Instrument.well)
            let tile = InstrumentRow(inset: NSEdgeInsets(top: 9, left: 12, bottom: 9, right: 10))
            tile.content.spacing = 6
            tile.content.addArrangedSubview(makeLabel("\(value)", font: Instrument.digits(21, .medium)))
            tile.content.addArrangedSubview(Instrument.capsLabel("мин", color: Instrument.inkFaint, size: 9))
            let flex = NSView()
            flex.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
            tile.content.addArrangedSubview(flex)
            tile.content.addArrangedSubview(makeSymbol("play.fill", size: 12, color: Theme.accent))
            tile.toolTip = "Запустить таймер на \(value) мин"
            tile.onTap = { [weak self] in
                Motion.press(tile)
                Monitor.shared.addTimer(title: "\(value) мин", seconds: Double(value) * 60)
                self?.render(Monitor.shared)
            }
            box.addSubview(tile)
            tile.pin(to: box)
            pair?.addArrangedSubview(box)
        }

        column.setCustomSpacing(16, after: column.arrangedSubviews.last!)

        let ownHead = Instrument.sectionHeader("свой таймер")
        column.addArrangedSubview(ownHead)
        ownHead.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true

        let well = Instrument.plateView(fill: Instrument.well)
        nameField.translatesAutoresizingMaskIntoConstraints = false
        nameField.placeholderString = "название, например: чайник"
        nameField.font = Theme.text(13)
        nameField.textColor = Instrument.ink
        nameField.isBordered = false
        nameField.drawsBackground = false
        nameField.focusRingType = .none
        nameField.target = self
        nameField.action = #selector(startOwnTimer)
        well.addSubview(nameField)
        nameField.pin(to: well, insets: NSEdgeInsets(top: 7, left: 10, bottom: 7, right: 10))
        column.addArrangedSubview(well)
        well.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true

        picker.setContentHuggingPriority(.defaultLow, for: .horizontal)
        column.addArrangedSubview(picker)
        picker.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true

        let start = InstrumentButton("Запустить", key: true, height: 32)
        start.onTap = { [weak self] in self?.startOwnTimer() }
        column.addArrangedSubview(start)
        start.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true

        let tone = RingtonePicker(kind: .timer)
        column.addArrangedSubview(tone)
        tone.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true

        let flex = NSView()
        flex.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .vertical)
        column.addArrangedSubview(flex)
        return plate
    }

    private func buildMain() -> NSView {
        let plate = Instrument.plateView()
        let column = NSStackView.vertical(spacing: 0, alignment: .leading)
        let (scroll, _) = makePanelScroll(column, insets: NSEdgeInsets(top: 22, left: 24, bottom: 24, right: 24))
        plate.addSubview(scroll)
        scroll.pin(to: plate)

        let head = NSStackView.horizontal(spacing: 10)
        head.alignment = .centerY
        head.addArrangedSubview(Instrument.capsLabel("идут сейчас"))
        let line = NSView()
        line.wantsLayer = true
        line.layer?.backgroundColor = Instrument.ruleSoft.cgColor
        line.translatesAutoresizingMaskIntoConstraints = false
        line.heightAnchor.constraint(equalToConstant: 1).isActive = true
        line.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        line.setContentCompressionResistancePriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        head.addArrangedSubview(line)
        head.addArrangedSubview(countLabel)
        column.addArrangedSubview(head)
        head.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        column.setCustomSpacing(8, after: head)

        let strong = Instrument.ruleView(color: Instrument.ruleStrong)
        column.addArrangedSubview(strong)
        strong.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        column.setCustomSpacing(2, after: strong)

        emptyState.edgeInsets = NSEdgeInsets(top: 28, left: 8, bottom: 28, right: 8)
        emptyState.addArrangedSubview(makeSymbol("timer", size: 30, weight: .regular, color: Theme.accent))
        emptyState.addArrangedSubview(makeLabel("Запустите первый таймер", font: Theme.text(19, .semibold), color: Theme.text))
        emptyState.addArrangedSubview(makeLabel("Запустите таймер слева или голосом: «Нора, таймер на 10 минут».",
                                                font: Theme.text(13), color: Instrument.inkFaint))
        for case let label as NSTextField in emptyState.arrangedSubviews {
            label.lineBreakMode = .byWordWrapping
            label.maximumNumberOfLines = 3
            label.widthAnchor.constraint(equalTo: emptyState.widthAnchor, constant: -16).isActive = true
        }
        column.addArrangedSubview(emptyState)
        emptyState.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true

        column.addArrangedSubview(list)
        list.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        let tail = NSView()
        tail.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .vertical)
        column.addArrangedSubview(tail)
        return plate
    }

    // MARK: Отрисовка

    override func refresh(_ monitor: Monitor) {
        super.refresh(monitor)
        let fresh = signatureText(items)
        if fresh != signature { render(monitor) } else { updateTicks() }
    }

    private func signatureText(_ timers: [Monitor.TimerItem]) -> String {
        "\(timers.count)|" + timers.map { "\($0.id)|\($0.running)|\($0.fired)" }.joined()
    }

    private func render(_ monitor: Monitor) {
        let timers = items
        signature = signatureText(timers)
        list.arrangedSubviews.forEach { $0.removeFromSuperview() }
        ticks.removeAll()
        emptyState.isHidden = !timers.isEmpty

        let running = timers.filter { $0.running && !$0.fired }.count
        let fired = timers.filter { $0.fired }.count
        var notes: [String] = []
        if !timers.isEmpty {
            notes.append("идут \(running)")
            if fired > 0 { notes.append("вышло \(fired)") }
            if timers.count - running - fired > 0 { notes.append("на паузе \(timers.count - running - fired)") }
        }
        countLabel.stringValue = notes.isEmpty ? "пусто" : notes.joined(separator: " · ")

        for (index, item) in timers.enumerated() {
            let accent = item.fired ? Instrument.amber : (item.running ? Instrument.ink : Instrument.inkFaint)
            let row = InstrumentRow(inset: NSEdgeInsets(top: 16, left: 10, bottom: 16, right: 10))
            row.content.spacing = 14

            let time = makeLabel(Monitor.clock(item.remaining), font: Instrument.digits(28, .medium),
                                 color: accent, align: .right)
            time.widthAnchor.constraint(equalToConstant: 104).isActive = true

            let title = makeLabel(item.title, font: Theme.text(14, .medium),
                                  color: item.fired ? Instrument.amber : Instrument.ink)
            title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            let state = makeLabel("", font: Theme.text(12), color: Instrument.inkFaint)
            state.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            let text = NSStackView.vertical(spacing: 4, alignment: .leading)
            text.addArrangedSubview(title)
            text.addArrangedSubview(state)
            text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

            let meter = InstrumentMeter()
            meter.tint = item.fired ? Instrument.amber : (item.running ? Instrument.amber : Instrument.inkFaint)
            text.addArrangedSubview(meter)
            meter.widthAnchor.constraint(equalTo: text.widthAnchor).isActive = true
            text.setCustomSpacing(8, after: state)
            meter.set(item.total > 0 ? item.remaining / item.total : 0, animated: false)

            let action = InstrumentLink(item.fired ? "ЗАНОВО" : (item.running ? "ПАУЗА" : "ДАЛЬШЕ"),
                                        font: Theme.text(11, .medium),
                                        color: item.fired || item.running ? Instrument.amber : Instrument.inkDim,
                                        alignment: .right)
            action.onTap = { [weak self] in
                guard self?.preview == nil else { return }
                Motion.press(action)
                Monitor.shared.toggleTimer(index)
                self?.render(Monitor.shared)
            }
            let reset = InstrumentLink("СБРОС", font: Theme.text(11, .medium),
                                       color: Instrument.inkFaint, alignment: .right)
            reset.onTap = { [weak self] in
                guard self?.preview == nil else { return }
                Motion.press(reset)
                Monitor.shared.resetTimer(index)
                self?.render(Monitor.shared)
            }
            let remove = InstrumentLink("×", font: Theme.text(14), color: Instrument.inkFaint, alignment: .right)
            remove.onTap = { [weak self] in
                guard self?.preview == nil else { return }
                Monitor.shared.removeTimer(index)
                self?.render(Monitor.shared)
            }

            for view in [time, text, action, reset, remove] as [NSView] {
                row.content.addArrangedSubview(view)
            }
            action.widthAnchor.constraint(equalToConstant: 62).isActive = true
            reset.widthAnchor.constraint(equalToConstant: 46).isActive = true
            remove.widthAnchor.constraint(equalToConstant: max(DesignSystem.workspaceTarget, 14)).isActive = true
            remove.toolTip = "Удалить таймер"

            list.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true
            row.onDoubleTap = { [weak self] in
                guard self?.preview == nil else { return }
                Monitor.shared.toggleTimer(index)
                self?.render(Monitor.shared)
            }
            ticks.append((meter, time, state))

            if index < timers.count - 1 {
                let holder = NSStackView.vertical(spacing: 0, alignment: .leading)
                holder.edgeInsets = NSEdgeInsets(top: 0, left: 2, bottom: 0, right: 2)
                holder.addArrangedSubview(Instrument.ruleView(color: Instrument.ruleSoft))
                list.addArrangedSubview(holder)
                holder.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true
            }
        }
        updateTicks()
        if let first = list.arrangedSubviews.first { Motion.reveal(first, rise: 4) }
    }

    /// Раз в секунду обновляем остаток и шкалу, список не пересобираем.
    private func updateTicks() {
        let timers = items
        for (index, tick) in ticks.enumerated() where timers.indices.contains(index) {
            let item = timers[index]
            tick.time.stringValue = Monitor.clock(item.remaining)
            tick.meter.set(item.total > 0 ? item.remaining / item.total : 0)
            tick.state.stringValue = item.fired
                ? "время вышло · было \(Monitor.clock(item.total))"
                : "\(item.running ? "идёт" : "на паузе") · из \(Monitor.clock(item.total))"
        }
    }

    // MARK: Действия

    @objc private func startOwnTimer() {
        let name = nameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let total = picker.totalSeconds
        guard total > 0 else { Monitor.shared.toast("Выберите время больше нуля"); return }
        Monitor.shared.addTimer(title: name.isEmpty ? "Таймер \(durationTitle(total))" : name,
                                seconds: Double(total))
        nameField.stringValue = ""
        Motion.press(picker)
        render(Monitor.shared)
    }
}
// MARK: - Будильник

/// «Будильник» как пульт: слева тёмное поле времени и форма нового
/// будильника, справа таблица со временем, повтором и переключателями.
/// Циферблат, чипы и скруглённые плашки заменены строками прибора.
final class AlarmScreen: ScreenView, NSTextFieldDelegate {

    private static let demo: [Monitor.AlarmItem] = {
        let calendar = Calendar.current
        let now = Date()
        func at(_ hour: Int, _ minute: Int) -> Date {
            calendar.date(bySettingHour: hour, minute: minute, second: 0, of: now) ?? now
        }
        return [
            Monitor.AlarmItem(id: "demo-1", time: at(7, 30), label: "Подъём", repeatDaily: true),
            Monitor.AlarmItem(id: "demo-2", time: at(9, 0), label: "Лекарство", enabled: false, repeatDaily: true),
            Monitor.AlarmItem(id: "demo-3", time: at(18, 45), label: "Тренировка", repeatDaily: false, music: "wave"),
        ]
    }()

    private let picker = NSDatePicker()
    private let timeField = NSTextField()
    private let nameField = NSTextField()
    private let dailyToggle = InstrumentToggle(on: true, title: "Повторять каждый день")
    private let wakeMusic = NSPopUpButton(frame: .zero, pullsDown: false)
    private let countLabel = makeLabel("", font: Instrument.digits(12), color: Instrument.inkFaint, align: .right)
    private let nextLabel = makeLabel("", font: Theme.text(13), color: Instrument.inkDim)
    private let list = NSStackView.vertical(spacing: 0, alignment: .leading)
    private let emptyState = NSStackView.vertical(spacing: 10, alignment: .leading)
    private let ringing = Instrument.plateView(fill: Instrument.amber.withAlphaComponent(0.10))
    private let ringingLabel = makeLabel("", font: Theme.text(12, .medium), color: Instrument.amber)
    private var signature = ""
    private let preview: [Monitor.AlarmItem]?

    init() {
        preview = ProcessInfo.processInfo.environment["NORA_SNAPSHOT_DEMO"] != nil ? Self.demo : nil
        super.init(title: "Будильник", subtitle: "Просыпайтесь в удобное время",
                   symbol: "alarm", useScaffold: true)
        configureScaffoldAction(title: "Новый будильник", symbol: "plus") { [weak self] in
            guard let self else { return }
            self.window?.makeFirstResponder(self.timeField)
        }
        useInstrumentHeader()

        let side = buildSide()
        let main = buildMain()
        main.heightAnchor.constraint(greaterThanOrEqualToConstant: 460).isActive = true
        fillsWindowHeight = true
        addColumns(left: side, leftWidth: 296, right: main)
        render(Monitor.shared)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    private var items: [Monitor.AlarmItem] { preview ?? Monitor.shared.alarms }

    // MARK: Сборка

    private func buildSide() -> NSView {
        let plate = Instrument.plateView()
        let column = NSStackView.vertical(spacing: 10, alignment: .leading)
        plate.addSubview(column)
        column.pin(to: plate, insets: NSEdgeInsets(top: 20, left: 16, bottom: 20, right: 16))

        let head = Instrument.sectionHeader("новый будильник")
        column.addArrangedSubview(head)
        head.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true

        // Время — вручную: «7:30», «0730», «7.30». Всегда 24 часа, без «AM».
        let well = Instrument.plateView(fill: Instrument.well)
        timeField.translatesAutoresizingMaskIntoConstraints = false
        timeField.font = Instrument.digits(34, .light)
        timeField.alignment = .center
        timeField.placeholderString = "ЧЧ:ММ"
        timeField.focusRingType = .none
        timeField.isBezeled = false
        timeField.drawsBackground = false
        timeField.textColor = Instrument.ink
        timeField.target = self
        timeField.action = #selector(timeTyped)
        timeField.delegate = self
        timeField.toolTip = "Введите время (7:30, 0730 или 7.30) и нажмите Enter"
        timeField.setAccessibilityLabel("Время будильника")
        well.addSubview(timeField)
        timeField.pin(to: well, insets: NSEdgeInsets(top: 8, left: 10, bottom: 8, right: 10))
        column.addArrangedSubview(well)
        well.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true

        picker.datePickerStyle = .textFieldAndStepper
        picker.datePickerElements = [.hourMinute]
        picker.locale = Locale(identifier: "ru_RU")
        picker.dateValue = Calendar.current.date(bySettingHour: 7, minute: 30, second: 0, of: Date()) ?? Date()
        picker.isHidden = true
        column.addArrangedSubview(picker)
        showTime(picker.dateValue)

        let hint = makeFlowLabel("Enter в поле времени — поставить будильник",
                                 font: Theme.text(11.5), color: Instrument.inkFaint, lines: 2)
        hint.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        column.addArrangedSubview(hint)
        hint.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true

        let nameWell = Instrument.plateView(fill: Instrument.well)
        nameField.translatesAutoresizingMaskIntoConstraints = false
        nameField.placeholderString = "название, например: подъём"
        nameField.font = Theme.text(13)
        nameField.textColor = Instrument.ink
        nameField.isBordered = false
        nameField.drawsBackground = false
        nameField.focusRingType = .none
        nameField.target = self
        nameField.action = #selector(putAlarm)
        nameWell.addSubview(nameField)
        nameField.pin(to: nameWell, insets: NSEdgeInsets(top: 7, left: 10, bottom: 7, right: 10))
        column.addArrangedSubview(nameWell)
        nameWell.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true

        let dailyRow = NSStackView.horizontal(spacing: 8)
        dailyRow.alignment = .centerY
        dailyRow.addArrangedSubview(Instrument.capsLabel("каждый день", color: Instrument.inkDim))
        dailyRow.addArrangedSubview(NSView())
        dailyRow.addArrangedSubview(dailyToggle)
        column.addArrangedSubview(dailyRow)
        dailyRow.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true

        // Мелодия будильника: системный звук или свой файл.
        let tone = RingtonePicker(kind: .alarm)
        column.addArrangedSubview(tone)
        tone.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true

        // Будить музыкой: «Волна» или плейлист, громкость нарастает минуту.
        wakeMusic.removeAllItems()
        wakeMusic.addItem(withTitle: "Мелодией")
        wakeMusic.lastItem?.representedObject = nil
        wakeMusic.addItem(withTitle: "Музыкой: «Волна»")
        wakeMusic.lastItem?.representedObject = "wave"
        for playlist in Monitor.shared.playlists where !playlist.tracks.isEmpty {
            wakeMusic.addItem(withTitle: "Музыкой: " + playlist.name)
            wakeMusic.lastItem?.representedObject = playlist.id
        }
        wakeMusic.translatesAutoresizingMaskIntoConstraints = false
        wakeMusic.font = Theme.text(12)
        sizeWorkspaceControl(wakeMusic)
        wakeMusic.setAccessibilityLabel("Будить мелодией или музыкой")
        let wakeRow = NSStackView.horizontal(spacing: 8)
        wakeRow.alignment = .centerY
        wakeRow.addArrangedSubview(Instrument.capsLabel("будить", color: Instrument.inkDim))
        wakeRow.addArrangedSubview(wakeMusic)
        wakeMusic.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        column.addArrangedSubview(wakeRow)
        wakeRow.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true

        let put = InstrumentButton("Добавить будильник", key: true, height: 32)
        put.onTap = { [weak self] in self?.putAlarm() }
        column.addArrangedSubview(put)
        put.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true

        let flex = NSView()
        flex.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .vertical)
        column.addArrangedSubview(flex)
        return plate
    }

    private func buildMain() -> NSView {
        let plate = Instrument.plateView()
        let column = NSStackView.vertical(spacing: 0, alignment: .leading)
        let (scroll, _) = makePanelScroll(column, insets: NSEdgeInsets(top: 22, left: 24, bottom: 24, right: 24))
        plate.addSubview(scroll)
        scroll.pin(to: plate)

        let head = NSStackView.horizontal(spacing: 10)
        head.alignment = .centerY
        head.addArrangedSubview(Instrument.capsLabel("будильники"))
        let line = NSView()
        line.wantsLayer = true
        line.layer?.backgroundColor = Instrument.ruleSoft.cgColor
        line.translatesAutoresizingMaskIntoConstraints = false
        line.heightAnchor.constraint(equalToConstant: 1).isActive = true
        line.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        line.setContentCompressionResistancePriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        head.addArrangedSubview(line)
        head.addArrangedSubview(countLabel)
        column.addArrangedSubview(head)
        head.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        column.setCustomSpacing(8, after: head)

        // Звенит прямо сейчас — сигнальная рамка и кнопка «выключить».
        let ringRow = NSStackView.horizontal(spacing: 12)
        ringRow.alignment = .centerY
        ringRow.edgeInsets = NSEdgeInsets(top: 8, left: 12, bottom: 8, right: 8)
        ringRow.addArrangedSubview(makeLabel("!", font: Theme.text(16, .medium), color: Instrument.amber))
        ringRow.addArrangedSubview(ringingLabel)
        ringRow.addArrangedSubview(NSView())
        let stop = InstrumentButton("Выключить", key: true, height: 28)
        stop.onTap = { [weak self] in
            Monitor.shared.stopAlarm()
            self?.refresh(Monitor.shared)
        }
        ringRow.addArrangedSubview(stop)
        ringing.addSubview(ringRow)
        ringRow.pin(to: ringing, insets: NSEdgeInsetsZero)
        column.addArrangedSubview(ringing)
        ringing.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        ringing.heightAnchor.constraint(equalToConstant: 46).isActive = true
        ringing.isHidden = true
        column.setCustomSpacing(10, after: ringing)

        column.addArrangedSubview(nextLabel)
        nextLabel.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        column.setCustomSpacing(10, after: nextLabel)

        let strong = Instrument.ruleView(color: Instrument.ruleStrong)
        column.addArrangedSubview(strong)
        strong.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        column.setCustomSpacing(2, after: strong)

        emptyState.edgeInsets = NSEdgeInsets(top: 28, left: 8, bottom: 28, right: 8)
        emptyState.addArrangedSubview(makeSymbol("alarm", size: 30, weight: .regular, color: Theme.accent))
        emptyState.addArrangedSubview(makeLabel("Добавьте будильник", font: Theme.text(19, .semibold), color: Theme.text))
        emptyState.addArrangedSubview(makeLabel("Поставьте время слева — Нора разбудит и плавно поднимет громкость.",
                                                font: Theme.text(13), color: Instrument.inkFaint))
        for case let label as NSTextField in emptyState.arrangedSubviews {
            label.lineBreakMode = .byWordWrapping
            label.maximumNumberOfLines = 3
            label.widthAnchor.constraint(equalTo: emptyState.widthAnchor, constant: -16).isActive = true
        }
        column.addArrangedSubview(emptyState)
        emptyState.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true

        column.addArrangedSubview(list)
        list.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        let tail = NSView()
        tail.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .vertical)
        column.addArrangedSubview(tail)
        return plate
    }

    // MARK: Отрисовка

    override func refresh(_ monitor: Monitor) {
        super.refresh(monitor)
        let fresh = signatureText(items) + "|\(Int(Date().timeIntervalSince1970 / 60))|\(monitor.isAlarmRinging)"
        if fresh != signature { render(monitor) }
        ringing.isHidden = !monitor.isAlarmRinging
        ringingLabel.stringValue = "звенит · " + (monitor.ringingAlarm ?? "будильник")
    }

    private func signatureText(_ alarms: [Monitor.AlarmItem]) -> String {
        "\(alarms.count)|" + alarms.map { "\($0.id)|\($0.enabled)|\(Int($0.time.timeIntervalSince1970))|\($0.label)|\($0.repeatDaily)" }.joined()
    }

    private static let timeFormat: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ru_RU")
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    private func render(_ monitor: Monitor) {
        let alarms = items
        signature = signatureText(alarms) + "|\(Int(Date().timeIntervalSince1970 / 60))|\(monitor.isAlarmRinging)"
        list.arrangedSubviews.forEach { $0.removeFromSuperview() }
        emptyState.isHidden = !alarms.isEmpty
        ringing.isHidden = !monitor.isAlarmRinging
        ringingLabel.stringValue = "звенит · " + (monitor.ringingAlarm ?? "будильник")

        let enabled = alarms.filter { $0.enabled }
        countLabel.stringValue = alarms.isEmpty ? "пусто" : "включено \(enabled.count) из \(alarms.count)"
        if let next = enabled.map({ $0.time }).min() {
            nextLabel.stringValue = "следующий " + Self.untilText(next)
        } else {
            nextLabel.stringValue = alarms.isEmpty ? "Поставьте первый будильник слева."
                                                   : "Все будильники выключены."
        }

        for (index, alarm) in alarms.enumerated() {
            let accent = alarm.enabled ? Instrument.ink : Instrument.inkFaint
            let row = InstrumentRow(inset: NSEdgeInsets(top: 9, left: 2, bottom: 9, right: 2))
            row.content.spacing = 10

            let time = makeLabel(Self.timeFormat.string(from: alarm.time),
                                 font: Instrument.digits(26, .medium), color: accent)
            time.setContentCompressionResistancePriority(.required, for: .horizontal)
            time.widthAnchor.constraint(greaterThanOrEqualToConstant: ceil(time.intrinsicContentSize.width)).isActive = true

            let title = makeLabel(alarm.label.isEmpty ? "Будильник" : alarm.label,
                                  font: Theme.text(14, .medium), color: accent)
            title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            let notes = NSStackView.horizontal(spacing: 8)
            notes.alignment = .centerY
            let repeatNote = alarm.repeatDaily ? "каждый день" : Self.dateText(alarm.time)
            notes.addArrangedSubview(makeLabel(repeatNote, font: Theme.text(12), color: Instrument.inkFaint))
            if let music = alarm.music {
                let name = music == "wave" ? "волна" : (Monitor.shared.playlists.first { $0.id == music }?.name ?? "волна")
                notes.addArrangedSubview(makeLabel("· музыка: " + name, font: Theme.text(12),
                                                   color: Instrument.inkFaint))
            }
            if alarm.enabled {
                notes.addArrangedSubview(makeLabel("· " + Self.untilText(alarm.time), font: Theme.text(12),
                                                   color: Instrument.inkFaint))
            }
            let text = NSStackView.vertical(spacing: 4, alignment: .leading)
            text.addArrangedSubview(title)
            text.addArrangedSubview(notes)
            text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

            let remove = InstrumentLink("×", font: Theme.text(14), color: Instrument.inkFaint, alignment: .right)
            remove.onTap = { [weak self] in
                guard self?.preview == nil else { return }
                Monitor.shared.removeAlarm(index)
                self?.render(Monitor.shared)
            }
            remove.widthAnchor.constraint(equalToConstant: max(DesignSystem.workspaceTarget, 14)).isActive = true
            remove.toolTip = "Удалить будильник"

            let toggle = InstrumentToggle(on: alarm.enabled, title: "Будильник «\(alarm.label)»")
            toggle.onToggle = { [weak self] on in
                guard self?.preview == nil else { return }
                Monitor.shared.setAlarmEnabled(index, on)
                self?.render(Monitor.shared)
            }

            for view in [time, text, remove, toggle] as [NSView] { row.content.addArrangedSubview(view) }
            list.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true

            if index < alarms.count - 1 {
                let holder = NSStackView.vertical(spacing: 0, alignment: .leading)
                holder.edgeInsets = NSEdgeInsets(top: 0, left: 2, bottom: 0, right: 2)
                holder.addArrangedSubview(Instrument.ruleView(color: Instrument.ruleSoft))
                list.addArrangedSubview(holder)
                holder.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true
            }
        }
    }

    /// «через 7 ч 12 мин» — сколько осталось до звонка.
    private static func untilText(_ date: Date) -> String {
        let minutes = max(0, Int(date.timeIntervalSinceNow / 60))
        if minutes < 1 { return "меньше чем через минуту" }
        if minutes < 60 { return "через \(minutes) мин" }
        let hours = minutes / 60
        if hours < 24 { return "через \(hours) ч \(minutes % 60) мин" }
        return "через \(hours / 24) дн"
    }

    /// «сегодня» или «завтра» для будильника без повтора.
    private static func dateText(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "сегодня" }
        if calendar.isDateInTomorrow(date) { return "завтра" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ru_RU")
        formatter.dateFormat = "d MMMM"
        return formatter.string(from: date)
    }

    // MARK: Действия

    private func showTime(_ date: Date) {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        timeField.stringValue = String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }

    /// «7:30», «07.30», «0730», «7 30», «730» → часы и минуты; неверное — nil.
    static func parseTime(_ raw: String) -> (hour: Int, minute: Int)? {
        AlarmSchedule.parseTime(raw)
    }

    /// Применить введённое время. true — время понятно.
    @discardableResult
    private func applyTypedTime() -> Bool {
        guard let time = Self.parseTime(timeField.stringValue),
              let date = Calendar.current.date(bySettingHour: time.hour, minute: time.minute, second: 0, of: Date()) else {
            return false
        }
        picker.dateValue = date
        showTime(date)
        return true
    }

    @objc private func timeTyped() {
        if applyTypedTime() {
            putAlarm()
        } else {
            Monitor.shared.toast("Не получилось понять время. Напишите, например, 7:30")
            showTime(picker.dateValue)
        }
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        guard (obj.object as? NSTextField) === timeField else { return }
        if !applyTypedTime() { showTime(picker.dateValue) }
    }

    @objc private func putAlarm() {
        guard preview == nil else { return }
        applyTypedTime()
        let calendar = Calendar.current
        let parts = calendar.dateComponents([.hour, .minute], from: picker.dateValue)
        var when = calendar.date(bySettingHour: parts.hour ?? 7, minute: parts.minute ?? 0, second: 0,
                                 of: Date()) ?? Date()
        if when <= Date() { when = calendar.date(byAdding: .day, value: 1, to: when) ?? when }
        Monitor.shared.addAlarm(at: when, label: nameField.stringValue, daily: dailyToggle.isOn,
                                music: wakeMusic.selectedItem?.representedObject as? String)
        nameField.stringValue = ""
        Motion.press(dailyToggle)
        render(Monitor.shared)
    }
}
