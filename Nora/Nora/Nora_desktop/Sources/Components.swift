import AppKit
import SwiftUI

// MARK: - Индикатор значения

/// Полоска заполнения с цветом по порогу. Рисуется вручную — это даёт
/// одинаковые скругления и мягкий градиент заливки.
final class BarView: NSView {

    private let barHeight: CGFloat

    var ratio: Double = 0 { didSet { needsDisplay = true } }
    var tint: NSColor = Theme.accent { didSet { needsDisplay = true } }

    init(height: CGFloat = 6) {
        barHeight = height
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: height).isActive = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: barHeight)
    }

    override func draw(_ dirtyRect: NSRect) {
        let radius = bounds.height / 2

        let track = NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius)
        Theme.veil(0.09).setFill()
        track.fill()

        let clamped = max(0.0, min(1.0, ratio))
        guard clamped > 0.002 else { return }

        let width = max(bounds.width * CGFloat(clamped), bounds.height)
        let fillRect = NSRect(x: 0, y: 0, width: width, height: bounds.height)
        let fill = NSBezierPath(roundedRect: fillRect, xRadius: radius, yRadius: radius)

        tint.setFill()
        fill.fill()
    }
}

// MARK: - Плитка показателя

/// Иконка, подпись, крупное значение, необязательная полоска или график
/// и вторая строка-пояснение.
final class StatTile: NSView {

    private let valueLabel: NSTextField
    private let captionLabel: NSTextField
    private let subLabel: NSTextField
    private let bar: BarView?
    private let spark: SparklineView?
    private let iconHolder: NSView

