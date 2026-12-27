import AppKit

let document = NSView()
let viewport = ScreenViewport(document: document)
let root = NSView(frame: NSRect(x: 0, y: 0, width: 1060, height: 700))
root.addSubview(viewport)
NSLayoutConstraint.activate([
    viewport.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 248),
    viewport.trailingAnchor.constraint(equalTo: root.trailingAnchor),
    viewport.topAnchor.constraint(equalTo: root.topAnchor, constant: 38),
    viewport.bottomAnchor.constraint(equalTo: root.bottomAnchor),
    document.heightAnchor.constraint(equalToConstant: 1000)
])
let longLabel = NSTextField(labelWithString: String(repeating: "кастомизация ", count: 80))
longLabel.translatesAutoresizingMaskIntoConstraints = false
document.addSubview(longLabel)
NSLayoutConstraint.activate([
    longLabel.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: 24),
    longLabel.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -24),
    longLabel.topAnchor.constraint(equalTo: document.topAnchor, constant: 16)
])

for width in [1060.0, 1440, 1520, 860, 1200, 1060] {
    root.setFrameSize(NSSize(width: width, height: 700))
    root.layoutSubtreeIfNeeded()
    viewport.layoutSubtreeIfNeeded()
    precondition(abs(root.frame.width - width) <= 0.5, "A section resized the root window")
    precondition(abs(viewport.frame.maxX - root.bounds.maxX) <= 0.5, "Viewport extends beyond window")
    precondition(abs(document.frame.width - viewport.contentView.bounds.width) <= 0.5, "Document width did not follow viewport")
    precondition(longLabel.frame.maxX <= document.bounds.maxX, "Long content spilled past the document")
}
print("Viewport and long content stay inside the window at six widths")
