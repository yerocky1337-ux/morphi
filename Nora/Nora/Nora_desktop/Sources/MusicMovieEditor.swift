import AppKit
import UniformTypeIdentifiers

/// A snapshot of one song. A track change never substitutes a different file
/// halfway through an edit. Preview and export share the exact same renderer.
final class MusicMovieEditor: NSView {
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override var isOpaque: Bool { true }
    var onClose: (() -> Void)?
    let movie: MusicMovie
    private(set) var segment: MusicMovie.Segment
    private let close = MusicButton("chevron.left","Вернуться к тексту",.glass)
    private let heading = NSTextField(labelWithString:"Видео со словами")
    private let title = NSTextField(labelWithString:"")
    private let page = MoviePageView()
    private let caption = NSTextField(labelWithString:"Отрезок")
    private let fromTo = NSTextField(labelWithString:"")
    private let elapsed = NSTextField(labelWithString:"")
    private let total = NSTextField(labelWithString:"")
    private let presets = ["Весь трек","Припев","15 с","30 с","60 с"].map { MusicButton("",$0,.glass,caption:$0) }
    private let play = MusicButton("play.fill","Смотреть отрезок",.accent)
    private let sliders = MusicMovieRange(frame:.zero)
    private let audio = MusicButton("speaker.wave.2.fill","Включить звук в видео",.glass,caption:"Со звуком")
    private let info = NSTextField(labelWithString:"")
    private let save = MusicButton("film","Собрать видео",.accent,caption:"Собрать видео")
    private let progress = NSView()
    private var cursor: Double = 0
    private var start: Double = 0
    private var timer: Timer?
    private var playingLocal = false
    private var operation: Task<Void,Never>?
    private var activeID = UUID()
    private var withSound: Bool
    private let notices = NotificationSubscriptions()
    private var lastTimeText = -1
    private var selected = 3

    init(movie: MusicMovie, at position: Double) {
        self.movie = movie
        let now = position.isFinite ? min(movie.duration,max(0,position)) : 0
        segment = movie.preset(30,at:now)
        if !movie.hasWords(in:segment), let start = movie.cards.first(where:{ $0.visible > 0 })?.time {
            segment = movie.preset(30,at:start)
        }
        withSound = movie.audio != nil
        super.init(frame:.zero)
        appearance = NSAppearance(named:.darkAqua)
        setAccessibilityLabel("Видео со словами")
        wantsLayer = true
        layer?.masksToBounds = true
        for item in [close,heading,title,page,caption,fromTo,play,sliders,elapsed,total,audio,info,save,progress] as [NSView] {
            addSubview(item)
        }
        progress.wantsLayer = true
        progress.layer?.cornerRadius = 1.5
        progress.layer?.backgroundColor = NSColor.white.cgColor
        progress.isHidden = true
        title.stringValue = [movie.title,movie.artist].filter{ !$0.isEmpty }.joined(separator:"  ·  ")
        title.toolTip = title.stringValue
        for field in [title,heading,caption,fromTo,elapsed,total,info] {
            field.font = .systemFont(ofSize:13,weight:.medium)
            field.textColor = .white.withAlphaComponent(0.7)
            field.lineBreakMode = .byTruncatingTail
        }
        title.font = .systemFont(ofSize:16,weight:.bold)
        title.textColor = .white
        heading.textColor = MusicStyle.rose
        for field in [fromTo,elapsed,total] { field.font = .monospacedDigitSystemFont(ofSize:12,weight:.medium) }
        fromTo.alignment = .right
        total.alignment = .right
        info.alignment = .center
        info.font = .systemFont(ofSize:12)
        page.movie = movie
        total.stringValue = MusicMovieRange.time(movie.duration)
        sliders.maxValue = movie.duration
        sliders.setTrack(path:movie.audio?.path)
        sliders.edit = { [weak self] value,position in
            guard let self, self.operation == nil else { return }
            self.pause()
            if value != self.segment { self.selected = -1 }
            self.segment = value
            self.update(position)
        }
        sliders.target = self
        sliders.action = #selector(scrub)
        for (i,key) in presets.enumerated() {
            key.run = { [weak self] _ in self?.select(i) }
            addSubview(key)
        }
        presets[1].label(movie.chorus == nil ? "В тексте не нашлось повтора. Выделите припев вручную." :
            "Предполагаемый припев по повторяющимся строкам. Проверьте границы.")
        play.run = { [weak self] _ in self?.toggle() }
        audio.run = { [weak self] _ in
            guard let self else { return }
            self.pause()
            self.withSound.toggle()
            self.update(self.cursor)
        }
        close.run = { [weak self] _ in self?.leave() }
        save.run = { [weak self] _ in self?.saveOrStop() }
        notices.observe(Notification.Name("noraWillLock")) { [weak self] in self?.discard() }
        if segment.length == movie.duration { selected = 0 }
        update(segment.start)
        seek(to: min(segment.end-0.01,max(segment.start,now)))
    }
    required init?(coder: NSCoder) { nil }
    deinit { timer?.invalidate(); operation?.cancel() }

