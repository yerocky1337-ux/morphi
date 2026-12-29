import AppKit
import QuartzCore

// MARK: - Лицо образа

/// Где на картинке образа глаза и рот — чтобы моргать и говорить поверх арта.
/// Координаты — доли картинки, отсчёт от верхнего левого угла.
struct PetFace {
    struct Eye {
        let center: CGPoint
        let size: CGSize
        /// Наклон головы на картинке, радианы.
        let tilt: CGFloat
    }

    /// Какую часть картинки показывать в окне.
    let crop: CGRect
    let eyes: [Eye]
    let mouth: CGPoint
    let mouthWidth: CGFloat
    var detail: AvatarDetail?

    static let unmarked = PetFace(crop: CGRect(x: 0, y: 0, width: 1, height: 1),
                                  eyes: [], mouth: .zero, mouthWidth: 0)

}

// MARK: - Живой аватар

/// Нора в своей «комнате»: дышит, моргает, поворачивается к курсору, говорит
/// губами в такт голосу, краснеет, когда её гладят, и засыпает ночью.
/// Всё на Core Animation: анимации идут на стороне системы и почти не тратят процессор.
final class LivingAvatarView: NSView {

    enum Expression { case normal, happy, sleepy }

    private let room = CAGradientLayer()
    private let windowLight: CAGradientLayer = {
        let layer = CAGradientLayer()
        layer.type = .radial
        return layer
    }()
    private let stars = CALayer()
    /// Походка: наклон в сторону хода и шаги — поверх всего остального движения.
    private let walk = CALayer()
    private let lean = CALayer()
    private let breath = CALayer()
    /// Поза по ходу разговора: наклон вперёд, когда слушает, набок — когда думает, кивки — когда говорит.
    private let pose = CALayer()
    private let waves = CALayer()
    private let dots = CALayer()
    private(set) var conversation: Monitor.Conversation = .idle
    private let portrait = CALayer()
    private var glints: [CALayer] = []
    private var lids: [CAShapeLayer] = []
    private var lashes: [CAShapeLayer] = []
    private var rims: [CAShapeLayer] = []
    private var blushes: [CAGradientLayer] = []
    private let mouth = CAShapeLayer()
    private let particles = CALayer()

    private var face = PetFace.unmarked
    private var roomColors: [CGColor] = []

    /// Комната за Норой. Без неё Нора стоит прямо на рабочем столе, с тенью по контуру.
    var showsRoom = true {
        didSet {
            applyRoomVisibility()
            // Без комнаты фигура вписывается целиком: голова, руки и ноги не срезаются краем окна.
            portrait.contentsGravity = fitsWhole ? .resizeAspect : .resizeAspectFill
            needsLayout = true
        }
    }

    /// Фигура видна целиком (без комнаты); в комнате — заполняет карточку, как фото в рамке.
    private var fitsWhole: Bool { !showsRoom }

    /// Соотношение сторон текущей картинки: окно подстраивается под образ.
    var imageAspect: CGFloat { image.map { CGFloat($0.width) / CGFloat(max(1, $0.height)) } ?? 0.75 }
    private var image: CGImage?
    private(set) var expression: Expression = .normal
    private var blinkTimer: Timer?
    private var mouthOpen: CGFloat = 0

    override var isFlipped: Bool { true }