    init(symbol: String, caption: String, value: String,
         withBar: Bool = false, withSpark: Bool = false,
         tint: NSColor = Theme.accent, height: CGFloat = 108) {

        valueLabel = makeLabel(value, font: Theme.digits(22, .semibold), color: Theme.text)
        captionLabel = makeCapsLabel(caption)
        subLabel = makeLabel("", font: Theme.text(11.5), color: Theme.textMuted)
        // Подписи не сжимаются: раньше при нехватке высоты строки «съезжали»
        // друг на друга, и значение с пояснением накладывались.
        valueLabel.setContentCompressionResistancePriority(.required, for: .vertical)
        subLabel.setContentCompressionResistancePriority(.required, for: .vertical)
        iconHolder = makeIconChip(symbol, box: 24, iconSize: DesignSystem.IconSize.inline, tint: tint)
        bar = withBar ? BarView() : nil
        spark = withSpark ? SparklineView() : nil

        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        let glass = DesignSystem.glassPanel(radius: Theme.radius)
        addSubview(glass)
        glass.frame = bounds
        glass.autoresizingMask = [.width, .height]

        let stack = NSStackView.vertical(spacing: 7, alignment: .leading)
        addSubview(stack)
        stack.pin(to: self, insets: NSEdgeInsets(top: 15, left: 15, bottom: 15, right: 15))

        let head = NSStackView.horizontal(spacing: 8)
        head.addArrangedSubview(iconHolder)
        head.addArrangedSubview(captionLabel)
        head.addArrangedSubview(NSView())
        stack.addArrangedSubview(head)
        head.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true

        stack.addArrangedSubview(valueLabel)
        stack.addArrangedSubview(subLabel)

        if let bar {
            bar.tint = tint
            stack.addArrangedSubview(bar)
            bar.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        if let spark {
            spark.tint = tint
            stack.addArrangedSubview(spark)
            spark.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
            spark.heightAnchor.constraint(equalToConstant: 34).isActive = true
        }

        widthAnchor.constraint(greaterThanOrEqualToConstant: 150).isActive = true
        // Высота — не меньше базовой, но плитка может подрасти под содержимое
        // (значение + пояснение + полоса), иначе строки наезжали друг на друга.
        heightAnchor.constraint(greaterThanOrEqualToConstant: max(height, 126)).isActive = true
    }

    func setValue(_ string: String, ratio: Double? = nil, tint: NSColor? = nil,
                  sub: String? = nil, spark sparkValues: [Double]? = nil) {
        valueLabel.stringValue = string
        if let ratio, let bar { bar.ratio = ratio }
        if let tint {
            bar?.tint = tint
            spark?.tint = tint
        }
        if let sub {
            subLabel.stringValue = sub
        }
        if let sparkValues, let spark {
            spark.values = sparkValues
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }
}

/// Компактная плитка-показатель: значок, крупное число и подпись.
/// Нужна для сводок в разделах — сколько записей, сколько куплено, сколько
/// осталось, — чтобы экран начинался с понятной картины, а не с пустого списка.
final class MiniStat: NSView {

    private let valueLabel: NSTextField
    private let captionLabel: NSTextField

    init(caption: String, symbol: String, tint: NSColor = Theme.accent, value: String = "—") {
        valueLabel = makeLabel(value, font: Theme.rounded(21, .bold), color: Theme.text)
        captionLabel = makeCapsLabel(caption)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        let glass = DesignSystem.glassPanel(radius: Theme.radiusSmall)
        addSubview(glass)
        glass.frame = bounds
        glass.autoresizingMask = [.width, .height]

        let row = NSStackView.horizontal(spacing: 10)
        row.alignment = .centerY
        row.addArrangedSubview(makeIconChip(symbol, box: 28, iconSize: 13, tint: tint))
        let text = NSStackView.vertical(spacing: 1, alignment: .leading)
        text.addArrangedSubview(valueLabel)
        text.addArrangedSubview(captionLabel)
        row.addArrangedSubview(text)
        row.addArrangedSubview(NSView())
        addSubview(row)
        row.pin(to: self, insets: NSEdgeInsets(top: 11, left: 13, bottom: 11, right: 13))
        heightAnchor.constraint(greaterThanOrEqualToConstant: 62).isActive = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    func set(_ value: String) {
        valueLabel.stringValue = value
    }
}

// MARK: - График

/// Сглаженный график по точкам истории с мягкой заливкой под линией.
final class SparklineView: NSView {
    var values: [Double] = [] { didSet { needsDisplay = true } }
    var tint: NSColor = Theme.accent

    /// Показывать заливку под линией.
    var filled = true

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard bounds.width > 2, bounds.height > 2 else { return }

        let points = normalisedPoints()
        guard points.count > 1 else {
            let line = NSBezierPath()
            line.move(to: NSPoint(x: 0, y: bounds.height / 2))
            line.line(to: NSPoint(x: bounds.width, y: bounds.height / 2))
            line.lineWidth = 1.5
            tint.withAlphaComponent(0.35).setStroke()
            line.stroke()
            return
        }

        let path = smoothPath(points)

        if filled, let first = points.first, let last = points.last, let area = path.copy() as? NSBezierPath {
            area.line(to: NSPoint(x: last.x, y: bounds.height))
            area.line(to: NSPoint(x: first.x, y: bounds.height))
            area.close()
            if let gradient = NSGradient(starting: tint.withAlphaComponent(0.30),
                                         ending: tint.withAlphaComponent(0.0)) {
                gradient.draw(in: area, angle: -90)
            }
        }

        path.lineWidth = 2
        path.lineJoinStyle = .round
        path.lineCapStyle = .round
        tint.setStroke()
        path.stroke()
    }

    private func normalisedPoints() -> [NSPoint] {
        guard values.count > 1 else { return [] }
        let maxValue = max(values.max() ?? 0.0001, 0.0001)
        let stepX = bounds.width / CGFloat(values.count - 1)
        let inset: CGFloat = 3
        let usable = max(bounds.height - inset * 2, 1)
        return values.enumerated().map { index, value in
            let x = CGFloat(index) * stepX
            let y = bounds.height - inset - CGFloat(value / maxValue) * usable
            return NSPoint(x: x, y: y)
        }
    }

    /// Сглаживание по схеме Catmull-Rom: линия без углов на изломах данных.
    private func smoothPath(_ points: [NSPoint]) -> NSBezierPath {
        let path = NSBezierPath()
        guard points.count > 1 else { return path }
        path.move(to: points[0])
        guard points.count > 2 else {
            path.line(to: points[1])
            return path
        }
        for index in 0..<(points.count - 1) {
            let p0 = points[max(index - 1, 0)]
            let p1 = points[index]
            let p2 = points[index + 1]
            let p3 = points[min(index + 2, points.count - 1)]

            let c1 = NSPoint(x: p1.x + (p2.x - p0.x) / 6, y: p1.y + (p2.y - p0.y) / 6)
            let c2 = NSPoint(x: p2.x - (p3.x - p1.x) / 6, y: p2.y - (p3.y - p1.y) / 6)
            path.curve(to: p2, controlPoint1: c1, controlPoint2: c2)
        }
        return path
    }
}

// MARK: - Строка с переключателем

final class ToggleRow: NSView {
    let toggle = NSSwitch()
    private var subtitleLabel: NSTextField?

    init(title: String, subtitle: String? = nil, symbol: String,
         isOn: Bool, tint: NSColor = Theme.accent, action: @escaping (Bool) -> Void) {
        subtitleLabel = nil
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        let icon = makeSymbol(symbol, size: 14, color: tint)
        icon.widthAnchor.constraint(equalToConstant: 18).isActive = true

        let textStack = NSStackView.vertical(spacing: 2, alignment: .leading)
        let titleLabel = makeLabel(title, font: Theme.text(13, .medium))
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        textStack.addArrangedSubview(titleLabel)
        textStack.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        if let subtitle {
            // Как makeNote: длинное пояснение переносится, а не задаёт ширину экрана —
            // иначе экран (и соседние) становились шире окна и съезжали вправо.
            let slabel = makeNote(subtitle)
            slabel.font = Theme.text(11)
            subtitleLabel = slabel
            textStack.addArrangedSubview(slabel)
        } else {
            subtitleLabel = nil
        }

        toggle.state = isOn ? .on : .off
        toggle.target = self
        toggle.action = #selector(changed)
        toggle.translatesAutoresizingMaskIntoConstraints = false
        self.action = action
        toggle.toolTip = title
        toggle.setAccessibilityLabel(title)

        let row = NSStackView.horizontal(spacing: 12)
        row.addArrangedSubview(icon)
        row.addArrangedSubview(textStack)
        row.addArrangedSubview(NSView())
        row.addArrangedSubview(toggle)
        addSubview(row)
        row.pin(to: self, insets: NSEdgeInsets(top: 5, left: 0, bottom: 5, right: 0))
        heightAnchor.constraint(greaterThanOrEqualToConstant: 32).isActive = true
    }

    /// Меняет пояснение под заголовком — например, по состоянию переключателя.
    func setSubtitle(_ text: String) {
        subtitleLabel?.stringValue = text
    }

    private var action: ((Bool) -> Void)?

    @objc private func changed() {
        action?(toggle.state == .on)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }
}

// MARK: - Строка сведений

func makeInfoRow(_ title: String, _ value: String) -> NSStackView {
    let row = NSStackView.horizontal(spacing: 10)
    row.addArrangedSubview(makeLabel(title, font: Theme.text(12.5), color: Theme.textDim))
    row.addArrangedSubview(NSView())
    row.addArrangedSubview(makeLabel(value, font: Theme.digits(12.5, .medium), color: Theme.text))
    return row
}

/// Тонкая линия-разделитель.
func makeDivider() -> NSView {
    let line = NSView()
    line.translatesAutoresizingMaskIntoConstraints = false
    line.wantsLayer = true
    line.layer?.backgroundColor = Theme.hairline.cgColor
    line.heightAnchor.constraint(equalToConstant: 1).isActive = true
    return line
}

/// Гибкая вертикальная распорка с минимальным приоритетом сжатия: делит
/// свободную высоту карточки и центрирует содержимое по вертикали.
func makeFlexSpacer() -> NSView {
    let v = NSView()
    v.translatesAutoresizingMaskIntoConstraints = false
    v.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .vertical)
    v.setContentCompressionResistancePriority(NSLayoutConstraint.Priority(1), for: .vertical)
    return v
}

// MARK: - Статусная плашка

/// Плашка состояния: цветная точка и текст. Живёт в шапке экрана.
final class StatusChipView: NSView {

