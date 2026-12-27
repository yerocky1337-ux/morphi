import AppKit
import UniformTypeIdentifiers
import WebKit

// MARK: - Текст песни

@MainActor
enum Lyrics {
    private struct Track: Equatable {
        let source: String
        let path: String?
        let title: String
        let artist: String
        let album: String

        init?(_ monitor: Monitor) {
            guard let source = monitor.nowPlayingSource, !monitor.trackTitle.isEmpty else { return nil }
            self.source = source
            path = monitor.currentTrackPath
            title = monitor.trackTitle
            artist = monitor.trackArtist
            album = monitor.trackAlbum
        }
    }

    private static var playback = LyricsLoadState<Track>()

    private static var lookup: Task<Void, Never>?
    private static var importedTrack: (Track, TimedLyrics)?
    private static var failure = false
    static var online: Bool {
        get { UserDefaults.standard.object(forKey: "nora_lyrics_online") as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: "nora_lyrics_online")
            if !newValue { Karaoke.shared.close(); closer.close() }
        }
    }

    static func openCurrent(over host: NSView) {
        let monitor = Monitor.shared
        guard let track = Track(monitor) else { monitor.toast("Сейчас ничего не играет"); return }
        closer.dismiss(animated: false)
        lookup?.cancel()
        let id = playback.begin(track)
        let artist = track.artist == "Файл на этом Mac" ? "" : track.artist
        let duration = monitor.trackDuration
        failure = false
        if importedTrack?.0 != track { importedTrack = nil }
        if !online || importedTrack != nil {
            show(title: track.title, artist: artist, cover: monitor.trackArtwork, page: nil, timed: importedTrack?.1, over: host)
            return
        }
        show(title: track.title, artist: artist, cover: monitor.trackArtwork, page: nil, over: host, loading: true)
        let query = LyricsLibrary.Query(title: track.title, artist: artist, album: track.album, duration: duration)
        lookup = Task { [weak host] in
            var value: TimedLyrics?
            var failed = false
            do { value = try await LyricsLibrary.shared.lookup(query) }
            catch { failed = true }
            guard !Task.isCancelled, let host, playback.accepts(id, for: Track(monitor)), online else { return }
            if let length = value?.duration, monitor.trackDuration > 1, abs(length - monitor.trackDuration) > 2 {
                value = nil
            }
            failure = failed
            show(title: track.title, artist: artist, cover: monitor.trackArtwork, page: nil,
                 timed: value, over: host, animated: false)
        }
    }

    /// Ссылка на страницу песни с текстом; nil — у песни на Genius текста нет. completion — в главном потоке.
    static func find(title: String, artist: String, completion: @escaping @MainActor @Sendable (URL?) -> Void) {
        let query = "\(artist.components(separatedBy: ",").first ?? artist) \(cleanTitle(title))"
        guard online, var endpoint = URLComponents(string: "https://genius.com/api/search/song") else {
            completion(nil); return
        }
        endpoint.queryItems = [URLQueryItem(name: "q", value: query)]
        guard let url = endpoint.url else {
            completion(nil)
            return
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        request.setValue(ServicePlayer.safariAgent, forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: request) { data, _, _ in
            let link = data.flatMap { pick(from: $0, title: title, artist: artist) }
            DispatchQueue.main.async { completion(link) }
        }.resume()
    }

    /// Название без «(prod. by …)», «feat.» и версий — так Genius находит точнее.
    nonisolated static func cleanTitle(_ title: String) -> String {
        TimedLyrics.cleanTitle(title)
    }

    /// Выбор из ответа поиска: тот же исполнитель (или название), текст полный, не инструментал,
    /// не переводы и транслитерации от служебных аккаунтов Genius. Чистая функция — для самотеста.
    nonisolated static func pick(from data: Data, title: String, artist: String) -> URL? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let response = json["response"] as? [String: Any],
              let sections = response["sections"] as? [[String: Any]] else { return nil }
        let hits = sections.flatMap { $0["hits"] as? [[String: Any]] ?? [] }.compactMap { $0["result"] as? [String: Any] }
        let wantedArtists = artist.lowercased().components(separatedBy: CharacterSet(charactersIn: ",&"))
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let wantedTitle = cleanTitle(title).lowercased()
        for hit in hits {
            let name = ((hit["primary_artist"] as? [String: Any])?["name"] as? String ?? "").lowercased()
            let songTitle = (hit["title"] as? String ?? "").lowercased()
            guard !name.hasPrefix("genius"), hit["instrumental"] as? Bool != true,
                  (hit["lyrics_state"] as? String ?? "complete") == "complete",
                  let link = hit["url"] as? String, let url = URL(string: link), url.scheme == "https", url.host == "genius.com" else { continue }
            let sameArtist = wantedArtists.contains { name.contains($0) || $0.contains(name) }
            let sameTitle = songTitle.contains(wantedTitle) || wantedTitle.contains(songTitle)
            if sameArtist && sameTitle { return url }
        }
        return nil
    }

    // MARK: Слой поверх Норы

    /// Текст открывается слоем поверх окна Норы — как экран текста в плеерах, а не отдельным окном.
    static func show(title: String, artist: String, cover: NSImage?, page: URL?, timed: TimedLyrics? = nil,
                     over host: NSView, loading: Bool = false, animated: Bool = true) {
        closer.dismiss(animated: false)
        let background = DesignSystem.surface.resolve(Theme.isLight)

        let root = LyricsLayer()
        root.translatesAutoresizingMaskIntoConstraints = false
        root.wantsLayer = true
        root.layer?.backgroundColor = background.cgColor

        // Слева — обложка, название и исполнитель, как в плеерах.
        let art = NSImageView()
        art.translatesAutoresizingMaskIntoConstraints = false
        art.image = cover ?? NSImage(compatSymbol: "music.note", accessibilityDescription: nil)
        art.imageScaling = .scaleProportionallyUpOrDown
        art.wantsLayer = true
        art.layer?.cornerRadius = NoraUI.Radius.card
        art.layer?.masksToBounds = true
        art.layer?.backgroundColor = Theme.cardStrong.cgColor
        let name = makeLabel(title, font: Theme.text(15, .semibold), color: Theme.text, align: .center)
        let by = makeLabel(artist, font: Theme.text(13), color: Theme.textDim, align: .center)
        for label in [name, by] { label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal) }
        let source = makeLabel("Текст — Genius", font: Theme.text(11), color: Theme.textMuted, align: .center)
        let left = NSStackView.vertical(spacing: 8, alignment: .centerX)
        left.translatesAutoresizingMaskIntoConstraints = false
        left.addArrangedSubview(art)
        left.setCustomSpacing(18, after: art)
        left.addArrangedSubview(name)
        left.addArrangedSubview(by)
        left.setCustomSpacing(14, after: by)
        left.addArrangedSubview(source)
        // Под названием — маленький плеер: полоса времени и «назад / пауза / дальше», без «Нравится».
        let player = LyricsMiniPlayer()
        left.setCustomSpacing(18, after: source)
        left.addArrangedSubview(player)
        player.widthAnchor.constraint(equalTo: art.widthAnchor).isActive = true
        let webHost = NSView()
        webHost.translatesAutoresizingMaskIntoConstraints = false
        let lines = TimedLyricsView(lyrics: timed, loading: loading)
        lines.onSeek = { [weak player] target in player?.jump(to: target) }
        root.player = player
        root.lines = lines
        if failure && !loading && timed == nil { lines.showFailure() }
        let retry = makePillButton("Повторить поиск", symbol: "arrow.clockwise", height: 44,
                                   target: root, action: #selector(LyricsLayer.retry))
        root.onRetry = { [weak host] in
            if let host, online { openCurrent(over: host) }
        }
        let calibration = NSStackView.horizontal(spacing: 4)
        for (i, title) in ["−", "0.0 с", "+"].enumerated() {
            let b = makePillButton(title, height: 44, target: lines, action: #selector(TimedLyricsView.adjust(_:)))
            b.tag = i - 1
            b.setAccessibilityLabel(["Текст позже", "Сбросить сдвиг", "Текст раньше"][i])
            b.widthAnchor.constraint(greaterThanOrEqualToConstant: i == 1 ? 84 : 44).isActive = true
            if i == 1 { lines.offsetLabel = b }
            calibration.addArrangedSubview(b)
        }
        let karaoke = makeCircleButton("music.mic", diameter: 44, title: "Караоке и перевод строк", target: closer,
                                        action: #selector(LyricsCloser.karaoke))
        calibration.addArrangedSubview(karaoke)
        left.addArrangedSubview(calibration)
        player.onScrub = { [weak lines] position in lines?.setScrubPosition(position) }
        var timedNow = timed
        let karaokeTrack = Track(Monitor.shared)
        closer.karaokeAction = { [weak lines] in
            guard let karaokeTrack, let timedNow, let lines else { return }
            Karaoke.shared.show(timedNow, offset: lines.currentOffset) { Track(Monitor.shared) == karaokeTrack }
        }
        var timedSource = importedTrack == nil ? "LRCLIB" : "импорт"
        var link = page
        var attempted = false
        let importButton = makePillButton("Импортировать .lrc", symbol: "square.and.arrow.down", height: 44,
                                          target: closer, action: #selector(LyricsCloser.importLyrics(_:)))
        importButton.setAccessibilityLabel("Импортировать текст песни из файла .lrc или .txt")
        importButton.toolTip = "Открыть файл .lrc или .txt с текстом этой песни. Файл читается локально и хранится только пока открыто окно."
        let missingPage = makeFlowLabel("На Genius текст не найден.", font: Theme.text(16), color: Theme.text)
        missingPage.alignment = .center
        let lyricsMode = NSSegmentedControl(labels: ["Genius", "Синхронно"], trackingMode: .selectOne,
                                            target: closer, action: #selector(LyricsCloser.changeMode(_:)))
        lyricsMode.translatesAutoresizingMaskIntoConstraints = false
        lyricsMode.appearance = NSAppearance(named: Theme.isLight ? .aqua : .darkAqua)
        let prefersTimed = UserDefaults.standard.object(forKey: "nora_prefer_timed_lyrics") as? Bool != false
        lyricsMode.selectedSegment = page == nil || (timed != nil && prefersTimed) ? 1 : 0
        lyricsMode.isEnabled = !loading && online
        lyricsMode.setAccessibilityLabel("Как показывать текст песни")
        var geniusLoaded = false
        func updateMode() {
            let showTimed = lyricsMode.selectedSegment == 1
            lines.isHidden = !showTimed
            calibration.isHidden = !showTimed || timedNow?.hasTimedLines != true
            retry.isHidden = !showTimed || loading || timedNow != nil || !online
            webHost.isHidden = showTimed || link == nil
            missingPage.isHidden = showTimed || link != nil
            if showTimed, let tuned = timedNow {
                source.stringValue = tuned.hasTimedLines ? "Синхронизация · \(timedSource)" : Localizer.shared.translate(tuned.instrumental ? "Инструментал" : "Текст без синхронизации")
            } else {
                source.stringValue = showTimed ? "" : "Текст — Genius"
            }
            guard !showTimed, online, !geniusLoaded else { return }
            if link == nil, !attempted {
                attempted = true
                missingPage.stringValue = Localizer.shared.translate("Ищу текст песни…")
                find(title: title, artist: artist) { [weak root] result in
                    guard let root, root === closer.layer, online else { return }
                    link = result
                    missingPage.stringValue = Localizer.shared.translate("Для этого трека нет текста")
                    closer.modeChanged?()
                }
            }
            if let page = link {
                let web = WKWebView(frame: .zero)
                web.translatesAutoresizingMaskIntoConstraints = false
                web.customUserAgent = ServicePlayer.safariAgent
                web.setValue(false, forKey: "drawsBackground")
                web.navigationDelegate = scroller
                webHost.addSubview(web)
                web.pin(to: webHost)
                geniusLoaded = true
                web.load(URLRequest(url: page))
            }
        }
        closer.modeChanged = updateMode
        closer.importAction = { [weak lines, weak root, weak importButton] in
            let expected = Track(Monitor.shared)
            let panel = NSOpenPanel()
            panel.title = "Импортировать текст песни"
            panel.message = "Выберите файл .lrc с таймкодами или обычный .txt"
            panel.prompt = "Импортировать"
            panel.allowsMultipleSelection = false
            panel.canChooseDirectories = false
            panel.allowedContentTypes = [UTType(filenameExtension: "lrc") ?? .plainText, .plainText]
            guard panel.runModal() == .OK, let url = panel.url else { return }
            guard root === closer.layer, expected == Track(Monitor.shared) else { return }
            guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 1_048_576,
                  let data = try? Data(contentsOf: url, options: .mappedIfSafe),
                  let imported = TimedLyrics.imported(from: data, duration: Monitor.shared.trackDuration),
                  url.pathExtension.lowercased() != "lrc" || imported.hasTimedLines else {
                Monitor.shared.toast("Не удалось прочитать текст. Проверьте формат .lrc или .txt")
                return
            }
            lookup?.cancel()
            Karaoke.shared.close()
            if let expected { importedTrack = (expected, imported) }
            timedNow = imported
            timedSource = "импорт ." + url.pathExtension.lowercased()
            lines?.setLyrics(imported, source: "import")
            lyricsMode.selectedSegment = 1
            lyricsMode.isEnabled = online
            lines?.update(Monitor.shared.lyricsPlaybackPosition)
            importButton?.toolTip = "Текст импортирован из \(url.lastPathComponent) и хранится только пока открыто это окно."
            updateMode()
        }
        updateMode()
        let track = playback.track
        var lastTrackSeen = ProcessInfo.processInfo.systemUptime
        player.onPosition = { [weak host, weak lines, weak art] position in
            if let track {
                if let current = Track(Monitor.shared) {
                    lastTrackSeen = ProcessInfo.processInfo.systemUptime
                    if current != track {
                        if let host { openCurrent(over: host) }
                        return
                    }
                } else {
                    if ProcessInfo.processInfo.systemUptime - lastTrackSeen > 2 {
                        cancelLookup()
                        closer.dismiss(animated: false)
                    }
                    return
                }
            }
            if let image = Monitor.shared.trackArtwork, art?.image !== image { art?.image = image }
            lines?.update(position)
        }
        lines.update(Monitor.shared.lyricsPlaybackPosition)

        // Закрыть — круглая кнопка со стрелкой вниз в правом верхнем углу.
        let close = makeCircleButton("chevron.down", diameter: 44,
                                     title: "Закрыть текст песни", target: closer, action: #selector(LyricsCloser.close))

        root.addSubview(left)
        let right = NSView()
        right.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(right)
        right.addSubview(webHost)
        webHost.pin(to: right)
        right.addSubview(lines)
        lines.pin(to: right)
        right.addSubview(missingPage)
        missingPage.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(lyricsMode)
        root.addSubview(importButton)
        root.addSubview(close)
        right.addSubview(retry)
        host.placeOverlay(root)
        let preferredArtwork = art.widthAnchor.constraint(equalToConstant: 248)
        preferredArtwork.priority = .defaultLow
        let preferredSidebar = left.widthAnchor.constraint(equalToConstant: 300)
        preferredSidebar.priority = .defaultHigh
        NSLayoutConstraint.activate([
            left.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 28),
            left.topAnchor.constraint(greaterThanOrEqualTo: root.topAnchor, constant: 24),
            left.bottomAnchor.constraint(lessThanOrEqualTo: root.bottomAnchor, constant: -24),
            left.widthAnchor.constraint(lessThanOrEqualTo: root.widthAnchor, multiplier: 0.41),
            left.centerYAnchor.constraint(equalTo: root.centerYAnchor),
            art.widthAnchor.constraint(lessThanOrEqualTo: left.widthAnchor),
            art.heightAnchor.constraint(equalTo: art.widthAnchor),
            preferredArtwork, preferredSidebar,
            name.widthAnchor.constraint(lessThanOrEqualTo: left.widthAnchor),
            by.widthAnchor.constraint(lessThanOrEqualTo: left.widthAnchor),
            right.leadingAnchor.constraint(equalTo: left.trailingAnchor, constant: 34),
            right.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -24),
            right.topAnchor.constraint(equalTo: close.bottomAnchor, constant: 12),
            right.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -16),
            missingPage.centerYAnchor.constraint(equalTo: right.centerYAnchor),
            missingPage.leadingAnchor.constraint(equalTo: right.leadingAnchor, constant: 20),
            missingPage.trailingAnchor.constraint(equalTo: right.trailingAnchor, constant: -20),
            close.topAnchor.constraint(equalTo: root.safeAreaLayoutGuide.topAnchor, constant: 16),
            close.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            lyricsMode.centerYAnchor.constraint(equalTo: close.centerYAnchor),
            lyricsMode.trailingAnchor.constraint(equalTo: close.leadingAnchor, constant: -12),
            lyricsMode.widthAnchor.constraint(equalToConstant: 190),
            lyricsMode.heightAnchor.constraint(equalToConstant: 44),
            retry.topAnchor.constraint(equalTo: right.centerYAnchor, constant: 44),
            retry.centerXAnchor.constraint(equalTo: right.centerXAnchor),
            importButton.centerYAnchor.constraint(equalTo: close.centerYAnchor),
            importButton.trailingAnchor.constraint(equalTo: lyricsMode.leadingAnchor, constant: -8),

            importButton.widthAnchor.constraint(lessThanOrEqualToConstant: 190),
            importButton.leadingAnchor.constraint(greaterThanOrEqualTo: root.leadingAnchor, constant: 16),
        ])
        closer.layer = root
        root.onClose = { closer.close() }
        root.window?.makeFirstResponder(root)
        // Выезжает снизу и проявляется. Сдвиг — слоем: раскладку не трогаем.
        host.layoutSubtreeIfNeeded()
        guard animated, !Motion.off else { return }
        root.alphaValue = 0
        root.layer?.setAffineTransform(CGAffineTransform(translationX: 0, y: -40))
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.34
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1)
            context.allowsImplicitAnimation = true
            root.animator().alphaValue = 1
            root.layer?.setAffineTransform(.identity)
        }
    }

    @MainActor
    static func layoutCheck() -> Bool {
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 823, height: 620))
        defer { closer.dismiss(animated: false) }
        let testLyrics = TimedLyrics("[00:00.00]Тестовая строка\n[00:02.00]Следующая строка")
        show(title: "Тестовый трек", artist: "Исполнитель", cover: nil, page: nil, timed: testLyrics,
             over: host, animated: false)
        guard let overlay = closer.layer else { return false }
        guard let timed = AppDelegate.allViews(in: overlay).compactMap({ $0 as? TimedLyricsView }).first else { return false }
        timed.update(0)
        if let file = ProcessInfo.processInfo.environment["NORA_LYRICS_PNG"] {
            let sample = (0..<40).map { i in
                let texts = ["Ночь зажигает фонари", "В окнах качается свет", "Тихо по рельсам бегут до рассвета последние поезда", "", "Музыка медленно тает", "И начинается день"]
                return String(format: "[%02d:%02d.00]", i / 30, (i * 2) % 60) + texts[i % texts.count]
            }
            timed.setLyrics(TimedLyrics(sample.joined(separator: "\n")))
            timed.setScrubPosition(20)
            host.layoutSubtreeIfNeeded()
            if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                host.cacheDisplay(in: host.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: file))
            }
            timed.setScrubPosition(nil)
            timed.setLyrics(testLyrics)
            timed.update(0)
        }
        let children = AppDelegate.allViews(in: overlay)
        guard let mode = children.compactMap({ $0 as? NSSegmentedControl }).first,
              let close = children.compactMap({ $0 as? NSButton }).first(where: {
                  $0.accessibilityLabel() == "Закрыть текст песни"
              }) else { return false }
        let closeInHost = close.convert(close.bounds, to: host)
        let fitted = host.bounds.contains(closeInHost) && closeInHost.height >= 44 && mode.selectedSegment == 1
            && children.compactMap({ $0 as? NSTextField }).contains(where: { $0.stringValue == "Тестовая строка" })
        let smooth = timed.transitionCheck()
        let plainCheck = timed.plainCheck("Обычный текст без таймкодов\nВторая строка")
        let importButton = children.compactMap({ $0 as? NSButton }).first(where: {
            $0.accessibilityLabel()?.contains("Импортировать") == true
        })
        let importFits = importButton.map {
            host.bounds.contains($0.convert($0.bounds, to: host)) && $0.frame.height >= 44
        } ?? false
        if !fitted || !smooth || !plainCheck || !importFits {
            print("FAIL: timed lyrics geometry=\(fitted), transition=\(smooth), plain=\(plainCheck), import=\(importFits)")
        }
        if fitted && smooth && plainCheck && importFits {
            print("PASS: lyrics layout, centered active line, edge fade, plain text and .lrc import work")
        }
        return fitted && smooth && plainCheck && importFits
    }

    fileprivate static func cancelLookup() {
        lookup?.cancel()
        lookup = nil
        playback.invalidate()
    }

    private static let scroller = LyricsScroller()
    private static let closer = LyricsCloser()
}

