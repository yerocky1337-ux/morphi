import AppKit
import WebKit

/// Живой 3D-питомец на рабочем столе: three.js в прозрачном окне.
///
/// Кадры рисует сама система — 60 в секунду, без покадровых картинок.
/// Хост присылает только цель: взгляд, раскрытие рта, настроение и жесты,
/// а сглаживание живёт в самой странице, поэтому переключения не дёргаются.
final class Pet3DView: NSView {

    private let web: PetWebView
    /// Слой поверх страницы: WKWebView забирает щелчки своими внутренними видами,
    /// поэтому мышь ловит прозрачный вид над ним.
    private let catcher = PetClickCatcher(frame: .zero)
    private var modelKey = ""
    private var hitBands: [CGRect] = []
    var onHitRegionChanged: (() -> Void)?
    var onReadyChanged: ((Bool) -> Void)?
    private var ready = false {
        didSet { if ready != oldValue { onReadyChanged?(ready) } }
    }
    private var pageID = UUID()
    private var pendingMood = "cheerful"
    private var musicPlaying = false
    private var conversation = Monitor.Conversation.idle
    private var held = false
    private var queued: [String] = []
    private var wantedGaze = CGPoint.zero
    private var lastGaze = CGPoint(x: -2, y: -2)
    private var lastMouth: CGFloat = -2
    private var lastSpeaking = false
    private var lastGazeSent = Date.distantPast
    private var paused = false

    /// Щелчок по питомцу — как по аватару в Telegram: открыть чат с Норой.
    var onClick: (() -> Void)?
    var onPat: (() -> Void)?
    var onSurprise: (() -> Void)?
    var onPress: (() -> Void)?
    var onDragBegan: (() -> Void)?
    var menuProvider: (() -> NSMenu?)?

