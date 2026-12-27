import AppKit

/// Keep the document width independent of the window's layout constraints.
final class ScreenViewport: NSScrollView {
    private var documentWidth: NSLayoutConstraint?

    init(document: NSView) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        drawsBackground = false
        hasVerticalScroller = true
        autohidesScrollers = true
        scrollerStyle = .overlay
        documentView = document
        document.translatesAutoresizingMaskIntoConstraints = false
        let width = document.widthAnchor.constraint(equalToConstant: 600)
        width.isActive = true
        documentWidth = width
        contentView.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(syncDocumentWidth),
                                               name: NSView.frameDidChangeNotification, object: contentView)
        syncDocumentWidth()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    @objc func syncDocumentWidth() {
        let width = contentView.bounds.width
        guard let documentWidth, width > 0, abs(documentWidth.constant - width) > 0.5 else { return }
        documentWidth.constant = width
    }
}