/// Слой текста: забирает щелчки и прокрутку себе, чтобы они не уходили в Нору под ним.
private final class LyricsLayer: NSView {
    override var acceptsFirstResponder: Bool { true }
    weak var player: LyricsMiniPlayer?
    weak var lines: TimedLyricsView?
    var onRetry: (() -> Void)?
    @objc func retry() { onRetry?() }
    var onClose: (() -> Void)?

    override func cancelOperation(_ sender: Any?) { onClose?() }
    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 53:
            onClose?()
        case 49:
            Monitor.shared.togglePlay()
        case 24, 69, 27, 78:
            lines?.adjustOffset(event.keyCode == 24 || event.keyCode == 69 ? 1 : -1)
        case 123, 124:
            let step: TimeInterval = event.modifierFlags.contains(.shift) ? 15 : 5
            let target = Monitor.shared.lyricsPlaybackPosition + (event.keyCode == 124 ? step : -step)
            player?.jump(to: target)
        default:
            super.keyDown(with: event)
        }
    }
    override func mouseDown(with event: NSEvent) {}
    override func scrollWheel(with event: NSEvent) {}
    override var mouseDownCanMoveWindow: Bool { false }
}

/// Стрелка вниз (или Esc): слой уезжает вниз, гаснет и убирается.
@MainActor
private final class LyricsCloser: NSObject {
    weak var layer: NSView?