    private let label = makeLabel("", font: Theme.text(11, .medium), color: Theme.textDim)
    private let dot = NSView()

    init(tint: NSColor = Theme.good, text: String = "") {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = 13
        layer?.cornerCurve = .continuous
        layer?.backgroundColor = Theme.veil(0.055).cgColor
        layer?.borderWidth = 1
        layer?.borderColor = Theme.strokeSoft.cgColor

        dot.translatesAutoresizingMaskIntoConstraints = false
        dot.wantsLayer = true
        dot.layer?.backgroundColor = tint.cgColor
        dot.layer?.cornerRadius = 3.5

        let row = NSStackView.horizontal(spacing: 7)
        row.addArrangedSubview(dot)
        row.addArrangedSubview(label)
        addSubview(row)
        row.pin(to: self, insets: NSEdgeInsets(top: 5, left: 11, bottom: 5, right: 12))

        NSLayoutConstraint.activate([
            dot.widthAnchor.constraint(equalToConstant: 7),
            dot.heightAnchor.constraint(equalToConstant: 7),
        ])
        label.stringValue = text
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    func set(_ text: String) { label.stringValue = text }

    func tint(_ color: NSColor) { dot.layer?.backgroundColor = color.cgColor }
}

// MARK: - Фон в стиле Luxify

/// Тёмно-синий градиент с мягкими световыми формами и виньеткой.
/// Рисуется на самом нижнем слое окна, чтобы просвечивать сквозь панели.
final class AuroraBackgroundView: NSView {
    var usesWorkspaceWallpaper = false
    private static let workspaceWallpaper = Bundle.main.url(forResource: "TahoeWallpaper", withExtension: "jpg")
        .flatMap(NSImage.init(contentsOf:))