    override init(frame: NSRect) {
        let configuration = WKWebViewConfiguration()
        configuration.suppressesIncrementalRendering = false
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.setURLSchemeHandler(PetBundleHandler(), forURLScheme: PetBundleHandler.scheme)
        let handler = PetBridge()
        configuration.userContentController.add(handler, name: "petLog")
        web = PetWebView(frame: frame, configuration: configuration)
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        web.translatesAutoresizingMaskIntoConstraints = false
        // Прозрачный фон: за питомцем виден рабочий стол, а не белая страница.
        web.setValue(false, forKey: "drawsBackground")
        if #available(macOS 12.0, *) { web.underPageBackgroundColor = .clear }
        web.allowsBackForwardNavigationGestures = false
        web.setAccessibilityLabel("Питомец Норы")
        web.navigationDelegate = self
        catcher.translatesAutoresizingMaskIntoConstraints = false
        catcher.setAccessibilityElement(true)
        catcher.setAccessibilityRole(.button)
        catcher.setAccessibilityLabel("Открыть мини-чат с Норой")
        addSubview(web)
        // Ловец обязан стоять поверх страницы в иерархии: иначе щелчок забирает WebKit.
        addSubview(catcher, positioned: .above, relativeTo: web)
        for sub in [web, catcher] as [NSView] {
            NSLayoutConstraint.activate([
                sub.leadingAnchor.constraint(equalTo: leadingAnchor),
                sub.trailingAnchor.constraint(equalTo: trailingAnchor),
                sub.topAnchor.constraint(equalTo: topAnchor),
                sub.bottomAnchor.constraint(equalTo: bottomAnchor),
            ])
        }
        catcher.onClick = { [weak self] in self?.onClick?() }
        catcher.onPat = { [weak self] in self?.onPat?() }
        catcher.onSurprise = { [weak self] in self?.onSurprise?() }
        catcher.toolTip = "Нажмите, чтобы открыть чат. Удерживайте, чтобы погладить."
        catcher.onPress = { [weak self] in self?.onPress?() }
        catcher.onDragBegan = { [weak self] in self?.onDragBegan?() }
        catcher.menuProvider = { [weak self] in self?.menuProvider?() }
        handler.onMessage = { [weak self] type, detail in self?.receive(type: type, detail: detail) }
        NotificationCenter.default.addObserver(self, selector: #selector(bodyColorChanged(_:)),
                                               name: .noraPetBodyColorChanged, object: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    // MARK: Загрузка

    /// Показывает питомца. Ключ едет прямо в адресе страницы — так модель
    /// начинает грузиться сразу, без танцев с готовностью страницы.
    func show(_ key: String) {
        guard Pet3D.is3D(key) else { hide(); return }
        if modelKey != key { hitBands.removeAll() }
        // Тот же ключ — та же страница: перезагружать её нельзя, иначе каждый
        // applyAvatar() (а их несколько подряд при старте) обрывает загрузку
        // модели, и питомец так и не появляется.
        guard modelKey != key else { return }
        pageID = UUID()
        modelKey = key
        ready = false
        queued.removeAll()
        lastMouth = -2
        lastSpeaking = false
        lastGaze = CGPoint(x: -2, y: -2)
        guard let page = PetBundleHandler.pageURL(for: key) else { hide(); return }
        web.load(URLRequest(url: page))
        Pet3DLog.remember("<pet3d> загрузка \(key)")
    }

    func hide() {
        catcher.cancelPress()
        pageID = UUID()
        web.loadHTMLString("<html><head><style>html,body{background:transparent;margin:0}</style></head><body></body></html>",
                           baseURL: nil)
        ready = false
        modelKey = ""
        queued.removeAll()
    }

    var isReady: Bool { ready }
    var dragTarget: NSView { catcher }

    private func call(_ script: String) {
        guard ready else { queued.append(script); return }
        // Вызов уводим со стека обработчика сообщения: WebKit не любит, когда
        // страницу дёргают прямо внутри её же postMessage, — это подвешивает
        // веб-процесс, и дальше не отвечает ни один вызов.
        let page = pageID
        DispatchQueue.main.async { [weak self] in
            guard let self, self.ready, self.pageID == page else { return }
            self.web.evaluateJavaScript(script) { _, error in
                if let error { Pet3DLog.remember("<pet3d> скрипт не выполнен: \(error.localizedDescription)") }
            }
        }
    }

    func containsBody(_ point: NSPoint) -> Bool {
        guard bounds.width > 0, bounds.height > 0 else { return false }
        let local = CGPoint(x: point.x / bounds.width, y: point.y / bounds.height)
        let bands = hitBands
        if bands.isEmpty {
            // Approximate silhouette while WebKit is loading the first frame.
            let x = (local.x - 0.50) / 0.34
            let y = (local.y - 0.66) / 0.22
            return x * x + y * y <= 1
        }
        let padding = CGSize(width: 6 / bounds.width, height: 6 / bounds.height)
        return bands.contains { $0.insetBy(dx: -padding.width, dy: -padding.height).contains(local) }
    }

    private func receive(type: String, detail: Any?) {
        switch type {
        case "loaded":
            let info = detail as? [String: Any]
            let key = info?["key"] as? String ?? ""
            let clips = info?["clips"] as? [String] ?? []
            guard key == modelKey else { return }
            ready = true
            let pending = queued
            let page = pageID
            queued.removeAll()
            DispatchQueue.main.async { [weak self] in
                guard let self, self.pageID == page, self.modelKey == key, self.ready else { return }
                self.web.evaluateJavaScript("petAPI.mood('\(self.pendingMood)')")
                self.web.evaluateJavaScript("petAPI.conversation('\(self.conversation)')")
                self.web.evaluateJavaScript("petAPI.setHeld(\(self.held))")
                self.web.evaluateJavaScript("petAPI.setMusic(\(self.musicPlaying))")
                self.web.evaluateJavaScript("petAPI.setPaused(\(self.paused))")
                self.refreshBodyColor()
                for script in pending { self.web.evaluateJavaScript(script) }
                self.lastGazeSent = .distantPast
                self.forwardGaze()
            }
            lastMouth = -2
            lastSpeaking = false
            Pet3DLog.remember("<pet3d> \(key): \(clips.count) клипов, бокс \(info?["box"] ?? "?"), "
                              + "сеток \(info?["meshCount"] ?? "?"), скин \(info?["skinned"] ?? "?"), "
                              + "холст \(info?["size"] ?? "?")")
        case "hitRegion":
            guard let info = detail as? [String: Any], info["key"] as? String == modelKey,
                  let bands = info["bands"] as? [[CGFloat]] else { return }
            hitBands = bands.compactMap { band in
                guard band.count == 4, band.allSatisfy({ (0...1).contains($0) }),
                      band[2] > band[0], band[3] > band[1] else { return nil }
                return CGRect(x: band[0], y: band[1], width: band[2] - band[0], height: band[3] - band[1])
            }
            onHitRegionChanged?()
        case "error":
            Pet3DLog.remember("<pet3d> ошибка: \(detail ?? "")")
        case "debug":
            Pet3DLog.remember("<pet3d> отладка: \(detail ?? "")")
        default:
            break
        }
    }

    // MARK: Что присылает окно Норы

    /// Взгляд: dx, dy от −1 до 1. Уходит не чаще 20 раз в секунду —
    /// плавность даёт сама страница, лишние вызовы только тратят процессор.
    func gaze(_ dx: CGFloat, _ dy: CGFloat) {
        wantedGaze = CGPoint(x: min(1, max(-1, dx)), y: min(1, max(-1, dy)))
        forwardGaze()
    }

    private func forwardGaze() {
        guard ready, abs(wantedGaze.x - lastGaze.x) > 0.006 || abs(wantedGaze.y - lastGaze.y) > 0.006 else { return }
        let now = Date()
        guard now.timeIntervalSince(lastGazeSent) > 0.045 else { return }
        lastGaze = wantedGaze
        lastGazeSent = now
        call(String(format: "petAPI.gaze(%.4f, %.4f)", wantedGaze.x, wantedGaze.y))
    }

    func mouth(_ amount: CGFloat, speaking: Bool) {
        guard abs(amount - lastMouth) > 0.008 || speaking != lastSpeaking else { return }
        lastMouth = amount
        lastSpeaking = speaking
        call(String(format: "petAPI.mouth(%.4f, %@)", min(1, max(0, amount)), speaking ? "true" : "false"))
    }

    /// Настроение: спит, скучает, бодрый, устал.
    func mood(_ value: String) {
        guard pendingMood != value else { return }
        pendingMood = value
        call("petAPI.mood('\(value)')")
    }

    func setConversation(_ state: Monitor.Conversation) {
        guard conversation != state else { return }
        conversation = state
        if ready { call("petAPI.conversation('\(state)')") }
    }

    @objc private func bodyColorChanged(_ note: Notification) {
        guard note.object as? String == modelKey, ready else { return }
        refreshBodyColor()
    }

    private func refreshBodyColor() {
        let hex = PetBodyColor.hex(for: modelKey)
        let value = hex.map { "'\($0)'" } ?? "null"
        call("petAPI.tint(\(value))")
    }

    /// Разовый жест: Wave, Happy_Jump, Nod, Love, Yawn…
    func play(_ name: String) {
        call("petAPI.play('\(name)')")
    }

    /// Клип по кругу: Walk, Run, Dragged, Sleep.
    func playLoop(_ name: String, on: Bool) {
        call("petAPI.playLoop('\(name)', \(on ? "true" : "false"))")
    }

    func dragVelocity(_ velocity: CGPoint) {
        guard ready, !paused, modelKey == Pet3D.teddyKey, velocity.x.isFinite, velocity.y.isFinite else { return }
        call("petAPI.dragVelocity?.(\(Double(velocity.x)), \(Double(velocity.y)))")
    }

    func setDragged(_ on: Bool) {
        call("petAPI.setDragged(\(on ? "true" : "false"))")
    }

    func setHeld(_ on: Bool) {
        guard held != on else { return }
        held = on
        if ready { call("petAPI.setHeld(\(on))") }
    }

    func playSurprise() { if ready { call("petAPI.surprise()") } }

    func setMusicPlaying(_ playing: Bool) {
        guard musicPlaying != playing else { return }
        musicPlaying = playing
        if ready { call("petAPI.setMusic(\(playing))") }
    }

    func cancelPress() { catcher.cancelPress() }

    /// Спрятанное окно не рисует: кадры не тратят процессор и батарею.
    func setPaused(_ paused: Bool) {
        guard self.paused != paused else { return }
        self.paused = paused
        if ready { call("petAPI.setPaused(\(paused ? "true" : "false"))") }
    }

    func resumeIfNeeded() {
        setPaused(false)
    }

    /// Проверка связи: отвечает ли страница на вызов из Swift.
    func ping(_ done: @escaping (String) -> Void) {
        web.evaluateJavaScript("(typeof petAPI) + '/' + (typeof petAPI.captureData)") { value, error in
            let answer: String
            if let error {
                answer = "ошибка: " + error.localizedDescription
            } else if let text = value as? String {
                answer = text
            } else {
                answer = "nil"
            }
            done(answer)
        }
    }

    /// Снимок для проверки: WebGL не попадает в снимок вида, поэтому кадр
    /// берёт сама страница прямо из холста. Данные возвращаются результатом
    /// вызова: так они доходят даже если сообщения из страницы теряются.
    func capture(image tag: String, to file: String, done: @escaping () -> Void) {
        let script = "petAPI.captureData('\(tag)', 'check')"
        web.evaluateJavaScript(script) { value, error in
            defer { done() }
            if let error {
                Pet3DLog.remember("<pet3d> кадр \(tag): \(error.localizedDescription)")
                return
            }
            guard let data = value as? String, data.hasPrefix("data:") else {
                let shown = value.map { String(describing: $0).prefix(60) } ?? "nil"
                Pet3DLog.remember("<pet3d> кадр \(tag): \(shown)")
                return
            }
            guard let comma = data.firstIndex(of: ","),
                  let bytes = Data(base64Encoded: String(data[data.index(after: comma)...])) else {
                Pet3DLog.remember("<pet3d> кадр \(tag): не расшифрован")
                return
            }
            do {
                try bytes.write(to: URL(fileURLWithPath: file), options: .atomic)
                Pet3DLog.remember("<pet3d> кадр \(file)")
            } catch {
                Pet3DLog.remember("<pet3d> запись не вышла: \(error.localizedDescription)")
            }
        }
    }

}

// MARK: - Веб-вид: мышь и прозрачность

/// Прозрачный слой поверх страницы: ловит щелчок, перетаскивание и правый щелчок.
final class PetClickCatcher: NSView {

    var onClick: (() -> Void)?
    var onPat: (() -> Void)?
    var onSurprise: (() -> Void)?
    var onPress: (() -> Void)?
    var onDragBegan: (() -> Void)?
    var menuProvider: (() -> NSMenu?)?

    private let press = PetPressGesture()

    override var isOpaque: Bool { false }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func accessibilityPerformPress() -> Bool {
        guard let onClick else { return false }
        onClick()
        return true
    }

    override func mouseDown(with event: NSEvent) {
        press.begin(event, canShowSurprise: { [weak self] in
            guard let self else { return false }
            return self.window?.isVisible == true && !self.isHiddenOrHasHiddenAncestor && self.onSurprise != nil
        }, showSurprise: { [weak self] in self?.onSurprise?() })
        onPress?()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let down = press.beginDrag(event) else { return }
        onDragBegan?()
        window?.performDrag(with: down)
    }

    override func mouseUp(with event: NSEvent) {
        switch press.end(event) {
        case .click: onClick?()
        case .pat: onPat?()
        case .surprise: onSurprise?()
        case nil: break
        }
    }

    func cancelPress() { press.cancel() }

    override func rightMouseDown(with event: NSEvent) {
        guard let menu = menuProvider?() else { return }
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }
}

extension Pet3DView: WKNavigationDelegate {
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Pet3DLog.remember("<pet3d> страница загружена")
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        Pet3DLog.remember("<pet3d> сбой страницы: \(error.localizedDescription)")
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        Pet3DLog.remember("<pet3d> сбой загрузки: \(error.localizedDescription)")
    }

    /// Система может прибить веб-процесс (нехватка памяти, сбой графики).
    /// Без этого окно оставалось пустым до перезапуска Норы — перезагружаем сами.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        let key = modelKey
        Pet3DLog.remember("<pet3d> веб-процесс остановлен, ключ \(key.isEmpty ? "пуст" : key)")
        guard !key.isEmpty else { return }
        let page = pageID
        modelKey = ""
        ready = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self, self.pageID == page else { return }
            self.show(key)
        }
    }
}

