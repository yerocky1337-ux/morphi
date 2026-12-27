import AppKit
import WebKit

// MARK: - Клип внутри Норы

/// Клип с YouTube открывается слоем поверх окна Норы — как текст песни с Genius, а не в браузере.
/// Сначала встроенный плеер YouTube; если владелец клипа запретил встраивание (так у многих
/// официальных клипов), в том же слое открывается страница клипа на YouTube.
/// Музыка Норы на время клипа встаёт на паузу и после закрытия играет дальше.
enum ClipViewer {

    static func show(video: URL, title: String, artist: String, over host: NSView) {
        closer.dismiss(animated: false)
        guard let id = videoID(video) else { NSWorkspace.shared.open(video); return }

        // Две песни разом не играют: музыку Норы — на паузу, после клипа — снова играть.
        let monitor = Monitor.shared
        closer.resumeMusic = monitor.isPlaying
        if monitor.isPlaying { monitor.togglePlay() }

        let root = ClipLayer()
        root.translatesAutoresizingMaskIntoConstraints = false
        root.wantsLayer = true
        root.layer?.backgroundColor = NSColor.black.cgColor
        root.appearance = NSAppearance(named: .darkAqua)

        let name = makeLabel(title, font: Theme.text(15, .semibold), color: .white)
        let by = makeLabel(artist, font: Theme.text(13), color: NSColor(white: 1, alpha: 0.6))
        for label in [name, by] { label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal) }
        let caption = NSStackView.vertical(spacing: 2, alignment: .leading)
        caption.translatesAutoresizingMaskIntoConstraints = false
        caption.addArrangedSubview(name)
        caption.addArrangedSubview(by)

        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.mediaTypesRequiringUserActionForPlayback = []
        config.userContentController.add(closer, name: "clip")
        // На странице клипа — только сам клип и его название: без поиска, рекомендаций и комментариев.
        let tidy = """
        (() => { const s = document.createElement('style');
          s.textContent = 'ytd-masthead,#masthead-container,#secondary,#comments,#related,ytd-merch-shelf-renderer{display:none!important}'
            + 'ytd-page-manager{margin-top:0!important} #primary{max-width:none!important}';
          document.documentElement.appendChild(s); })()
        """
        config.userContentController.addUserScript(WKUserScript(source: tidy, injectionTime: .atDocumentEnd,
                                                                forMainFrameOnly: true))
        let web = WKWebView(frame: .zero, configuration: config)
        web.translatesAutoresizingMaskIntoConstraints = false
        web.customUserAgent = ServicePlayer.safariAgent
        web.setValue(false, forKey: "drawsBackground")
        web.setAccessibilityLabel("Клип: \(title)")
        closer.web = web
        closer.watchPage = URL(string: "https://www.youtube.com/watch?v=" + id)
        // Адрес страницы — youtube.com: иначе встроенный плеер отказывается играть («ошибка 153»).
        web.loadHTMLString(embedPage(id), baseURL: URL(string: "https://www.youtube.com"))