    @objc func close() {
        Lyrics.cancelLookup()
        dismiss(animated: true)
    }

    var modeChanged: (() -> Void)?
    var importAction: (() -> Void)?
    var karaokeAction: (() -> Void)?
    @objc func karaoke() { karaokeAction?() }

    @objc func importLyrics(_ sender: Any?) {
        importAction?()
    }

    @objc func changeMode(_ sender: NSSegmentedControl) {
        UserDefaults.standard.set(sender.selectedSegment == 1, forKey: "nora_prefer_timed_lyrics")
        modeChanged?()
    }

    func dismiss(animated: Bool) {
        modeChanged = nil
        importAction = nil
        karaokeAction = nil
        guard let layer else { return }
        self.layer = nil
        if let window = layer.window,
           let responder = window.firstResponder as? NSView, responder.isDescendant(of: layer) {
            let underneath = layer.superview?.subviews.last { $0 !== layer && $0 is NowPlayingExpanded }
            window.makeFirstResponder(underneath)
        }
        guard animated, !Motion.off else { layer.removeFromSuperview(); return }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.24
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            context.allowsImplicitAnimation = true
            layer.animator().alphaValue = 0
            layer.layer?.setAffineTransform(CGAffineTransform(translationX: 0, y: -40))
        }, completionHandler: { DispatchQueue.main.async { layer.removeFromSuperview() } })
    }
}

