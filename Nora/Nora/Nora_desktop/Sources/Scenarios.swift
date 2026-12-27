import AppKit
import UniformTypeIdentifiers

// MARK: - Сценарии

/// Сценарий — набор шагов, который запускается одной кнопкой или голосом:
/// «Рабочее место» открывает браузер, редактор и мессенджер, «Стрим» — OBS и музыку.
struct Scenario: Codable, Identifiable {
    struct Step: Codable {
        enum Kind: String, Codable { case app, site, folder, command }
        var kind: Kind
        /// Что показывать: «Safari», «youtube.com», «Загрузки», «громкость 30».
        var title: String
        /// Путь к приложению или папке, адрес сайта, фраза для Норы.
        var target: String

        var symbol: String {
            switch kind {
            case .app: return "app.fill"
            case .site: return "globe"
            case .folder: return "folder.fill"
            case .command: return "sparkles"
            }
        }
    }

    var id: String
    var name: String
    var steps: [Step]
    /// Можно запустить голосом: «Нора, <название>» или «Нора, запусти <название>».
    var voice: Bool

    var summary: String {
        steps.isEmpty ? "Пустой сценарий" : steps.map(\.title).joined(separator: " → ")
    }
}

enum ScenarioStore {
    private static let key = "nora_scenarios"

