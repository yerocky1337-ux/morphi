import AppKit

extension Notification.Name {
    static let noraPetScaleChanged = Notification.Name("noraPetScaleChanged")
}

/// Один и тот же ползунок в разделе «Аватар» и в настройках.
final class PetSizeControl: NSStackView {
    private let slider = NSSlider()
    private let percent = makeLabel("", font: Theme.digits(12), color: Theme.textDim)

    init(compact: Bool) {
        super.init(frame: .zero)
        orientation = .vertical
        alignment = .leading
        spacing = compact ? 4 : 8
        translatesAutoresizingMaskIntoConstraints = false
        let title = "Размер аватара на рабочем столе"
        let heading = NSStackView.horizontal(spacing: 8)
        heading.alignment = .centerY
        if !compact {
            heading.addArrangedSubview(makeSymbol("arrow.up.left.and.arrow.down.right", size: 13, color: Theme.textDim))
        }
        heading.addArrangedSubview(makeLabel(compact ? "Размер на столе" : title, font: Theme.text(13, .medium)))
        heading.addArrangedSubview(NSView())
        heading.addArrangedSubview(percent)
        slider.minValue = PetScale.range.lowerBound * 100
        slider.maxValue = PetScale.range.upperBound * 100
        slider.target = self
        slider.action = #selector(changed)
        slider.isContinuous = true
        slider.translatesAutoresizingMaskIntoConstraints = false
        slider.setAccessibilityLabel(title)
        slider.toolTip = "Размер аватара от \(PetScale.minimumPercent)% до \(PetScale.maximumPercent)%"
        slider.setContentHuggingPriority(.defaultLow, for: .horizontal)
        addArrangedSubview(heading)
        addArrangedSubview(slider)
        NSLayoutConstraint.activate([
            heading.widthAnchor.constraint(equalTo: widthAnchor),
            slider.widthAnchor.constraint(equalTo: widthAnchor)
        ])
        NotificationCenter.default.addObserver(self, selector: #selector(syncScale),
                                               name: .noraPetScaleChanged, object: nil)
        syncScale()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    @objc private func changed() {
        let next = slider.doubleValue.rounded()
        slider.doubleValue = next
        PetWindowController.setScale(next / 100)
    }

    @objc private func syncScale() {
        let value = Int((PetWindowController.scale * 100).rounded())
        slider.doubleValue = Double(value)
        percent.stringValue = "\(value)%"
        slider.setAccessibilityValueDescription("\(value)%")
    }
}