    private let glows = (0..<3).map { _ in CAGradientLayer() }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = true
        for (index, glow) in glows.enumerated() {
            glow.type = .radial
            glow.startPoint = CGPoint(x: 0.5, y: 0.5)
            glow.endPoint = CGPoint(x: 1, y: 1)
            let color = index == 1 ? Theme.accentAlt : Theme.accent
            glow.colors = [color.withAlphaComponent(Theme.isLight ? 0.045 : 0.08).cgColor,
                           color.withAlphaComponent(0).cgColor]
            glow.locations = [0, 1]
            layer?.addSublayer(glow)
        }
        let center = NotificationCenter.default
        for name in [NSWindow.didChangeOcclusionStateNotification, NSWindow.didMiniaturizeNotification,
                     NSWindow.didDeminiaturizeNotification, NSApplication.didBecomeActiveNotification,
                     NSApplication.didResignActiveNotification, Theme.backgroundMotionChanged] {
            center.addObserver(self, selector: #selector(updateAmbientMotion), name: name, object: nil)
        }
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(updateAmbientMotion),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    deinit {
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateAmbientMotion()
    }

    @objc private func updateAmbientMotion() {
        if usesWorkspaceWallpaper { needsDisplay = true }
        let enabled = Theme.animatedBackground
        let animate = enabled && !Motion.off && window?.occlusionState.contains(.visible) == true
            && window?.isMiniaturized == false && NSApp?.isActive == true && !isHiddenOrHasHiddenAncestor
        for (index, glow) in glows.enumerated() {
            glow.isHidden = !enabled
            guard animate else {
                glow.removeAnimation(forKey: "nora.ambient")
                continue
            }
            guard glow.animation(forKey: "nora.ambient") == nil else { continue }
            let direction: CGFloat = index.isMultiple(of: 2) ? 1 : -1
            let drift = CABasicAnimation(keyPath: "transform")
            drift.fromValue = NSValue(caTransform3D: CATransform3DMakeTranslation(-36 * direction, -24, 0))
            var destination = CATransform3DMakeTranslation(48 * direction, 32, 0)
            destination = CATransform3DScale(destination, 1.14, 1.14, 1)
            drift.toValue = NSValue(caTransform3D: destination)
            drift.duration = 18 + Double(index) * 5
            drift.autoreverses = true
            drift.repeatCount = .infinity
            drift.timingFunction = CAMediaTimingFunction(controlPoints: 0.77, 0, 0.175, 1)
            glow.add(drift, forKey: "nora.ambient")
        }
    }

    override var isOpaque: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let size = bounds.size
        guard size.width > 1, size.height > 1 else { return }

        // Своё фото на фоне — важнее цвета.
        if BackgroundPhoto.draw(in: bounds) { return }

        // Свой цвет фона (зона «Фон»): если задан — заливаем им весь фон целиком.
        if let custom = Theme.customBackground {
            custom.setFill()
            dirtyRect.fill()
            return
        }

        if usesWorkspaceWallpaper {
            drawWorkspaceWallpaper()
        } else {
            Theme.auroraBottom.setFill()
            dirtyRect.fill()
        }
    }