        let close = NSButton(image: NSImage(compatSymbol: "chevron.down", accessibilityDescription: "Закрыть")!,
                             target: closer, action: #selector(ClipCloser.close))
        close.translatesAutoresizingMaskIntoConstraints = false
        close.isBordered = false
        close.contentTintColor = .white
        close.wantsLayer = true
        close.layer?.cornerRadius = 18
        close.layer?.backgroundColor = NSColor(white: 1, alpha: 0.12).cgColor
        close.toolTip = "Закрыть клип"
        close.setAccessibilityLabel("Закрыть клип")

        let browser = makePillButton("Открыть на YouTube", symbol: "arrow.up.right", style: .ghost, height: 30,
                                     target: closer, action: #selector(ClipCloser.openInBrowser))
        browser.contentTintColor = NSColor(white: 1, alpha: 0.7)

        root.addSubview(caption)
        root.addSubview(web)
        root.addSubview(close)
        root.addSubview(browser)
        NSLayoutConstraint.activate([
            // Левее — кнопки окна (закрыть, свернуть, развернуть): подпись начинается за ними.
            caption.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 92),
            caption.centerYAnchor.constraint(equalTo: close.centerYAnchor),
            caption.trailingAnchor.constraint(lessThanOrEqualTo: browser.leadingAnchor, constant: -16),
            web.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 24),
            web.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -24),
            web.topAnchor.constraint(equalTo: root.topAnchor, constant: 68),
            web.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -24),
            close.topAnchor.constraint(equalTo: root.topAnchor, constant: 16),
            close.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            close.widthAnchor.constraint(equalToConstant: 36),
            close.heightAnchor.constraint(equalToConstant: 36),
            browser.centerYAnchor.constraint(equalTo: close.centerYAnchor),
            browser.trailingAnchor.constraint(equalTo: close.leadingAnchor, constant: -12),
        ])
        host.placeOverlay(root)
        closer.layer = root
        root.onEscape = { closer.dismiss(animated: true) }
        host.window?.makeFirstResponder(root)

        // Выезжает снизу и проявляется — как текст песни.
        host.layoutSubtreeIfNeeded()
        root.alphaValue = 0
        root.layer?.setAffineTransform(CGAffineTransform(translationX: 0, y: -40))
        NSAnimationContext.runAnimationGroup { context in
            context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0.1 : 0.34
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1)
            context.allowsImplicitAnimation = true
            root.animator().alphaValue = 1
            root.layer?.setAffineTransform(.identity)
        }
    }

    /// «https://www.youtube.com/watch?v=abc» → «abc».
    static func videoID(_ url: URL) -> String? {
        let id = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "v" }?.value
        guard let id, id.count == 11, id.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }) else { return nil }
        return id
    }

    /// Встроенный плеер YouTube на всю площадь. Запрет встраивания (ошибки 101 и 150)
    /// сообщаем Норе — она откроет страницу клипа.
    private static func embedPage(_ id: String) -> String {
        """
        <!doctype html><html><head><meta name="viewport" content="width=device-width,initial-scale=1">
        <style>html,body{margin:0;height:100%;background:#000;overflow:hidden}#player{position:absolute;inset:0}</style>
        </head><body><div id="player"></div>
        <script src="https://www.youtube.com/iframe_api"></script>
        <script>
        function onYouTubeIframeAPIReady() {
          new YT.Player('player', { videoId: '\(id)', width: '100%', height: '100%',
            playerVars: { autoplay: 1, playsinline: 1, rel: 0, modestbranding: 1 },
            events: { onError: function (e) { window.webkit.messageHandlers.clip.postMessage(String(e.data)); } } });
        }
        </script></body></html>
        """
    }

    private static let closer = ClipCloser()
}

/// Слой клипа: щелчки и прокрутка не уходят в Нору под ним; Esc закрывает.
private final class ClipLayer: NSView {
    var onEscape: (() -> Void)?
    override var acceptsFirstResponder: Bool { true }
    override func mouseDown(with event: NSEvent) {}
    override func scrollWheel(with event: NSEvent) {}
    override var mouseDownCanMoveWindow: Bool { false }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { onEscape?() } else { super.keyDown(with: event) }
    }
}

private final class ClipCloser: NSObject, WKScriptMessageHandler {
    weak var layer: NSView?
    weak var web: WKWebView?
    var watchPage: URL?
    var resumeMusic = false

    @objc func close() { dismiss(animated: true) }

    @objc func openInBrowser() {
        if let watchPage { NSWorkspace.shared.open(watchPage) }
        dismiss(animated: true)
    }

    /// Встраивание запрещено — показываем страницу клипа на YouTube в том же слое.
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == "clip", let web, let watchPage else { return }
        web.load(URLRequest(url: watchPage))
    }

    func dismiss(animated: Bool) {
        guard let layer else { return }
        self.layer = nil
        // Остановить звук клипа сразу, не дожидаясь, пока слой исчезнет.
        web?.configuration.userContentController.removeScriptMessageHandler(forName: "clip")
        web?.loadHTMLString("", baseURL: nil)
        web = nil
        if resumeMusic, !Monitor.shared.isPlaying { Monitor.shared.togglePlay() }
        resumeMusic = false
        guard animated, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { layer.removeFromSuperview(); return }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.24
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            context.allowsImplicitAnimation = true
            layer.animator().alphaValue = 0
            layer.layer?.setAffineTransform(CGAffineTransform(translationX: 0, y: -40))
        }, completionHandler: { layer.removeFromSuperview() })
    }
}