    static var all: [Scenario] {
        get {
            if let data = UserDefaults.standard.data(forKey: key),
               let list = try? JSONDecoder().decode([Scenario].self, from: data) { return list }
            return examples
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) { UserDefaults.standard.set(data, forKey: key) }
            NotificationCenter.default.post(name: .noraScenariosChanged, object: nil)
        }
    }

    /// Примеры при первом запуске — из того, что есть на любом Mac.
    private static var examples: [Scenario] {
        func app(_ name: String) -> Scenario.Step? {
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: name).map {
                Scenario.Step(kind: .app, title: FileManager.default.displayName(atPath: $0.path)
                    .replacingOccurrences(of: ".app", with: ""), target: $0.path)
            }
        }
        return [
            Scenario(id: "work", name: "Рабочее место",
                     steps: ["com.apple.Safari", "com.apple.Notes", "com.apple.iCal"].compactMap(app), voice: true),
            Scenario(id: "rest", name: "Отдых",
                     steps: ["com.apple.Music"].compactMap(app) + [Scenario.Step(kind: .command, title: "громкость 40",
                                                                                 target: "громкость 40")], voice: true),
            Scenario(id: "night", name: "Ночной режим", steps: [], voice: false),
        ]
    }

    static func save(_ scenario: Scenario) {
        var list = all
        if let index = list.firstIndex(where: { $0.id == scenario.id }) { list[index] = scenario } else { list.append(scenario) }
        all = list
    }

    static func remove(_ id: String) { all = all.filter { $0.id != id } }

    private struct PreparedStep {
        let step: Scenario.Step
        let url: URL?
        let issue: String?
    }

    private static var previewIsOpen = false

    private static func prepare(_ step: Scenario.Step) -> PreparedStep {
        let target = step.target.trimmingCharacters(in: .whitespacesAndNewlines)
        let url: URL?
        let issue: String?
        switch step.kind {
        case .app, .folder:
            url = target.isEmpty ? nil : URL(fileURLWithPath: (step.target as NSString).expandingTildeInPath)
            if let url, FileManager.default.fileExists(atPath: url.path),
               step.kind == .folder || (try? url.resourceValues(forKeys: [.isApplicationKey]))?.isApplication == true {
                issue = nil
            } else {
                issue = step.kind == .app ? "Приложение не найдено." : "Файл или папка не найдены."
            }
        case .site:
            url = target.isEmpty ? nil : URL(string: target.contains("://") ? target : "https://" + target)
            if let url, ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
                issue = url.host?.isEmpty == false ? nil : "Проверьте адрес сайта."
            } else if let url, NSWorkspace.shared.urlForApplication(toOpen: url) != nil {
                issue = nil
            } else {
                issue = "Проверьте адрес или приложение для его открытия."
            }
        case .command:
            url = nil
            let monitor = Monitor.shared
            if target.isEmpty { issue = "Введите команду." }
            else if !monitor.handlesLocally(target) && !monitor.agentAvailable { issue = "Для этой команды нужен подключённый ИИ." }
            else { issue = nil }
        }
        return PreparedStep(step: step, url: url, issue: issue)
    }

    @MainActor
    static func preview(_ scenario: Scenario) {
        guard !previewIsOpen, !AppLock.shared.isLocked else { return }
        guard NSApp.modalWindow == nil, NSApp.mainWindow?.attachedSheet == nil else {
            Monitor.shared.toast("Закройте текущий диалог и снова откройте предпросмотр.")
            return
        }
        previewIsOpen = true
        let steps = scenario.steps.map(prepare)
        let alert = makePreview(scenario, steps: steps)
        func finish(_ response: NSApplication.ModalResponse) {
            previewIsOpen = false
            guard response == .alertFirstButtonReturn, !AppLock.shared.isLocked,
                  !steps.isEmpty, steps.allSatisfy({ $0.issue == nil }) else { return }
            let latest = scenario.steps.map(prepare)
            guard latest.allSatisfy({ $0.issue == nil }) else {
                DispatchQueue.main.async { preview(scenario) }
                return
            }
            runConfirmed(scenario, steps: latest)
        }
        NSApp.activate(ignoringOtherApps: true)
        if let window = NSApp.mainWindow {
            alert.beginSheetModal(for: window, completionHandler: finish)
        } else {
            finish(alert.runModal())
        }
    }

    @MainActor
    private static func makePreview(_ scenario: Scenario, steps: [PreparedStep]) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = "Сценарий «\(scenario.name)»"
        let canRun = !steps.isEmpty && steps.allSatisfy { $0.issue == nil }
        alert.informativeText = Localizer.shared.translate(steps.isEmpty ? "Добавьте шаги в редакторе сценария."
            : canRun ? "Проверьте порядок шагов перед запуском."
            : "Исправьте недоступные шаги в редакторе сценария.")
        let start = alert.addButton(withTitle: Localizer.shared.translate("Запустить"))
        start.isEnabled = canRun
        alert.addButton(withTitle: Localizer.shared.translate("Отмена")).keyEquivalent = "\u{1b}"
        if !steps.isEmpty { alert.accessoryView = previewList(steps) }
        return alert
    }

    @MainActor
    private static func previewList(_ steps: [PreparedStep]) -> NSScrollView {
        let list = NSStackView.vertical(spacing: 9, alignment: .leading)
        for (index, item) in steps.enumerated() {
            let row = NSStackView.horizontal(spacing: 8)
            row.alignment = .top
            let icon = makeSymbol(item.issue == nil ? item.step.symbol : "exclamationmark.triangle",
                                  size: 14, weight: .semibold, color: item.issue == nil ? Theme.accent : Theme.bad)
            icon.widthAnchor.constraint(equalToConstant: 20).isActive = true
            row.addArrangedSubview(icon)
            let labels = NSStackView.vertical(spacing: 3, alignment: .leading)
            row.addArrangedSubview(labels)
            let title = makeFlowLabel("\(index + 1). \(item.step.title)", font: Theme.text(13, .semibold))
            let target = makeFlowLabel(item.step.target, font: Theme.text(11), color: Theme.textMuted, lines: 2)
            for label in [title, target] {
                labels.addArrangedSubview(label)
                label.widthAnchor.constraint(equalTo: labels.widthAnchor).isActive = true
            }
            if let issue = item.issue {
                let label = makeFlowLabel(Localizer.shared.translate(issue), font: Theme.text(11), color: Theme.bad)
                labels.addArrangedSubview(label)
                label.widthAnchor.constraint(equalTo: labels.widthAnchor).isActive = true
            }
            list.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true
        }
        let (scroll, _) = makePanelScroll(list, insets: NSEdgeInsets(top: 4, left: 4, bottom: 4, right: 5))
        scroll.translatesAutoresizingMaskIntoConstraints = true
        scroll.frame.size = NSSize(width: 350, height: min(300, max(100, CGFloat(steps.count) * 70)))
        scroll.setAccessibilityLabel(Localizer.shared.translate("Шаги сценария"))
        return scroll
    }

    @MainActor
    private static func runConfirmed(_ scenario: Scenario, steps: [PreparedStep]) {
        ScenarioLaunchCard.show(name: scenario.name)
        for (index, item) in steps.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(index) * 0.6) { perform(item.step) }
        }
        NotificationCenter.default.post(name: .noraScenarioStarted, object: scenario.id)
    }

    @MainActor
    static func perform(_ step: Scenario.Step) {
        let item = prepare(step)
        if let issue = item.issue {
            Monitor.shared.toast(Localizer.shared.translate(issue))
            return
        }
        if let url = item.url {
            if !NSWorkspace.shared.open(url) { Monitor.shared.toast("Не удалось открыть «\(step.title)».") }
            return
        }

        let monitor = Monitor.shared
        if monitor.handlesLocally(step.target) {
            monitor.toast(monitor.answer(for: step.target))
        } else if monitor.agentAvailable {
            monitor.startAgent(step.target)
        }
    }
    @MainActor
    static func previewCheck() -> Bool {
        let manager = FileManager.default
        let folder = manager.temporaryDirectory.appendingPathComponent("nora-scenario-" + UUID().uuidString, isDirectory: true)
        defer { try? manager.removeItem(at: folder) }
        guard (try? manager.createDirectory(at: folder, withIntermediateDirectories: true)) != nil else { return false }
        let file = folder.appendingPathComponent("Example.txt")
        guard (try? Data().write(to: file)) != nil else { return false }
        let scenario = Scenario(id: "preview-test", name: "Проверка",
                                steps: [.init(kind: .folder, title: "Папка", target: folder.path),
                                        .init(kind: .folder, title: "Файл", target: file.path),
                                        .init(kind: .site, title: "Сайт", target: "example.org"),
                                        .init(kind: .command, title: "Время", target: "который час")], voice: true)
        let ready = scenario.steps.map(prepare)
        guard ready.allSatisfy({ $0.issue == nil }), ready[1].url?.path == file.path,
              ready[2].url?.absoluteString == "https://example.org",
              makePreview(scenario, steps: ready).buttons.first?.isEnabled == true,
              makePreview(scenario, steps: []).buttons.first?.isEnabled == false,
              match("Запусти сценарий Проверка", in: [scenario])?.id == scenario.id else { return false }

        let invalid: [Scenario.Step] = [
            .init(kind: .app, title: "Файл вместо приложения", target: file.path),
            .init(kind: .folder, title: "Отсутствующая папка", target: file.appendingPathExtension("missing").path),
            .init(kind: .site, title: "Некорректный сайт", target: "https://"),
            .init(kind: .command, title: "Пустая команда", target: " "),
        ]
        let problems = invalid.map(prepare)
        guard problems.allSatisfy({ $0.issue != nil }),
              makePreview(scenario, steps: ready + problems).buttons.first?.isEnabled == false else { return false }
        try? manager.removeItem(at: file)
        return prepare(scenario.steps[1]).issue != nil
    }

    // MARK: Голосом

    /// «рабочее место», «запусти рабочее место», «включи сценарий стрим».
    static func match(_ raw: String, in list: [Scenario]? = nil) -> Scenario? {
        var text = raw.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " .!?,"))
        for prefix in ["запусти сценарий ", "включи сценарий ", "сценарий ", "запусти ", "включи ", "открой "]
            where text.hasPrefix(prefix) {
            text = String(text.dropFirst(prefix.count))
            break
        }
        return (list ?? all).first { $0.voice && $0.name.lowercased() == text }
    }

    /// Ответ Норы, если фраза — название сценария.
    static func answer(_ raw: String) -> String? {
        guard let scenario = match(raw) else { return nil }
        if RemoteContext.fromTelegram {
            return TelegramControl.response(command: "/scenario \(scenario.id)") ?? "Сценарий недоступен."
        }
        DispatchQueue.main.async { preview(scenario) }
        return "Показываю сценарий «\(scenario.name)». Подтвердите запуск в окне Норы."
    }
}