    private func drawWorkspaceWallpaper() {
        let light = Theme.isLight
        let base = DesignSystem.canvas.resolve(light)
        base.setFill()
        bounds.fill()
        let accessibility = NSWorkspace.shared
        guard !accessibility.accessibilityDisplayShouldReduceTransparency,
              !accessibility.accessibilityDisplayShouldIncreaseContrast,
              let wallpaper = Self.workspaceWallpaper, wallpaper.size.width > 0, wallpaper.size.height > 0 else { return }
        let scale = max(bounds.width / wallpaper.size.width, bounds.height / wallpaper.size.height)
        let width = wallpaper.size.width * scale
        let height = wallpaper.size.height * scale
        wallpaper.draw(in: CGRect(x: bounds.midX - width / 2, y: bounds.midY - height / 2, width: width, height: height),
                       from: .zero, operation: .sourceOver, fraction: light ? 0.13 : 0.24)
    }

    override func layout() {
        super.layout()
        let diameter = max(bounds.width, bounds.height) * 0.72
        let centers: [CGPoint] = [CGPoint(x: 0.82, y: 0.9), CGPoint(x: 0.12, y: 0.28), CGPoint(x: 0.6, y: 0.05)]
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (glow, center) in zip(glows, centers) {
            glow.frame = CGRect(x: bounds.width * center.x - diameter / 2,
                                y: bounds.height * center.y - diameter / 2,
                                width: diameter, height: diameter)
        }
        CATransaction.commit()
        updateAmbientMotion()
        needsDisplay = true
    }
}

// MARK: - Круговой прогресс

/// Круговой счётчик времени: кольцо заполнено в начале и убывает по ходу
/// отсчёта, в центре — сколько осталось. Так видно, что таймер идёт,
/// не вчитываясь в цифры.
final class RingView: NSView {

    /// Доля заполнения: 1 — полный круг, 0 — пусто.
    var progress: Double = 1 { didSet { needsDisplay = true } }
    var tint: NSColor = Theme.accent { didSet { needsDisplay = true } }

    private let caption: NSTextField
    private let lineWidth: CGFloat

    init(diameter: CGFloat = 62, lineWidth: CGFloat = 5) {
        caption = makeLabel("", font: Theme.digits(diameter * 0.2, .bold),
                            color: Theme.text, align: .center)
        self.lineWidth = lineWidth
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true

        addSubview(caption)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: diameter),
            heightAnchor.constraint(equalToConstant: diameter),
            caption.centerXAnchor.constraint(equalTo: centerXAnchor),
            caption.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    /// Подпись в центре — обычно оставшееся время.
    var text: String {
        get { caption.stringValue }
        set { caption.stringValue = newValue }
    }