/// Веб-вид питомца: только картинка, без своей обработки мыши.
final class PetWebView: WKWebView {
    override var isOpaque: Bool { false }
}

/// Приём сообщений от страницы.
final class PetBridge: NSObject, WKScriptMessageHandler {

    var onMessage: ((String, Any?) -> Void)?

    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        guard message.name == "petLog", let body = message.body as? [String: Any] else { return }
        onMessage?(body["type"] as? String ?? "", body["detail"])
    }
}

// MARK: - Своя схема вместо file://

/// Модули three.js и .glb читаются как обычный сайт: файловый протокол
/// запрещает ES-модули и кросс-доменные запросы, своя схема — нет.
final class PetBundleHandler: NSObject, WKURLSchemeHandler {

    static let scheme = "norapet"

    static var folder: URL? {
        Bundle.main.resourceURL?.appendingPathComponent("Pet3D", isDirectory: true)
    }

    static func pageURL(for key: String, query: String = "") -> URL? {
        guard let folder,
              FileManager.default.fileExists(atPath: folder.appendingPathComponent("index.html").path) else { return nil }
        let page = key == Pet3D.teddyKey ? "teddy/desktop.html" : "index.html"
        guard FileManager.default.fileExists(atPath: folder.appendingPathComponent(page).path) else { return nil }
        return URL(string: "\(scheme)://local/\(page)?pet=\(key)\(query)")
    }

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let url = task.request.url, var path = url.path.removingPercentEncoding else {
            task.didFailWithError(PetBundleError.missing)
            return
        }
        if path.isEmpty || path == "/" { path = "/index.html" }
        guard let folder = Self.folder else {
            task.didFailWithError(PetBundleError.missing)
            return
        }
        let file = folder.appendingPathComponent(String(path.dropFirst()))
        // Только внутрь своей папки: никаких «../» из страницы.
        guard file.standardizedFileURL.path.hasPrefix(folder.standardizedFileURL.path),
              let data = try? Data(contentsOf: file) else {
            task.didFailWithError(PetBundleError.missing)
            return
        }
        let mime = Self.mime(for: file.pathExtension)
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": mime,
                                                      "Content-Length": "\(data.count)",
                                                      "Cache-Control": "no-cache"]) ?? URLResponse(url: url, mimeType: mime,
                                                                                                   expectedContentLength: data.count,
                                                                                                   textEncodingName: nil)
        task.didReceive(response)
        task.didReceive(data)
        task.didFinish()
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}

    private static func mime(for ext: String) -> String {
        switch ext.lowercased() {
        case "html": return "text/html; charset=utf-8"
        case "js", "mjs": return "text/javascript; charset=utf-8"
        case "glb": return "model/gltf-binary"
        case "gltf": return "model/gltf+json"
        case "png": return "image/png"
        case "json": return "application/json"
        default: return "application/octet-stream"
        }
    }
}

