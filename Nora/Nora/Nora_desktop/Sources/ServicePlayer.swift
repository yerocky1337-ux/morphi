import AppKit
import WebKit

// MARK: - Треки сервисов внутри Норы

/// Играет треки Яндекс Музыки прямо в Норе — через её официальный встраиваемый плеер
/// (тот, что Яндекс даёт для сайтов). Плеер живёт в невидимом окне, а управляет им Нора:
/// у плеера есть обычный звуковой элемент, и Нора берёт у него время, длину и паузу,
/// перематывает и плавно меняет громкость. Звук не скачивается и не сохраняется:
/// его отдаёт Яндекс по своим правилам — без входа только отрывок, со входом — трек целиком.
final class ServicePlayer: NSObject, WKNavigationDelegate {

    static let shared = ServicePlayer()

    /// Состояние: играет ли, где сейчас и сколько длится (секунды; nil — плеер ещё не сказал).
    var onStarted: (() -> Void)?
    var onState: ((_ playing: Bool, _ position: Double?, _ duration: Double?) -> Void)?
    /// Трек доиграл до конца.
    var onEnded: (() -> Void)?
    /// Трек так и не заиграл.
    var onFailed: (() -> Void)?
    /// Сервис отдал только отрывок (без входа): длина отрывка в секундах.
    var onPreview: ((Double) -> Void)?

    /// Подходит конец трека: пора плавно начинать следующий (переход как в Spotify).
    var onNearEnd: (() -> Void)?

    /// Две «деки», как у диджея: пока одна доигрывает и затихает, другая уже начинает следующий трек.
    private let decks = [Deck(), Deck()]
    private var active = 0
    private var playbackGain = 1.0
    private var deck: Deck { decks[active] }
    private var web: WKWebView? { deck.web }
    private var poll: Timer?
    /// Прошлая дека ждёт, пока зазвучит следующий трек, чтобы начать затихать.
    private weak var pendingRetire: Deck?
    /// Пока играет — не даём macOS усыплять Нору (App Nap): иначе звук и опрос плеера рвутся.
    private var activity: NSObjectProtocol?
    private var loginWindow: NSWindow?

    /// Плавное появление и затухание звука, секунды (без перехода между треками).
    static let fade: Double = 1.6

    /// Переход между треками, как в Spotify: столько секунд конец трека и начало следующего
    /// звучат вместе — один затихает, другой нарастает. 0 — без перехода.
    /// Сколько секунд обычно грузится следующий трек: его начинаем раньше на это время.
    static let loadLead: Double = 3

    static var crossfade: Double {
        get { UserDefaults.standard.object(forKey: "nora_crossfade") as? Double ?? 6 }
        set { UserDefaults.standard.set(max(0, min(12, newValue)), forKey: "nora_crossfade") }
    }

    /// Встраиваемый плеер для ссылки на трек; nil — у ссылки его нет.
    /// Пока — Яндекс Музыка: плееры Spotify и SoundCloud в невидимом окне не запускаются,
    /// их треки открываются в самих сервисах.
    static func embedURL(for link: String) -> URL? {
        // music.yandex.ru/album/<альбом>/track/<трек> → …/iframe/album/<альбом>/track/<трек>
        guard case .track = YandexMusic.source(from: link), let url = MusicImport.yandexURL(link) else { return nil }
        return URL(string: "https://music.yandex.ru/iframe" + url.path)
    }

    // MARK: Управление

    func setPlaybackGain(_ value: Double) {
        guard value.isFinite else { return }
        playbackGain = min(1, max(0, value))
        for deck in decks {
            deck.web?.evaluateJavaScript("window.noraSetGain && window.noraSetGain(\(playbackGain))", completionHandler: nil)
        }
    }

    /// Включить трек. false — у ссылки нет встраиваемого плеера.
    @discardableResult
    /// crossfade — следующий трек плавно входит, пока текущий затихает (на второй деке).
    func play(_ link: String, duration: Double = 0, crossfade: Bool = false) -> Bool {
        guard let url = Self.embedURL(for: link) else { return false }
        let overlap = Self.crossfade
        let blend = crossfade && overlap > 0 && deck.wasPlaying
        if blend {
            // Текущая дека играет дальше, пока следующий трек грузится; затихать начнёт,
            // когда он зазвучит (см. tick) — так треки звучат вместе всё время перехода.
            let old = deck
            old.retiring = true
            old.wantsPlaying = false
            pendingRetire = old
            active = 1 - active
        } else {
            pendingRetire = nil
        }
        // Переключили вручную во время перехода — затихающий трек убираем быстро.
        for other in decks where other !== deck && other.web != nil && other !== pendingRetire {
            retire(other, over: 0.4)
        }
        keepAwake(true)
        let next = deck
        next.retiring = false
        next.duration = duration
        next.wantsPlaying = true
        next.wasPlaying = false
        next.startAttempts = 0
        next.previewReported = false
        next.nearEndReported = false
        let web = webView(for: next, fadeIn: blend ? overlap : Self.fade)
        web.load(URLRequest(url: url))
        startPolling()
        return true
    }