    override func draw(_ dirtyRect: NSRect) {
        let pad = lineWidth / 2 + 1
        let side = min(bounds.width, bounds.height) - pad * 2
        guard side > 6 else { return }
        let center = NSPoint(x: bounds.midX, y: bounds.midY)
        let radius = side / 2

        let track = NSBezierPath()
        track.appendArc(withCenter: center, radius: radius, startAngle: 0, endAngle: 360)
        track.lineWidth = lineWidth
        Theme.veil(0.10).setStroke()
        track.stroke()

        let clamped = max(0, min(1, progress))
        guard clamped > 0.002 else { return }

        // Дуга начинается сверху и убывает по часовой стрелке.
        let arc = NSBezierPath()
        arc.appendArc(withCenter: center, radius: radius,
                      startAngle: 90, endAngle: 90 - 360 * CGFloat(clamped),
                      clockwise: true)
        arc.lineWidth = lineWidth
        arc.lineCapStyle = .round
        tint.setStroke()
        arc.stroke()
    }
}

// MARK: - Скелетон загрузки

/// Заглушка на время загрузки: несколько полупрозрачных полос вместо пустоты,
/// чтобы экран не выглядел сломанным, пока нет ответа из сети.
final class SkeletonView: NSView {

    private let bars = NSStackView.vertical(spacing: 10, alignment: .leading)
    private var pulse: Timer?
    private var phase = 0

    init(rows: Int = 3, height: CGFloat = 14) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        var factors: [CGFloat] = []
        for index in 0..<max(1, rows) {
            let bar = NSView()
            bar.translatesAutoresizingMaskIntoConstraints = false
            bar.wantsLayer = true
            bar.layer?.cornerRadius = height / 2
            bar.layer?.cornerCurve = .continuous
            bar.layer?.backgroundColor = Theme.veil(0.10).cgColor
            bar.heightAnchor.constraint(equalToConstant: height).isActive = true
            // Последняя полоса короче — заглушка выглядит живой, а не таблицей.
            factors.append(index == rows - 1 ? 0.55 : (index % 2 == 0 ? 0.95 : 0.75))
            bars.addArrangedSubview(bar)
        }
        addSubview(bars)
        bars.pin(to: self)

        /* Ширину полос задаём только теперь: если активировать ограничение
           «полоса — заглушка» раньше, у них ещё нет общего предка, и AppKit
           ругается, а окно не строится. */
        for (index, bar) in bars.arrangedSubviews.enumerated() {
            bar.widthAnchor.constraint(equalTo: widthAnchor, multiplier: factors[index]).isActive = true
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    deinit { pulse?.invalidate() }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else {
            pulse?.invalidate()
            pulse = nil
            return
        }
        guard pulse == nil else { return }
        let timer = Timer(timeInterval: 0.55, repeats: true) { [weak self] _ in self?.step() }
        RunLoop.main.add(timer, forMode: .common)
        pulse = timer
    }

    /// Мягкая пульсация. Если система просит меньше движения — не мигаем.
    private func step() {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        phase = (phase + 1) % 2
        let alpha: CGFloat = phase == 0 ? 0.10 : 0.17
        for bar in bars.arrangedSubviews {
            bar.layer?.backgroundColor = Theme.veil(alpha).cgColor
        }
    }
}

// MARK: - Тост

/// Плашка внизу окна, как у Apple: капсула цвета виджетов, значок по смыслу и мягкий выезд снизу.
final class ToastOverlay: NSView {

    static let shared = ToastOverlay()

    private let content = NSHostingView(rootView: Toast(message: ""))
    private var dismissTimer: Timer?
    private var presentation = 0

    private init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        content.pin(to: self)
        isHidden = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    func updateZoneColor() { content.needsDisplay = true }

