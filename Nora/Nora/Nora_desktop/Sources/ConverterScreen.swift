import AppKit

final class ConverterScreen: ScreenView, NSTextFieldDelegate {
    private let category = NSPopUpButton()
    private let source = NSPopUpButton()
    private let target = NSPopUpButton()
    private let amount = NSTextField(string: "100")
    private let result = makeLabel("—", font: Instrument.digits(34), color: Theme.text)
    private let explanation = makeLabel("", font: Theme.text(13), color: Theme.textDim)
    private let rateStatus = makeLabel("", font: Theme.text(12), color: Theme.textDim)
    private let history = NSStackView.vertical(spacing: 0, alignment: .leading)
    private let copy = NSButton(title: "Скопировать", target: nil, action: nil)
    private var entries: [String] = []
    private var resultText: String?
    private var signature = ""
    private var requestedRates = false
    private var selectedCategory: ConverterEngine.Category { ConverterEngine.Category.allCases[max(0, category.indexOfSelectedItem)] }

    init() {
        super.init(title: "Конвертер", subtitle: "Валюты и единицы измерения", symbol: "arrow.left.arrow.right")
        useInstrumentHeader()
        category.addItems(withTitles: ConverterEngine.Category.allCases.map(\.rawValue))
        category.target = self; category.action = #selector(categoryChanged)
        sizeWorkspaceControl(category)
        category.setAccessibilityLabel("Категория преобразования")
        let toolbar = NSStackView.horizontal(spacing: 12)
        toolbar.addArrangedSubview(category)
        toolbar.addArrangedSubview(NSView())
        let update = NSButton(title: "Обновить курсы", target: self, action: #selector(updateRates))
        update.bezelStyle = .rounded
        sizeWorkspaceControl(update)
        toolbar.addArrangedSubview(update)
        addRow(toolbar)

        let workspace = Instrument.plateView()
        let column = NSStackView.vertical(spacing: 18, alignment: .leading)
        workspace.addSubview(column)
        column.pin(to: workspace, insets: NSEdgeInsets(top: 24, left: 24, bottom: 24, right: 24))
        amount.font = Instrument.digits(32)
        amount.isBordered = false; amount.drawsBackground = false
        amount.textColor = Theme.text; amount.delegate = self
        amount.target = self; amount.action = #selector(saveCalculation)
        amount.setAccessibilityLabel("Исходное значение")
        amount.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        source.setAccessibilityLabel("Исходная единица")
        target.setAccessibilityLabel("Единица результата")
        for control in [source, target] {
            sizeWorkspaceControl(control)
            control.target = self; control.action = #selector(unitsChanged)
            control.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        addValueRow("Из", value: amount, units: source, into: column)
        let between = NSStackView.horizontal(spacing: 12)
        let rule = Instrument.ruleView()
        between.addArrangedSubview(rule)
        let swap = NSButton(title: "Поменять местами", target: self, action: #selector(swapUnits))
        swap.bezelStyle = .rounded
        sizeWorkspaceControl(swap)
        between.addArrangedSubview(swap)
        between.alignment = .centerY
        column.addArrangedSubview(between)
        between.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        result.lineBreakMode = .byTruncatingTail
        result.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        result.setAccessibilityLabel("Результат преобразования")
        addValueRow("В", value: result, units: target, into: column)
        explanation.lineBreakMode = .byWordWrapping; explanation.maximumNumberOfLines = 3
        column.addArrangedSubview(explanation)
        explanation.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        let actions = NSStackView.horizontal(spacing: DesignSystem.Spacing.control)
        copy.target = self; copy.action = #selector(copyResult); copy.bezelStyle = .rounded
        sizeWorkspaceControl(copy)
        actions.addArrangedSubview(copy)
        let save = NSButton(title: "В историю", target: self, action: #selector(saveCalculation))
        save.bezelStyle = .rounded
        sizeWorkspaceControl(save)
        actions.addArrangedSubview(save)
        column.addArrangedSubview(actions)
        addRow(workspace)
        rateStatus.lineBreakMode = .byWordWrapping; rateStatus.maximumNumberOfLines = 3
        addRow(rateStatus)
        let heading = NSStackView.horizontal(spacing: 12)
        heading.addArrangedSubview(makeLabel("История расчётов", font: Theme.text(13)))
        heading.addArrangedSubview(NSView())
        let clear = NSButton(title: "Очистить", target: self, action: #selector(clearHistory))
        clear.bezelStyle = .rounded
        sizeWorkspaceControl(clear)
        heading.addArrangedSubview(clear)
        addRow(heading); addRow(history)
        categoryChanged(); renderHistory()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    private func addValueRow(_ title: String, value: NSView, units: NSView, into stack: NSStackView) {
        let label = makeLabel(title, font: Theme.text(12), color: Theme.textDim)
        stack.addArrangedSubview(label)
        let row = NSStackView.horizontal(spacing: 20)
        row.alignment = .centerY
        row.addArrangedSubview(value); row.addArrangedSubview(units)
        units.widthAnchor.constraint(equalTo: row.widthAnchor, multiplier: 0.40).isActive = true
        stack.addArrangedSubview(row)
        row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }
    @objc private func categoryChanged() {
        let units = ConverterEngine.units(selectedCategory)
        for popup in [source, target] {
            popup.removeAllItems(); popup.addItems(withTitles: units.map { "\($0.title) (\($0.id))" })
        }
        source.selectItem(at: selectedCategory == .currency ? 1 : 0)
        target.selectItem(at: selectedCategory == .currency ? 0 : 1)
        calculate()
    }
    func controlTextDidChange(_ obj: Notification) { calculate() }
    @objc private func unitsChanged() { calculate() }
    @objc private func swapUnits() {
        let a = source.indexOfSelectedItem
        source.selectItem(at: target.indexOfSelectedItem); target.selectItem(at: a)
        if let resultText { amount.stringValue = resultText }
        calculate()
    }
    private func calculate() {
        let units = ConverterEngine.units(selectedCategory)
        guard units.indices.contains(source.indexOfSelectedItem), units.indices.contains(target.indexOfSelectedItem) else { return }
        let from = units[source.indexOfSelectedItem].id, to = units[target.indexOfSelectedItem].id
        do {
            guard let value = ConverterEngine.parse(amount.stringValue) else { throw ConverterEngine.Failure.number }
            let converted = try ConverterEngine.convert(value, category: selectedCategory, from: from, to: to,
                                                        rate: Monitor.shared.rate(from, to))
            let formatted = ConverterEngine.formatted(converted)
            resultText = formatted
            Motion.crossfade(result, to: formatted + " " + to, rise: 0)
            explanation.stringValue = "\(ConverterEngine.formatted(value)) \(from) = \(formatted) \(to)"
            explanation.textColor = Theme.textDim
            copy.isEnabled = true
        } catch {
            resultText = nil; result.stringValue = "—"; copy.isEnabled = false
            explanation.stringValue = error.localizedDescription
            explanation.textColor = Theme.textDim
        }
        renderRateStatus()
    }
    private func renderRateStatus() {
        rateStatus.isHidden = selectedCategory != .currency
        let m = Monitor.shared
        let date = m.ratesUpdated.map { DateFormatter.localizedString(from: $0, dateStyle: .medium, timeStyle: .short) }
        let stale = m.ratesUpdated.map { Date().timeIntervalSince($0) > 36 * 3600 } ?? false
        var text = "Источник: ExchangeRate-API. "
        if let date { text += "Курс от \(date). " }
        if m.ratesLoading { text += "Обновляем…" }
        else if date == nil { text += "Курсы ещё не загружены." }
        else if stale { text += "Курс устарел — обновите перед расчётом." }
        else { text += "Справочный курс, без комиссии банка." }
        rateStatus.stringValue = text
    }
    override func refresh(_ monitor: Monitor) {
        super.refresh(monitor)
        if !requestedRates { requestedRates = true; monitor.refreshRates() }
        let next = "\(monitor.ratesLoading)|\(monitor.ratesUpdated?.timeIntervalSince1970 ?? 0)"
        if next != signature { signature = next; calculate() }
    }
    @objc private func updateRates() { Monitor.shared.refreshRates(); renderRateStatus() }
    @objc private func copyResult() {
        guard let resultText else { return }
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(resultText, forType: .string)
        Monitor.shared.toast("Результат скопирован")
    }
    @objc private func saveCalculation() {
        calculate(); guard resultText != nil else { return }
        let line = explanation.stringValue
        entries.removeAll { $0 == line }; entries.insert(line, at: 0)
        entries = Array(entries.prefix(8)); renderHistory(); Motion.fadeIn(history)
    }
    @objc private func clearHistory() { entries.removeAll(); renderHistory() }
    private func renderHistory() {
        history.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for line in entries.isEmpty ? ["Сохраните расчёт, чтобы вернуться к нему в этой сессии."] : entries {
            let row = makeLabel(line, font: Theme.text(13), color: entries.isEmpty ? Theme.textDim : Theme.text)
            row.lineBreakMode = .byWordWrapping; row.maximumNumberOfLines = 2
            history.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: history.widthAnchor).isActive = true
            history.setCustomSpacing(12, after: row)
        }
    }
}
