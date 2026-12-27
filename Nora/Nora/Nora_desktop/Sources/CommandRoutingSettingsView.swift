import AppKit

@MainActor
final class CommandRoutingSettingsView: NSView {
    init() {
        super.init(frame: .zero)
        let column = NSStackView.vertical(spacing: NoraUI.Space.small, alignment: .leading)
        addSubview(column)
        column.pin(to: self)

        let description = makeFlowLabel("Куда перейти по команде «Открой музыку». Если в команде указан сервис, Нора откроет его.",
                                        font: Theme.text(12), color: Theme.textMuted)
        column.addArrangedSubview(description)
        description.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true

        for input in VoiceCommands.CommandInput.allCases {
            let label = makeLabel(input.title, font: Theme.text(13, .medium))
            let destination = NSPopUpButton(frame: .zero, pullsDown: false)
            destination.translatesAutoresizingMaskIntoConstraints = false
            destination.identifier = NSUserInterfaceItemIdentifier(input.rawValue)
            destination.setAccessibilityLabel("Открывать музыку: \(input.title.lowercased())")
            destination.target = self
            destination.action = #selector(destinationChanged(_:))
            for option in VoiceCommands.MusicDestination.allCases {
                destination.addItem(withTitle: option.title)
                destination.lastItem?.representedObject = option.rawValue
            }
            destination.selectItem(withTitle: input.musicDestination().title)
            sizeWorkspaceControl(destination)

            let row = NSStackView.horizontal(spacing: NoraUI.Space.control)
            row.alignment = .centerY
            [label, NSView(), destination].forEach(row.addArrangedSubview)
            column.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        }
    }

    required init?(coder: NSCoder) { nil }

    @objc private func destinationChanged(_ sender: NSPopUpButton) {
        guard let inputID = sender.identifier?.rawValue, let input = VoiceCommands.CommandInput(rawValue: inputID),
              let value = sender.selectedItem?.representedObject as? String,
              let destination = VoiceCommands.MusicDestination(rawValue: value) else { return }
        input.setMusicDestination(destination)
    }
}
