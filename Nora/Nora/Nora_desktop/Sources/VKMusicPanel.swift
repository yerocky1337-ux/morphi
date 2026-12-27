import AppKit
import WebKit

/// A visible service window. If VK needs a session, the user signs into VK directly.
/// Import reads displayed song names, timings and public links only after a click.
@MainActor
final class VKMusicPanel: NSObject, NSWindowDelegate, WKNavigationDelegate {
    private static let instance = VKMusicPanel()
    private var window: NSWindow?
    private var browser: WKWebView?
    private var notice: NSTextField?
    private var button: NSButton?
    private var source = ""
    private var onImport: ((VKMusic.Playlist) -> Void)?
    private var generation = UUID()
    private let notices = NotificationSubscriptions()
    private override init() {
        super.init()
        notices.observe(Notification.Name("noraWillLock")) { [weak self] in self?.window?.close() }
    }

    static func show(_ raw: String, onImport: ((VKMusic.Playlist) -> Void)? = nil) {
        guard let source = VKMusic.canonical(raw), let url = URL(string:source), !AppLock.shared.isLocked else { return }
        instance.window?.close()
        instance.open(url, onImport:onImport)
    }

    private func open(_ url: URL, onImport: ((VKMusic.Playlist) -> Void)?) {
        self.source = url.absoluteString
        self.onImport = onImport
        generation = UUID()
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        let web = WKWebView(frame:.zero,configuration:config)
        browser = web
        web.navigationDelegate = self
        web.translatesAutoresizingMaskIntoConstraints = false
        let box = NSView(frame:NSRect(x:0,y:0,width:860,height:656))
        let row = NSStackView.horizontal(spacing: 10)
        let note = NSTextField(wrappingLabelWithString: onImport == nil
            ? "Нажмите «Воспроизвести» на странице VK."
            : "При необходимости войдите в VK. Откройте весь список и нажмите «Импортировать».")
        note.font = .systemFont(ofSize:13)
        note.maximumNumberOfLines = 3
        note.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
        notice = note
        row.addArrangedSubview(note)
        row.addArrangedSubview(NSView())
        let back = NSButton(title:"К записи",target:self,action:#selector(reopen))
        back.toolTip = "Открыть исходную ссылку VK"
        row.addArrangedSubview(back)
        if onImport != nil {
            let commit = NSButton(title:"Импортировать",target:self,action:#selector(readPage))
            commit.isEnabled = false
            row.addArrangedSubview(commit)
            button = commit
        }
        let external = NSButton(title:"В браузере",target:self,action:#selector(openExternal))
        row.addArrangedSubview(external)
        box.addSubview(row)
        box.addSubview(web)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo:box.leadingAnchor,constant:16),
            row.trailingAnchor.constraint(equalTo:box.trailingAnchor,constant:-16),
            row.topAnchor.constraint(equalTo:box.topAnchor,constant:10),
            row.heightAnchor.constraint(greaterThanOrEqualToConstant:44),
            web.topAnchor.constraint(equalTo:row.bottomAnchor,constant:10),
            web.leadingAnchor.constraint(equalTo:box.leadingAnchor),
            web.trailingAnchor.constraint(equalTo:box.trailingAnchor),
            web.bottomAnchor.constraint(equalTo:box.bottomAnchor)
        ])
        let panel = NSWindow(contentRect:box.bounds,styleMask:[.titled,.resizable,.closable,.miniaturizable],
                             backing:.buffered,defer:false)
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        panel.title = onImport == nil ? "VK Музыка" : "Импорт из VK Музыки"
        panel.contentMinSize = NSSize(width:640,height:440)
        panel.contentView = box
        panel.center()
        self.window = panel
        panel.makeKeyAndOrderFront(nil)
        web.load(URLRequest(url:url))
    }

    func windowWillClose(_ notification: Notification) {
        guard let closed = notification.object as? NSWindow, closed === window else { return }
        generation = UUID()
        browser?.stopLoading()
        browser?.pauseAllMediaPlayback(completionHandler:nil)
        browser?.navigationDelegate = nil
        browser = nil
        onImport = nil
        source = ""
        window = nil
        button = nil
        notice = nil
    }

    @objc private func openExternal() {
        if let url = URL(string:source), !AppLock.shared.isLocked { NSWorkspace.shared.open(url) }
    }
    @objc private func reopen() {
        if let url = URL(string:source), !AppLock.shared.isLocked { browser?.load(URLRequest(url:url)) }
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if navigationAction.targetFrame?.isMainFrame == false { decisionHandler(.allow); return }
        guard !AppLock.shared.isLocked, let url = navigationAction.request.url, url.scheme == "https",
              let host = url.host?.lowercased(), url.port == nil, url.user == nil, url.password == nil,
              ["vk.com","vk.ru","vk.id","vk.me"].contains(where:{host == $0 || host.hasSuffix("."+$0)}) else {
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        button?.isEnabled = true
    }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        guard (error as NSError).code != NSURLErrorCancelled else { return }
        notice?.stringValue = "Не удалось открыть VK. Повторите попытку или откройте ссылку в браузере."
    }
    @objc private func readPage() {
        guard let browser, let onImport, let address = browser.url?.absoluteString,
              VKMusic.canonical(address) == source, !AppLock.shared.isLocked else {
            notice?.stringValue = "Вернитесь к исходной записи. Нажмите «К записи»."
            return
        }
        let token = generation, requested = source
        button?.isEnabled = false
        browser.evaluateJavaScript(VKMusic.visibleRowsScript,in:nil,in:.defaultClient) { [weak self,weak browser] result in
            guard let self, self.generation == token, let browser else { return }
            self.button?.isEnabled = true
            guard let current = browser.url?.absoluteString, VKMusic.canonical(current) == requested,
                  !AppLock.shared.isLocked else { return }
            guard var payload = try? result.get() as? [String:Any] else {
                self.notice?.stringValue = "VK не отдал список. Дождитесь загрузки и повторите."
                return
            }
            payload["page"] = current
            if requested.hasPrefix("https://vk.com/audio"), let rows = payload["rows"] as? [[String:Any]] {
                payload["rows"] = rows.filter { row in
                    guard let path = row["url"] as? String else { return false }
                    return VKMusic.canonical("https://vk.com"+path) == requested
                }
            }
            Task {
                // Parsing thousands of displayed labels must not block WebKit or the audio queue.
                let data = try? JSONSerialization.data(withJSONObject:payload)
                let remote = await Task.detached(priority:.userInitiated) { () -> Result<VKMusic.Playlist,Error> in
                    Result {
                        guard let data, let snapshot = try JSONSerialization.jsonObject(with:data) as? [String:Any] else {
                            throw VKMusic.Issue.incomplete
                        }
                        return try VKMusic.parseVisible(snapshot,source:requested)
                    }
                }.value
                guard self.generation == token, !AppLock.shared.isLocked,
                      browser.url.flatMap({ VKMusic.canonical($0.absoluteString) }) == requested else { return }
                switch remote {
                case let .success(verified):
                    self.window?.close()
                    onImport(verified)
                case let .failure(issue): self.notice?.stringValue = issue.localizedDescription
                }
            }
        }
    }
}