/// Когда страница Genius загрузилась — прокрутить к началу текста (как сделал бы человек).
private final class LyricsScroller: NSObject, WKNavigationDelegate {
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        webView.evaluateJavaScript("""
        (() => { const start = document.querySelector('[data-lyrics-container]') || document.querySelector('#lyrics-root');
          if (start) start.scrollIntoView({ block: 'start' }); })()
        """, completionHandler: nil)
    }
}

/// Строка текста: принимает щелчок и сообщает индекс, чтобы перемотать трек.
private final class LyricLineField: NSTextField {
    var lineIndex = 0
    var onTap: ((Int) -> Void)?

    override var acceptsFirstResponder: Bool { true }
    private var hoverArea: NSTrackingArea?
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(rect: .zero, options: [.inVisibleRect, .mouseEnteredAndExited, .activeInKeyWindow], owner: self)
        addTrackingArea(area)
        hoverArea = area
    }
    override func mouseEntered(with event: NSEvent) { layer?.backgroundColor = Theme.accent.withAlphaComponent(0.13).cgColor }
    override func mouseExited(with event: NSEvent) { layer?.backgroundColor = nil }
    override func accessibilityPerformPress() -> Bool { onTap?(lineIndex); return true }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 36 { onTap?(lineIndex) } else { super.keyDown(with: event) }
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        onTap?(lineIndex)
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }
}

/// Документ текста прокручивается сверху вниз: координата y растёт вниз.
private final class LyricsDocumentView: NSView {
    override var isFlipped: Bool { true }
}