    /// Предупреждение (что-то не вышло) — такие плашки показываем всегда.
    static func isWarning(_ text: String) -> Bool {
        let low = text.lowercased()
        return ["не получилось", "не удалось", "ошибк", "нет ключа", "не нашл", "не найден", "не заиграл", "без входа"]
            .contains { low.contains($0) }
    }

    private static func symbol(for text: String) -> (String, NSColor) {
        let low = text.lowercased()
        if isWarning(text) {
            return ("exclamationmark.triangle.fill", Theme.warn)
        }
        if ["удален", "удалён", "убран", "забыт"].contains(where: { low.contains($0) }) { return ("trash.fill", Theme.textDim) }
        if ["готово", "сохран", "добавлен", "подключ", "создан", "обновлен", "✓"].contains(where: { low.contains($0) }) {
            return ("checkmark.circle.fill", Theme.good)
        }
        return ("sparkles", Theme.customChat ?? Theme.accent)
    }

    private var anchors: [NSLayoutConstraint] = []

    /// Показывает плашку. `centerOver` — область, над которой её центрировать:
    /// окно пересобирается при смене темы, поэтому плашка переезжает в актуальный хост.
    func show(_ text: String, in host: NSView, centerOver anchor: NSView? = nil,
              onUndo: (() -> Void)? = nil) {
        dismissTimer?.invalidate()
        presentation += 1
        let current = presentation
        let center = anchor ?? host
        NSLayoutConstraint.deactivate(anchors)
        if superview !== host {
            removeFromSuperview()
            host.addSubview(self)
        }
        anchors = [
            centerXAnchor.constraint(equalTo: center.centerXAnchor),
            bottomAnchor.constraint(equalTo: center.bottomAnchor, constant: -NoraUI.Space.section),
            widthAnchor.constraint(lessThanOrEqualTo: center.widthAnchor, constant: -NoraUI.Space.section)
        ]
        NSLayoutConstraint.activate(anchors)
        content.rootView = Toast(message: text, symbol: Self.symbol(for: text).0, onUndo: onUndo)
        content.invalidateIntrinsicContentSize()
        isHidden = false
        dismissTimer = Timer.scheduledTimer(withTimeInterval: onUndo == nil ? 3 : 8, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.presentation == current else { return }
                self.isHidden = true
            }
        }
    }
}

// MARK: - Пилюли с переносом

/// Ряд вьюшек с переносом, как теги: не влезли в строку — переходят на следующую.
/// Высота считается по ширине, поэтому в узком окне ничего не обрезается.
final class FlowLayoutView: NSView {

    var spacing: CGFloat = 6
    var lineSpacing: CGFloat = 6
    private var items: [NSView] = []
    private var height: CGFloat = 0

    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    func setViews(_ views: [NSView]) {
        items.forEach { $0.removeFromSuperview() }
        items = views
        for view in views {
            // Место задаём сами рамкой; собственные ограничения размера у вьюшки остаются.
            view.translatesAutoresizingMaskIntoConstraints = true
            addSubview(view)
        }
        height = 0
        invalidateIntrinsicContentSize()
        needsLayout = true
    }

    /// Раскладывает по строкам для ширины width и возвращает общую высоту.
    @discardableResult
    private func arrange(width: CGFloat, apply: Bool) -> CGFloat {
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0
        for view in items {
            let size = view.fittingSize
            if x > 0, x + size.width > width {
                x = 0
                y += line + lineSpacing
                line = 0
            }
            if apply { view.frame = NSRect(x: x, y: y, width: min(size.width, width), height: size.height) }
            x += size.width + spacing
            line = max(line, size.height)
        }
        return items.isEmpty ? 0 : y + line
    }

    override func layout() {
        super.layout()
        let needed = arrange(width: bounds.width, apply: true)
        if abs(needed - height) > 0.5 {
            height = needed
            invalidateIntrinsicContentSize()
        }
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: height > 0 ? height : arrange(width: max(bounds.width, 320), apply: false))
    }
}