extension Notification.Name {
    static let noraScenariosChanged = Notification.Name("noraScenariosChanged")
    static let noraScenarioStarted = Notification.Name("noraScenarioStarted")
}

// MARK: - Экран «Сценарии»

/// «Сценарии» как программа запуска: слева список с числом шагов,
/// справа выбранный — крупное название, фраза для голоса, ссылки
/// «запустить / изменить / удалить» и шаги прямоугольными плитками.
final class ScenariosScreen: ScreenView {

    private var selection: String?
    private var items: [String: InstrumentRow] = [:]
    private let sideList = NSStackView.vertical(spacing: 0, alignment: .leading)
    private let headerTitle = makeFlowLabel("", font: Theme.text(22, .semibold), color: Instrument.ink, lines: 2)
    private let headerNote = makeLabel("", font: Theme.text(12), color: Instrument.inkFaint)
    private let headerCount = makeLabel("", font: Instrument.digits(12), color: Instrument.inkFaint, align: .right)
    private let actions = FlowLayoutView()
    private let grid = NSStackView.vertical(spacing: 10, alignment: .leading)
    private var running: String?

    init() {
        super.init(title: "Сценарии", subtitle: "Программы, сайты и команды, которые запускаются одной кнопкой или голосом",
                   symbol: "play.square.stack")
        useInstrumentHeader()
        let split = NSStackView.horizontal(spacing: 18)
        split.alignment = .top
        let side = buildSide()
        let main = buildMain()
        split.addArrangedSubview(side)
        split.addArrangedSubview(main)
        main.setContentHuggingPriority(.defaultLow, for: .horizontal)
        NSLayoutConstraint.activate([
            side.widthAnchor.constraint(equalToConstant: 244),
            side.heightAnchor.constraint(equalTo: split.heightAnchor),
            main.heightAnchor.constraint(equalTo: split.heightAnchor),
            split.heightAnchor.constraint(greaterThanOrEqualToConstant: 360),
        ])
        fillsWindowHeight = true
        addRow(split)

        NotificationCenter.default.addObserver(forName: .noraScenariosChanged, object: nil, queue: .main) { [weak self] _ in
            self?.render()
        }
        NotificationCenter.default.addObserver(forName: .noraScenarioStarted, object: nil, queue: .main) { [weak self] note in
            self?.flash(note.object as? String)
        }
        render()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    // MARK: Сборка

    private func buildSide() -> NSView {
        let panel = Instrument.plateView()
        let column = NSStackView.vertical(spacing: 0, alignment: .leading)
        panel.addSubview(column)
        column.pin(to: panel, insets: NSEdgeInsets(top: 18, left: 12, bottom: 16, right: 12))

        let head = Instrument.sectionHeader("сценарии")
        column.addArrangedSubview(head)
        head.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        column.setCustomSpacing(12, after: head)
        let create = InstrumentButton("Новый сценарий", key: true, height: 34)
        create.onTap = { [weak self] in self?.create() }
        column.addArrangedSubview(create)
        create.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        column.setCustomSpacing(12, after: create)

        column.addArrangedSubview(sideList)
        sideList.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true

        let flex = NSView()
        flex.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .vertical)
        column.addArrangedSubview(flex)

        let hint = NSStackView.vertical(spacing: 4, alignment: .leading)
        hint.addArrangedSubview(Instrument.capsLabel("голосом", color: Instrument.inkFaint, size: 9))
        for line in ["Откройте предпросмотр голосом", "фразой: «Нора, рабочее место»"] {
            let text = makeFlowLabel(line, font: Theme.text(12), color: Instrument.inkFaint, lines: 3)
            hint.addArrangedSubview(text)
            text.widthAnchor.constraint(equalTo: hint.widthAnchor).isActive = true
        }
        column.addArrangedSubview(hint)
        hint.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        return panel
    }

