import AppKit

// MARK: - Большой плеер

/// Обложка трека во весь экран Норы: крупная картинка на фоне её же цвета, название, полоса времени
/// и кнопки. Открывается щелчком по обложке в плеере, закрывается стрелкой вниз или Esc.
/// На паузе обложка мягко становится меньше, на воспроизведении — снова крупная (пружиной).
final class NowPlayingExpanded: NSView {

    private static weak var current: NowPlayingExpanded?

    private let cover = NSImageView()
    private let coverHolder = NSView()
    private let letter = makeLabel("♪", font: Theme.rounded(120, .bold), color: .white, align: .center)
    private let titleLabel = makeLabel("", font: DesignSystem.Text.title.font, color: Theme.text, align: .center)
    private let artistLabel = makeLabel("", font: DesignSystem.Text.heading.font, color: Theme.textDim, align: .center)
    private let progress = MusicWaveform()
    private var showInlineLyrics: (() -> Void)?
    private let timeLabel = makeLabel("0:00", font: Theme.digits(12, .medium), color: Theme.textDim)
    private let durationLabel = makeLabel("0:00", font: Theme.digits(12, .medium), color: Theme.textDim, align: .right)
    private var playButton: NSButton!
    private var likeButton: NSButton!
    private var clipButton: NSButton!
    private var clipURL: URL?
    /// Для какого трека показана кнопка клипа; nil — ещё ни для какого.
    private var clipFor: String?
    private var timer: Timer?
    private var shownTitle = ""
    private var shownPlaying: Bool?
    private var coverSize: NSLayoutConstraint!