    /// Дека затихает за `seconds` и останавливается.
    private func retire(_ old: Deck, over seconds: Double) {
        old.retiring = true
        old.wantsPlaying = false
        old.wasPlaying = false
        old.web?.evaluateJavaScript("window.noraFadeOut && window.noraFadeOut(\(seconds))", completionHandler: nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds + 0.6) { [weak old] in
            guard let old, old.retiring else { return }
            old.web?.loadHTMLString("", baseURL: nil)
        }
    }

    func pause() {
        deck.wantsPlaying = false
        keepAwake(false)
        for other in decks where other.retiring { retire(other, over: 0.3) }
        run("window.noraPause && window.noraPause()")
    }

    func resume() {
        deck.wantsPlaying = true
        keepAwake(true)
        run("window.noraResume && window.noraResume()")
    }

    /// Перемотка — щелчком по полосе самого плеера: поток перематывает он сам
    /// (у звукового элемента напрямую перемотка зависает в ожидании данных).
    func seek(to seconds: Double) {
        run("window.noraSeek && window.noraSeek(\(max(0, seconds)))")
    }

    func stop() {
        keepAwake(false)
        poll?.invalidate()
        poll = nil
        for each in decks {
            each.wantsPlaying = false
            each.retiring = false
            each.web?.evaluateJavaScript("window.noraMedia && window.noraMedia.pause()", completionHandler: nil)
            each.web?.loadHTMLString("", baseURL: nil)
        }
    }