    override func draw(_ dirty: NSRect) {
        MusicStyle.rgb(0x0F0D10).setFill()
        bounds.fill()
    }
    override func layout() {
        super.layout()
        let w = bounds.width, h = bounds.height
        guard w > 0, h > 0 else { return }
        let across = h < 583 && w >= 478
        let short = h < 355
        let controlsHeight: CGFloat = short ? 218 : 247
        let availableHeight = max(80,h-72-(across ? 0 : controlsHeight)-18)
        let paperW = min(320,floor(availableHeight*9/16),across ? max(96,w-380) : w-32)
        let paperH = floor(paperW*16/9)
        let spacing: CGFloat = across ? min(36,max(14,w*0.036)) : 0
        let controlsW = min(across ? 420 : 472, w-(across ? paperW+spacing : 0)-32)
        let fullW = controlsW + (across ? paperW + spacing : 0)
        let left = floor((w-fullW)/2)
        let x = left+(across ? paperW+spacing : 0)
        let topMargin: CGFloat = short ? 3 : 10
        let baseY = floor((h+46+topMargin-(across ? max(controlsHeight,paperH) : controlsHeight+paperH+14))/2)
        close.frame = NSRect(x:left,y:topMargin,width:44,height:44)
        heading.frame = NSRect(x:left+54,y:topMargin+1,width:max(1,fullW-54),height:18)
        title.frame = NSRect(x:left+54,y:topMargin+21,width:max(1,fullW-54),height:23)
        page.frame = NSRect(x:across ? left : floor((w-paperW)/2),y:max(52,baseY+(across ? max(0,(controlsHeight-paperH)/2) : 0)),
                            width:paperW,height:paperH)
        let y = across ? max(50,floor((h+50-controlsHeight)/2)) : page.frame.maxY+12
        caption.frame = NSRect(x:x+3,y:y,width:80,height:18)
        fromTo.frame = NSRect(x:x+76,y:y,width:controlsW-80,height:18)
        let wide = controlsW > 400
        let weights: [CGFloat] = [1.50,1.3,1,1,1]
        var cursorX = x
        for (i,button) in presets.enumerated() {
            let itemW = i == 4 ? x+controlsW-cursorX : floor(controlsW/5.8*weights[i])
            button.frame = NSRect(x:cursorX,y:y+21,width:itemW,height:44)
            cursorX += itemW
        }
        let waveY = y + (short ? 66 : 75)
        play.frame = NSRect(x:x,y:waveY,width:46,height:46)
        sliders.frame = NSRect(x:x+62,y:waveY+1,width:max(1,controlsW-77),height:44)
        elapsed.frame = NSRect(x:x+60,y:waveY+47,width:96,height:18)
        total.frame = NSRect(x:x+controlsW-112,y:waveY+47,width:100,height:18)
        let row = waveY+(short ? 63 : 76)
        let soundW: CGFloat = wide ? 148 : 126
        audio.frame = NSRect(x:x,y:row,width:soundW,height:44)
        info.frame = NSRect(x:x+soundW+4,y:row+12,width:max(1,controlsW-soundW-4),height:21)
        save.frame = NSRect(x:x,y:row+(short ? 43 : 48),width:controlsW,height:short ? 44 : 48)
        progress.frame.origin = NSPoint(x:x+15,y:save.frame.maxY-8)
    }