    // Удержание гладит аватар, перетаскивание двигает окно.
    var onPat: (() -> Void)?
    var onSurprise: (() -> Void)?
    /// Щелчок по питомцу — открыть чат с Норой, как по аватару в Telegram.
    var onClick: (() -> Void)?
    var menuProvider: (() -> NSMenu?)?
    /// Нажали на Нору — она сразу останавливается, чтобы её было удобно взять.
    var onPress: (() -> Void)?
    /// Потащили — окно едет за мышью; конец перетаскивания окно ловит по отпущенной кнопке.
    var onDragBegan: (() -> Void)?
    private let press = PetPressGesture()

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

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
        case .click: (onClick ?? onPat)?()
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

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 280, height: 360))
        // Слой вида ведёт сама система: у перевёрнутого вида координаты идут сверху вниз,
        // а картинки в слоях остаются прямыми — и на экране, и на снимке.
        wantsLayer = true
        guard let root = layer else { return }

        room.cornerRadius = 28
        room.cornerCurve = .continuous
        room.masksToBounds = true
        room.borderWidth = 1
        room.borderColor = NSColor(calibratedWhite: 1, alpha: 0.22).cgColor
        root.addSublayer(room)

        windowLight.colors = [NSColor(calibratedWhite: 1, alpha: 0.55).cgColor, NSColor(calibratedWhite: 1, alpha: 0).cgColor]
        windowLight.startPoint = CGPoint(x: 0.5, y: 0.5)
        windowLight.endPoint = CGPoint(x: 1, y: 1)
        room.addSublayer(windowLight)
        room.addSublayer(stars)

        walk.anchorPoint = CGPoint(x: 0.5, y: 1)
        lean.anchorPoint = CGPoint(x: 0.5, y: 1)
        breath.anchorPoint = CGPoint(x: 0.5, y: 1)
        pose.anchorPoint = CGPoint(x: 0.5, y: 1)
        portrait.contentsGravity = .resizeAspectFill
        portrait.masksToBounds = true
        // Кадры крупнее окна уменьшаем с фильтром — детали остаются чёткими, без «лесенки» и мыла.
        portrait.minificationFilter = .trilinear
        room.addSublayer(walk)
        walk.addSublayer(lean)
        lean.addSublayer(pose)
        pose.addSublayer(breath)
        breath.addSublayer(portrait)

        mouth.fillColor = NSColor(srgbRed: 0.5, green: 0.19, blue: 0.25, alpha: 1).cgColor
        portrait.addSublayer(mouth)
        room.addSublayer(particles)

        // Тень под карточкой — комната «стоит» на рабочем столе.
        root.shadowColor = NSColor.black.cgColor
        root.shadowOpacity = 0.3
        root.shadowRadius = 16
        root.shadowOffset = CGSize(width: 0, height: 6)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    // MARK: Образ и раскладка

    /// Ставит образ: картинку (с уже убранным фоном) и разметку лица.
    func setOutfit(_ key: String, image source: NSImage, preview: CustomOutfit? = nil) {
        if library != nil { clearFrameLibrary(); startLife() }
        var rect = NSRect(origin: .zero, size: source.size)
        guard let full = source.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { return }
        let custom = preview ?? CustomOutfit.find(key)
        face = custom?.face(imageSize: CGSize(width: full.width, height: full.height)) ?? .unmarked
        let crop = CGRect(x: face.crop.minX * CGFloat(full.width), y: face.crop.minY * CGFloat(full.height),
                          width: face.crop.width * CGFloat(full.width), height: face.crop.height * CGFloat(full.height))
        let cropped = full.cropping(to: crop.integral) ?? full
        // Фон убираем после кадрирования: у некоторых образов по краям не небо.
        image = custom == nil ? (PetAssets.removeBackground(cropped) ?? cropped) : cropped
        if let detail = face.detail, let original = image { image = detail.corrected(original) }
        stopVideoLoop()
        portrait.contents = image
        lean.setAffineTransform(CGAffineTransform(rotationAngle: (face.detail?.rotation ?? 0) * .pi / 180))
        rebuildFace(skin: Self.skinColor(in: full, below: face.eyes.first))
        needsLayout = true
        layoutSubtreeIfNeeded()
    }

    /// Образ из видео: кадры играют туда-обратно, рот следует за лицом по кадрам.
    /// Смена кадров — анимация слоя: идёт на стороне системы и почти не тратит процессор.
    func setVideoOutfit(_ outfit: CustomOutfit, frames: [CGImage]) {
        if library != nil { clearFrameLibrary(); startLife() }
        guard let first = frames.first else { return }
        face = outfit.face(imageSize: CGSize(width: first.width, height: first.height))
        image = first
        portrait.contents = first
        rebuildFace(skin: Self.skinColor(in: first, below: nil))
        videoFrames = frames
        videoTrack = outfit.mouthTrack ?? []
        videoFPS = outfit.fps ?? 12
        needsLayout = true
        layoutSubtreeIfNeeded()
        startVideoLoop()
    }

    // MARK: Живой аватар из кадров видео

    /// Кадры видео: в покое — одна поза с плавным покачиванием и настоящим морганием,
    /// при речи — кадры с тем раскрытием рта, что у голоса сейчас. Видео не зацикливается.
    private var library: FrameLibrary?
    private var restIndex = 0
    private var shownTalk: Int?
    private var lastSwap: TimeInterval = 0
    private var recentTalk: [Int] = []
    private var restTimer: Timer?

    var usesFrames: Bool { library != nil }

    func setFrameLibrary(_ new: FrameLibrary) {
        guard let first = new.rest.first else { return }
        stopVideoLoop()
        crossfade(0.45)
        library = new
        restIndex = 0
        shownTalk = nil
        face = PetFace(crop: CGRect(x: 0, y: 0, width: 1, height: 1), eyes: [], mouth: .zero, mouthWidth: 0)
        image = first
        portrait.contents = first
        rebuildFace(skin: Self.skinColor(in: first, below: nil))
        needsLayout = true
        layoutSubtreeIfNeeded()
        // Мягкий край снизу: кадры выровнены по лицу и снизу обрезаны по-разному —
        // под общим затуханием фигура кончается одинаково, как портрет-бюст.
        let fade = CAGradientLayer()
        fade.colors = [NSColor.black.cgColor, NSColor.black.cgColor, NSColor.clear.cgColor]
        fade.locations = [0, 0.7, 0.9]
        fade.startPoint = CGPoint(x: 0.5, y: portrait.contentsAreFlipped() ? 0 : 1)
        fade.endPoint = CGPoint(x: 0.5, y: portrait.contentsAreFlipped() ? 1 : 0)
        fade.frame = portrait.bounds
        portrait.mask = new.sceneFPS == nil ? fade : nil
        startIdleSway()
        startLivingIdle()
        // Раз в полминуты — другая спокойная поза, плавно.
        restTimer?.invalidate()
        let timer = Timer(timeInterval: 18, repeats: true) { [weak self] _ in self?.nextRest() }
        RunLoop.main.add(timer, forMode: .common)
        restTimer = timer
    }

    /// Живой покой: настоящий спокойный кусок видео туда-обратно — дыхание, лёгкие движения, моргание.
    /// Анимация слоя: её крутит система, процессор почти не тратится.
    private func startLivingIdle() {
        portrait.removeAnimation(forKey: "living")
        guard let library, hasLivingIdle else { return }
        let loop = CAKeyframeAnimation(keyPath: "contents")
        loop.values = library.idle
        loop.calculationMode = .discrete
        loop.duration = Double(library.idle.count) / (library.sceneFPS ?? VideoAvatarMaker.fps)
        loop.autoreverses = library.sceneFPS == nil
        loop.repeatCount = .infinity
        portrait.add(loop, forKey: "living")
    }

    private var hasLivingIdle: Bool {
        guard let library else { return false }
        return library.idle.count >= (library.sceneFPS == nil ? 12 : 2)
    }

    /// Выйти из режима кадров (выбран другой образ).
    func clearFrameLibrary() {
        portrait.removeAnimation(forKey: "living")
        library = nil
        portrait.mask = nil
        restTimer?.invalidate()
        restTimer = nil
        portrait.removeAnimation(forKey: "idle")
    }

    private func crossfade(_ duration: CFTimeInterval) {
        guard image != nil else { return }
        let fade = CATransition()
        fade.type = .fade
        fade.duration = duration
        portrait.add(fade, forKey: "clip")
    }

    private func nextRest() {
        guard let library, library.rest.count > 1, shownTalk == nil, !hasLivingIdle else { return }
        restIndex = (restIndex + 1) % library.rest.count
        // Поза меняется долгим растворением — как будто человек сам чуть пошевелился.
        crossfade(1.4)
        portrait.contents = library.rest[restIndex]
    }

    /// Покачивание в покое: мягкая «восьмёрка» — наклон и сдвиг с разными периодами,
    /// без рывков на стыке (синусы по кругу). С «Уменьшить движение» — только дыхание.
    private func startIdleSway() {
        portrait.removeAnimation(forKey: "sway")
        portrait.removeAnimation(forKey: "idle")
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let steps = 48, period = 9.0
        var values: [NSValue] = []
        for step in 0...steps {
            let t = Double(step) / Double(steps) * 2 * .pi
            let angle = CGFloat(sin(t) * 0.016 + sin(2 * t + 0.6) * 0.004)
            let dx = CGFloat(sin(t + 0.9) * 2.4)
            let dy = CGFloat((1 - cos(2 * t)) * 0.8)
            var transform = CATransform3DMakeTranslation(dx, dy, 0)
            transform = CATransform3DRotate(transform, angle, 0, 0, 1)
            values.append(NSValue(caTransform3D: transform))
        }
        let idle = CAKeyframeAnimation(keyPath: "transform")
        idle.values = values
        idle.calculationMode = .cubic
        idle.duration = period
        idle.repeatCount = .infinity
        portrait.add(idle, forKey: "idle")
    }

    /// Речь кадрами: громкость голоса → раскрытие рта → ближайший по раскрытию кадр.
    /// Кадры меняются не чаще 11 раз в секунду, похожие кадры чередуются — речь ровная и живая.
    private func speakWithFrames(_ amount: CGFloat) {
        guard let library else { return }
        let now = CACurrentMediaTime()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        if amount < 0.06 || library.talk.isEmpty {
            if shownTalk != nil {
                shownTalk = nil
                let blend = CATransition()
                blend.type = .fade
                blend.duration = 0.25
                portrait.add(blend, forKey: "speech")
                portrait.contents = hasLivingIdle ? library.idle[0] : library.rest[restIndex % library.rest.count]
                // Замолчала — снова живой покой.
                startLivingIdle()
            }
            return
        }
        // Заговорила — живой покой на паузу, дальше кадры речи.
        if shownTalk == nil { portrait.removeAnimation(forKey: "living") }
        guard now - lastSwap > 0.08 else { return }
        let opens = library.talk.map(\.open)
        let low = opens.first ?? 0, high = max(low + 0.001, opens.last ?? 1)
        let target = low + Double(min(1, amount * 1.3)) * (high - low)
        let near = library.talk.indices.sorted { abs(library.talk[$0].open - target) < abs(library.talk[$1].open - target) }
        let pool = near.prefix(5).filter { !recentTalk.contains($0) }
        guard let pick = pool.randomElement() ?? near.first else { return }
        recentTalk = Array((recentTalk + [pick]).suffix(3))
        shownTalk = pick
        lastSwap = now
        let blend = CATransition()
        blend.type = .fade
        // Растворение чуть дольше шага: соседние кадры перетекают друг в друга, губы движутся плавно.
        blend.duration = 0.1
        portrait.add(blend, forKey: "speech")
        portrait.contents = library.talk[pick].image
    }

    /// Моргнуть настоящим кадром с закрытыми глазами.
    private func blinkWithFrame() {
        // В живом покое моргание настоящее — из видео.
        guard let library, let closed = library.blink, shownTalk == nil, !hasLivingIdle else { return }
        let open = library.rest[restIndex % library.rest.count]
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        portrait.contents = closed
        CATransaction.commit()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.13) { [weak self] in
            guard let self, self.shownTalk == nil, self.library != nil else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            self.portrait.contents = open
            CATransaction.commit()
        }
    }

    /// Кусочек живого человека: настоящие губы и моргание из видео, ничего не рисуем поверх.
    /// Смена кусочков — мягкое растворение, чтобы не было рывка.
    func playClip(_ frames: [CGImage], fps: Double) {
        if library != nil { clearFrameLibrary(); startLife() }
        guard let first = frames.first else { return }
        let fade = CATransition()
        fade.type = .fade
        fade.duration = image == nil ? 0 : 0.45
        portrait.add(fade, forKey: "clip")
        let aspectChanged = abs(imageAspect - CGFloat(first.width) / CGFloat(max(1, first.height))) > 0.01
        face = PetFace(crop: CGRect(x: 0, y: 0, width: 1, height: 1), eyes: [], mouth: .zero, mouthWidth: 0)
        image = first
        portrait.contents = first
        if aspectChanged || videoFrames.isEmpty { rebuildFace(skin: Self.skinColor(in: first, below: nil)) }
        videoFrames = frames
        videoTrack = []
        videoFPS = fps
        needsLayout = true
        layoutSubtreeIfNeeded()
        startVideoLoop()
    }

    /// Поза с фото у живого человека: картинка без фона и найденное лицо — моргает и говорит губами.
    func showStill(_ still: CGImage, face newFace: PetFace) {
        if library != nil { clearFrameLibrary(); startLife() }
        let fade = CATransition()
        fade.type = .fade
        fade.duration = image == nil ? 0 : 0.45
        portrait.add(fade, forKey: "clip")
        stopVideoLoop()
        face = newFace
        image = still
        portrait.contents = still
        rebuildFace(skin: Self.skinColor(in: still, below: newFace.eyes.first))
        needsLayout = true
        layoutSubtreeIfNeeded()
    }

    private var videoFrames: [CGImage] = []
    private var videoTrack: [CGPoint] = []
    private var videoFPS = 12.0

    private func startVideoLoop() {
        portrait.removeAnimation(forKey: "video")
        mouth.removeAnimation(forKey: "track")
        guard videoFrames.count > 1 else { return }
        let duration = Double(videoFrames.count) / videoFPS
        let frames = CAKeyframeAnimation(keyPath: "contents")
        frames.values = videoFrames
        frames.calculationMode = .discrete
        frames.duration = duration
        frames.autoreverses = true
        frames.repeatCount = .infinity
        portrait.add(frames, forKey: "video")
        // Рот — в те же моменты, что и кадры.
        guard videoTrack.count == videoFrames.count, face.mouthWidth > 0 else { return }
        let offset = CGPoint(x: mouth.position.x - map(face.mouth).x, y: mouth.position.y - map(face.mouth).y)
        let track = CAKeyframeAnimation(keyPath: "position")
        track.values = videoTrack.map { point -> NSValue in
            let spot = map(point)
            return NSValue(point: CGPoint(x: spot.x + offset.x, y: spot.y + offset.y))
        }
        track.calculationMode = .discrete
        track.duration = duration
        track.autoreverses = true
        track.repeatCount = .infinity
        mouth.add(track, forKey: "track")
    }

    /// Обычный образ — убрать проигрывание кадров.
    private func stopVideoLoop() {
        videoFrames = []
        videoTrack = []
        portrait.removeAnimation(forKey: "video")
        mouth.removeAnimation(forKey: "track")
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let card = bounds
        room.frame = card
        windowLight.frame = CGRect(x: -card.width * 0.3, y: -card.height * 0.35, width: card.width * 1.2, height: card.height)
        stars.frame = card
        particles.frame = card
        walk.bounds = card
        walk.position = CGPoint(x: card.midX, y: card.maxY)
        lean.bounds = card
        lean.position = CGPoint(x: card.midX, y: card.maxY)
        pose.bounds = card
        pose.position = CGPoint(x: card.midX, y: card.maxY)
        breath.bounds = card
        breath.position = CGPoint(x: card.midX, y: card.maxY)
        portrait.frame = card
        portrait.mask?.frame = portrait.bounds
        placeFace()
        CATransaction.commit()
    }

    /// Точка картинки (доли полной картинки) → точка в слое при заполнении с обрезкой.
    private func map(_ point: CGPoint) -> CGPoint {
        guard let image else { return .zero }
        let cw = CGFloat(image.width), ch = CGFloat(image.height)
        let fullW = cw / face.crop.width, fullH = ch / face.crop.height
        let px = point.x * fullW - face.crop.minX * fullW
        let py = point.y * fullH - face.crop.minY * fullH
        let size = portrait.bounds.size
        let scale = fitsWhole ? min(size.width / cw, size.height / ch) : max(size.width / cw, size.height / ch)
        let dx = (size.width - cw * scale) / 2, dy = (size.height - ch * scale) / 2
        return CGPoint(x: px * scale + dx, y: py * scale + dy)
    }

    private func mapLength(_ fraction: CGFloat) -> CGFloat {
        guard let image else { return 0 }
        let fullW = CGFloat(image.width) / face.crop.width
        let sx = portrait.bounds.width / CGFloat(image.width), sy = portrait.bounds.height / CGFloat(image.height)
        let scale = fitsWhole ? min(sx, sy) : max(sx, sy)
        return fraction * fullW * scale
    }

    private func rebuildFace(skin: NSColor) {
        (lids + lashes + rims).forEach { $0.removeFromSuperlayer() }
        blushes.forEach { $0.removeFromSuperlayer() }
        glints.forEach { $0.removeFromSuperlayer() }
        glints = []
        lids = []; lashes = []; rims = []; blushes = []
        for _ in face.eyes {
            let lid = CAShapeLayer()
            lid.fillColor = skin.cgColor
            // Мягкий край того же цвета: веко не выглядит наклейкой.
            lid.shadowColor = skin.cgColor
            lid.shadowOpacity = 1
            lid.shadowRadius = 1.6
            lid.shadowOffset = .zero
            // Край века с ресницами: виден, когда глаза прикрыты наполовину.
            let rim = CAShapeLayer()
            rim.fillColor = nil
            rim.strokeColor = NSColor(srgbRed: 0.2, green: 0.11, blue: 0.13, alpha: 1).cgColor
            rim.lineCap = .round
            rim.opacity = 0
            portrait.addSublayer(rim)
            rims.append(rim)
            lid.anchorPoint = CGPoint(x: 0.5, y: 0)
            lid.transform = CATransform3DMakeScale(1, 0.001, 1)
            portrait.insertSublayer(lid, below: mouth)
            let clip = CALayer(), pupil = CALayer(), light = CALayer()
            clip.mask = CAShapeLayer()
            pupil.backgroundColor = NSColor.black.withAlphaComponent(0.52).cgColor
            light.backgroundColor = NSColor.white.withAlphaComponent(0.85).cgColor
            pupil.addSublayer(light)
            clip.addSublayer(pupil)
            portrait.insertSublayer(clip, below: lid)
            glints.append(clip)
            lids.append(lid)

            let lash = CAShapeLayer()
            lash.fillColor = nil
            lash.strokeColor = NSColor(srgbRed: 0.18, green: 0.1, blue: 0.12, alpha: 1).cgColor
            lash.lineCap = .round
            lash.opacity = 0
            portrait.insertSublayer(lash, above: lid)
            lashes.append(lash)

            let blush = CAGradientLayer()
            blush.type = .radial
            let pink = NSColor(srgbRed: 1, green: 0.45, blue: 0.55, alpha: 1)
            blush.colors = [pink.withAlphaComponent(0.55).cgColor, pink.withAlphaComponent(0).cgColor]
            blush.startPoint = CGPoint(x: 0.5, y: 0.5)
            blush.endPoint = CGPoint(x: 1, y: 1)
            blush.opacity = 0
            portrait.insertSublayer(blush, below: lid)
            blushes.append(blush)
        }
    }

    private func placeFace() {
        guard image != nil else { return }
        for (index, eye) in face.eyes.enumerated() where index < lids.count {
            let center = map(eye.center)
            let width = mapLength(eye.size.width) * 1.25
            let height = mapLength(eye.size.height) * 1.35
            // Веко: овал поверх глаза, «опускается» сверху вниз.
            let lid = lids[index]
            lid.bounds = CGRect(x: 0, y: 0, width: width, height: height)
            lid.position = CGPoint(x: center.x, y: center.y - height / 2)
            lid.path = CGPath(ellipseIn: lid.bounds, transform: nil)
            let clip = glints[index]
            clip.isHidden = true
            let contour = face.detail?.points("eye" + String(index)).map(map) ?? []
            if contour.count >= 4, let pupil = clip.sublayers?.first {
                let path = CGMutablePath()
                path.addLines(between: contour)
                path.closeSubpath()
                clip.frame = portrait.bounds
                (clip.mask as? CAShapeLayer)?.path = path
                clip.mask?.frame = clip.bounds
                clip.isHidden = false
                let diameter = min(width * 0.34, height * 0.65)
                pupil.bounds = CGRect(x: 0,y: 0,width: diameter,height: diameter)
                pupil.cornerRadius = diameter/2
                if !Motion.off, pupil.animation(forKey: "saccade") == nil {
                    let movement = CAKeyframeAnimation(keyPath: "position.x")
                    movement.isAdditive = true
                    movement.values = [0,0,0.42,0.38,0.43,0.4,-0.36,-0.33,0,0]
                    movement.keyTimes = [0,0.18,0.2,0.27,0.32,0.59,0.61,0.74,0.76,1]
                    movement.duration = 4.7
                    movement.repeatCount = .infinity
                    pupil.add(movement, forKey: "saccade")
                }
                pupil.position = face.detail?.points("pupil" + String(index)).first.map(map) ?? center
                pupil.sublayers?.first?.frame = CGRect(x: diameter*0.2,y: diameter*0.18,width: diameter*0.24,height: diameter*0.24)
                pupil.sublayers?.first?.cornerRadius = diameter*0.12
                var local = CGAffineTransform(translationX: width/2,y: height/2).rotated(by: -eye.tilt)
                    .translatedBy(x: -center.x,y: -center.y)
                lid.path = path.copy(using: &local)
                lid.position = CGPoint(x: center.x + sin(eye.tilt)*height/2, y: center.y - cos(eye.tilt)*height/2)
            }
            lid.setAffineTransform(CGAffineTransform(rotationAngle: eye.tilt))
            applyLid(index, closed: lidClosedAmount)

            // Линия ресниц закрытого глаза: дуга вниз — спит, дуга вверх — радуется.
            let lash = lashes[index]
            lash.frame = CGRect(x: center.x - width / 2, y: center.y - height * 0.1, width: width, height: height * 0.4)
            lash.lineWidth = max(1.2, width * 0.06)
            lash.setAffineTransform(CGAffineTransform(rotationAngle: eye.tilt))
            updateLashPath(index)

            // Край прикрытого века: дуга по нижней кромке овала на нужной высоте.
            let rim = rims[index]
            let closed: CGFloat = 0.55
            let rimY = center.y - height / 2 + height * closed
            rim.frame = CGRect(x: center.x - width / 2, y: rimY - height * 0.25, width: width, height: height * 0.35)
            rim.lineWidth = max(1, width * 0.05)
            let arc = CGMutablePath()
            arc.move(to: CGPoint(x: width * 0.1, y: height * 0.05))
            arc.addQuadCurve(to: CGPoint(x: width * 0.9, y: height * 0.05), control: CGPoint(x: width * 0.5, y: height * 0.38))
            rim.path = arc
            rim.setAffineTransform(CGAffineTransform(rotationAngle: eye.tilt))

            let blush = blushes[index]
            let size = width * 1.1
            blush.frame = CGRect(x: center.x - size / 2 + (index == 0 ? -width * 0.1 : width * 0.1),
                                 y: center.y + height * 0.55, width: size, height: size * 0.55)
        }
        let mouthCenter = map(face.mouth)
        let width = mapLength(face.mouthWidth)
        mouth.frame = CGRect(x: mouthCenter.x - width / 2, y: mouthCenter.y - width * 0.15, width: width, height: width * 0.7)
        // У образа из видео губы настоящие, а координат рисованного рта нет: прежний рисунок
        // оставался на слое и висел красным полукругом в углу.
        mouth.isHidden = library != nil || face.mouthWidth <= 0.001
        if mouth.isHidden { mouth.path = nil }
        setMouth(mouthOpen)
        placeIndicators()
        if !videoFrames.isEmpty, portrait.bounds.width > 0 { startVideoLoop() }
    }

    private func updateLashPath(_ index: Int) {
        let lash = lashes[index]
        let rect = lash.bounds
        let path = CGMutablePath()
        let up = expression == .happy
        path.move(to: CGPoint(x: rect.width * 0.12, y: rect.height * (up ? 0.75 : 0.25)))
        path.addQuadCurve(to: CGPoint(x: rect.width * 0.88, y: rect.height * (up ? 0.75 : 0.25)),
                          control: CGPoint(x: rect.width * 0.5, y: rect.height * (up ? -0.15 : 1.1)))
        lash.path = path
    }

    // MARK: Мимика

    /// Насколько закрыты глаза по выражению: спит — наполовину, радуется — закрыты.
    private var lidClosedAmount: CGFloat {
        switch expression {
        case .normal: return 0
        case .happy: return 1
        case .sleepy: return min(0.94, 0.55 * (face.detail?.expression ?? 1))
        }
    }

    private func applyLid(_ index: Int, closed: CGFloat) {
        let tilt = face.eyes[index].tilt
        lids[index].transform = CATransform3DConcat(CATransform3DMakeScale(1, max(0.001, closed), 1),
                                                    CATransform3DMakeRotation(tilt, 0, 0, 1))
        lashes[index].opacity = closed > 0.95 ? 1 : 0
        rims[index].opacity = closed > 0.3 && closed < 0.95 ? 1 : 0
    }

    func setExpression(_ new: Expression) {
        guard new != expression else { return }
        expression = new
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.25)
        for index in lids.indices {
            applyLid(index, closed: lidClosedAmount)
            updateLashPath(index)
        }
        blushes.forEach { $0.opacity = new == .happy ? 1 : 0 }
        if !face.eyes.isEmpty, face.detail?.contours != nil { applyMouth(mouthOpen, animated: true) }
        CATransaction.commit()
    }

    /// Моргнуть: веки опускаются и поднимаются за 0,16 секунды.
    func blink(twice: Bool = false) {
        if library != nil { blinkWithFrame(); return }
        guard expression == .normal else { return }
        for (index, lid) in lids.enumerated() {
            let tilt = face.eyes[index].tilt
            let animation = CAKeyframeAnimation(keyPath: "transform")
            let open = CATransform3DConcat(CATransform3DMakeScale(1, 0.001, 1), CATransform3DMakeRotation(tilt, 0, 0, 1))
            let shut = CATransform3DConcat(CATransform3DMakeScale(1, 1, 1), CATransform3DMakeRotation(tilt, 0, 0, 1))
            let frames = twice ? [open, shut, open, shut, open] : [open, shut, open]
            animation.values = frames.map { NSValue(caTransform3D: $0) }
            animation.duration = twice ? 0.42 : 0.17
            animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            lid.add(animation, forKey: "blink")
        }
    }

    /// Рот: 0 — закрыт (виден нарисованный на арте), 1 — широко открыт.
    func setMouth(_ amount: CGFloat) {
        applyMouth(max(0, min(1, amount)), animated: true)
    }

    /// animated — короткая системная анимация (для разовых снимков); без неё — для кадров экрана,
    /// где плавность даёт сама пружина.
    private func applyMouth(_ amount: CGFloat, animated: Bool) {
        mouthOpen = amount
        // Видео: губы — настоящие кадры. Рисованный рот — только у фото.
        if library != nil { mouth.path = nil; speakWithFrames(mouthOpen); return }
        guard face.mouthWidth > 0.001 else { mouth.path = nil; return }
        let rect = mouth.bounds
        CATransaction.begin()
        if animated {
            CATransaction.setAnimationDuration(0.09)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        } else {
            CATransaction.setDisableActions(true)
        }
        do {
            // Рот «полумесяцем»: верхняя губа почти ровная, нижняя — глубже, как в аниме.
            // Закрытый рот — тот же полумесяц нулевой высоты: так он смыкается плавно, а не пропадает.
            let open = mouthOpen < 0.05 ? 0 : min(1, mouthOpen * (face.detail?.speech ?? 1))
            let w = rect.width * (0.45 + 0.25 * open)
            let h = rect.width * 0.32 * open
            let cx = rect.midX, top = rect.height * 0.2
            let path = CGMutablePath()
            path.move(to: CGPoint(x: cx - w / 2, y: top))
            path.addQuadCurve(to: CGPoint(x: cx + w / 2, y: top), control: CGPoint(x: cx, y: top - h * 0.15))
            path.addQuadCurve(to: CGPoint(x: cx - w / 2, y: top), control: CGPoint(x: cx, y: top + h * 1.9))
            if !face.eyes.isEmpty, let lips = face.detail?.points("inner"), lips.count >= 5 {
                let angle = face.eyes.first?.tilt ?? 0
                let origin = map(face.mouth)
                let shape = CGMutablePath()
                let scale: CGFloat = open < 0.32 ? 0.82 : open < 0.68 ? 0.58 : 1
                let points = lips.map { point -> CGPoint in
                    let p = map(point)
                    let x = (p.x-origin.x)*cos(angle)+(p.y-origin.y)*sin(angle)
                    let y = (p.y-origin.y)*cos(angle)-(p.x-origin.x)*sin(angle)
                    let arch = max(0, 1 - pow(x/max(1,rect.width*0.45),2))
                    let smile: CGFloat = expression == .happy ? (face.detail?.expression ?? 1) * 0.055 : 0
                    let lift = rect.width * smile * (arch - 1)
                    let v = lift + (y + arch * rect.width * (y < 0 ? -0.05 : 0.24))*max(open, smile)
                    return CGPoint(x: cx + x*scale*cos(angle)-v*sin(angle), y: top + x*scale*sin(angle)+v*cos(angle))
                }
                shape.addLines(between: points)
                shape.closeSubpath()
                mouth.path = shape
            } else { mouth.path = path }
        }
        CATransaction.commit()
    }

    // MARK: Разговор

    /// Точка у головы: справа сверху от лица — там волны «слушаю» и «…» «думаю».
    private var headPoint: CGPoint {
        guard face.eyes.count == 2 else { return CGPoint(x: bounds.width * 0.78, y: bounds.height * 0.12) }
        let right = map(face.eyes[1].center), left = map(face.eyes[0].center)
        let span = max(20, right.x - left.x)
        return CGPoint(x: min(bounds.width - 20, right.x + span * 0.9), y: max(16, right.y - span * 0.9))
    }

    private func placeIndicators() {
        let point = headPoint
        // Значки не должны уходить за край окна.
        let width = portrait.bounds.width
        waves.frame = CGRect(x: min(point.x - 22, width - 48), y: point.y - 22, width: 44, height: 44)
        dots.frame = CGRect(x: min(point.x - 26, width - 72), y: max(4, point.y - 12), width: 52, height: 24)
        if waves.superlayer == nil { portrait.addSublayer(waves) }
        if dots.superlayer == nil { portrait.addSublayer(dots) }
    }

    /// Смена этапа разговора: поза и значки у головы.
    func setConversation(_ state: Monitor.Conversation) {
        guard state != conversation else { return }
        let previous = conversation
        conversation = state
        waves.sublayers?.forEach { $0.removeFromSuperlayer() }
        dots.sublayers?.forEach { $0.removeFromSuperlayer() }
        let target: CATransform3D
        switch state {
        case .listening:
            // Слушает: чуть подаётся вперёд, у головы — звуковые волны.
            target = CATransform3DScale(CATransform3DMakeTranslation(0, -4, 0), 1.025, 1.025, 1)
            buildWaves()
        case .thinking:
            // Думает: голова набок, над ней мигают «…».
            target = CATransform3DMakeRotation(0.05, 0, 0, 1)
            buildDots()
        case .speaking, .idle:
            target = CATransform3DIdentity
        }
        if Motion.off {
            pose.removeAnimation(forKey: "pose")
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            pose.transform = CATransform3DIdentity
            CATransaction.commit()
        } else {
            springPose(to: target)
        }
        // Договорила — улыбка и искорка.
        if previous == .speaking, state == .idle {
            emit("✦", color: NSColor(srgbRed: 1, green: 0.85, blue: 0.4, alpha: 1), count: 2)
        }
    }

    // MARK: Настроение и «сидит на Доке»

    /// Анимация под настроение ответа. Добавочная: накладывается на позу и покачивание, не сбивая их.
    func react(_ mood: Mood) {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        func keyframes(_ path: String, _ values: [CGFloat], _ duration: CFTimeInterval) {
            let animation = CAKeyframeAnimation(keyPath: path)
            animation.values = values
            animation.isAdditive = true
            animation.duration = duration
            animation.calculationMode = .cubic
            pose.add(animation, forKey: "react-\(path)")
        }
        switch mood {
        case .joy:
            // Подпрыгивает и рассыпает искорки.
            keyframes("transform.translation.y", [0, -12, 0, -6, 0], 0.8)
            emit("✦", color: NSColor(srgbRed: 1, green: 0.85, blue: 0.4, alpha: 1), count: 4)
        case .joke:
            // Хихикает: покачивается из стороны в сторону.
            keyframes("transform.rotation.z", [0, 0.05, -0.05, 0.04, -0.03, 0], 0.9)
            emit("♪", color: NSColor(srgbRed: 0.7, green: 0.6, blue: 1, alpha: 1), count: 2)
        case .surprise:
            // Ой! — короткий «подскок» масштабом.
            keyframes("transform.scale", [0, 0.07, -0.02, 0], 0.5)
            emit("!", color: NSColor(srgbRed: 1, green: 0.75, blue: 0.3, alpha: 1), count: 1)
        case .tender, .care:
            // Тепло: наклон головы и сердечки.
            keyframes("transform.rotation.z", [0, 0.04, 0.04, 0], 1.6)
            emit("♥", color: NSColor(srgbRed: 1, green: 0.45, blue: 0.65, alpha: 1), count: 3)
        case .sad:
            // Грустит: чуть оседает и медленно выпрямляется.
            keyframes("transform.translation.y", [0, 7, 7, 0], 2.6)
            keyframes("transform.rotation.z", [0, -0.03, -0.03, 0], 2.6)
        case .calm:
            // Спокойный кивок.
            keyframes("transform.translation.y", [0, 3, 0], 1.2)
        case .focus:
            // Задумалась: голова набок.
            keyframes("transform.rotation.z", [0, 0.035, 0.035, 0], 1.4)
        }
    }

    /// «Не беспокоить»: Нора присела — чуть ниже и меньше, без значков у головы.
    func setSitting(_ on: Bool) {
        // Один и тот же вызов подряд пересобирает пружину и обнуляет текущую позу —
        // аватар дёргается, когда «сесть» приходит на каждое изменение тишины.
        guard sitting != on else { return }
        let target = on ? CATransform3DScale(CATransform3DMakeTranslation(0, 10, 0), 0.92, 0.9, 1) : CATransform3DIdentity
        lean.removeAnimation(forKey: "sit")
        let spring = CASpringAnimation(keyPath: "transform")
        spring.fromValue = NSValue(caTransform3D: lean.presentation()?.transform ?? lean.transform)
        spring.toValue = NSValue(caTransform3D: target)
        spring.stiffness = 120
        spring.damping = 22
        spring.duration = spring.settlingDuration
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        lean.transform = target
        CATransaction.commit()
        lean.add(spring, forKey: "sit")
        sitting = on
    }

    private(set) var sitting = false

    /// Плавная смена позы: пружина без перелёта (как в системе), от того места, где поза сейчас, —
    /// поэтому смена посреди движения не дёргается.
    private func springPose(to target: CATransform3D, response: CGFloat = 0.45) {
        let from = pose.presentation()?.transform ?? pose.transform
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        pose.transform = target
        CATransaction.commit()
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let spring = CASpringAnimation(keyPath: "transform")
        spring.fromValue = NSValue(caTransform3D: from)
        spring.toValue = NSValue(caTransform3D: target)
        // Время отклика ≈ 0,45 с, затухание 1.0 — плавно, без отскока.
        spring.mass = 1
        spring.stiffness = pow(2 * .pi / response, 2)
        spring.damping = 4 * .pi / response
        spring.duration = spring.settlingDuration
        pose.add(spring, forKey: "pose")
    }

    private func buildWaves() {
        let color = NSColor(srgbRed: 1, green: 0.55, blue: 0.78, alpha: 1)
        for index in 0..<3 {
            let arc = CAShapeLayer()
            let radius = CGFloat(8 + index * 6)
            let path = CGMutablePath()
            path.addArc(center: CGPoint(x: 6, y: 22), radius: radius, startAngle: -.pi / 4, endAngle: .pi / 4, clockwise: false)
            arc.path = path
            arc.strokeColor = color.cgColor
            arc.fillColor = nil
            arc.lineWidth = 2.4
            arc.lineCap = .round
            arc.opacity = 0.8
            let pulse = CAKeyframeAnimation(keyPath: "opacity")
            pulse.values = [0, 1, 0]
            pulse.keyTimes = [0, 0.35, 1]
            pulse.duration = 1.2
            pulse.beginTime = CACurrentMediaTime() + Double(index) * 0.2
            pulse.repeatCount = .infinity
            arc.add(pulse, forKey: "pulse")
            waves.addSublayer(arc)
        }
    }

    private func buildDots() {
        for index in 0..<3 {
            let dot = CALayer()
            dot.frame = CGRect(x: 8 + CGFloat(index) * 13, y: 8, width: 9, height: 9)
            dot.cornerRadius = 4.5
            dot.backgroundColor = NSColor(calibratedWhite: 1, alpha: 0.95).cgColor
            dot.shadowColor = NSColor.black.cgColor
            dot.shadowOpacity = 0.35
            dot.shadowRadius = 2
            dot.shadowOffset = .zero
            let hop = CAKeyframeAnimation(keyPath: "transform.translation.y")
            hop.values = [0, -6, 0, 0]
            hop.keyTimes = [0, 0.25, 0.5, 1]
            hop.duration = 1.1
            hop.beginTime = CACurrentMediaTime() + Double(index) * 0.15
            hop.repeatCount = .infinity
            if !Motion.off { dot.add(hop, forKey: "hop") }
            dots.addSublayer(dot)
        }
    }

    // MARK: Плавная жизнь по кадрам экрана

    /// Куда смотреть: dx, dy от −1 до 1. Взгляд догоняет цель пружиной, без рывков.
    var gazeTarget = CGPoint.zero
    /// Насколько открыт рот — громкость голоса Норы, 0…1.
    var mouthTarget: CGFloat = 0
    /// Громкость для кивков при речи и для волн, пока слушает.
    var levelTarget: CGFloat = 0

    private var gazeX = SmoothSpring(response: 0.55)
    private var gazeY = SmoothSpring(response: 0.55)
    private var mouthSpring = SmoothSpring(response: 0.07)
    private var levelSpring = SmoothSpring(response: 0.14)
    /// Кивки в речи включаются плавно — после смены позы, а не рывком.
    private var speakBlend = SmoothSpring(response: 0.35)
    private var walkTilt = SmoothSpring(response: 0.45)
    private var walkEnergy = SmoothSpring(response: 0.32)
    private var walkSpeed: CGFloat = 0
    private var stridePhase: CGFloat = 0
    private var shownMouth: CGFloat = -1

    /// Скорость прогулки: наклон в сторону хода и шаги. Зовётся на каждом кадре.
    func setWalk(velocity: CGVector, maxSpeed: CGFloat) {
        let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        walkSpeed = still ? 0 : hypot(velocity.dx, velocity.dy)
        walkTilt.target = still ? 0 : max(-1, min(1, velocity.dx / max(1, maxSpeed)))
        walkEnergy.target = min(1, walkSpeed / 60)
    }

    private func updateTargets() {
        // Сидит на Доке — не вертится; встала — взгляд возвращается плавно, от нуля.
        let calm = Motion.off || sitting || lean.animation(forKey: "sit") != nil
        gazeX.target = calm ? 0 : max(-1, min(1, gazeTarget.x))
        gazeY.target = calm ? 0 : max(-1, min(1, gazeTarget.y))
        mouthSpring.target = max(0, min(1, mouthTarget))
        levelSpring.target = max(0, min(1.5, levelTarget))
        speakBlend.target = !Motion.off && conversation == .speaking && pose.animation(forKey: "pose") == nil ? 1 : 0
    }

    /// Что-то ещё движется — нужны кадры экрана.
    var needsFrames: Bool {
        updateTargets()
        let springs = [gazeX, gazeY, mouthSpring, levelSpring, speakBlend, walkTilt, walkEnergy]
        return springs.contains { !$0.settled } || conversation == .speaking || conversation == .listening
    }

    /// Шаг жизни на кадре экрана: взгляд, походка, кивки, волны и рот — всё пружинами.
    /// true — ещё что-то движется.
    func stepLife(_ dt: CGFloat, time: TimeInterval) -> Bool {
        updateTargets()
        gazeX.step(dt)
        gazeY.step(dt)
        mouthSpring.step(dt)
        levelSpring.step(dt)
        speakBlend.step(dt)
        walkTilt.step(dt)
        walkEnergy.step(dt)
        // Шаг — около 52 точек пути: ноги «попадают» в скорость.
        stridePhase = (stridePhase + walkSpeed * dt / 52 * .pi).truncatingRemainder(dividingBy: 2 * .pi)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // Взгляд: лёгкий поворот головы и корпуса к цели.
        if !sitting, lean.animation(forKey: "sit") == nil {
            var transform = CATransform3DMakeTranslation(gazeX.value * 5, gazeY.value * 3, 0)
            transform = CATransform3DRotate(transform, -gazeX.value * 0.035, 0, 0, 1)
            let gain = face.detail?.expression ?? 1
            for clip in glints where !clip.isHidden {
                guard let pupil = clip.sublayers?.first else { continue }
                let d = pupil.bounds.width * gain
                pupil.setAffineTransform(CGAffineTransform(translationX: d*gazeX.value*0.24, y: d*gazeY.value*0.14))
            }
            lean.transform = CATransform3DRotate(transform, (face.detail?.rotation ?? 0) * .pi / 180, 0,0,1)
        }
        // Походка: наклон в сторону хода, на каждом шаге — чуть вверх и чуть вбок.
        let energy = walkEnergy.value
        let bob = abs(sin(stridePhase)) * 4.5 * energy
        let rock = sin(stridePhase) * 0.014 * energy
        walk.transform = CATransform3DRotate(CATransform3DMakeTranslation(0, -bob, 0),
                                             walkTilt.value * 0.05 + rock, 0, 0, 1)
        // Речь: кивки и покачивание в такт голосу; слушает — волны дышат с голосом человека.
        switch conversation {
        case .speaking where pose.animation(forKey: "pose") == nil:
            let level = levelSpring.value * speakBlend.value
            let nod = -level * 4 - CGFloat(abs(sin(time * 3.1))) * level * 2
            let tilt = CGFloat(sin(time * 1.7)) * 0.018 * (0.4 + level) * speakBlend.value
            pose.transform = CATransform3DRotate(CATransform3DMakeTranslation(0, nod, 0), tilt, 0, 0, 1)
        case .listening:
            let scale = 1 + levelSpring.value * 0.5
            waves.transform = CATransform3DMakeScale(scale, scale, 1)
        default:
            break
        }
        CATransaction.commit()

        // Рот: у фото — нарисованный, по кадрам экрана; у видео — настоящие кадры (они сами не чаще 11 в секунду).
        let amplitude = max(mouthSpring.value, levelSpring.value * speakBlend.value * 0.55)
        let open = amplitude < 0.06 ? 0 : amplitude
        if abs(open - shownMouth) > 0.004 || (open == 0 && shownMouth != 0) {
            shownMouth = open
            applyMouth(open, animated: false)
        }
        return needsFrames
    }

    /// Пришла: короткое мягкое «приседание», как будто остановилась на месте.
    func settle() {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let dip = CAKeyframeAnimation(keyPath: "transform.translation.y")
        dip.values = [0, 2.5, 0]
        dip.isAdditive = true
        dip.duration = 0.45
        dip.calculationMode = .cubic
        pose.add(dip, forKey: "settle")
    }

    // MARK: Жизнь

    /// Дыхание и покачивание — бесконечные анимации на стороне системы.
    func startLife() {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let breathe = CABasicAnimation(keyPath: "transform.scale.y")
        breathe.timeOffset = Double.random(in: 0...2.8)
        breathe.fromValue = 1.0
        breathe.toValue = 1.014
        breathe.duration = 3.2
        breathe.autoreverses = true
        breathe.repeatCount = .infinity
        breathe.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        breath.add(breathe, forKey: "breathe")

        let sway = CAKeyframeAnimation(keyPath: "transform.rotation.z")
        sway.values = [-0.004, 0.001, 0.006, 0.002, -0.005, -0.004]
        sway.keyTimes = [0, 0.19, 0.41, 0.63, 0.84, 1]
        sway.duration = 8.2
        sway.calculationMode = .cubic
        sway.repeatCount = .infinity
        sway.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        portrait.add(sway, forKey: "sway")
        scheduleBlink()
    }

    private func scheduleBlink() {
        blinkTimer?.invalidate()
        let timer = Timer(timeInterval: Double.random(in: 2.6...5.8), repeats: false) { [weak self] _ in
            self?.blink(twice: Double.random(in: 0...1) < 0.2)
            self?.scheduleBlink()
        }
        RunLoop.main.add(timer, forMode: .common)
        blinkTimer = timer
    }

    /// Комната по времени суток: утро, день, вечер, ночь со звёздами.
    func applyTimeOfDay(hour: Int) {
        let (top, bottom): (NSColor, NSColor)
        switch hour {
        case 6..<11: (top, bottom) = (NSColor(srgbRed: 1, green: 0.85, blue: 0.76, alpha: 1), NSColor(srgbRed: 0.75, green: 0.89, blue: 1, alpha: 1))
        case 11..<17: (top, bottom) = (NSColor(srgbRed: 0.62, green: 0.83, blue: 1, alpha: 1), NSColor(srgbRed: 0.91, green: 0.96, blue: 1, alpha: 1))
        case 17..<21: (top, bottom) = (NSColor(srgbRed: 0.48, green: 0.42, blue: 0.96, alpha: 1), NSColor(srgbRed: 1, green: 0.62, blue: 0.48, alpha: 1))
        default: (top, bottom) = (NSColor(srgbRed: 0.08, green: 0.1, blue: 0.24, alpha: 1), NSColor(srgbRed: 0.17, green: 0.18, blue: 0.42, alpha: 1))
        }
        roomColors = [top.cgColor, bottom.cgColor]
        let night = hour >= 21 || hour < 6
        windowLight.opacity = night ? 0.25 : 1
        applyRoomVisibility()
        stars.sublayers?.forEach { $0.removeFromSuperlayer() }
        guard night else { return }
        var generator = SystemRandomNumberGenerator()
        // Узкое окно (или ещё не разложенное) — иначе ClosedRange ловит fatal error.
        let spanX = max(20, bounds.width - 10)
        let spanY = max(16, bounds.height * 0.4)
        for _ in 0..<14 {
            let star = CALayer()
            let size = CGFloat.random(in: 1.5...3, using: &generator)
            star.frame = CGRect(x: CGFloat.random(in: 10...spanX, using: &generator),
                                y: CGFloat.random(in: 8...spanY, using: &generator),
                                width: size, height: size)
            star.cornerRadius = size / 2
            star.backgroundColor = NSColor(calibratedWhite: 1, alpha: 0.85).cgColor
            let twinkle = CABasicAnimation(keyPath: "opacity")
            twinkle.fromValue = 1
            twinkle.toValue = 0.2
            twinkle.duration = Double.random(in: 1.2...2.8, using: &generator)
            twinkle.autoreverses = true
            twinkle.repeatCount = .infinity
            star.add(twinkle, forKey: "twinkle")
            stars.addSublayer(star)
        }
    }

    private func applyRoomVisibility() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let clear = NSColor.clear.cgColor
        room.colors = showsRoom ? roomColors : [clear, clear]
        room.borderWidth = showsRoom ? 1 : 0
        room.masksToBounds = showsRoom
        windowLight.isHidden = !showsRoom
        stars.isHidden = !showsRoom
        layer?.shadowOpacity = showsRoom ? 0.3 : 0
        // Без комнаты тень ложится по контуру самой Норы.
        portrait.masksToBounds = showsRoom
        portrait.shadowColor = showsRoom ? (roomColors.first ?? NSColor.white.cgColor) : NSColor.black.cgColor
        portrait.shadowOpacity = showsRoom ? 0.34 : 0.45
        portrait.shadowRadius = 10
        portrait.shadowOffset = CGSize(width: 0, height: -4)
        CATransaction.commit()
    }

    /// Всплывающий значок: сердечко, когда гладят, «z» во сне.
    func emit(_ symbol: String, color: NSColor, count: Int = 3) {
        for index in 0..<count {
            let text = CATextLayer()
            text.string = symbol
            text.fontSize = CGFloat.random(in: 15...22)
            text.foregroundColor = color.cgColor
            text.alignmentMode = .center
            text.contentsScale = window?.backingScaleFactor ?? 2
            let start = CGPoint(x: bounds.midX + CGFloat.random(in: -50...50), y: bounds.height * 0.42)
            text.frame = CGRect(x: start.x - 14, y: start.y, width: 28, height: 28)
            text.opacity = 0
            particles.addSublayer(text)

            let rise = CABasicAnimation(keyPath: "position.y")
            rise.fromValue = start.y + 14
            rise.toValue = start.y - 70
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = [0, 1, 1, 0]
            fade.keyTimes = [0, 0.15, 0.7, 1]
            let group = CAAnimationGroup()
            group.animations = Motion.off ? [fade] : [rise, fade]
            group.duration = 1.6
            group.beginTime = CACurrentMediaTime() + Double(index) * 0.18
            group.fillMode = .backwards
            text.add(group, forKey: "float")
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.4) { text.removeFromSuperlayer() }
        }
    }

    func playSurprise() {
        emit("✦", color: NSColor(srgbRed: 0.73, green: 0.89, blue: 1, alpha: 1), count: 4)
        react(.joy)
    }

    // MARK: Цвет кожи

    /// Цвет кожи под глазом — веко должно быть того же тона, что и щека на арте.
    static func skinColor(in image: CGImage, below eye: PetFace.Eye?) -> NSColor {
        let fallback = NSColor(srgbRed: 0.99, green: 0.88, blue: 0.84, alpha: 1)
        guard let eye else { return fallback }
        let width = image.width, height = image.height
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = context.data else { return fallback }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let buffer = data.bindMemory(to: UInt8.self, capacity: width * height * 4)
        // Точки на щеке под глазом. Берём самую светлую «кожаную» (красного больше синего):
        // так не попадаем ни в ресницы, ни в тень, ни в румянец.
        var best: (Int, Int, Int)?
        for row in stride(from: 0.8, through: 1.6, by: 0.2) {
            for dx in stride(from: -0.25, through: 0.25, by: 0.125) {
                let x = Int((eye.center.x + eye.size.width * CGFloat(dx)) * CGFloat(width))
                let y = Int((eye.center.y + eye.size.height * CGFloat(row)) * CGFloat(height))
                guard x >= 0, x < width, y >= 0, y < height else { continue }
                let o = (y * width + x) * 4
                let color = (Int(buffer[o]), Int(buffer[o + 1]), Int(buffer[o + 2]))
                guard color.0 > color.2 + 10, color.0 > 150 else { continue }
                if best == nil || color.0 + color.1 + color.2 > best!.0 + best!.1 + best!.2 { best = color }
            }
        }
        guard let skin = best else { return fallback }
        return NSColor(srgbRed: CGFloat(skin.0) / 255, green: CGFloat(skin.1) / 255, blue: CGFloat(skin.2) / 255, alpha: 1)
    }
}