    /// Открыть поверх окна. host — содержимое окна Норы.
    static func show(over host: NSView, onLyrics: (() -> Void)? = nil) {
        current?.close(animated: false)
        let view = NowPlayingExpanded()
        view.showInlineLyrics = onLyrics
        current = view
        host.placeOverlay(view)
        host.layoutSubtreeIfNeeded()
        view.window?.makeFirstResponder(view)
        // Появляется мягко: проявляется, а обложка «вырастает» из маленькой.
        view.alphaValue = 0
        view.pauseScale = 0.7
        view.applyCoverSize()
        host.layoutSubtreeIfNeeded()
        view.pauseScale = Monitor.shared.isPlaying ? 1 : 0.86
        NSAnimationContext.runAnimationGroup { context in
            context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0.1 : 0.42
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1)
            context.allowsImplicitAnimation = true
            view.animator().alphaValue = 1
            view.applyCoverSize(animated: true)
            host.layoutSubtreeIfNeeded()
        }
    }

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.backgroundColor = DesignSystem.surface.resolve(Theme.isLight).cgColor

        coverHolder.translatesAutoresizingMaskIntoConstraints = false
        coverHolder.wantsLayer = true
        coverHolder.layer?.shadowColor = NSColor.black.cgColor
        coverHolder.layer?.shadowOpacity = 0.45
        coverHolder.layer?.shadowRadius = 30
        coverHolder.layer?.shadowOffset = CGSize(width: 0, height: -12)
        cover.translatesAutoresizingMaskIntoConstraints = false
        cover.imageScaling = .scaleProportionallyUpOrDown
        cover.wantsLayer = true
        cover.layer?.cornerRadius = NoraUI.Radius.panel
        cover.layer?.masksToBounds = true
        cover.layer?.backgroundColor = DesignSystem.raised.resolve(Theme.isLight).cgColor
        letter.textColor = Theme.textDim
        coverHolder.addSubview(cover)
        cover.pin(to: coverHolder)
        coverHolder.addSubview(letter)
        NSLayoutConstraint.activate([
            letter.centerXAnchor.constraint(equalTo: coverHolder.centerXAnchor),
            letter.centerYAnchor.constraint(equalTo: coverHolder.centerYAnchor),
        ])

        for label in [titleLabel, artistLabel] {
            label.lineBreakMode = .byTruncatingTail
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        progress.minValue = 0
        progress.maxValue = 1
        progress.controlSize = .small
        progress.trackFillColor = MusicStyle.accent
        progress.onPreview = { [weak self] in self?.timeLabel.stringValue = Self.time($0) }
        progress.target = self
        progress.action = #selector(seek)
        progress.setAccessibilityLabel("Позиция в треке")
        progress.translatesAutoresizingMaskIntoConstraints = false
        timeLabel.widthAnchor.constraint(equalToConstant: 44).isActive = true
        durationLabel.widthAnchor.constraint(equalToConstant: 44).isActive = true
        let progressRow = NSStackView.horizontal(spacing: 10)
        progressRow.addArrangedSubview(timeLabel)
        progressRow.addArrangedSubview(progress)
        progressRow.addArrangedSubview(durationLabel)

        func round(_ symbol: String, _ size: CGFloat, _ title: String, _ action: Selector) -> NSButton {
            makeCircleButton(symbol, diameter: size, title: title, tint: Theme.text, style: .ghost, target: self, action: action)
        }
        likeButton = round("heart", 40, "Нравится", #selector(like))
        playButton = makeCircleButton("play.fill", diameter: 64, title: "Играть", tint: Theme.accentInk, style: .accent,
                                      target: self, action: #selector(togglePlay))
        // Клип на YouTube: ищется сам, когда трек сменился; если клипа нет — так и написано.
        clipButton = makePillButton("Ищу клип…", symbol: "play.rectangle", style: .ghost, height: 30,
                                    target: self, action: #selector(openClip))
        // Пауза и стрелки — ровно посередине; по бокам по две кнопки одинаковой ширины:
        // слева «Нравится» и текст, справа очередь и таймер сна.
        let left = NSStackView.horizontal(spacing: 22)
        left.alignment = .centerY
        left.addArrangedSubview(likeButton)
        left.addArrangedSubview(round("quote.bubble", 40, "Текст песни", #selector(lyrics)))
        let center = NSStackView.horizontal(spacing: 26)
        center.alignment = .centerY
        center.addArrangedSubview(round("backward.fill", 48, "Назад", #selector(previous)))
        center.addArrangedSubview(playButton)
        center.addArrangedSubview(round("forward.fill", 48, "Дальше", #selector(next)))
        let right = NSStackView.horizontal(spacing: 22)
        right.alignment = .centerY
        right.addArrangedSubview(round("list.bullet", 40, "Очередь", #selector(queue(_:))))
        right.addArrangedSubview(round("moon.zzz", 40, "Таймер сна", #selector(sleepTimer(_:))))
        let transport = NSStackView.horizontal(spacing: 40)
        transport.alignment = .centerY
        transport.addArrangedSubview(left)
        transport.addArrangedSubview(center)
        transport.addArrangedSubview(right)
        left.widthAnchor.constraint(equalTo: right.widthAnchor).isActive = true

        let column = NSStackView.vertical(spacing: 10, alignment: .centerX)
        column.translatesAutoresizingMaskIntoConstraints = false
        column.addArrangedSubview(coverHolder)
        column.setCustomSpacing(30, after: coverHolder)
        column.addArrangedSubview(titleLabel)
        column.addArrangedSubview(artistLabel)
        column.setCustomSpacing(12, after: artistLabel)
        column.addArrangedSubview(clipButton)
        column.setCustomSpacing(18, after: clipButton)
        column.addArrangedSubview(progressRow)
        column.setCustomSpacing(18, after: progressRow)
        column.addArrangedSubview(transport)
        addSubview(column)

        let close = makeCircleButton("chevron.down", diameter: 38, title: "Свернуть", tint: Theme.text, style: .ghost,
                                     target: self, action: #selector(closeTapped))
        close.translatesAutoresizingMaskIntoConstraints = false
        addSubview(close)

        coverSize = coverHolder.widthAnchor.constraint(equalToConstant: 420)
        NSLayoutConstraint.activate([
            column.centerXAnchor.constraint(equalTo: centerXAnchor),
            column.centerYAnchor.constraint(equalTo: centerYAnchor, constant: 10),
            column.widthAnchor.constraint(equalToConstant: 520),
            coverSize,
            coverHolder.heightAnchor.constraint(equalTo: coverHolder.widthAnchor),
            titleLabel.widthAnchor.constraint(lessThanOrEqualTo: column.widthAnchor),
            artistLabel.widthAnchor.constraint(lessThanOrEqualTo: column.widthAnchor),
            progressRow.widthAnchor.constraint(equalTo: column.widthAnchor),
            close.topAnchor.constraint(equalTo: topAnchor, constant: 18),
            close.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20),
        ])

        update(animated: false)
        let tick = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in self?.update(animated: true) }
        RunLoop.main.add(tick, forMode: .common)
        timer = tick
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    override var acceptsFirstResponder: Bool { true }
    override func mouseDown(with event: NSEvent) {}
    override func scrollWheel(with event: NSEvent) {}
    override var mouseDownCanMoveWindow: Bool { false }

    /// На паузе обложка чуть меньше (0.86), при игре — 1.
    private var pauseScale: CGFloat = 1
    private var lastHeight: CGFloat = 0

    /// Обложка — под высоту окна: крупно, но так, чтобы кнопки помещались.
    private func applyCoverSize(animated: Bool = false) {
        let size = max(96, min(460, bounds.height - 330)) * pauseScale
        guard abs(coverSize.constant - size) > 0.5 else { return }
        if animated { coverSize.animator().constant = size } else { coverSize.constant = size }
    }

    override func layout() {
        super.layout()
        if abs(bounds.height - lastHeight) > 1 {
            lastHeight = bounds.height
            applyCoverSize()
        }
    }

    /// Esc и стрелка вниз — свернуть; пробел — пауза; стрелки влево/вправо — перемотка на 10 секунд.
    override func keyDown(with event: NSEvent) {
        let monitor = Monitor.shared
        switch event.keyCode {
        case 53, 125: close(animated: true)
        case 49: monitor.togglePlay(); update(animated: true)
        case 123: monitor.seek(to: max(0, monitor.trackPosition - 10))
        case 124: monitor.seek(to: monitor.trackPosition + 10)
        default: super.keyDown(with: event)
        }
    }

    // MARK: Обновление

    private func update(animated: Bool) {
        let monitor = Monitor.shared
        let hasTrack = monitor.nowPlayingSource != nil && !monitor.trackTitle.isEmpty
        let title = hasTrack ? monitor.trackTitle : "Ничего не играет"
        if title != shownTitle {
            // Новый трек — обложка и подписи перетекают, а не перескакивают.
            if animated, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                for view in [cover, titleLabel, artistLabel] as [NSView] {
                    view.wantsLayer = true
                    let fade = CATransition()
                    fade.type = .fade
                    fade.duration = 0.55
                    fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                    view.layer?.add(fade, forKey: "track")
                }
            }
            shownTitle = title
            titleLabel.stringValue = title
            artistLabel.stringValue = hasTrack ? monitor.trackArtist : "Выберите трек в плейлисте"
            letter.stringValue = hasTrack ? String(title.prefix(1)).uppercased() : "♪"
        }
        lookUpClip(hasTrack: hasTrack, title: monitor.trackTitle, artist: monitor.trackArtist)
        cover.image = monitor.trackArtwork
        letter.isHidden = monitor.trackArtwork != nil
        let surface = DesignSystem.surface.resolve(Theme.isLight)
        let tint = Glass.prefersSolid ? nil : monitor.trackArtwork.flatMap(Self.averageColor)
        let background = (tint?.blended(withFraction: 0.92, of: surface) ?? surface).cgColor
        if layer?.backgroundColor != background {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = animated && !Motion.off ? DesignSystem.duration : 0
                context.allowsImplicitAnimation = true
                layer?.backgroundColor = background
            }
        }
        progress.setTrack(path: monitor.currentTrackPath)
        if !progress.isScrubbing && NSEvent.pressedMouseButtons == 0 {
            progress.maxValue = max(1, monitor.trackDuration)
            progress.doubleValue = monitor.trackPosition
        }
        progress.setAccessibilityValueDescription("\(Self.time(monitor.trackPosition)) из \(Self.time(monitor.trackDuration))")
        if !progress.isScrubbing { timeLabel.stringValue = Self.time(monitor.trackPosition) }
        durationLabel.stringValue = Self.time(monitor.trackDuration)
        let liked = monitor.currentTrackPath.map { monitor.isTrackLiked(path: $0) } ?? false
        likeButton.image = NSImage(compatSymbol: liked ? "heart.fill" : "heart", accessibilityDescription: nil)
        // Сердечко отличается только картинкой — VoiceOver говорит состояние словами.
        likeButton.setAccessibilityValue(liked ? "в «Мне нравится»" : "не отмечен")

        let playing = monitor.isPlaying && hasTrack
        playButton.image = NSImage(compatSymbol: playing ? "pause.fill" : "play.fill", accessibilityDescription: nil)
        if shownPlaying != playing {
            shownPlaying = playing
            // На паузе обложка чуть меньше, при игре — снова крупная: мягкая пружина.
            pauseScale = playing ? 1 : 0.86
            NSAnimationContext.runAnimationGroup { context in
                context.duration = animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0.5 : 0
                context.timingFunction = CAMediaTimingFunction(controlPoints: 0.34, 1.3, 0.5, 1)
                context.allowsImplicitAnimation = true
                applyCoverSize(animated: animated)
                layoutSubtreeIfNeeded()
            }
        }
    }

    /// Средний цвет обложки — для фона.
    static func averageColor(_ image: NSImage) -> NSColor? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        var pixel = [UInt8](repeating: 0, count: 4)
        guard let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .medium
        context.draw(cg, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return NSColor(srgbRed: CGFloat(pixel[0]) / 255, green: CGFloat(pixel[1]) / 255, blue: CGFloat(pixel[2]) / 255, alpha: 1)
    }

    static func time(_ seconds: Double) -> String {
        let total = Int(max(0, seconds.isFinite ? seconds : 0))
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    // MARK: Действия

    @objc private func togglePlay() { Monitor.shared.togglePlay(); update(animated: true) }
    @objc private func previous() { Monitor.shared.previousTrack(); update(animated: true) }
    @objc private func next() { Monitor.shared.nextTrack(); update(animated: true) }
    @objc private func seek() { Monitor.shared.seek(to: progress.doubleValue) }

    @objc private func like() {
        let monitor = Monitor.shared
        guard let path = monitor.currentTrackPath, monitor.externalSource == nil else {
            monitor.toast(monitor.markCurrentLiked())
            return
        }
        monitor.toast(monitor.setTrackLiked(path: path, !monitor.isTrackLiked(path: path)))
        update(animated: true)
    }

    @objc private func lyrics() {
        if let showInlineLyrics { close(animated: false); showInlineLyrics(); return }
        guard let host = superview else { return }
        Lyrics.openCurrent(over: host)
    }

    private func lookUpClip(hasTrack: Bool, title: String, artist: String) {
        let key = hasTrack ? artist + "\u{1}" + title : ""
        guard key != clipFor else { return }
        clipFor = key
        clipURL = nil
        // Ничего не играет — искать нечего, кнопку прячем.
        clipButton.isHidden = !hasTrack
        guard hasTrack else { return }
        showClip("Ищу клип…", enabled: false)
        MusicVideoFinder.find(title: title, artist: artist) { [weak self] result in
            guard let self, self.clipFor == key else { return }
            switch result {
            case .found(let url):
                self.clipURL = url
                self.showClip("Смотреть клип", enabled: true)
                self.announce("Есть клип на YouTube")
            case .none:
                self.showClip("Нет клипа", enabled: false)
                self.announce("Клипа нет")
            case .offline:
                // Не «нет клипа»: YouTube просто не ответил. Нажатие — искать снова.
                self.showClip("YouTube не ответил · ещё раз", enabled: true)
            }
        }
    }

    private func showClip(_ text: String, enabled: Bool) {
        clipButton.title = text
        clipButton.toolTip = text
        clipButton.setAccessibilityLabel(text)
        clipButton.isEnabled = enabled
        clipButton.alphaValue = enabled ? 1 : 0.6
    }

    /// Поиск идёт в фоне, фокус не двигается — результат VoiceOver проговаривает сам.
    private func announce(_ text: String) {
        NSAccessibility.post(element: clipButton as Any, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
    }

    @objc private func openClip() {
        if let clipURL {
            // Клип — внутри Норы, поверх большого плеера, как текст песни.
            let monitor = Monitor.shared
            ClipViewer.show(video: clipURL, title: monitor.trackTitle, artist: monitor.trackArtist,
                            over: superview ?? self)
        } else {
            let monitor = Monitor.shared
            clipFor = nil
            lookUpClip(hasTrack: !monitor.trackTitle.isEmpty && monitor.nowPlayingSource != nil,
                       title: monitor.trackTitle, artist: monitor.trackArtist)
        }
    }

    @objc private func queue(_ sender: NSButton) { QueuePopover.show(relativeTo: sender) }
    @objc private func sleepTimer(_ sender: NSButton) { SleepTimerMenu.show(under: sender) }
    @objc private func closeTapped() { close(animated: true) }

    func close(animated: Bool) {
        timer?.invalidate()
        timer = nil
        guard animated, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { removeFromSuperview(); return }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.28
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            context.allowsImplicitAnimation = true
            animator().alphaValue = 0
            pauseScale = 0.75
            applyCoverSize(animated: true)
            layoutSubtreeIfNeeded()
        }, completionHandler: { self.removeFromSuperview() })
    }
}

// MARK: - Клип на YouTube

/// Ищет клип трека на YouTube: страница поиска, первые результаты. Клипом считается видео,
/// в названии которого есть название трека и слова «official video», «клип» и похожие.
/// Ключ не нужен; ответ на каждый трек запоминается до выхода из Норы.
enum MusicVideoFinder {

    enum Result: Equatable {
        case found(URL)
        case none
        case offline
    }

    private static var cache: [String: Result] = [:]

    static func find(title: String, artist: String, completion: @escaping (Result) -> Void) {
        let key = artist.lowercased() + "\u{1}" + title.lowercased()
        if let known = cache[key] { completion(known); return }
        var parts = URLComponents(string: "https://www.youtube.com/results")!
        parts.queryItems = [URLQueryItem(name: "search_query", value: "\(artist) \(title) official video"),
                            URLQueryItem(name: "hl", value: "ru")]
        guard let url = parts.url else { completion(.offline); return }
        var request = URLRequest(url: url, timeoutInterval: 12)
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15",
                         forHTTPHeaderField: "User-Agent")
        request.setValue("ru,en;q=0.8", forHTTPHeaderField: "Accept-Language")
        URLSession.shared.dataTask(with: request) { data, response, _ in
            var result = Result.offline
            if let data, (response as? HTTPURLResponse)?.statusCode == 200 {
                let page = String(decoding: data, as: UTF8.self)
                result = pick(from: page, title: title).map { .found($0) } ?? .none
            }
            DispatchQueue.main.async {
                if result != .offline { cache[key] = result }
                completion(result)
            }
        }.resume()
    }

    /// Из страницы поиска — ссылка на клип, если среди первых результатов он есть.
    static func pick(from page: String, title: String) -> URL? {
        guard let regex = try? NSRegularExpression(
            pattern: #""videoRenderer":\{"videoId":"([A-Za-z0-9_-]{11})".{0,4000}?"title":\{"runs":\[\{"text":"((?:[^"\\]|\\.)*)""#,
            options: [.dotMatchesLineSeparators]) else { return nil }
        let wanted = normalized(cleanTitle(title))
        guard !wanted.isEmpty else { return nil }
        let markers = ["official video", "official music video", "music video", "official clip", "videoclip",
                       "video clip", "official mv", " mv", "клип", "премьера", "(video)", "[video]", "official visualizer"]
        let range = NSRange(page.startIndex..., in: page)
        for match in regex.matches(in: page, range: range).prefix(6) {
            guard let idRange = Range(match.range(at: 1), in: page),
                  let nameRange = Range(match.range(at: 2), in: page) else { continue }
            let name = String(page[nameRange]).lowercased()
            guard normalized(name).contains(wanted), markers.contains(where: name.contains) else { continue }
            return URL(string: "https://www.youtube.com/watch?v=" + page[idRange])
        }
        return nil
    }

    /// Без «(feat. …)», «- Remastered» и прочих хвостов: в названии клипа их обычно нет.
    private static func cleanTitle(_ title: String) -> String {
        var text = title
        for cut in [" (", " [", " - ", " — "] {
            if let range = text.range(of: cut), range.lowerBound > text.startIndex { text = String(text[..<range.lowerBound]) }
        }
        return text
    }

    /// Только буквы и цифры: «Don't Stop» и «dont stop» совпадут.
    private static func normalized(_ text: String) -> String {
        String(text.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(Character.init))
    }
}