    private func select(_ index: Int) {
        guard operation == nil else { return }
        pause()
        selected = index
        switch index {
        case 0: segment = movie.preset(movie.duration,at:0)
        case 1: segment = movie.chorus ?? segment
        default: segment = movie.preset([15,30,60][index-2],at:segment.start)
        }
        update(segment.start)
    }
    private func update(_ position: Double) {
        let ready = operation == nil
        for (i,item) in presets.enumerated() {
            item.isEnabled = ready && (i != 1 || movie.chorus != nil) &&
                (i < 2 || Double([15,30,60][i-2]) <= movie.duration)
            item.style = i == selected ? .accent : .glass
            item.selected = i == selected
        }
        sliders.isEnabled = ready
        sliders.subviews.compactMap { $0 as? NSSlider }.forEach { $0.isEnabled = ready }
        audio.isEnabled = movie.audio != nil && ready
        audio.icon = withSound ? "speaker.wave.2.fill" : "speaker.slash"
        audio.caption = withSound ? "Со звуком" : "Без звука"
        audio.label(movie.audio == nil ? "Звук доступен для файлов на этом Mac" :
            withSound ? "Сохранить без звука" : "Добавить звук файла")
        play.isEnabled = ready
        save.isEnabled = !ready || movie.hasWords(in:segment)
        let message = !save.isEnabled ? "Выберите отрезок со словами" : selected == 1 ? "Проверьте границы припева" :
            !movie.precise ? "Тайминг слов примерный" : "9:16  ·  720 × 1280  ·  MOV"
        info.stringValue = message
        info.toolTip = message
        let f = MusicMovieRange.time
        fromTo.stringValue = f(segment.start)+" – "+f(segment.end)+"  ·  "+String(format:"%.1f с",segment.length)
        sliders.display(segment,position:position)
        seek(to:position)
    }

    private func seek(to time: Double) {
        cursor = time
        let tenths = Int((time*10).rounded())
        if tenths != lastTimeText {
            elapsed.stringValue = MusicMovieRange.time(time)
            sliders.setAccessibilityValueDescription(elapsed.stringValue)
            lastTimeText = tenths
        }
        sliders.doubleValue = time
        sliders.needsDisplay = true
        page.show(movie.index(at:time))
    }
    @objc private func scrub() {
        pause()
        seek(to:min(segment.end-0.01,max(segment.start,sliders.doubleValue)))
    }

    private func toggle() {
        guard operation == nil, !AppLock.shared.isLocked else { return }
        if timer != nil { pause(); return }
        if cursor >= segment.end-0.05 { seek(to:segment.start) }
        let m = Monitor.shared
        if let source = movie.audio, withSound {
            guard m.openedFileURL == source, m.externalSource == nil, m.canSeekLyrics else {
                m.toast("Для прослушивания снова откройте исходный файл или выберите «Без звука».")
                return
            }
            m.seek(to:cursor)
            if !m.isPlaying { m.togglePlay() }
            playingLocal = true
        }
        play.icon = "pause.fill"
        play.label("Приостановить просмотр")
        start = CACurrentMediaTime()-cursor
        let pulse = Timer(timeInterval:1.0/30,repeats:true) { [weak self] t in
            MainActor.assumeIsolated {
                guard let self else { t.invalidate(); return }
                self.step()
            }
        }
        timer = pulse
        RunLoop.main.add(pulse,forMode:.common)
    }
    private func step() {
        guard window?.occlusionState.contains(.visible) == true, !isHiddenOrHasHiddenAncestor,
              !AppLock.shared.isLocked else { pause(); return }
        let m = Monitor.shared
        if playingLocal && (m.openedFileURL != movie.audio || !m.isPlaying || m.externalSource != nil) {
            playingLocal = false
            pause()
            return
        }
        let t = playingLocal ? m.lyricsPlaybackPosition : CACurrentMediaTime()-start
        if t >= segment.end-0.01 || t < segment.start-0.15 {
            pause()
            seek(to:segment.start)
        } else { seek(to:t) }
    }
    private func pause() {
        timer?.invalidate()
        timer = nil
        if playingLocal {
            let m = Monitor.shared
            if m.openedFileURL == movie.audio, m.externalSource == nil, m.isPlaying { m.togglePlay() }
        }
        playingLocal = false
        play.icon = "play.fill"
        play.label("Смотреть отрезок")
    }