// MARK: - Реплики

extension Monitor {
    /// Что Нора говорит сама, от первого лица — по настроению.
    static func companionLine(for mood: PetMood) -> String {
        let lines: [String]
        switch mood {
        case .sleeping: lines = ["Ммм… ещё пять минуточек…", "Тсс, я сплю. Но если что, зови.", "Сладких снов… и мне тоже."]
        case .waking: lines = ["Доброе утро! Как спалось?", "Утро! Я уже проснулась.", "Потягиваюсь… Чем займёмся сегодня?"]
        case .cheerful: lines = ["Я рядом, если что-то нужно.", "Скажи «Нора», и я помогу.", "Как дела? Я соскучилась!",
                                 "Хочешь, включу музыку?", "Сегодня хороший день, правда?"]
        case .tired: lines = ["Поздно уже… может, отдохнёшь?", "Я немного устала, но я тут.", "Не засиживайся допоздна, ладно?"]
        case .lonely: lines = ["Давно не виделись… погладишь?", "Мне скучно. Поговоришь со мной?", "Я тут, если что…"]
        }
        return lines.randomElement() ?? lines[0]
    }

    static let patLines = ["Хи-хи, приятно!", "Ещё!", "Спасибо ♥", "Мне так хорошо рядом с тобой.", "Ой… я краснею."]

    private static var recentLines: [String] = []

    /// Живая реплика: о времени, погоде, музыке, делах, о том, что Mac давно не трогали, —
    /// или просто что-нибудь тёплое. Повторов среди последних реплик нет.
    /// Живая фраза из базы под обстановку. День рождения — всегда первым делом.
    /// Заодно раз в полчаса ИИ придумывает новые фразы в базу (если подключён).
    func liveLine(now: Date = Date()) -> String? {
        if let memory = memoryLine(), memory.hasPrefix("С днём рождения") { return memory }
        let context = phraseContext(now: now)
        PhraseBank.shared.inventIfDue(context)
        return PhraseBank.shared.nextFresh(context, now: now)
    }
}