/// Прокручиваемый текст песни: активная строка по центру, плавная прокрутка и затухание у краёв.
private final class TimedLyricsView: NSView {
    private var lyrics: TimedLyrics?
    weak var offsetLabel: NSButton?
    private var offset: TimeInterval = 0
    var currentOffset: TimeInterval { offset }

    @objc func adjust(_ sender: NSButton) { adjustOffset(sender.tag) }
    func adjustOffset(_ step: Int) {
        offset = step == 0 ? 0 : min(0.5, max(-0.5, (offset * 10 + Double(step)).rounded() / 10))
        Karaoke.shared.adjust(offset)
        offsetLabel?.title = String(format: "%+.1f с", offset)
        manualUntil = 0
        applyPosition(scrub ?? lastPosition, animate: false)
        scheduleBoundary()
    }
    func showFailure() {
        empty.stringValue = Localizer.shared.translate("Не удалось загрузить текст")
    }
    private let empty: NSTextField
    private let scrollView = NSScrollView()
    private let document = LyricsDocumentView()
    private let plainView = NSTextView()
    private let fade = CAGradientLayer()
    private var rows: [LyricLineField] = []
    private var frames: [NSRect] = []
    private var measuredHeight: CGFloat = 0
    private var manualUntil: Double = 0
    private var lastTime: Double = 0
    private var resumeScroll: Timer?
    private var boundary: Double?
    private var transition: Double {
        guard let active, let lines = lyrics?.lines, lines.indices.contains(active),
              lines.indices.contains(active + 1) else { return 0.4 }
        return max(0.08, min(0.4, (lines[active + 1].time - lines[active].time) * 0.48))
    }
    private var active: Int?
    private var scrub: TimeInterval?
    private var lastPosition: TimeInterval = 0
    private var measuredWidth: CGFloat = 0
    private var hasPositioned = false
    private var ticker: Timer?
    private var plainText = ""
    private var showingPlain = false
    private var initialLoading = false

    var onSeek: ((TimeInterval) -> Void)?
    /// Исходник, который сейчас показан: «online», «lrc:<путь>» или «plain:<путь>».
    private(set) var source: String?

    private let sideInset: CGFloat = 28
    private let verticalInset: CGFloat = 44
    private let rowSpacing: CGFloat = 18
    private static let fontSize: CGFloat = 26