enum PetBundleError: Error {
    case missing
}

// MARK: - Каталог 3D-питомцев

enum Pet3D {
    static let keyPrefix = "pet3d-"
    static let bearKey = "pet3d-bear"
    static let catKey = "pet3d-cat"
    static let pixelKey = "pet3d-pixel"
    static let lunaKey = "pet3d-luna"
    static let mochaKey = "pet3d-mocha"
    static let neyaKey = "pet3d-neya"
    static let emberKey = "pet3d-ember"
    static let snowKey = "pet3d-snow"
    static let chestnutKey = "pet3d-chestnut"
    static let teddyKey = "pet3d-teddy"

    static func is3D(_ key: String) -> Bool { key.hasPrefix(keyPrefix) }

    /// Образы, вшитые в приложение: их не нужно вырезать, они не удаляются.
    static var options: [PetAccessory.Option] {
        guard let folder = PetBundleHandler.folder else { return [] }
        let items: [(String, String, String)] = [
            (bearKey, "Мишка", "PolarBear_Pet.png"),
            (catKey, "Кот", "Cat_Pet.png"),
            (pixelKey, "Пиксель", "Pixel.png"),
            (lunaKey, "Луна", "Luna.png"),
            (teddyKey, "Плюшевый Тедди", "ChibiBear.png"),
            (mochaKey, "Мокка", "Mocha.png"),
            (neyaKey, "Нея", "Neya.png"),
            (emberKey, "Уголёк", "Ember.png"),
            (snowKey, "Снежок", "Snow.png"),
            (chestnutKey, "Каштан", "Chestnut.png"),
        ]
        return items.compactMap { key, title, file in
            let path = folder.appendingPathComponent("models/" + file).path
            guard FileManager.default.fileExists(atPath: path) else { return nil }
            return PetAccessory.Option(key: key, title: title, path: path)
        }
    }
}