    private func buildMain() -> NSView {
        let panel = Instrument.plateView()
        let content = NSStackView.vertical(spacing: 0, alignment: .leading)
        let (scroll, _) = makePanelScroll(content, insets: NSEdgeInsets(top: 22, left: 24, bottom: 24, right: 24))
        panel.addSubview(scroll)
        scroll.pin(to: panel)

        let head = NSStackView.horizontal(spacing: 12)
        head.alignment = .firstBaseline
        head.addArrangedSubview(headerTitle)
        headerTitle.setContentHuggingPriority(.init(1), for: .horizontal)
        head.addArrangedSubview(headerCount)
        content.addArrangedSubview(head)
        head.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        content.setCustomSpacing(8, after: head)

        content.addArrangedSubview(headerNote)
        headerNote.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        headerNote.lineBreakMode = .byWordWrapping
        headerNote.maximumNumberOfLines = 3
        headerNote.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        content.setCustomSpacing(10, after: headerNote)

        actions.spacing = DesignSystem.Spacing.small
        actions.lineSpacing = DesignSystem.Spacing.small
        content.addArrangedSubview(actions)
        actions.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        content.setCustomSpacing(16, after: actions)

        let stepsHead = Instrument.sectionHeader("шаги")
        content.addArrangedSubview(stepsHead)
        stepsHead.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        content.setCustomSpacing(10, after: stepsHead)

        content.addArrangedSubview(grid)
        grid.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true

        let tail = NSView()
        tail.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .vertical)
        content.addArrangedSubview(tail)
        return panel
    }

    // MARK: Отрисовка

    private func render() {
        let scenarios = ScenarioStore.all
        if selection == nil || !scenarios.contains(where: { $0.id == selection }) { selection = scenarios.first?.id }

        sideList.arrangedSubviews.forEach { $0.removeFromSuperview() }
        items.removeAll()
        for scenario in scenarios {
            let row = InstrumentRow(inset: NSEdgeInsets(top: 10, left: 10, bottom: 10, right: 10))
            let mark = makeLabel(scenario.voice ? "●" : "·", font: Theme.text(11.5),
                                 color: scenario.voice ? Instrument.amber : Instrument.inkFaint)
            mark.widthAnchor.constraint(equalToConstant: 10).isActive = true
            let title = makeLabel(scenario.name, font: Theme.text(13), color: Instrument.inkDim)
            title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            let count = makeLabel("\(scenario.steps.count)", font: Instrument.digits(12),
                                  color: Instrument.inkFaint, align: .right)
            count.widthAnchor.constraint(equalToConstant: 20).isActive = true
            row.isSelected = scenario.id == selection
            for view in [mark, title, count] as [NSView] { row.content.addArrangedSubview(view) }
            let id = scenario.id
            let menu = NSMenu()
            for (name, action) in [("Условие запуска…", #selector(bindRule(_:))), ("Экспорт сценария…", #selector(exportRule(_:)))] {
                let item = menu.addItem(withTitle: name, action: action, keyEquivalent: "")
                item.target = self
                item.representedObject = id
            }
            row.menu = menu
            row.toolTip = "Правый клик — условия запуска и экспорт"
            row.onTap = { [weak self] in
                self?.selection = id
                DispatchQueue.main.async { self?.render() }
            }
            sideList.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: sideList.widthAnchor).isActive = true
            items[scenario.id] = row
        }

        grid.arrangedSubviews.forEach { $0.removeFromSuperview() }
        guard let index = scenarios.firstIndex(where: { $0.id == selection }) else {
            headerTitle.stringValue = "Сценариев пока нет"
            headerNote.stringValue = "Создайте сценарий и добавьте в него действия."
            headerCount.stringValue = "0"
            let create = InstrumentButton("Создать сценарий", key: true, height: 36)
            create.onTap = { [weak self] in self?.create() }
            actions.setViews([create])
            return
        }
        let scenario = scenarios[index]
        headerTitle.stringValue = scenario.name
        let count = scenario.steps.count
        let steps = count == 0 ? "шагов пока нет"
            : "\(count) " + (count == 1 ? "шаг"
                             : ((2...4).contains(count % 10) && !(12...14).contains(count % 100) ? "шага" : "шагов"))
        headerNote.stringValue = steps + (scenario.voice ? " · голосом: «Нора, \(scenario.name.lowercased())»" : " · только кнопкой")
        headerCount.stringValue = "\(count)"

        let run = InstrumentButton(running == scenario.id ? "Запущено" : "Предпросмотр", key: true, height: 36)
        run.onTap = { [weak self] in self?.runSelected() }
        let edit = InstrumentButton("Изменить", height: 36)
        edit.onTap = { [weak self] in self?.editSelected() }
        let remove = InstrumentButton("Удалить", height: 36)
        remove.onTap = { [weak self] in self?.deleteSelected() }
        actions.setViews([run, edit, remove])

        for (index, step) in scenario.steps.enumerated() {
            let item = tile(for: step, number: index + 1)
            grid.addArrangedSubview(item)
            item.widthAnchor.constraint(equalTo: grid.widthAnchor).isActive = true
        }
        let add = addTile()
        grid.addArrangedSubview(add)
        add.widthAnchor.constraint(equalTo: grid.widthAnchor).isActive = true
        if let first = grid.arrangedSubviews.first { Motion.reveal(first, rise: 4) }
    }

    /// Плитка шага: номер и вид сверху, иконка программы или монограмма,
    /// название. Щелчок выполняет только этот шаг.
    private func tile(for step: Scenario.Step, number: Int) -> NSView {
        let tile = InstrumentRow(inset: NSEdgeInsets(top: 14, left: 16, bottom: 14, right: 16))
        let surface = GradientTile(radius: Theme.radiusSmall, colors: [
            Theme.accent.withAlphaComponent(Theme.isLight ? 0.06 : 0.12), Theme.cardStrong,
        ])
        surface.frame = tile.bounds
        surface.autoresizingMask = [.width, .height]
        tile.addSubview(surface, positioned: .below, relativeTo: tile.content)
        tile.layer?.borderWidth = 1
        tile.layer?.borderColor = Theme.accent.withAlphaComponent(0.25).cgColor

        let kind: String
        switch step.kind {
        case .app: kind = "приложение"
        case .site: kind = "сайт"
        case .folder: kind = "папка"
        case .command: kind = "команда"
        }
        let head = Instrument.capsLabel("шаг \(number) · \(kind)", color: Instrument.inkFaint, size: 8.5)
        head.alignment = .left

        let icon: NSView
        let path = (step.target as NSString).expandingTildeInPath
        if step.kind == .app || step.kind == .folder, FileManager.default.fileExists(atPath: path) {
            let image = NSImageView()
            image.translatesAutoresizingMaskIntoConstraints = false
            image.image = NSWorkspace.shared.icon(forFile: path)
            image.imageScaling = .scaleProportionallyUpOrDown
            NSLayoutConstraint.activate([image.widthAnchor.constraint(equalToConstant: 28),
                                         image.heightAnchor.constraint(equalToConstant: 28)])
            icon = image
        } else {
            let mark = Instrument.plateView(fill: Instrument.well)
            mark.widthAnchor.constraint(equalToConstant: 28).isActive = true
            mark.heightAnchor.constraint(equalToConstant: 28).isActive = true
            let letters = step.kind == .site ? "WWW" : String(step.title.uppercased().prefix(2))
            let label = makeLabel(letters, font: Theme.text(11, .medium),
                                  color: Instrument.inkDim, align: .center)
            mark.addSubview(label)
            label.pin(to: mark)
            icon = mark
        }

        let title = makeLabel(step.title, font: Theme.text(14, .semibold), color: Instrument.ink, align: .left)
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        title.lineBreakMode = .byTruncatingTail

        let stack = NSStackView.vertical(spacing: 5, alignment: .leading)
        stack.addArrangedSubview(head)
        stack.addArrangedSubview(title)
        tile.content.addArrangedSubview(icon)
        tile.content.addArrangedSubview(stack)
        stack.setContentHuggingPriority(.defaultLow, for: .horizontal)
        stack.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        tile.content.addArrangedSubview(makeSymbol("play.circle", size: 18, color: Theme.accent))

        tile.toolTip = "Выполнить только этот шаг"
        tile.onTap = { ScenarioStore.perform(step) }
        tile.heightAnchor.constraint(greaterThanOrEqualToConstant: 76).isActive = true
        return tile
    }

    private func addTile() -> NSView {
        let tile = InstrumentRow(inset: NSEdgeInsets(top: 10, left: 10, bottom: 10, right: 10))
        tile.layer?.borderWidth = 1
        tile.layer?.borderColor = Theme.accent.withAlphaComponent(0.45).cgColor
        tile.layer?.backgroundColor = Theme.accent.withAlphaComponent(0.07).cgColor
        let stack = NSStackView.vertical(spacing: 4, alignment: .centerX)
        stack.addArrangedSubview(makeLabel("＋", font: Theme.text(18, .medium), color: Instrument.amber, align: .center))
        stack.addArrangedSubview(makeLabel("Добавить шаг", font: Theme.text(12, .semibold),
                                           color: Instrument.inkDim, align: .center))
        stack.addArrangedSubview(makeLabel("программа, сайт, папка", font: Theme.text(11),
                                           color: Instrument.inkFaint, align: .center))
        tile.content.addArrangedSubview(stack)
        tile.toolTip = "Открыть редактор сценария"
        tile.onTap = { [weak self] in self?.editSelected() }
        tile.heightAnchor.constraint(greaterThanOrEqualToConstant: 92).isActive = true
        return tile
    }

    private var selected: Scenario? { ScenarioStore.all.first { $0.id == selection } }

    /// Запущенный сценарий: ссылка на пару секунд становится «Запущено».
    private func flash(_ id: String?) {
        running = id
        render()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { [weak self] in
            guard self?.running == id else { return }
            self?.running = nil
            self?.render()
        }
    }

    // MARK: Действия

    @objc private func bindRule(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String, let s = ScenarioStore.all.first(where: { $0.id == id }) else { return }
        DeskRules.shared.edit(scenario: s)
    }

    @objc private func exportRule(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String, let s = ScenarioStore.all.first(where: { $0.id == id }) else { return }
        DeskRules.shared.export(s)
    }

    private func create() {
        let scenario = Scenario(id: UUID().uuidString, name: "", steps: [], voice: true)
        selection = scenario.id
        ScenarioEditor.show(scenario)
    }

    private func runSelected() { if let selected { ScenarioStore.preview(selected) } }

    private func editSelected() { if let selected { ScenarioEditor.show(selected) } }

    private func deleteSelected() {
        guard let scenario = selected else { return }
        let alert = NSAlert()
        alert.messageText = "Удалить «\(scenario.name)»?"
        alert.informativeText = "Программы и сайты останутся, удалится только сценарий."
        alert.addButton(withTitle: "Удалить")
        alert.addButton(withTitle: "Отмена")
        alert.buttons.first?.hasDestructiveAction = true
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        ScenarioStore.remove(scenario.id)
        Monitor.shared.toast("Сценарий «\(scenario.name)» удалён")
    }
}