    private func saveOrStop() {
        if let operation { operation.cancel(); return }
        guard !Monitor.isDemo, !AppLock.shared.isLocked, let window else { return }
        pause()
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.quickTimeMovie]
        panel.nameFieldStringValue = String(movie.title.replacingOccurrences(of:"/",with:"-").prefix(80))+" — Нора.mov"
        panel.prompt = "Собрать видео"
        panel.message = withSound ? "Видео 9:16 со звуком из файла на Mac." : "Видео 9:16 без звука. Для звука откройте локальный аудиофайл."
        panel.beginSheetModal(for:window) { [weak self] answer in
            guard let self, self.window != nil, answer == .OK, let url = panel.url,
                  !AppLock.shared.isLocked else { return }
            self.export(to:url)
        }
    }

    private func export(to url: URL) {
        let part = segment, sound = withSound, movie = self.movie, id = UUID()
        activeID = id
        save.icon = "xmark"
        save.caption = "Отменить сборку"
        save.label("Отменить сборку")
        progress.isHidden = false
        progress.frame.size = NSSize(width:0,height:3)
        let report: @Sendable (Double) -> Void = { [weak self] value in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.activeID == id, self.operation != nil else { return }
                self.progress.frame.size.width = max(0,self.save.bounds.width-30)*value
                self.info.stringValue = "Готово \(Int(value*100)) %"
            }
        }
        let worker = Task.detached(priority:.userInitiated) {
            try MusicMovieWriter.write(movie,part:part,withSound:sound,to:url,cancelled:{Task.isCancelled},progress:report)
        }
        operation = Task { [weak self] in
            let result = await withTaskCancellationHandler(operation:{ await worker.result },onCancel:{ worker.cancel() })
            guard let self, self.activeID == id else { return }
            self.operation = nil
            self.save.icon = "film"
            self.save.caption = "Собрать видео"
            self.save.label("Собрать видео")
            self.progress.isHidden = true
            self.update(self.cursor)
            guard self.window != nil, !AppLock.shared.isLocked else { return }
            switch result {
            case .success: self.info.stringValue = "Видео сохранено"; self.info.toolTip = url.path
            case .failure(is CancellationError): self.info.stringValue = "Сборка отменена"
            case .failure(let error):
                let alert = NSAlert()
                alert.messageText = "Видео не сохранено"
                alert.informativeText = error.localizedDescription
                alert.runModal()
            }
        }
        update(cursor)
    }

    private func leave() {
        if operation != nil {
            let alert = NSAlert()
            alert.messageText = "Остановить сборку видео?"
            alert.addButton(withTitle:"Продолжить сборку")
            alert.addButton(withTitle:"Остановить и выйти")
            guard alert.runModal() == .alertSecondButtonReturn else { return }
        }
        discard()
    }
    func discard() {
        pause()
        activeID = UUID()
        operation?.cancel()
        operation = nil
        onClose?()
    }
    override func viewDidHide() { super.viewDidHide(); pause() }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { pause() }
    }
    override func cancelOperation(_ sender: Any?) { leave() }
    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 53: leave()
        case 49: toggle()
        default: super.keyDown(with:event)
        }
    }
}

private final class MoviePageView: NSView {
    var movie: MusicMovie?
    private var index = -1
    override init(frame: NSRect) {
        super.init(frame:frame)
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.cornerRadius = 7
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
    }
    required init?(coder: NSCoder) { nil }
    func show(_ next: Int) {
        guard index != next else { return }
        index = next
        setAccessibilityValue(movie?.cards[next].display ?? "")
        needsDisplay = true
    }
    override func draw(_ dirty: NSRect) {
        guard let movie, movie.cards.indices.contains(index), let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        ctx.scaleBy(x:bounds.width/CGFloat(MusicMoviePage.width),y:bounds.height/CGFloat(MusicMoviePage.height))
        MusicMoviePage.paint(movie,card:movie.cards[index],in:ctx)
        ctx.restoreGState()
    }
}
