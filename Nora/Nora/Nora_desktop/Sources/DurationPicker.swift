import AppKit

// MARK: - Время таймера: часы, минуты, секунды

/// Три колонки как в таймере iPhone: крупная цифра, стрелки ▲▼ и подпись.
/// Меняется стрелками, колёсиком мыши или прокруткой трекпада над колонкой.
final class DurationPicker: NSView {

    private(set) var hours = 0
    private(set) var minutes = 5
    private(set) var seconds = 0
    private var columns: [DurationColumn] = []

    var totalSeconds: Int { hours * 3600 + minutes * 60 + seconds }

    init(minutes: Int = 5) {
        self.minutes = minutes
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        let row = NSStackView.horizontal(spacing: 6)
        row.distribution = .fillEqually
        row.translatesAutoresizingMaskIntoConstraints = false
        let specs: [(String, Int, ReferenceWritableKeyPath<DurationPicker, Int>)] = [
            ("ч", 23, \.hours), ("мин", 59, \.minutes), ("с", 59, \.seconds),
        ]
        for (unit, limit, path) in specs {
            let column = DurationColumn(unit: unit, limit: limit, value: self[keyPath: path])
            column.onChange = { [weak self] value in self?[keyPath: path] = value }
            columns.append(column)
            row.addArrangedSubview(column)
        }
        addSubview(row)
        row.pin(to: self)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    func set(hours: Int, minutes: Int, seconds: Int) {
        self.hours = hours
        self.minutes = minutes
        self.seconds = seconds
        for (column, value) in zip(columns, [hours, minutes, seconds]) { column.value = value }
    }
}

/// «1 ч 20 мин 5 с» — для названия таймера.
func durationTitle(_ total: Int) -> String {
    let h = total / 3600, m = (total % 3600) / 60, s = total % 60
    var parts: [String] = []
    if h > 0 { parts.append("\(h) ч") }
    if m > 0 { parts.append("\(m) мин") }
    if s > 0 || parts.isEmpty { parts.append("\(s) с") }
    return parts.joined(separator: " ")
}

private final class DurationColumn: NSView {

    var onChange: ((Int) -> Void)?
    var value: Int {
        didSet { number.stringValue = String(format: "%02d", value) }
    }
    private let limit: Int
    private let number = makeLabel("00", font: Theme.rounded(30, .bold), align: .center)
    private var scrollAccumulator: CGFloat = 0

    init(unit: String, limit: Int, value: Int) {
        self.limit = limit
        self.value = value
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = Instrument.radius
        layer?.borderWidth = 1
        layer?.borderColor = Instrument.rule.cgColor
        layer?.backgroundColor = Instrument.well.cgColor
        number.stringValue = String(format: "%02d", value)
        number.font = Instrument.digits(26, .medium)
        number.textColor = Instrument.ink
        let up = makeCircleButton("chevron.up", diameter: 20, title: "Больше", tint: Instrument.inkFaint, style: .ghost,
                                  target: self, action: #selector(increase))
        let down = makeCircleButton("chevron.down", diameter: 20, title: "Меньше", tint: Instrument.inkFaint, style: .ghost,
                                    target: self, action: #selector(decrease))
        let caption = Instrument.capsLabel(unit, color: Instrument.inkFaint, size: 8.5)
        caption.alignment = .center
        let stack = NSStackView.vertical(spacing: 0, alignment: .centerX)
        stack.addArrangedSubview(up)
        stack.addArrangedSubview(number)
        stack.addArrangedSubview(down)
        stack.addArrangedSubview(caption)
        stack.setCustomSpacing(4, after: down)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        stack.pin(to: self, insets: NSEdgeInsets(top: 4, left: 4, bottom: 8, right: 4))
        setAccessibilityLabel(unit)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    private func step(_ delta: Int) {
        value = (value + delta + limit + 1) % (limit + 1)
        onChange?(value)
    }

    @objc private func increase() { step(1) }
    @objc private func decrease() { step(-1) }

    /// Колёсико и прокрутка: вверх — больше, вниз — меньше, как барабан на iPhone.
    override func scrollWheel(with event: NSEvent) {
        scrollAccumulator += event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 0.08 : 1)
        while abs(scrollAccumulator) >= 1 {
            step(scrollAccumulator > 0 ? 1 : -1)
            scrollAccumulator -= scrollAccumulator > 0 ? 1 : -1
        }
    }
}