// MARK: - Редактор сценария

final class ScenarioEditor: NSWindowController, NSWindowDelegate {

    private static var current: ScenarioEditor?

    static func show(_ scenario: Scenario) {
        current?.close()
        let editor = ScenarioEditor(scenario)
        current = editor
        editor.showWindow(nil)
        editor.window?.center()
        editor.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private var scenario: Scenario
    private let nameField = NSTextField()
    private let voiceToggle = NSSwitch()
    private let stepsList = NSStackView.vertical(spacing: 6, alignment: .leading)

    init(_ scenario: Scenario) {
        self.scenario = scenario
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 560),
                              styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        window.title = scenario.name.isEmpty ? "Новый сценарий" : scenario.name
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self

        let background = NSVisualEffectView()
        background.material = .sidebar
        background.blendingMode = .behindWindow
        background.state = .active
        window.contentView = background

        let column = NSStackView.vertical(spacing: 14, alignment: .leading)
        column.translatesAutoresizingMaskIntoConstraints = false
        background.addSubview(column)
        column.pin(to: background, insets: NSEdgeInsets(top: 44, left: 24, bottom: 20, right: 24))

        column.addArrangedSubview(makeLabel(scenario.name.isEmpty ? "Новый сценарий" : "Сценарий",
                                            font: Theme.rounded(24, .bold)))
        column.addArrangedSubview(makeLabel("Название", font: Theme.text(13, .medium)))
        nameField.stringValue = scenario.name
        nameField.placeholderString = "Например, «Рабочее место»"
        nameField.font = Theme.text(15)
        nameField.translatesAutoresizingMaskIntoConstraints = false
        column.addArrangedSubview(nameField)
        nameField.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true

        let voiceRow = NSStackView.horizontal(spacing: 10)
        voiceRow.alignment = .centerY
        voiceToggle.state = scenario.voice ? .on : .off
        voiceRow.addArrangedSubview(voiceToggle)
        voiceRow.addArrangedSubview(makeLabel("Запускать голосом: «Нора, <название>»", font: Theme.text(13)))
        column.addArrangedSubview(voiceRow)

        column.addArrangedSubview(makeCapsLabel("Шаги по порядку", size: 10.5))
        let scroll = NSScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        let holder = FlippedView()
        holder.translatesAutoresizingMaskIntoConstraints = false
        holder.addSubview(stepsList)
        stepsList.translatesAutoresizingMaskIntoConstraints = false
        stepsList.pin(to: holder)
        scroll.documentView = holder
        holder.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor).isActive = true
        column.addArrangedSubview(scroll)
        scroll.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 180).isActive = true
        scroll.setContentHuggingPriority(.init(1), for: .vertical)

        let add = NSStackView.horizontal(spacing: 6)
        add.addArrangedSubview(makePillButton("Приложение", symbol: "app.badge.plus", height: 30, target: self, action: #selector(addApp)))
        add.addArrangedSubview(makePillButton("Сайт", symbol: "globe", height: 30, target: self, action: #selector(addSite)))
        add.addArrangedSubview(makePillButton("Папка", symbol: "folder.badge.plus", height: 30, target: self, action: #selector(addFolder)))
        add.addArrangedSubview(makePillButton("Команда", symbol: "sparkles", height: 30, target: self, action: #selector(addCommand)))
        column.addArrangedSubview(add)

        let buttons = NSStackView.horizontal(spacing: 8)
        buttons.addArrangedSubview(NSView())
        buttons.addArrangedSubview(makePillButton("Отмена", height: 32, target: self, action: #selector(cancel)))
        buttons.addArrangedSubview(makePillButton("Сохранить", symbol: "checkmark", style: .accent, height: 32,
                                                  target: self, action: #selector(save)))
        column.addArrangedSubview(buttons)
        buttons.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        renderSteps()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    func windowWillClose(_ notification: Notification) {
        if Self.current === self { Self.current = nil }
    }

    private func renderSteps() {
        stepsList.arrangedSubviews.forEach { $0.removeFromSuperview() }
        if scenario.steps.isEmpty {
            stepsList.addArrangedSubview(makeLabel("Добавьте шаги кнопками ниже.", font: Theme.text(12.5), color: Theme.textMuted))
            return
        }
        defer { stepsList.superview?.scroll(.zero) }
        for (index, step) in scenario.steps.enumerated() {
            let row = NSStackView.horizontal(spacing: 10)
            row.alignment = .centerY
            row.wantsLayer = true
            row.layer?.cornerRadius = 10
            row.layer?.backgroundColor = Theme.veil(0.06).cgColor
            row.edgeInsets = NSEdgeInsets(top: 8, left: 12, bottom: 8, right: 8)
            row.addArrangedSubview(makeLabel("\(index + 1)", font: Theme.digits(12, .semibold), color: Theme.textMuted))
            row.addArrangedSubview(makeSymbol(step.symbol, size: 13, weight: .semibold, color: Theme.accent))
            let title = makeLabel(step.title, font: Theme.text(13.5, .medium))
            title.lineBreakMode = .byTruncatingTail
            title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            row.addArrangedSubview(title)
            row.addArrangedSubview(NSView())
            let up = makeCircleButton("arrow.up", diameter: 26, title: "Выше", target: self, action: #selector(moveStepUp(_:)))
            up.tag = index
            up.isEnabled = index > 0
            let remove = makeCircleButton("minus", diameter: 26, title: "Убрать шаг", tint: Theme.bad,
                                          target: self, action: #selector(removeStep(_:)))
            remove.tag = index
            row.addArrangedSubview(up)
            row.addArrangedSubview(remove)
            stepsList.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: stepsList.widthAnchor, constant: -4).isActive = true
        }
    }

    @objc private func moveStepUp(_ sender: NSButton) {
        guard sender.tag > 0 else { return }
        scenario.steps.swapAt(sender.tag, sender.tag - 1)
        renderSteps()
    }

    @objc private func removeStep(_ sender: NSButton) {
        guard scenario.steps.indices.contains(sender.tag) else { return }
        scenario.steps.remove(at: sender.tag)
        renderSteps()
    }

    @objc private func addApp() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.prompt = "Добавить"
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            scenario.steps.append(.init(kind: .app, title: url.deletingPathExtension().lastPathComponent, target: url.path))
        }
        renderSteps()
    }

    @objc private func addFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.prompt = "Добавить"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        scenario.steps.append(.init(kind: .folder, title: url.lastPathComponent, target: url.path))
        renderSteps()
    }

    @objc private func addSite() {
        guard let text = ask("Сайт", hint: "youtube.com или https://…") else { return }
        let host = URL(string: text.contains("://") ? text : "https://" + text)?.host ?? text
        scenario.steps.append(.init(kind: .site, title: host.replacingOccurrences(of: "www.", with: ""), target: text))
        renderSteps()
    }

    @objc private func addCommand() {
        guard let text = ask("Команда Норе", hint: "громкость 30, включи музыку, тёмная тема…") else { return }
        scenario.steps.append(.init(kind: .command, title: text, target: text))
        renderSteps()
    }

    private func ask(_ title: String, hint: String) -> String? {
        let alert = NSAlert()
        alert.messageText = title
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        field.placeholderString = hint
        alert.accessoryView = field
        alert.addButton(withTitle: "Добавить")
        alert.addButton(withTitle: "Отмена")
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        let text = field.stringValue.trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? nil : text
    }

    @objc private func cancel() { close() }

    @objc private func save() {
        let name = nameField.stringValue.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else {
            nameField.becomeFirstResponder()
            NSSound.beep()
            return
        }
        scenario.name = name
        scenario.voice = voiceToggle.state == .on
        ScenarioStore.save(scenario)
        Monitor.shared.toast("Сценарий «\(name)» сохранён")
        close()
    }
}

/// Документ прокрутки, растущий вниз.
final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}