// MARK: - Общая сцена: 2D-образ или 3D-питомец

/// Окно Норы работает одинаково для картинки и для живой модели: все
/// «выразительные» вызовы идут сюда, а внутри уже решается, кому их отдать.
final class PetStage: NSView {

    let flat = LivingAvatarView()
    let solid = Pet3DView()

    /// Заливка на весь вид: прозрачная. Нужна, чтобы AppKit не считал вид
    /// «плоским» и не пытался рисовать под ним собственный фон окна.
    override var isOpaque: Bool { false }

    /// Без этого прозрачное окно Норы — и без фигуры — открывается чёрным
    /// прямоугольником. Фигуру рисуют плоский слой и веб-вид, фон — нет.
    override func draw(_ dirtyRect: NSRect) {
        NSColor.clear.setFill()
        dirtyRect.fill(using: .copy)
    }

    private(set) var is3D = false

    var onPat: (() -> Void)? {
        get { flat.onPat }
        set { flat.onPat = newValue; solid.onPat = newValue }
    }
    var onSurprise: (() -> Void)? {
        get { flat.onSurprise }
        set { flat.onSurprise = newValue; solid.onSurprise = newValue }
    }
    var onClick: (() -> Void)? {
        get { flat.onClick }
        set { flat.onClick = newValue; solid.onClick = newValue }
    }
    var onPress: (() -> Void)? {
        get { flat.onPress }
        set { flat.onPress = newValue; solid.onPress = newValue }
    }
    var onDragBegan: (() -> Void)? {
        get { flat.onDragBegan }
        set { flat.onDragBegan = newValue; solid.onDragBegan = newValue }
    }
    var menuProvider: (() -> NSMenu?) {
        get { flat.menuProvider ?? { nil } }
        set { flat.menuProvider = newValue; solid.menuProvider = newValue }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        flat.translatesAutoresizingMaskIntoConstraints = false
        solid.translatesAutoresizingMaskIntoConstraints = false
        solid.isHidden = true
        addSubview(flat)
        addSubview(solid)
        for sub in [flat, solid] as [NSView] {
            NSLayoutConstraint.activate([
                sub.leadingAnchor.constraint(equalTo: leadingAnchor),
                sub.trailingAnchor.constraint(equalTo: trailingAnchor),
                sub.topAnchor.constraint(equalTo: topAnchor),
                sub.bottomAnchor.constraint(equalTo: bottomAnchor),
            ])
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    var showsRoom: Bool {
        get { flat.showsRoom }
        set { flat.showsRoom = newValue }
    }

    func use3D(_ key: String) {
        let next = Pet3D.is3D(key)
        if next != is3D {
            if next && flat.usesFrames { flat.clearFrameLibrary() }
            is3D = next
            flat.isHidden = next
            solid.isHidden = !next
        }
        // Веб-виду нужен размер окна до загрузки страницы: иначе камера
        // вписывает модель в холст 0×0 и питомца не видно.
        layoutSubtreeIfNeeded()
        loopSent = "Idle"
        if next { solid.show(key) }
    }

    /// Обычный образ: 3D-модель убираем, показываем картинку.
    func hide3D() {
        guard is3D else { return }
        is3D = false
        loopSent = "Idle"
        solid.hide()
        solid.isHidden = true
        flat.isHidden = false
    }

    /// Смена образа: у картинки — своя картинка, у модели — загрузка .glb.
    func setOutfit(_ key: String, image: NSImage) {
        hide3D()
        flat.setOutfit(key, image: image)
    }

    func setFrameLibrary(_ library: FrameLibrary) {
        flat.setFrameLibrary(library)
    }

    var imageAspect: CGFloat { is3D ? 0.8 : flat.imageAspect }

    // MARK: Жизнь

    func startLife() { flat.startLife() }
    func applyTimeOfDay(hour: Int) { flat.applyTimeOfDay(hour: hour) }

    var gazeTarget: CGPoint {
        get { flat.gazeTarget }
        set { flat.gazeTarget = newValue; if is3D { solid.gaze(newValue.x, newValue.y) } }
    }
    var mouthTarget: CGFloat {
        get { flat.mouthTarget }
        set {
            flat.mouthTarget = newValue
            if is3D { solid.mouth(newValue, speaking: flat.conversation == .speaking) }
        }
    }
    var levelTarget: CGFloat {
        get { flat.levelTarget }
        set { flat.levelTarget = newValue }
    }

    func setConversation(_ state: Monitor.Conversation) {
        flat.setConversation(state)
        guard is3D else { return }
        solid.setConversation(state)
        solid.mood(moodName())
        solid.mouth(flat.mouthTarget, speaking: state == .speaking)
    }

    func setExpression(_ expression: LivingAvatarView.Expression) {
        flat.setExpression(expression)
        guard is3D else { return }
        solid.mood(moodName())
    }

    func emit(_ symbol: String, color: NSColor, count: Int = 3) {
        // В 3D значки не сыплем: у модели есть настоящие жесты.
        if is3D {
            switch symbol {
            case "♥": solid.play("Love")
            case "✦", "!": solid.play("Happy_Jump")
            case "?": solid.play("Look_Around")
            default: break
            }
            return
        }
        flat.emit(symbol, color: color, count: count)
    }

    func react(_ mood: Mood) {
        flat.react(mood)
        guard is3D else { return }
        switch mood {
        case .joy, .surprise: solid.play("Happy_Jump")
        case .joke: solid.play("Wink")
        case .tender, .care: solid.play("Love")
        case .calm: solid.play("Nod")
        case .sad: solid.play("Sit")
        case .focus: solid.play("Look_Around")
        }
    }

    func setSitting(_ on: Bool) {
        flat.setSitting(on)
        if is3D { solid.playLoop("Sit", on: on) }
    }

    func setDragged(_ on: Bool) {
        if is3D { solid.setDragged(on) }
    }

    func setHeld(_ on: Bool) {
        if is3D { solid.setHeld(on) }
    }

    func playSurprise() {
        if is3D { solid.playSurprise() }
        else { flat.playSurprise() }
    }

    func cancelPress() {
        flat.cancelPress()
        solid.cancelPress()
    }

    /// Какой круговой клип сейчас послан: «Idle», «Walk» или «Run».
    private var loopSent = "Idle"

    func setWalk(velocity: CGVector, maxSpeed: CGFloat) {
        flat.setWalk(velocity: velocity, maxSpeed: maxSpeed)
        guard is3D else { return }
        let speed = hypot(velocity.dx, velocity.dy)
        // Пороги с запашком: без него на границе Walk/Run клипы менялись бы
        // каждый кадр, и походка дёргалась бы на ровном месте.
        let next: String
        if speed > maxSpeed * 0.68 { next = "Run" }
        else if speed > maxSpeed * 0.18 { next = "Walk" }
        else { next = "Idle" }
        guard next != loopSent else { return }
        if loopSent == "Run" { solid.playLoop("Run", on: false) }
        if loopSent == "Walk" { solid.playLoop("Walk", on: false) }
        if next == "Run" { solid.playLoop("Run", on: true) }
        if next == "Walk" { solid.playLoop("Walk", on: true) }
        loopSent = next
    }

    @discardableResult
    func stepLife(_ dt: CGFloat, time: TimeInterval) -> Bool {
        flat.stepLife(dt, time: time)
    }

    var needsFrames: Bool { flat.needsFrames }

    func settle() {
        flat.settle()
        if is3D { solid.play("Fall_Land") }
    }

    /// Погладили: в 3D — вздрагивает и улыбается.
    func pat() { if is3D { solid.play("Click_React") } }

    /// Сердечко: в 3D — «Love» с настоящим сердцем над головой.
    func love() { if is3D { solid.play("Love") } }

    /// Жест модели по имени клипа (в 2D ничего не делает: там своя мимика).
    func play(_ clip: String) { if is3D { solid.play(clip) } }

    /// Окно спрятали — 3D не рисуем: зачем тратить процессор и батарею.
    var isPaused = false {
        didSet { solid.setPaused(isPaused) }
    }

    func resume3D() { solid.resumeIfNeeded() }

    var companionMood: Monitor.PetMood = .cheerful

    func setMusicPlaying(_ playing: Bool) {
        solid.setMusicPlaying(playing)
    }

    private func moodName() -> String {
        switch flat.expression {
        case .happy: return "cheerful"
        case .sleepy: return "sleeping"
        case .normal:
            switch companionMood {
            case .lonely: return "lonely"
            case .tired: return "tired"
            default: return "cheerful"
            }
        }
    }
}

// MARK: - Снимок 3D-питомца для проверки

/// Служебный снимок: живая модель в прозрачном окне, как её видно на рабочем столе.
/// WebGL не попадает в обычный снимок вида, поэтому снимает сам WebKit.
enum Pet3DSnapshot {

    /// Съёмка идёт в собственном окне и на своём виде — окно питомца не мешает.
    /// Прозрачные пиксели на прозрачном фоне не разглядеть, поэтому подложка — клетка.
    static func captureSet(into dir: String, done: @escaping () -> Void) {
        let shots: [(String, CGFloat, CGPoint, String?)] = [
            ("idle", 0, .zero, nil),
            ("look", 0, CGPoint(x: 1, y: 0.2), nil),
            ("talk", 0.85, .zero, nil),
            ("love", 0, .zero, "Love"),
            ("wave", 0, .zero, "Wave"),
            ("jump", 0, .zero, "Happy_Jump"),
            ("sit", 0, .zero, "Sit"),
            ("sleep", 0, .zero, "Sleep"),
        ]
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let size = NSSize(width: 360, height: 460)
        let view = Pet3DView(frame: NSRect(origin: .zero, size: size))
        // Окно проверки обязано быть по-настоящему видимым. WebKit считает
        // прозрачное окно без фокуса невидимым и замораживает страницу целиком:
        // ни кадров, ни таймеров, ни даже вызова из Swift. Поэтому здесь
        // непрозрачное окно поверх остальных и активное приложение.
        // На снимок это не влияет: кадр берётся из холста, а не с экрана.
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.isOpaque = true
        window.backgroundColor = .darkGray
        window.level = .floating
        window.contentView = view
        let previousPolicy = NSApp.activationPolicy()
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        trace("старт, окно видно: \(window.isVisible)")

        var keys = [Pet3D.bearKey, Pet3D.catKey, Pet3D.teddyKey, Pet3D.pixelKey, Pet3D.lunaKey]
        var shotsLeft = shots
        var currentKey = ""

        var awaitingShot = ""

        /// Страница молчит — не висим: пишем в журнал и идём дальше.
        func shotTimeout(_ name: String) {
            guard awaitingShot == name else { return }
            awaitingShot = ""
            trace("кадр не пришёл: \(name)")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { nextShot() }
        }

        func nextKey() {
            guard !keys.isEmpty else {
                window.orderOut(nil)
                window.contentView = nil
                // Режим приложения возвращаем: съёмка не должна превращать
                // «Нору без иконки в Dock» в обычное приложение навсегда.
                NSApp.setActivationPolicy(previousPolicy)
                done()
                return
            }
            currentKey = keys.removeFirst()
            shotsLeft = shots
            view.show(currentKey)
            waitLoaded(tries: 0)
        }

        func waitLoaded(tries: Int) {
            guard tries < 75 else {
                trace("\(currentKey): не дождались загрузки")
                nextKey()
                return
            }
            if view.isReady {
                // Связь со страницей: если процесс заморожен, здесь будет пусто.
                view.ping { answer in
                    trace("\(currentKey): связь — \(answer)")
                }
                trace("готов \(currentKey)")
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { nextShot() }
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { waitLoaded(tries: tries + 1) }
            }
        }

        func nextShot() {
            guard !shotsLeft.isEmpty else { nextKey(); return }
            let (label, mouth, gaze, clip) = shotsLeft.removeFirst()
            let name = currentKey.replacingOccurrences(of: Pet3D.keyPrefix, with: "") + "-" + label
            view.gaze(gaze.x, gaze.y)
            view.mouth(mouth, speaking: mouth > 0)
            if let clip { view.play(clip) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                trace("снимаю \(name)")
                awaitingShot = name
                view.capture(image: name, to: dir + "/" + name + ".png") {
                    awaitingShot = ""
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { nextShot() }
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 10.0) { shotTimeout(name) }
            }
        }

        nextKey()
    }
}

private func trace(_ line: String) {
    Pet3DLog.remember("<pet3d> " + line)
}

enum Pet3DLog {
    private static var lines: [String] = []
    private static let limit = 60

    static func remember(_ line: String) {
        lines.append(line)
        if lines.count > limit { lines.removeFirst(lines.count - limit) }
        if ProcessInfo.processInfo.environment["NORA_PET_DEBUG"] != nil {
            print(line)
            fflush(stdout)
        }
    }

    static var recent: [String] { lines }
}