    private func keepAwake(_ on: Bool) {
        if on, activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled],
                                                             reason: "Нора играет музыку")
        } else if !on, let token = activity {
            ProcessInfo.processInfo.endActivity(token)
            activity = nil
        }
    }

    private func run(_ script: String) {
        web?.evaluateJavaScript(script, completionHandler: nil)
    }

    // MARK: Вход в сервис

    /// Окно входа: человек сам входит в свой аккаунт сервиса. Вход сохраняется в Норе
    /// (общие куки с невидимым плеером) — после него сервис отдаёт треки целиком.
    func showLogin(_ service: MusicService) {
        let address: String
        switch service {
        case .yandex: address = "https://passport.yandex.ru/auth?retpath=https%3A%2F%2Fmusic.yandex.ru%2F"
        case .spotify: address = "https://accounts.spotify.com/login?continue=https%3A%2F%2Fopen.spotify.com%2F"
        case .vk: address = "https://vk.com/music"
        case .soundcloud: address = "https://soundcloud.com/signin"
        }
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        let login = WKWebView(frame: NSRect(x: 0, y: 0, width: 480, height: 640), configuration: config)
        login.customUserAgent = Self.safariAgent
        login.load(URLRequest(url: URL(string: address)!))
        let window = NSWindow(contentRect: login.frame, styleMask: [.titled, .closable, .resizable],
                              backing: .buffered, defer: false)
        window.title = "Вход: \(service.title)"
        window.contentView = login
        window.isReleasedWhenClosed = false
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        loginWindow = window
    }

    // MARK: Плеер

    /// Страница деки; скрипт управления звуком ставится заново на каждый трек — с нужным нарастанием.
    private func webView(for deck: Deck, fadeIn: Double) -> WKWebView {
        if let web = deck.web {
            let scripts = web.configuration.userContentController
            let kept = scripts.userScripts.filter { !$0.source.contains("noraFadeIn") }
            scripts.removeAllUserScripts()
            scripts.addUserScript(WKUserScript(source: Self.mediaHook(fadeIn: fadeIn, gain: playbackGain), injectionTime: .atDocumentStart,
                                               forMainFrameOnly: true))
            kept.forEach { scripts.addUserScript($0) }
            return web
        }
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        // Играть без щелчка по самой странице: команду «играть» даёт Нора.
        config.mediaTypesRequiringUserActionForPlayback = []
        // Невидимую страницу WebKit притормаживает — плеер опрашивался рывками, звук мог рваться.
        if #available(macOS 14.0, *) { config.preferences.inactiveSchedulingPolicy = .none }
        // Ещё до скриптов страницы: запоминаем звуковой элемент плеера и даём Норе управлять им.
        config.userContentController.addUserScript(WKUserScript(source: Self.mediaHook(fadeIn: fadeIn, gain: playbackGain), injectionTime: .atDocumentStart,
                                                                forMainFrameOnly: true))
        // Служебная проверка: ошибки страницы плеера — в вывод Норы.
        if ProcessInfo.processInfo.environment["NORA_SERVICE_PLAY_CHECK"] != nil {
            let script = """
            ['error','warn'].forEach(k => { const o = console[k]; console[k] = (...a) => { try { window.webkit.messageHandlers.nora.postMessage(k + ': ' + a.map(String).join(' ')); } catch (e) {} o.apply(console, a); }; });
            window.addEventListener('error', e => window.webkit.messageHandlers.nora.postMessage('onerror: ' + e.message));
            """
            config.userContentController.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentStart, forMainFrameOnly: false))
            config.userContentController.add(DebugLog(), name: "nora")
        }
        // Невидимая страница плеера не трогает курсор. Плееры прячут его над видео («cursor: none»),
        // и WebKit применял это ко всей Норе — курсор иногда пропадал, хотя окна плеера не видно.
        let keepCursor = """
        (() => { const s = document.createElement('style'); s.textContent = '*{cursor:auto!important}';
          (document.head || document.documentElement).appendChild(s); })()
        """
        config.userContentController.addUserScript(WKUserScript(source: keepCursor, injectionTime: .atDocumentEnd,
                                                                forMainFrameOnly: false))
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 800, height: 600), configuration: config)
        web.navigationDelegate = self
        // Без «Safari» в подписи плееры сервисов считают браузер неподходящим и не играют.
        web.customUserAgent = Self.safariAgent
        // Окно за пределами экранов и прозрачное: система не переносит его на экран,
        // его нет в «Окне» и при переключении окон — плеер работает, но его не видно.
        let window = OffscreenWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 800, height: 600),
                                     styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.ignoresMouseEvents = true
        window.alphaValue = 0
        window.isExcludedFromWindowsMenu = true
        window.collectionBehavior = [.transient, .ignoresCycle, .stationary]
        window.contentView = web
        // Служебная проверка — без звука (у WebKit это закрытая настройка, только для проверки).
        if ProcessInfo.processInfo.environment["NORA_SERVICE_MUTE"] != nil {
            web.perform(Selector(("_setPageMuted:")), with: NSNumber(value: 1))
        }
        window.orderBack(nil)
        deck.host = window
        deck.web = web
        return web
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        decks.first { $0.web === webView }?.startAttempts = 0
    }

    private func startPolling() {
        poll?.invalidate()
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(timer, forMode: .common)
        poll = timer
    }

    /// Раз в полсекунды: время, длина и пауза — прямо у звукового элемента плеера.
    /// Пока звука нет — жмём «играть» в самом плеере (настоящим щелчком: WebKit иначе звук не включит).
    private func tick() {
        let deck = self.deck
        guard let web = deck.web else { return }
        web.evaluateJavaScript(Self.stateScript) { [weak self] result, _ in
            // Отвечает только играющая дека: затихающая доигрывает молча.
            guard let self, deck === self.deck, !deck.retiring, let state = result as? [String: Any] else { return }
            let overlap = Self.crossfade
            let hasMedia = state["media"] as? Bool ?? false
            let playing = state["playing"] as? Bool ?? false
            let ended = state["ended"] as? Bool ?? false
            let position = state["pos"] as? Double
            let length = (state["dur"] as? Double).flatMap { $0.isFinite && $0 > 0 ? $0 : nil }

            if deck.wantsPlaying, !deck.wasPlaying, !playing {
                guard deck.startAttempts < 24 else {
                    self.stop()
                    self.onFailed?()
                    return
                }
                deck.startAttempts += 1
                if deck.startAttempts % 2 == 0 { self.click(whenPlaying: false) }
            }
            if playing {
                if !deck.wasPlaying { self.onStarted?() }
                deck.wasPlaying = true
                if let old = self.pendingRetire {
                    self.pendingRetire = nil
                    self.retire(old, over: overlap)
                }
            }
            // Яндекс без входа отдаёт 30-секундный отрывок вместо трека.
            if let length, !deck.previewReported, length <= 31, deck.duration > 45 {
                deck.previewReported = true
                self.onPreview?(length)
            }
            // За время перехода (плюс пара секунд на загрузку) до конца — пора начинать следующий трек.
            if overlap > 0, deck.wantsPlaying, deck.wasPlaying, playing, !deck.nearEndReported,
               let length, let position, length > overlap * 2 + 8, length - position <= overlap + Self.loadLead {
                deck.nearEndReported = true
                self.onNearEnd?()
                if deck !== self.deck { return }
            }
            if deck.wantsPlaying, deck.wasPlaying, hasMedia, ended {
                deck.wasPlaying = false
                deck.wantsPlaying = false
                self.keepAwake(false)
                self.onEnded?()
                return
            }
            self.onState?(playing || (deck.wantsPlaying && !deck.wasPlaying), position, length)
        }
    }

    /// Для служебной проверки: что сейчас у плеера.
    func debugState(_ completion: @escaping (String) -> Void) {
        let probe = "(() => { const m = window.noraMedia; if (!m) return 'нет элемента'; return ['t=' + m.currentTime.toFixed(1), 'dur=' + m.duration, 'paused=' + m.paused, 'seeking=' + m.seeking, 'ready=' + m.readyState, 'vol=' + m.volume.toFixed(2), 'buf=' + (m.buffered.length ? m.buffered.start(0).toFixed(0) + '-' + m.buffered.end(m.buffered.length - 1).toFixed(0) : 'нет'), 'src=' + (m.currentSrc || '').slice(0, 30)].join(' '); })()"
        web?.evaluateJavaScript(probe) { result, error in
            completion("\(result ?? "-") \(error.map { "ошибка \($0)" } ?? "")")
        }
    }

    /// whenPlaying — жать, только если плеер сейчас играет (пауза), иначе — только если стоит (играть).
    private func click(whenPlaying: Bool) {
        guard let web else { return }
        web.evaluateJavaScript(Self.buttonFinder + """
        (() => { if (noraPlaying() !== \(whenPlaying)) return null; const b = noraButton(); if (!b) return null;
          const r = b.getBoundingClientRect(); return [r.left + r.width / 2, r.top + r.height / 2]; })()
        """) { [weak self] result, _ in
            guard let self, let web = self.deck.web, let window = web.window,
                  let point = result as? [Double], point.count == 2 else { return }
            // Координаты страницы — от верхнего края, у окна — от нижнего.
            let inView = NSPoint(x: point[0], y: web.isFlipped ? point[1] : web.bounds.height - point[1])
            let location = web.convert(inView, to: nil)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                guard let event = NSEvent.mouseEvent(with: type, location: location, modifierFlags: [],
                                                     timestamp: ProcessInfo.processInfo.systemUptime,
                                                     windowNumber: window.windowNumber, context: nil,
                                                     eventNumber: 0, clickCount: 1, pressure: 1) else { continue }
                if type == .leftMouseDown { web.mouseDown(with: event) } else { web.mouseUp(with: event) }
            }
        }
    }

    static let safariAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 "
        + "(KHTML, like Gecko) Version/18.0 Safari/605.1.15"

    // MARK: Скрипты для страниц плееров

    /// Звуковой элемент плеера (его нет в документе) ловим в момент «играть» и управляем им:
    /// пауза и продолжение — с плавным затуханием и нарастанием, в начале трека — плавный вход,
    /// за пару секунд до конца — плавный выход: переходы между треками без щелчков.
    static func mediaHook(fadeIn: Double, gain: Double) -> String { """
    (() => {
      const fade = \(fade);
      const noraFadeIn = \(fadeIn);
      let ramp = null;
      let gain = \(gain), envelope = 0;
      const applyGain = m => { if (m) m.volume = envelope * gain; };
      window.noraSetGain = value => {
        gain = Math.min(1, Math.max(0, value));
        applyGain(window.noraMedia);
      };
      // Громкость — по прошедшему времени, а не по числу шагов: в фоне таймеры редкие.
      // Равная энергия: входящая дека идёт по sin, уходящая по cos — середина не проваливается.
      function rampTo(m, target, seconds, done) {
        clearInterval(ramp);
        const start = envelope, began = performance.now();
        const step = () => {
          const k = Math.min(1, (performance.now() - began) / (seconds * 1000));
          const curve = target >= start ? Math.sin(k * Math.PI / 2) : 1 - Math.cos(k * Math.PI / 2);
          envelope = Math.min(1, Math.max(0, start + (target - start) * curve));
          applyGain(m);
          if (k >= 1) { clearInterval(ramp); ramp = null; if (done) done(); }
        };
        ramp = setInterval(step, 1000 / 60);
        step();
      }
      const play = HTMLMediaElement.prototype.play;
      HTMLMediaElement.prototype.play = function (...args) {
        if (window.noraMedia !== this) {
          window.noraMedia = this;
          envelope = 0;
          applyGain(this);
          // Первый старт — нарастание за время перехода; после паузы и перемотки — как обычно.
          let first = true;
          this.addEventListener('playing', () => {
            if (window.noraFadingOut) return;
            rampTo(this, 1, first ? noraFadeIn : fade);
            first = false;
          });
          this.addEventListener('timeupdate', () => {
            const left = this.duration - this.currentTime;
            if (isFinite(left) && left < fade + 0.4 && left > 0 && !window.noraFadingOut) {
              window.noraFadingOut = true;
              rampTo(this, 0, Math.max(0.2, left - 0.2));
            }
          });
        }
        return play.apply(this, args);
      };
      window.noraFadeOut = (seconds) => {
        const m = window.noraMedia; window.noraFadingOut = true;
        if (m) rampTo(m, 0, Math.max(0.1, seconds), () => m.pause());
      };
      window.noraPause = () => { const m = window.noraMedia; if (m) rampTo(m, 0, 0.35, () => m.pause()); };
      window.noraResume = () => { const m = window.noraMedia; if (m) { envelope = 0; applyGain(m); m.play(); rampTo(m, 1, 0.5); } };
      window.noraSeek = (seconds) => {
        const m = window.noraMedia;
        const bar = [...document.querySelectorAll('[class]')].find(e => /(^|\\s)_progress_/.test(e.className));
        if (!m || !bar || !isFinite(m.duration) || m.duration <= 0) { if (m) m.currentTime = seconds; return; }
        window.noraFadingOut = false;
        const r = bar.getBoundingClientRect();
        const x = r.left + r.width * Math.min(0.995, Math.max(0, seconds / m.duration)), y = r.top + r.height / 2;
        for (const type of ['pointerdown', 'mousedown', 'pointerup', 'mouseup', 'click']) {
          const Kind = type.startsWith('pointer') ? PointerEvent : MouseEvent;
          bar.dispatchEvent(new Kind(type, { bubbles: true, clientX: x, clientY: y, button: 0,
            buttons: type.endsWith('down') ? 1 : 0, pointerId: 1, isPrimary: true }));
        }
      };
    })();
    """ }

    /// Кнопка «играть/пауза» у каждого плеера.
    private static let buttonFinder = """
    function noraButton() {
      return document.querySelector('button[class*="iframe-play_"]')
        || document.querySelector('[data-testid="play-pause-button"]')
        || document.querySelector('.playButton');
    }
    function noraPlaying() {
      const m = window.noraMedia;
      if (m) return !m.paused && !m.ended;
      // Яндекс: на паузе — треугольник (путь «M7 19.5…»), во время игры — две полоски.
      const y = document.querySelector('button[class*="iframe-play_"] path');
      if (y) return !(y.getAttribute('d') || '').startsWith('M7 19.5');
      return false;
    }
    """

    static let stateScript = buttonFinder + """
    (() => {
      const m = window.noraMedia;
      if (m) return { media: true, playing: noraPlaying(), pos: m.currentTime, dur: m.duration, ended: m.ended };
      return { media: false, playing: noraPlaying(), pos: null, dur: null, ended: false };
    })()
    """
}

/// Одна дека: своя невидимая страница плеера и её состояние.
private final class Deck {
    var web: WKWebView?
    var host: NSWindow?
    var wantsPlaying = false
    var wasPlaying = false
    var startAttempts = 0
    var previewReported = false
    var nearEndReported = false
    /// Затихает после перехода на другую деку.
    var retiring = false
    /// Длина трека из плейлиста: если плеер отдаёт куда короче — это отрывок.
    var duration: Double = 0
}

/// Окно невидимого плеера: система не переносит его на экран (обычные окна она «подтягивает»
/// к видимой области — так плеер Яндекса и оказывался у человека на экране).
private final class OffscreenWindow: NSWindow {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Служебная проверка: печатает сообщения страницы плеера.
private final class DebugLog: NSObject, WKScriptMessageHandler {
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        print("страница пишет: \(String(describing: message.body).prefix(220))")
        fflush(stdout)
    }
}