    init(lyrics: TimedLyrics?, loading: Bool) {
        self.lyrics = lyrics
        self.initialLoading = loading
        let message = loading ? "Ищу текст песни…" : "Для этого трека нет текста"
        empty = makeFlowLabel(Localizer.shared.translate(message), font: Theme.text(20, .semibold),
                              color: Theme.textDim, lines: 3)
        empty.alignment = .center
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
        translatesAutoresizingMaskIntoConstraints = false

        scrollView.frame = bounds
        scrollView.autoresizingMask = [.width, .height]
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = false
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.verticalScrollElasticity = .allowed
        scrollView.horizontalScrollElasticity = .none
        scrollView.wantsLayer = true
        scrollView.layer?.masksToBounds = true
        scrollView.documentView = document
        scrollView.contentView.postsBoundsChangedNotifications = true
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(viewportChanged), name: NSView.boundsDidChangeNotification, object: scrollView.contentView)
        for event in [NSScrollView.willStartLiveScrollNotification, NSScrollView.didLiveScrollNotification,
                      NSScrollView.didEndLiveScrollNotification] {
            center.addObserver(self, selector: #selector(userScrolled), name: event, object: scrollView)
        }
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(accessibilityChanged),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        fade.colors = [NSColor.clear.cgColor, NSColor.black.cgColor, NSColor.black.cgColor, NSColor.clear.cgColor]
        fade.startPoint = CGPoint(x: 0.5, y: 0)
        fade.endPoint = CGPoint(x: 0.5, y: 1)
        scrollView.layer?.mask = fade
        addSubview(scrollView)

        plainView.isEditable = false
        plainView.isSelectable = true
        plainView.drawsBackground = false
        plainView.isRichText = false
        plainView.importsGraphics = false
        plainView.textContainerInset = NSSize(width: 0, height: 0)
        plainView.textContainer?.widthTracksTextView = true
        plainView.textContainer?.lineFragmentPadding = 0
        plainView.isHorizontallyResizable = false
        plainView.isVerticallyResizable = true
        plainView.autoresizingMask = [.width]
        plainView.isHidden = true
        plainView.setAccessibilityLabel("Текст песни без синхронизации")
        document.addSubview(plainView)

        addSubview(empty)
        empty.isHidden = lyrics != nil
        empty.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            empty.centerYAnchor.constraint(equalTo: centerYAnchor),
            empty.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18),
            empty.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -18),
        ])
        buildRows()
        preparePresentation()
    }

    /// Что показывать: синхронизированные строки, обычный текст или сообщение.
    private func preparePresentation() {
        showingPlain = false
        guard let lyrics else {
            empty.stringValue = Localizer.shared.translate(initialLoading ? "Ищу текст песни…" : "Для этого трека нет текста")
            empty.isHidden = false
            scrollView.isHidden = true
            return
        }
        if lyrics.hasTimedLines {
            showingPlain = false
            plainView.isHidden = true
            scrollView.isHidden = false
            empty.isHidden = true
            applyPosition(scrub ?? lyrics.lines.first?.time ?? 0, animate: false)
            return
        }
        let text = lyrics.displayText
        if !text.isEmpty {
            showingPlain = true
            plainText = text
            rows.forEach { $0.isHidden = true }
            plainView.isHidden = false
            scrollView.isHidden = false
            empty.isHidden = true
            setPlainText(text)
            layoutIfNeededForLyrics()
            return
        }
        showingPlain = false
        rows.forEach { $0.isHidden = true }
        plainView.isHidden = true
        scrollView.isHidden = true
        empty.isHidden = false
        empty.stringValue = Localizer.shared.translate(lyrics.instrumental ? "Инструментал" : "Для этого трека нет текста")
    }

    private func setPlainText(_ text: String) {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byWordWrapping
        style.alignment = .center
        style.lineSpacing = 6
        style.paragraphSpacing = 6
        plainView.textStorage?.setAttributedString(NSAttributedString(string: text, attributes: [
            .font: Theme.text(22, .medium), .foregroundColor: Theme.text, .paragraphStyle: style,
        ]))
        plainView.textColor = Theme.text
        plainView.font = Theme.text(22, .medium)
        plainView.selectedTextAttributes = [.backgroundColor: Theme.accent.withAlphaComponent(0.35)]
    }

    /// Подставляем текст после загрузки (онлайн или из файла): синхронные строки / обычный текст / пусто.
    func setLyrics(_ new: TimedLyrics?, source newSource: String? = nil) {
        lyrics = new
        source = newSource
        initialLoading = false
        active = nil
        hasPositioned = false
        measuredWidth = 0
        buildRows()
        preparePresentation()
        layoutIfNeededForLyrics()
    }

    required init?(coder: NSCoder) { nil }

    private func buildRows() {
        rows.forEach { $0.removeFromSuperview() }
        rows = []
        frames = []
        ticker?.invalidate()
        boundary = nil
        resumeScroll?.invalidate()
        manualUntil = 0
    }

    @objc private func accessibilityChanged() {
        updateFade()
        styleRows(animated: false)
        if Motion.off { scrollToActive(animated: false) }
    }

    @objc private func userScrolled() {
        guard !showingPlain else { return }
        manualUntil = CACurrentMediaTime() + 4
        resumeScroll?.invalidate()
        let resume = Timer(timeInterval: 4, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.manualUntil = 0
                self?.scrollToActive(animated: true)
            }
        }
        RunLoop.main.add(resume, forMode: .common)
        resumeScroll = resume
    }

    @objc private func viewportChanged() {
        mount(around: scrollView.contentView.bounds.midY)
    }

    /// Только видимые строки и небольшой запас. Строку клавиатурного фокуса сохраняем.
    private func mount(around y: CGFloat) {
        guard !showingPlain, let lyrics, !frames.isEmpty else { return }
        var lo = 0, hi = frames.count
        while lo < hi {
            let m = (lo + hi) / 2
            if frames[m].maxY < y { lo = m + 1 } else { hi = m }
        }
        let radius = max(12, Int(bounds.height / 68) + 1)
        let range = max(0, lo - radius)..<min(frames.count, lo + radius + 1)
        rows.removeAll { row in
            guard !range.contains(row.lineIndex), row !== window?.firstResponder else { return false }
            row.removeFromSuperview()
            return true
        }
        let present = Set(rows.map(\.lineIndex))
        for index in range where !present.contains(index) && !lyrics.lines[index].text.isEmpty {
            let field = LyricLineField(labelWithString: lyrics.lines[index].text)
            field.lineIndex = index
            field.onTap = { [weak self] tapped in self?.lineTapped(tapped) }
            field.font = Theme.text(Self.fontSize, .semibold)
            field.textColor = Theme.text
            field.alignment = .center
            field.lineBreakMode = .byWordWrapping
            field.maximumNumberOfLines = 0
            field.isSelectable = false
            field.isEditable = false
            field.wantsLayer = true
            field.layer?.cornerRadius = 8
            field.setAccessibilityRole(.button)
            field.frame = frames[index]
            field.preferredMaxLayoutWidth = frames[index].width
            document.addSubview(field)
            rows.append(field)
            style(field, animated: false)
        }
    }

    func update(_ position: TimeInterval) {
        guard scrub == nil, position.isFinite else { return }
        let now = CACurrentMediaTime()
        let expected = lastPosition + (Monitor.shared.isPlaying ? max(0, now - lastTime) : 0)
        let jump = lastTime == 0 || abs(position - expected) > 0.75
        lastPosition = position
        lastTime = now
        applyPosition(position, animate: !jump)
        scheduleBoundary()
    }

    private func scheduleBoundary() {
        let next = window != nil && !showingPlain && scrub == nil && Monitor.shared.isPlaying
            ? lyrics?.nextChange(after: lastPosition, offset: offset) : nil
        if let next, next == boundary, let ticker,
           abs(ticker.fireDate.timeIntervalSinceNow - (next - lastPosition)) < 0.2 { return }
        ticker?.invalidate()
        ticker = nil
        boundary = next
        guard let next else { return }
        let timer = Timer(timeInterval: max(0.016, next - lastPosition), repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.scrub == nil, Monitor.shared.isPlaying else { return }
                self.ticker = nil
                self.update(max(next, Monitor.shared.lyricsPlaybackPosition))
            }
        }
        ticker = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func setScrubPosition(_ position: TimeInterval?) {
        scrub = position
        manualUntil = 0
        if let position {
            applyPosition(position, animate: false)
            scrollToActive(animated: false)
        }
        scheduleBoundary()
    }

    private func applyPosition(_ position: TimeInterval, animate: Bool) {
        guard !showingPlain, let lyrics, !lyrics.lines.isEmpty else { return }
        layoutIfNeededForLyrics()
        let focus = lyrics.activeIndex(at: position, offset: offset) ?? -1
        let changed = focus != active
        active = focus
        if changed || !hasPositioned {
            let smooth = animate && changed && hasPositioned && !Motion.off
            styleRows(animated: smooth)
            scrollToActive(animated: smooth)
            hasPositioned = !frames.isEmpty
        }
    }

    private func layoutIfNeededForLyrics() {
        guard bounds.width > sideInset * 2, bounds.height > 1 else { return }
        scrollView.frame = bounds
        let width = bounds.width - sideInset * 2
        if abs(width - measuredWidth) > 0.5 || abs(bounds.height - measuredHeight) > 0.5 {
            measuredWidth = width
            measuredHeight = bounds.height
            if showingPlain { layoutPlain(width: width) }
            else {
                layoutRows(width: width)
                scrollToActive(animated: false)
            }
        }
        updateFade()
    }

    private func layoutPlain(width: CGFloat) {
        let inner = max(1, width - 8)
        plainView.frame = NSRect(x: (bounds.width - inner) / 2, y: verticalInset, width: inner, height: 40)
        guard let container = plainView.textContainer else { return }
        container.containerSize = NSSize(width: inner, height: 100_000)
        plainView.layoutManager?.ensureLayout(for: container)
        let used = plainView.layoutManager?.usedRect(for: container) ?? NSRect(x: 0, y: 0, width: inner, height: 40)
        let height = max(40, ceil(used.height) + 4)
        plainView.frame = NSRect(x: (bounds.width - inner) / 2, y: verticalInset, width: inner, height: height)
        document.frame = NSRect(x: 0, y: 0, width: bounds.width, height: max(verticalInset * 2, height + verticalInset * 2))
        scrollView.contentView.setBoundsOrigin(.zero)
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    private func layoutRows(width: CGFloat) {
        guard let lyrics else { return }
        measuredWidth = width
        let margin = bounds.height / 2
        var y = margin
        frames = lyrics.lines.map { line in
            let height = line.text.isEmpty ? 20 : max(44, measure(line.text, width: width - 6))
            defer { y += height + (line.text.isEmpty ? 0 : 8) }
            return NSRect(x: sideInset, y: y, width: width, height: height)
        }
        document.frame = NSRect(x: 0, y: 0, width: bounds.width, height: y + margin)
        for field in rows {
            field.frame = frames[field.lineIndex]
            field.preferredMaxLayoutWidth = width
        }
        viewportChanged()
    }

    private func measure(_ text: String, width: CGFloat) -> CGFloat {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return 14 }
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byWordWrapping
        style.alignment = .center
        style.lineSpacing = 6
        let attributed = NSAttributedString(string: text, attributes: [
            .font: Theme.text(Self.fontSize, .semibold), .paragraphStyle: style,
        ])
        let rect = attributed.boundingRect(with: NSSize(width: width, height: 100_000),
                                           options: [.usesLineFragmentOrigin, .usesFontLeading])
        return ceil(rect.height) + 6
    }

    override func layout() {
        super.layout()
        layoutIfNeededForLyrics()
    }

    private func updateFade() {
        guard scrollView.bounds.height > 1 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        scrollView.layer?.mask = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast ? nil : fade
        fade.frame = scrollView.bounds
        let height = scrollView.bounds.height
        let fadeLength: CGFloat = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast ? 0 : 34
        let fraction = min(0.35, Double(fadeLength / max(height, 1)))
        fade.locations = [0, NSNumber(value: fraction), NSNumber(value: 1 - fraction), 1]
        CATransaction.commit()
    }

    private func styleRows(animated: Bool) {
        for row in rows { style(row, animated: animated) }
    }

    private func style(_ row: LyricLineField, animated: Bool) {
        let distance = abs(row.lineIndex - (active ?? -1))
        let contrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        let alpha: CGFloat = distance == 0 ? 1 : (distance == 1 ? (contrast ? 0.9 : 0.55) : (contrast ? 0.75 : 0.3))
        let scale: CGFloat = distance == 0 ? 1 : (distance == 1 ? 0.92 : 0.90)
        let label = distance == 0 ? Localizer.shared.translate("Активная строка") + ". " + row.stringValue : row.stringValue
        row.setAccessibilityLabel(label)
        let frame = frames[row.lineIndex]
        let transform = CGAffineTransform(translationX: frame.width * (1-scale)/2, y: frame.height * (1-scale)/2)
            .scaledBy(x: scale, y: scale)
        if !animated { row.layer?.removeAllAnimations() }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = animated ? transition : 0
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            context.allowsImplicitAnimation = animated
            if animated { row.animator().alphaValue = alpha } else { row.alphaValue = alpha }
            row.layer?.setAffineTransform(transform)
        }
    }

    private var centeredOffset: CGFloat {
        guard let active, frames.indices.contains(active) else { return 0 }
        return max(0, frames[active].midY - scrollView.contentView.bounds.height / 2)
    }

    private func scrollToActive(animated: Bool) {
        guard manualUntil <= CACurrentMediaTime(), !frames.isEmpty else { return }
        let clip = scrollView.contentView
        let target = centeredOffset
        let point = NSPoint(x: 0, y: target)
        let delta = abs(clip.bounds.origin.y - target)
        if animated && !Motion.off && delta > 1 && delta < max(480, clip.bounds.height) {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = transition
                context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                context.allowsImplicitAnimation = true
                clip.animator().setBoundsOrigin(point)
            }
        } else {
            clip.layer?.removeAllAnimations()
            clip.setBoundsOrigin(point)
            scrollView.reflectScrolledClipView(clip)
            viewportChanged()
        }
    }

    private func lineTapped(_ index: Int) {
        guard !showingPlain, let lyrics, lyrics.lines.indices.contains(index), Monitor.shared.canSeekLyrics else { return }
        manualUntil = 0
        onSeek?(lyrics.lines[index].time)
        active = index
        styleRows(animated: false)
        scrollToActive(animated: false)
    }

    /// Самотест: обычный текст без таймкодов показывается отдельным прокручиваемым блоком.
    func plainCheck(_ text: String) -> Bool {
        if bounds.width < 10 || bounds.height < 10 {
            frame = NSRect(x: 0, y: 0, width: 520, height: 420)
        }
        setLyrics(TimedLyrics(plainText: text))
        layoutSubtreeIfNeeded()
        layoutIfNeededForLyrics()
        return showingPlain && !plainView.isHidden && !scrollView.isHidden
            && plainView.string == text && rows.allSatisfy(\.isHidden) && empty.isHidden
    }

    func transitionCheck() -> Bool {
        if bounds.width < 10 || bounds.height < 10 {
            frame = NSRect(x: 0, y: 0, width: 520, height: 420)
        }
        guard showingPlain == false else { return false }
        layoutSubtreeIfNeeded()
        scrollView.frame = bounds
        layoutRows(width: max(1, bounds.width - sideInset * 2))
        updateFade()
        guard rows.count == 2, let lyrics else { return false }
        layoutSubtreeIfNeeded()
        let contrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        let maskOK = contrast ? scrollView.layer?.mask == nil : scrollView.layer?.mask === fade && fade.locations?.count == 4
        for index in [0,1,0] {
            applyPosition(lyrics.lines[index].time, animate: false)
            guard active == index, let row = rows.first(where: { $0.lineIndex == index }),
                  row.alphaValue == 1, row.frame.height >= 44,
                  abs(row.frame.midY - scrollView.contentView.bounds.midY) <= 0.5 else {
                print("Bad lyric center", index, frames, scrollView.contentView.bounds)
                return false
            }
        }
        let sample = (0..<300).map { String(format: "[%02d:%02d]Строка %d", $0 / 60, $0 % 60, $0) }
        setLyrics(TimedLyrics(sample.joined(separator: "\n")))
        for index in [0, 157, 299, 4] {
            setScrubPosition(Double(index))
            guard active == index, rows.count < 36, rows.contains(where: { $0.lineIndex == index }),
                  abs(frames[index].midY - scrollView.contentView.bounds.midY) <= 0.5 else { return false }
        }
        setScrubPosition(nil)
        print("PASS: 300 lines, \(rows.count) live fields, first/middle/last center within 0.5 pt")
        return maskOK
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { resumeScroll?.invalidate() }
        scheduleBoundary()
    }
}

private final class LyricsSlider: NSSlider {
    var begin: (() -> Void)?
    var end: (() -> Void)?
    var step: ((Double) -> Void)?
    private var lastWheel = 0.0

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        begin?()
        super.mouseDown(with: event)
        end?()
    }
    override func scrollWheel(with event: NSEvent) {
        let dy = abs(event.scrollingDeltaY) >= abs(event.scrollingDeltaX) ? event.scrollingDeltaY : event.scrollingDeltaX
        guard isEnabled, dy != 0, event.timestamp - lastWheel > 0.08 else { return }
        lastWheel = event.timestamp
        step?(dy > 0 ? 5 : -5)
    }
}

private final class LyricsMiniPlayer: NSView {
    private let progress = LyricsSlider(value: 0, minValue: 0, maxValue: 1, target: nil, action: nil)
    private let elapsed = makeLabel("0:00", font: Theme.digits(11), color: Theme.textDim)
    private let left = makeLabel("0:00", font: Theme.digits(11), color: Theme.textDim, align: .right)
    private var play: NSButton!
    private var selection = LyricsSeekState()
    private var dragTrack: String?
    private var trackKey: String {
        let m = Monitor.shared
        return [m.nowPlayingSource ?? "", m.currentTrackPath ?? "", m.trackTitle, m.trackArtist].joined(separator: "\n")
    }
    private var previousKey = ""
    var onPosition: ((TimeInterval) -> Void)?
    var onScrub: ((TimeInterval?) -> Void)?

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        progress.translatesAutoresizingMaskIntoConstraints = false
        progress.controlSize = .small
        progress.heightAnchor.constraint(equalToConstant: 44).isActive = true
        progress.begin = { [weak self] in self?.dragTrack = self?.trackKey }
        progress.end = { [weak self] in self?.finishDrag() }
        progress.step = { [weak self] amount in
            guard let self else { return }
            let before = self.progress.doubleValue
            self.jump(to: before + amount)
            let after = self.progress.doubleValue
            if !Motion.off && before != after {
                self.progress.doubleValue = before
                NSAnimationContext.runAnimationGroup { animation in
                    animation.duration = 0.08
                    animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    self.progress.animator().doubleValue = after
                }
            }
        }
        progress.isContinuous = true
        progress.target = self
        progress.action = #selector(seek)
        progress.trackFillColor = Theme.accent
        progress.setAccessibilityLabel("Перемотка трека")
        let times = NSStackView.horizontal(spacing: 0)
        times.addArrangedSubview(elapsed)
        times.addArrangedSubview(NSView())
        times.addArrangedSubview(left)
        func round(_ symbol: String, _ title: String, _ action: Selector) -> NSButton {
            makeCircleButton(symbol, diameter: 44, title: title, tint: Theme.text, style: .ghost, target: self, action: action)
        }
        play = makeCircleButton("play.fill", diameter: 48, title: "Играть", tint: Theme.accentInk, style: .accent,
                                target: self, action: #selector(togglePlay))
        play.layer?.borderWidth = 0
        let buttons = NSStackView.horizontal(spacing: 22)
        buttons.alignment = .centerY
        buttons.addArrangedSubview(round("backward.fill", "Назад", #selector(previous)))
        buttons.addArrangedSubview(play)
        buttons.addArrangedSubview(round("forward.fill", "Дальше", #selector(next)))
        let column = NSStackView.vertical(spacing: 6, alignment: .centerX)
        column.addArrangedSubview(progress)
        column.addArrangedSubview(times)
        column.setCustomSpacing(12, after: times)
        column.addArrangedSubview(buttons)
        addSubview(column)
        column.pin(to: self)
        progress.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        times.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        update()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self, name: Monitor.playbackDidUpdate, object: nil)
        guard window != nil else { cancelDrag(); return }
        NotificationCenter.default.addObserver(self, selector: #selector(update), name: Monitor.playbackDidUpdate, object: nil)
        update()
    }

    private func cancelDrag() {
        dragTrack = nil
        selection.cancel()
        onScrub?(nil)
    }

    @objc private func update() {
        let monitor = Monitor.shared
        let key = trackKey
        if previousKey != key || !monitor.canSeekLyrics {
            previousKey = key
            cancelDrag()
        }
        progress.isEnabled = monitor.canSeekLyrics
        progress.maxValue = monitor.canSeekLyrics ? monitor.trackDuration : 1
        updatePlayButton(monitor)
        if dragTrack != nil { return }
        let position = selection.visible(monitor.lyricsPlaybackPosition, now: CACurrentMediaTime())
        progress.doubleValue = position
        showTime(position)
        onPosition?(position)
    }

    private func showTime(_ value: Double) {
        elapsed.stringValue = NowPlayingExpanded.time(value)
        left.stringValue = "-" + NowPlayingExpanded.time(max(0, Monitor.shared.trackDuration - value))
    }

    private func updatePlayButton(_ monitor: Monitor) {
        play.image = NSImage(compatSymbol: monitor.isPlaying ? "pause.fill" : "play.fill", accessibilityDescription: nil)
        play.toolTip = monitor.isPlaying ? "Пауза" : "Играть"
    }

    @objc private func togglePlay() { Monitor.shared.togglePlay(); update() }
    @objc private func previous() { Monitor.shared.previousTrack(); update() }
    @objc private func next() { Monitor.shared.nextTrack(); update() }

    @objc private func seek() {
        guard dragTrack != nil else { jump(to: progress.doubleValue); return }
        guard dragTrack == trackKey else { cancelDrag(); return }
        preview(progress.doubleValue)
    }

    private func preview(_ value: Double) {
        let monitor = Monitor.shared
        selection.preview(value, duration: monitor.trackDuration, canSeek: monitor.canSeekLyrics)
        if let value = selection.scrub {
            showTime(value)
            onScrub?(value)
        }
    }

    private func finishDrag() {
        guard dragTrack == trackKey, Monitor.shared.canSeekLyrics else { cancelDrag(); return }
        preview(progress.doubleValue)
        dragTrack = nil
        commit()
    }

    func jump(to value: Double) {
        guard dragTrack == nil else { return }
        preview(value)
        commit()
    }

    private func commit() {
        guard let target = selection.commit(now: CACurrentMediaTime()), let id = selection.pendingID else { return }
        onScrub?(nil)
        Monitor.shared.seek(to: target)
        update()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            if self?.selection.pendingID == id { self?.update() }
        }
    }
}
