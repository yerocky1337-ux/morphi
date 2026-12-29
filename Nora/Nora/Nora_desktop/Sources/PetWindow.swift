import AppKit
import CoreImage
import Vision
import AVFoundation

/// Даёт маленькой фигурке цель не менее 44 точек. Реплика и кнопки сохраняют приоритет.
private final class PetWindowContent: NSView {
    weak var stage: PetStage?
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? {
        let target = super.hitTest(point)
        guard target === self, let stage, !stage.isHidden,
              let window, let parent = superview else { return target }
        let location = stage.convert(point, from: parent)
        guard stage.window === window, PetScale.grabRect(in: stage.bounds).contains(location) else { return target }
        return stage.is3D ? stage.solid.dragTarget : stage.flat
    }
}

/// Нора на рабочем столе: живая девушка в своей маленькой «комнате» поверх всех окон.
/// Дышит и моргает, поворачивается к курсору, говорит губами в такт голосу,
/// радуется, когда её гладят, и засыпает ночью. Окно можно перетащить мышью.
final class PetWindowController: NSWindowController {

    /// Сцена питомца: картинка — как раньше, мишка и кот — живые 3D-модели.
    private let living = PetStage()
    private let bubble = PetBubbleView()
    /// Ответы под репликой Норы: «Да», «Нет», «Ответить…», микрофон.
    private let replyBar = PetReplyBar()

    /// Появление и исчезновение подписи.
    private var bubbleTimer: Timer?
    /// Реплика по настроению — раз в пару минут.
    private var moodTimer: Timer?
    /// Пульс жизни: решения и состояние — 10 раз в секунду; само движение — на кадрах экрана.
    private var lifeTimer: Timer?

    private var restingFrame: NSRect
    private var accessory: PetAccessory = .shared
    private var happyUntil = Date.distantPast
    private var lastAnswer = ""
    private var lastHour = -1
    private var ticks = 0
    private var lastHeard = ""
    private var lastState: Monitor.Conversation = .idle
    private var nextIdleSurprise = Date().addingTimeInterval(360)
    private var queuedSurpriseUntil = Date.distantPast
    private var suggestedTaskIDs = Set<String>()
    private var suggestedTask: String?
    private var nextTaskVisit = Date().addingTimeInterval(36)
    private var typingTimer: Timer?

    /// Плавность: кадры экрана двигают взгляд, губы, походку и само окно.
    private lazy var clock: FrameClock = {
        let clock = FrameClock(view: living)
        clock.onFrame = { [weak self] dt in self?.frame(dt) ?? false }
        return clock
    }()
    /// Прогулки по экрану: куда идёт и как.
    private let roamer = PetRoamer()
    /// До какого времени стоит на месте. После запуска — немного осматривается.
    private var restUntil = Date().addingTimeInterval(.random(in: 20...40))
    /// Поход начинается со взгляда: сначала смотрит, куда пойдёт, потом идёт.
    private var pendingWalk: (to: CGPoint, plan: PetRoamer.Plan, speed: CGFloat, at: Date)?
    private var lastDrivenOrigin: NSPoint?
    private var drivenAt = Date.distantPast
    private var pressing = false
    private var dragging = false
    private var dragSample = PetDragSample()
    private var miniChatOpen = false
    private var pointerMonitors: [Any] = []
    private var nextVisibilityCheck = Date.distantPast
    private var menuOpen = false
    /// Экран спит или заблокирован — гулять некому смотреть.
    private var visibility = PetVisibility() {
        didSet {
            guard visibility.screenOff != oldValue.screenOff else { return }
            if visibility.screenOff { hidePet() } else { updateDisplayVisibility() }
        }
    }
    private var screenOff: Bool { visibility.screenOff }
    private var presentationID = UUID()
    private var roamPaused = false
    private var lastMouse = NSPoint.zero
    private var mouseMovedAt = Date()
    private var glance = CGPoint.zero
    private var nextGlance = Date()
    /// Служебная проверка прогулки: каждый кадр — сколько прошло времени и где окно.
    private var roamProbe: ((CGFloat, NSPoint) -> Void)?
    /// В проверке отдыхает секунду, а не полминуты: успевает пройти несколько раз.
    private var shortRests = false

    /// Размер комнаты для снимков и для режима с комнатой.
    private static let cardSize = NSSize(width: 250, height: 330)
    private var widthConstraint: NSLayoutConstraint?
    private var heightConstraint: NSLayoutConstraint?
    private var chatterTimer: Timer?
    /// Место над Норой: облачко с репликой и строка ответов под ним.
    private static let bubbleSpace: CGFloat = 78

    /// Комната за Норой. По умолчанию её нет — Нора стоит прямо на рабочем столе.
    static var showsRoom: Bool {
        get { UserDefaults.standard.bool(forKey: "nora_pet_room") }
        set { UserDefaults.standard.set(newValue, forKey: "nora_pet_room") }
    }

    static var scale: Double { PetScale.read() }

    static func setScale(_ value: Double) {
        guard value.isFinite else { return }
        let scale = PetScale.clamped(value)
        guard scale != Self.scale else { return }
        UserDefaults.standard.set(scale, forKey: PetScale.key)
        live?.resizeToOutfit()
        NotificationCenter.default.post(name: .noraPetScaleChanged, object: nil)
    }

    /// Говорить живые реплики вслух, а не только показывать в облачке.
    static var chatterAloud: Bool {
        get { UserDefaults.standard.bool(forKey: "nora_pet_chatter_aloud") }
        set { UserDefaults.standard.set(newValue, forKey: "nora_pet_chatter_aloud") }
    }

    /// Размер Норы: с комнатой — карточка, без неё — по форме картинки (в полный рост — высокая).
    private var currentCardSize: NSSize {
        PetScale.cardSize(scale: Self.scale, model3D: living.is3D, room: Self.showsRoom, aspect: living.imageAspect)
    }

    /// Подгоняет окно под образ и размер, не сдвигая Нору с места: держим низ и середину.
    private func resizeToOutfit() {
        guard let window else { return }
        living.showsRoom = Self.showsRoom && !living.is3D
        let card = currentCardSize
        widthConstraint?.constant = card.width
        heightConstraint?.constant = card.height
        let size = NSSize(width: max(card.width + 40, 300), height: card.height + Self.bubbleSpace + 18)
        let old = window.frame
        let frame = NSRect(x: old.midX - size.width / 2, y: old.minY, width: size.width, height: size.height)
        // Не прыгаем в угол: если окно вылезло за край — мягко сдвигаем внутрь экрана.
        // На Доке окно нарочно чуть ниже края экрана — там его не двигаем.
        window.setFrame(Monitor.shared.quietMode ? frame : Self.clamped(frame), display: true)
        window.contentView?.layoutSubtreeIfNeeded()
        updatePointerCapture()
    }

    /// Рамка окна, сдвинутая внутрь видимой части экрана, где она сейчас (или главного).
    static func clamped(_ frame: NSRect) -> NSRect {
        let screens = NSScreen.screens.map(\.visibleFrame)
        let screen = screens.first { $0.intersects(frame) } ?? NSScreen.main?.visibleFrame ?? frame
        var result = frame
        result.origin.x = min(max(frame.minX, screen.minX), screen.maxX - frame.width)
        result.origin.y = min(max(frame.minY, screen.minY), screen.maxY - frame.height)
        return result
    }

    /// Где человек оставил Нору: запоминаем после перетаскивания.
    static var savedOrigin: NSPoint? {
        get {
            guard let list = UserDefaults.standard.array(forKey: "nora_pet_origin") as? [Double], list.count == 2 else { return nil }
            return NSPoint(x: list[0], y: list[1])
        }
        set {
            if let newValue { UserDefaults.standard.set([newValue.x, newValue.y], forKey: "nora_pet_origin") }
            else { UserDefaults.standard.removeObject(forKey: "nora_pet_origin") }
        }
    }

    /// Гулять по экрану самой. По умолчанию — да; выключается в меню Норы.
    static var wanders: Bool {
        get { UserDefaults.standard.bool(forKey: "nora_pet_wander") }
        set { UserDefaults.standard.set(newValue, forKey: "nora_pet_wander") }
    }

    /// Переходить к окну, на которое человек переключился. По умолчанию — да.
    static var followsWindows: Bool {
        get { UserDefaults.standard.bool(forKey: "nora_pet_follow") }
        set { UserDefaults.standard.set(newValue, forKey: "nora_pet_follow") }
    }

    /// Двигается ли Нора вообще: гуляет сама или ходит за окнами.
    static var moves: Bool { wanders || followsWindows }

    /// Одна кнопка «Стоять на месте / Ходить» — из облачка, меню Норы и «Оформления»: выключает оба вида движения.
    static func setMoving(_ on: Bool) {
        wanders = on
        followsWindows = on
        live?.movingChanged()
        Monitor.shared.toast(on ? "Нора снова ходит по экрану" : "Нора стоит на месте")
    }

    /// Служебный запуск (снимки, проверки): не гуляет и не трогает сохранённое место Норы.
    private static let isServiceRun = ProcessInfo.processInfo.environment.keys.contains { $0.hasPrefix("NORA_") }
    private static let isRoamCheck = ProcessInfo.processInfo.environment["NORA_PET_ROAM_CHECK"] != nil

    // Демо и обычный запуск с переменными NORA_* соблюдают выбор приложений.
    private static let isPetCapture = isRoamCheck || ProcessInfo.processInfo.environment["NORA_PET_REPLY_SNAPSHOT"] != nil

    /// Проверка прогулок гуляет, остальные служебные запуски — нет.
    private static let roamAllowed = !isServiceRun || isRoamCheck

    init() {
        let size = NSSize(width: Self.cardSize.width + 50, height: Self.cardSize.height + Self.bubbleSpace + 18)
        let window = PetWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.borderless, .nonactivatingPanel],
                              backing: .buffered, defer: false)
        window.title = "Питомец Норы"
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.level = .floating
        window.isMovable = true
        // Нора живёт на рабочем столе сама по себе: не прячется, когда Нору сворачивают,
        // скрывают (⌘H) или переключаются в другое приложение, и не уезжает в Mission Control.
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        window.canHide = false
        window.hidesOnDeactivate = false
        window.isFloatingPanel = true
        window.becomesKeyOnlyIfNeeded = true
        restingFrame = window.frame
        super.init(window: window)

        buildContent()
        if !Self.isPetCapture { trackPointer() }
        showPet()
        if canShowRemark { sayInitial() }
        // Перетащили — запоминаем место: после ласки, смены образа или перезапуска Нора останется там.
        // Свои шаги не запоминаем на каждом кадре — только место, где остановилась.
        NotificationCenter.default.addObserver(forName: NSWindow.didMoveNotification, object: window, queue: .main) { [weak self] note in
            guard let self, let moved = note.object as? NSWindow, moved.isVisible else { return }
            if self.dragging {
                if self.living.is3D, let speed = self.dragSample.sample(at: moved.frame.origin,
                      time: CACurrentMediaTime(), height: self.living.bounds.height) {
                    self.living.solid.dragVelocity(speed)
                }
                // Координаты сохраняем один раз при отпускании, не при каждом движении.
                return
            }
            guard !Monitor.shared.quietMode,
                  !Self.isServiceRun, !self.roamer.isMoving, Date().timeIntervalSince(self.drivenAt) > 0.5 else { return }
            PetWindowController.savedOrigin = moved.frame.origin
        }
        // Экран уснул или заблокирован — стоит; проснулся — может гулять дальше.
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
            self?.visibility.displayAsleep = true
        }
        workspace.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.visibility.displayAsleep = false
        }
        let distributed = DistributedNotificationCenter.default()
        distributed.addObserver(forName: Notification.Name("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in
            self?.visibility.sessionLocked = true
        }
        distributed.addObserver(forName: Notification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in
            self?.visibility.sessionLocked = false
        }
        workspace.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.updateDisplayVisibility()
        }
        // Переключились на другую программу — Нора идёт к её окну.
        workspace.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            guard let self, let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            if self.allows(app) { self.updateDisplayVisibility() }
            else { self.hidePet() }
            if app.processIdentifier != ProcessInfo.processInfo.processIdentifier {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                    self?.follow(app.processIdentifier)
                }
            }
        }
        // Открыто меню — стоит, чтобы пункты не уезжали из-под мыши.
        NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main) { [weak self] _ in
            self?.menuOpen = true
        }
        NotificationCenter.default.addObserver(forName: NSMenu.didEndTrackingNotification, object: nil, queue: .main) { [weak self] _ in
            self?.menuOpen = false
        }
        // Настроение ответа — подходящая анимация.
        // Реакции на события: сообщение, возвращение к Mac, поздний вечер. В тишине и фокусе — молча.
        NotificationCenter.default.addObserver(forName: .noraPetReaction, object: nil, queue: .main) { [weak self] note in
            guard let self, let raw = note.object as? String, let reaction = PetReaction(rawValue: raw),
                  !FocusMode.isOn, self.window?.isVisible == true else { return }
            let color = NSColor(srgbRed: 1, green: 0.38, blue: 0.55, alpha: 1)
            self.living.emit(reaction.symbol, color: color)
            if reaction == .lateNight {
                self.living.setExpression(.sleepy)
            } else {
                self.happyUntil = Date().addingTimeInterval(2)
                self.living.setExpression(.happy)
            }
            guard !Monitor.shared.quietMode else { return }
            self.say(reaction.lines.randomElement() ?? "", seconds: 5)
        }
        // «Фокус»: Нора прячется, а когда фокус закончился — возвращается.
        NotificationCenter.default.addObserver(forName: .noraFocusChanged, object: nil, queue: .main) { [weak self] _ in
            if FocusMode.isOn { self?.hidePet() } else { self?.showPet() }
        }
        NotificationCenter.default.addObserver(forName: .noraHeart, object: nil, queue: .main) { [weak self] _ in
            self?.receiveHeart()
        }
        NotificationCenter.default.addObserver(forName: .noraMood, object: nil, queue: .main) { [weak self] note in
            guard let raw = note.object as? String, let mood = Mood(rawValue: raw) else { return }
            self?.living.react(mood)
        }
        NotificationCenter.default.addObserver(forName: .noraTodoCompleted, object: nil, queue: .main) { [weak self] _ in
            guard let self, self.window?.isVisible == true, !Monitor.shared.quietMode else { return }
            self.happyUntil = Date().addingTimeInterval(2)
            self.living.play("Happy_Jump")
            if Double.random(in: 0..<1) < 0.1 { self.queuedSurpriseUntil = Date().addingTimeInterval(12) }
        }
        // «Не беспокоить» — садится на Док; снова можно — возвращается на своё место.
        NotificationCenter.default.addObserver(forName: .noraQuietChanged, object: nil, queue: .main) { [weak self] _ in
            self?.applyQuiet(animated: true)
        }
        if Monitor.shared.quietMode { DispatchQueue.main.async { [weak self] in self?.applyQuiet(animated: false) } }
        living.startLife()
        startTimers()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    deinit { pointerMonitors.forEach(NSEvent.removeMonitor) }

    private func trackPointer() {
        let events: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseUp, .rightMouseUp]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: events, handler: { [weak self] _ in
            self?.updatePointerCapture()
        }) { pointerMonitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: events, handler: { [weak self] event in
            self?.updatePointerCapture()
            return event
        }) { pointerMonitors.append(local) }
    }

    private func updatePointerCapture() {
        guard !Self.isPetCapture, let window, window.isVisible else { return }
        if pressing || replyBar.typing || menuOpen { return }
        let mouse = window.convertPoint(fromScreen: NSEvent.mouseLocation)
        // Окно шире мини-аватара ради ответов. Поля вокруг фигуры пропускают мышь.
        let small = min(living.bounds.width, living.bounds.height) < 44
        let inHandle = small && PetScale.grabRect(in: living.bounds).contains(living.convert(mouse, from: nil))
        var accepts = living.is3D
            ? living.solid.isReady && (inHandle || living.solid.containsBody(living.solid.convert(mouse, from: nil)))
            : inHandle || living.flat.bounds.contains(living.flat.convert(mouse, from: nil))
        if !accepts, !replyBar.isHidden {
            accepts = replyBar.hitTest(replyBar.superview?.convert(mouse, from: nil) ?? mouse) != nil
        }
        if !accepts, !bubble.isHidden {
            accepts = bubble.bounds.contains(bubble.convert(mouse, from: nil))
        }
        if window.ignoresMouseEvents == accepts { window.ignoresMouseEvents = !accepts }
    }

    private func buildContent() {
        let host = PetWindowContent()
        host.stage = living
        host.translatesAutoresizingMaskIntoConstraints = false
        living.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(living)
        host.addSubview(bubble)
        bubble.isHidden = true
        host.addSubview(replyBar)
        replyBar.isHidden = true
        let width = living.widthAnchor.constraint(equalToConstant: Self.cardSize.width)
        let height = living.heightAnchor.constraint(equalToConstant: Self.cardSize.height)
        widthConstraint = width
        heightConstraint = height
        NSLayoutConstraint.activate([
            width,
            height,
            living.centerXAnchor.constraint(equalTo: host.centerXAnchor),
            living.bottomAnchor.constraint(equalTo: host.bottomAnchor, constant: -18),
            bubble.centerXAnchor.constraint(equalTo: host.centerXAnchor),
            bubble.topAnchor.constraint(equalTo: host.topAnchor, constant: 2),
            replyBar.centerXAnchor.constraint(equalTo: host.centerXAnchor),
            replyBar.topAnchor.constraint(equalTo: bubble.bottomAnchor, constant: 3),
            replyBar.widthAnchor.constraint(equalToConstant: Self.cardSize.width + 46),
        ])
        replyBar.onReply = { [weak self] text in self?.answerRemark(text) }
        replyBar.onTypingChanged = { [weak self] typing in self?.typingChanged(typing) }
        window?.contentView = host
        window?.acceptsMouseMovedEvents = true
        living.solid.onHitRegionChanged = { [weak self] in self?.updatePointerCapture() }
        living.solid.onReadyChanged = { [weak self] ready in
            guard let self, self.living.is3D else { return }
            if !ready { self.clearRemark() }
            self.updatePointerCapture()
        }

        living.onClick = { [weak self] in
            self?.openChat()
        }
        living.onPat = { [weak self] in self?.pat() }
        living.onSurprise = { [weak self] in self?.playHoldSurprise() }
        living.menuProvider = { [weak self] in self?.makeMenu() }
        living.onPress = { [weak self] in self?.pressBegan() }
        living.onDragBegan = { [weak self] in
            guard let self, let window = self.window else { return }
            self.dragSample.begin(at: window.frame.origin, time: CACurrentMediaTime())
            self.dragging = true
            self.living.setDragged(true)
        }
        person.onPlay = { [weak self] in
            guard let self, self.accessory.selectedKey == PersonProfile.outfitKey else { return }
            self.didRenderOutfit(PersonProfile.outfitKey)
        }
        applyAvatar()
        living.applyTimeOfDay(hour: Calendar.current.component(.hour, from: Date()))
    }

    private var renderedOutfitKey = ""
    private var outfitRequest = UUID()

    private func didRenderOutfit(_ key: String) {
        renderedOutfitKey = key
        resizeToOutfit()
        if Self.live === self { Self.syncAffectionVisibility() }
    }

    /// Ставит выбранный образ.
    func applyAvatar() {
        let key = accessory.selectedKey
        let request = UUID()
        outfitRequest = request
        if renderedOutfitKey != key {
            renderedOutfitKey = ""
            hidePet()
        }
        guard !key.isEmpty else {
            person.stop()
            hidePet()
            return
        }
        // Живой человек из папки с видео: кусочки меняет режиссёр.
        if key == PersonProfile.outfitKey, CustomOutfit.find(key) != nil {
            living.hide3D()
            person.start(on: living.flat)
            resizeToOutfit()
            return
        }
        person.stop()
        // Мишка и кот: живая 3D-модель. Окно подстраивается под неё сразу,
        // а модель догружается в прозрачном веб-виде уже на экране.
        if Pet3D.is3D(key) {
            living.use3D(key)
            didRenderOutfit(key)
            return
        }
        living.hide3D()
        // Образ из видео: кадры читаем в фоне и запускаем их проигрывание.
        if let video = CustomOutfit.find(key), video.isVideo {
            if renderedOutfitKey != key, let poster = NSImage(contentsOf: video.displayURL) {
                living.setOutfit(key, image: poster)
                didRenderOutfit(key)
            }
            // Не крутим видео: из его кадров собирается живой аватар — поза в покое,
            // речь настоящими кадрами по раскрытию рта, моргание.
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let frames = VideoAvatarMaker.frames(of: video)
                let folder = CustomOutfit.folder.appendingPathComponent(video.key, isDirectory: true)
                let library: FrameLibrary
                if video.generatedSceneFrames == true {
                    let fps = min(24, max(1, video.fps ?? 1))
                    library = FrameLibrary(rest: Array(frames.prefix(1)), talk: [], blink: nil, idle: frames, sceneFPS: fps)
                } else {
                    library = FrameLibrary.make(frames: frames, metrics: FrameMetrics.load(folder: folder, frames: frames),
                                                idle: VideoAvatarMaker.idleFrames(of: video),
                                                preferredReferenceIndex: frames.count == video.frameCount
                                                    ? video.preferredReferenceIndex : nil)
                }
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.outfitRequest == request,
                          self.accessory.selectedKey == key, !library.isEmpty else { return }
                    self.living.setFrameLibrary(library)
                    self.didRenderOutfit(key)
                }
            }
            return
        }
        guard let option = accessory.options.first(where: { $0.key == key }),
              let image = option.rawImage else { hidePet(); return }
        living.setOutfit(option.key, image: image)
        didRenderOutfit(key)
        // Свой образ без вырезанной фигуры (добавлен раньше) — вырезаем один раз в фоне.
        if let custom = CustomOutfit.find(key), !custom.isVideo, custom.cutout == nil || custom.faceChecked != true,
           !cuttingOut.contains(key) {
            cuttingOut.insert(key)
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let done = CustomOutfit.prepareCutout(custom) != nil
                DispatchQueue.main.async { [weak self] in
                    if done, let self, self.accessory.selectedKey == key { self.applyAvatar() }
                }
            }
        }
    }

    private var cuttingOut: Set<String> = []
    private let person = PersonAvatarDirector()

    private func sayInitial() {
        remark(Monitor.companionLine(for: Monitor.shared.petMoodNow), seconds: 8)
    }

    /// Нора говорит сама, вне разговора: под облачком — ответы, чтобы ей можно было ответить.
    private func remark(_ line: String, seconds: TimeInterval = 20) {
        guard canShowRemark, !replyBar.typing else { return }
        Monitor.shared.noteRemark(line)
        say(line, seconds: seconds, replyable: true)
    }

    /// Человек ответил на реплику: его слова — в облачко, ответ — Норе.
    private func answerRemark(_ text: String) {
        replyBar.isHidden = true
        say(text, seconds: 4, style: .user)
        Monitor.shared.replyToRemark(text)
    }

    /// Пишут ответ: окно принимает клавиатуру, облачко не исчезает. Закончили — всё как было.
    private func typingChanged(_ typing: Bool) {
        guard let window = window as? PetWindow else { return }
        window.acceptsTyping = typing
        if typing {
            bubbleTimer?.invalidate()
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
        } else {
            window.resignKey()
            scheduleBubbleHide(after: 6)
        }
    }

    private func startTimers() {
        scheduleChatter()

        let life = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(life, forMode: .common)
        lifeTimer = life
    }

    /// Живая болтовня: раз в одну-две минуты Нора сама что-нибудь говорит.
    private func scheduleChatter() {
        chatterTimer?.invalidate()
        // Раз в 3–5 минут: чаще — надоедает и быстрее идёт по кругу.
        let timer = Timer(timeInterval: Double.random(in: 180...320), repeats: false) { [weak self] _ in
            self?.chatter()
            self?.scheduleChatter()
        }
        RunLoop.main.add(timer, forMode: .common)
        chatterTimer = timer
    }

    /// Сесть на Док (низ экрана, над Доком — чуть заходя на него) или вернуться туда, где оставили.
    private func applyQuiet(animated: Bool) {
        guard let window else { return }
        // Прогулку — прервать: дальше окно ведёт эта анимация.
        pendingWalk = nil
        roamer.sync(to: window.frame.origin)
        let quiet = Monitor.shared.quietMode
        living.setSitting(quiet)
        var target: NSRect
        if quiet {
            let screen = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? window.frame
            let full = window.screen?.frame ?? screen
            // Док снизу — садимся на его верхний край; Док сбоку или скрыт — на низ экрана.
            let dockBottom = screen.minY > full.minY + 4
            target = window.frame
            target.origin.y = dockBottom ? screen.minY - 26 : full.minY + 4
            target.origin.x = min(max(window.frame.minX, screen.minX), screen.maxX - window.frame.width)
            say("Хорошо, посижу тихонько ♥", seconds: 3)
        } else {
            guard let origin = Self.savedOrigin else { showPet(); return }
            target = Self.clamped(NSRect(origin: origin, size: window.frame.size))
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0.8 : 0
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.3, 1.0, 0.4, 1)
            window.animator().setFrame(target, display: true)
        }
    }

    /// «Поговорить» из «Аватара»: сказать что-нибудь сейчас, не дожидаясь своей очереди.
    func talkNow() {
        let monitor = Monitor.shared
        guard window?.isVisible == true else { showPet(); return }
        let line = monitor.liveLine() ?? Monitor.companionLine(for: monitor.petMoodNow)
        showWithVoice(line, aloud: Self.chatterAloud && !monitor.isSpeaking) { [weak self] in self?.remark(line, seconds: 10) }
    }

    /// Облачко вместе с голосом: голос нейросети готовится пару секунд — облачко ждёт, пока звук пойдёт.
    /// Голос не начался за 6 секунд (сбой, тишина) — облачко всё равно появляется.
    private func showWithVoice(_ line: String, aloud: Bool, show: @escaping () -> Void) {
        guard canShowRemark else { return }
        guard aloud else { show(); return }
        // Даже если окно уже вернулось, запоздалый старт аудио не должен вернуть прежний текст.
        let presentation = presentationID
        var shown = false
        let once = { [weak self] in
            guard !shown, let self, self.presentationID == presentation, self.canShowRemark else { return }
            shown = true
            show()
        }
        Monitor.shared.speak(line, onStart: once)
        DispatchQueue.main.asyncAfter(deadline: .now() + 6, execute: once)
    }

    /// «Позвать»: Нора подходит к курсору.
    func summon() {
        guard let window else { return }
        if !window.isVisible { showPet() }
        guard window.isVisible, !miniChatOpen else { return }
        pendingWalk = nil
        let mouse = NSEvent.mouseLocation
        let target = Self.clamped(NSRect(x: mouse.x - window.frame.width / 2, y: mouse.y - window.frame.height * 0.35,
                                         width: window.frame.width, height: window.frame.height))
        roamer.sync(to: target.origin)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.7
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.3, 1.0, 0.4, 1)
            window.animator().setFrame(target, display: true)
        }
        say("Я здесь ♥", seconds: 3)
    }

    private func chatter() {
        let monitor = Monitor.shared
        // «Не беспокоить» — ничего не говорит и не предлагает сама.
        guard !monitor.quietMode else { return }
        // Не перебиваем: пока Нора говорит, слушает по кнопке или работает над просьбой.
        guard window?.isVisible == true, !monitor.isSpeaking, !monitor.agentRunning,
              !(monitor.isListening && !monitor.wakeMode) else { return }
        let sleeping = monitor.petMoodNow == .sleeping
        // Всё уже сказано сегодня — промолчит, а не будет повторяться.
        guard let line = sleeping ? Monitor.companionLine(for: .sleeping) : monitor.liveLine() else { return }
        if sleeping {
            say(line, seconds: 8)
        } else {
            showWithVoice(line, aloud: Self.chatterAloud && !monitor.isSpeaking) { [weak self] in self?.remark(line) }
        }
    }

    nonisolated static func usesSleepingPose(night: Bool, interacting: Bool, secondsSincePointerMove: TimeInterval) -> Bool {
        night && !interacting && secondsSincePointerMove >= 8
    }

    /// 10 раз в секунду: куда смотрит, что с губами, не пора ли спать.
    private func tick() {
        if Date() >= nextVisibilityCheck {
            nextVisibilityCheck = Date().addingTimeInterval(0.65)
            updateDisplayVisibility()
        }
        guard let window, window.isVisible else { return }
        updatePointerCapture()
        ticks += 1
        let monitor = Monitor.shared

        // Взгляд, губы и кивки — здесь только цели: кадры экрана доводят до них плавно, пружинами.
        let mouse = NSEvent.mouseLocation
        let now = Date()
        if mouse != lastMouse {
            lastMouse = mouse
            mouseMovedAt = now
        }
        living.gazeTarget = gazeTarget(mouse: mouse, frame: window.frame)
        living.mouthTarget = monitor.isSpeaking ? monitor.speechLevel : 0

        // Разговор: поза, волны «слушаю», «…» «думаю», кивки в такт речи.
        let state = monitor.conversation
        let mood = monitor.petMoodNow
        living.companionMood = mood
        living.setMusicPlaying(state == .idle && monitor.isPlaying && monitor.nowPlayingSource != nil
                               && monitor.externalSource == nil && !monitor.quietMode && !miniChatOpen)
        living.setConversation(state)
        person.conversation(state)
        living.levelTarget = state == .speaking ? living.mouthTarget : CGFloat(monitor.inputLevel) * 2

        // Ваши слова — светлым, пока Нора слушает.
        if state == .listening, !monitor.heardText.isEmpty, monitor.heardText != lastHeard {
            lastHeard = monitor.heardText
            say(monitor.heardText, seconds: 4, style: .user)
        }
        // Ответ Норы — розовым, печатается по словам вместе с речью.
        if monitor.isSpeaking, monitor.spokenAnswer != lastAnswer, !monitor.spokenAnswer.isEmpty {
            lastAnswer = monitor.spokenAnswer
            let text = monitor.spokenAnswer
            let duration = monitor.speechDuration ?? Double(text.count) * 0.065
            // Нора спросила — под ответом тоже есть «Да», «Нет» и «Ответить…».
            say(text, seconds: text.contains("?") ? max(duration + 4, 16) : duration + 4,
                typing: max(0.6, duration * 0.92), replyable: text.contains("?"))
            // Не поняла — склоняет голову и «?».
            if text.hasPrefix("Не поняла") || text.hasPrefix("Не расслышала") {
                living.emit("?", color: NSColor(calibratedWhite: 1, alpha: 0.95), count: 1)
            }
        }
        if state == .idle, lastState == .speaking { happyUntil = Date().addingTimeInterval(0.9) }
        lastState = state

        // Движение курсора будит питомца даже ночью. Без этого 3D-клип сна обнуляет взгляд.
        let sleepy = Self.usesSleepingPose(night: mood == .sleeping,
                                          interacting: monitor.isSpeaking || state != .idle || pressing,
                                          secondsSincePointerMove: now.timeIntervalSince(mouseMovedAt))
        if now < happyUntil {
            living.setExpression(.happy)
        } else {
            living.setExpression(sleepy ? .sleepy : .normal)
        }
        if sleepy, ticks % 45 == 0 { living.emit("z", color: NSColor(calibratedWhite: 1, alpha: 0.9), count: 2) }

        // Раз в минуту — свет в комнате по времени суток.
        if ticks % 600 == 1 {
            let hour = Calendar.current.component(.hour, from: Date())
            if hour != lastHour {
                lastHour = hour
                living.applyTimeOfDay(hour: hour)
            }
        }

        // Кнопку отпустили (после перетаскивания окно само не говорит, когда закончили).
        if pressing, NSEvent.pressedMouseButtons & 1 == 0 { pressEnded() }
        if state == .idle, !sleepy, !monitor.quietMode, !monitor.isPlaying,
           !miniChatOpen, !roamer.isMoving, !pressing, !menuOpen, bubble.isHidden {
            let now = Date()
            if now < queuedSurpriseUntil {
                queuedSurpriseUntil = .distantPast
                playHoldSurprise()
            } else if now >= nextIdleSurprise {
                nextIdleSurprise = now.addingTimeInterval(.random(in: 240...480))
                if Double.random(in: 0..<1) < 0.16 { playHoldSurprise() }
            }
        }
        roam()
        if !clock.running, roamer.isMoving || pendingWalk != nil || living.needsFrames { clock.start() }
    }

    // MARK: Плавность и прогулки

    /// Кадр экрана: шаг прогулки (двигаем окно) и шаг жизни аватара. false — всё замерло.
    private func frame(_ dt: CGFloat) -> Bool {
        guard !miniChatOpen, let window, window.isVisible else { return false }
        if roamer.isMoving {
            // Окно сдвинули не мы (перетащили, сменился размер) — идём оттуда, где оно сейчас.
            if let last = lastDrivenOrigin, hypot(window.frame.minX - last.x, window.frame.minY - last.y) > 2 {
                roamer.sync(to: window.frame.origin)
            }
            let arrived = roamer.step(dt)
            drivenAt = Date()
            window.setFrameOrigin(roamer.position)
            lastDrivenOrigin = window.frame.origin
            roamProbe?(dt, window.frame.origin)
            if arrived || !roamer.isMoving { stopped(arrived: arrived) }
        }
        living.setWalk(velocity: roamer.velocity, maxSpeed: roamer.maxSpeed)
        clock.preferredRate = roamer.isMoving ? 120 : 60
        let alive = living.stepLife(dt, time: CACurrentMediaTime())
        return alive || roamer.isMoving || pendingWalk != nil
    }

    /// Куда смотреть: перед походом — туда, куда пойдёт; на ходу — вперёд; иначе — на курсор,
    /// а если курсор давно стоит — оглядывается сама.
    private func gazeTarget(mouse: NSPoint, frame: NSRect) -> CGPoint {
        func toward(_ dx: CGFloat, _ dy: CGFloat) -> CGPoint {
            let length = max(1, hypot(dx, dy))
            return CGPoint(x: dx / length, y: -dy / length * 0.5)
        }
        if let walk = pendingWalk { return toward(walk.to.x - frame.minX, walk.to.y - frame.minY) }
        if roamer.isMoving, roamer.speed > 5 {
            return CGPoint(x: roamer.velocity.dx / max(1, roamer.maxSpeed),
                           y: -roamer.velocity.dy / max(1, roamer.maxSpeed) * 0.5)
        }
        let center = NSPoint(x: frame.midX, y: frame.midY)
        if living.is3D, let window {
            let canvas = window.convertToScreen(living.solid.convert(living.solid.bounds, to: nil))
            if !canvas.isEmpty {
                let distance = max(110, min(canvas.width, canvas.height) * 0.58)
                let eyeLine = canvas.midY + canvas.height * 0.17
                return CGPoint(x: ((mouse.x - canvas.midX) / distance).clamped(to: -1...1),
                               y: ((eyeLine - mouse.y) / distance).clamped(to: -1...1))
            }
        }
        if Date().timeIntervalSince(mouseMovedAt) < 4 {
            return CGPoint(x: ((mouse.x - center.x) / 600).clamped(to: -1...1),
                           y: ((center.y - mouse.y) / 600).clamped(to: -1...1))
        }
        if Date() >= nextGlance {
            nextGlance = Date().addingTimeInterval(.random(in: 2.5...6))
            glance = Double.random(in: 0..<1) < 0.4 ? .zero
                : CGPoint(x: .random(in: -0.7...0.7), y: .random(in: -0.3...0.3))
        }
        return glance
    }

    /// Решает, гулять ли и куда (10 раз в секунду). Сами шаги — на кадрах экрана.
    private func roam() {
        guard let window else { return }
        let now = Date()
        guard canMove(window) else {
            if shortRests, !roamPaused { print("прогулка: стоп — \(roamBlockers(window))") }
            if pendingWalk != nil || roamer.target != nil { suggestedTask = nil }
            pendingWalk = nil
            if roamer.target != nil { roamer.brake() }
            roamPaused = true
            return
        }
        if roamPaused {
            // Помешали — постоит ещё немного и пойдёт дальше.
            roamPaused = false
            restUntil = max(restUntil, now.addingTimeInterval(.random(in: 5...12)))
        }
        if let walk = pendingWalk, now >= walk.at {
            pendingWalk = nil
            if shortRests {
                print(String(format: "прогулка: пошла (%@) на %.0f точек", walk.plan.rawValue,
                             hypot(walk.to.x - window.frame.minX, walk.to.y - window.frame.minY)))
            }
            roamer.begin(from: window.frame.origin, to: walk.to, plan: walk.plan, speed: walk.speed)
            lastDrivenOrigin = window.frame.origin
            return
        }
        guard Self.wanders || Self.isRoamCheck, pendingWalk == nil, !roamer.isMoving, now >= restUntil,
              let visible = (window.screen ?? NSScreen.main)?.visibleFrame else { return }
        let task = !shortRests && now >= nextTaskVisit ? nextAvailableTask() : nil
        let plan: PetRoamer.Plan = task == nil ? (shortRests ? PetRoamer.randomPlan() : .edge) : .task
        suggestedTask = task?.id
        if task != nil { nextTaskVisit = now.addingTimeInterval(240) }
        let target = PetRoamer.destination(plan: plan, visible: visible, size: window.frame.size,
                                           current: window.frame.origin, mouse: NSEvent.mouseLocation)
        let distance = hypot(target.x - window.frame.minX, target.y - window.frame.minY)
        guard distance > 24 else {
            if task != nil { showSuggestedTask() }
            restUntil = now.addingTimeInterval(.random(in: 6...14))
            return
        }
        // Далеко — идёт побыстрее, близко — прогулочным шагом.
        let speed = CGFloat.random(in: 80...120) * (distance > 700 ? 1.35 : 1)
        // Сначала смотрит, куда пойдёт, через полсекунды — идёт.
        pendingWalk = (target, plan, speed, now.addingTimeInterval(0.45))
    }

    /// Двигаться можно: никто её не держит и не говорит с ней, меню закрыты, курсор не на ней.
    /// Гулять самой — ещё и «Гулять по экрану»; идти к окну — «Ходить за окнами».
    private func canMove(_ window: NSWindow) -> Bool {
        let monitor = Monitor.shared
        guard Self.roamAllowed, window.isVisible, !screenOff,
              !monitor.quietMode, !pressing, !menuOpen, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              monitor.conversation == .idle, !monitor.isPlaying, replyBar.isHidden, !replyBar.typing,
              // Энергосбережение — бережёт батарею; программа во весь экран (фильм, игра) — не мешает.
              !ProcessInfo.processInfo.isLowPowerModeEnabled,
              !NSApp.currentSystemPresentationOptions.contains(.fullScreen) else { return false }
        // Курсор на Норе — стоит, чтобы по ней было легко попасть. В служебной проверке курсор — чужой, не считаем.
        guard !shortRests else { return true }
        let body = window.convertToScreen(living.convert(living.bounds, to: nil))
        return !body.insetBy(dx: -14, dy: -14).contains(NSEvent.mouseLocation)
    }

    /// Что мешает гулять — для служебной проверки.
    private func roamBlockers(_ window: NSWindow) -> String {
        let monitor = Monitor.shared
        let body = window.convertToScreen(living.convert(living.bounds, to: nil))
        let checks: [(String, Bool)] = [
            ("выключено", !Self.wanders), ("не видно", !window.isVisible), ("экран выключен", screenOff),
            ("тихо", monitor.quietMode), ("держат", pressing), ("меню", menuOpen),
            ("меньше движения", NSWorkspace.shared.accessibilityDisplayShouldReduceMotion),
            ("разговор", monitor.conversation != .idle), ("ответы", !replyBar.isHidden),
            ("энергосбережение", ProcessInfo.processInfo.isLowPowerModeEnabled),
            ("во весь экран", NSApp.currentSystemPresentationOptions.contains(.fullScreen)),
            ("курсор на ней", body.insetBy(dx: -14, dy: -14).contains(NSEvent.mouseLocation)),
        ]
        return checks.filter(\.1).map(\.0).joined(separator: ", ")
    }

    /// Остановилась. Дошла сама — запоминает место, чуть приседает и отдыхает.
    private func stopped(arrived: Bool) {
        if shortRests { print("прогулка: \(arrived ? "дошла" : "остановилась")") }
        if !Self.isServiceRun, let window { Self.savedOrigin = window.frame.origin }
        guard arrived else { return }
        living.settle()
        let plan = roamer.plan
        restUntil = Date().addingTimeInterval(shortRests ? .random(in: 0.5...1.2)
                                              : (plan == .visit || plan == .follow ? .random(in: 14...30) : .random(in: 8...26)))
        if plan == .task { showSuggestedTask() }
        if plan == .visit, Double.random(in: 0..<1) < 0.4 {
            living.emit("♥", color: NSColor(srgbRed: 1, green: 0.45, blue: 0.62, alpha: 1), count: 1)
        }
    }

    private func nextAvailableTask() -> Monitor.TodoItem? {
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: Date())) ?? Date()
        return Monitor.shared.todos.filter { item in
            !item.done && !suggestedTaskIDs.contains(item.id) && item.due.map { $0 < tomorrow } == true
        }.min { ($0.due ?? .distantFuture) < ($1.due ?? .distantFuture) }
    }

    private func showSuggestedTask() {
        defer { suggestedTask = nil }
        guard let id = suggestedTask, Monitor.shared.conversation == .idle, !Monitor.shared.quietMode,
              !FocusMode.isOn, bubble.isHidden,
              let item = Monitor.shared.todos.first(where: { $0.id == id && !$0.done }) else { return }
        suggestedTaskIDs.insert(id)
        let today = item.due.map { Calendar.current.isDateInToday($0) } ?? false
        say("\(today ? "На сегодня" : "Просрочено") · \(item.text)", seconds: 7)
    }

    /// Идёт по экрану прямо сейчас: тяжёлую перерисовку главного окна в это время откладываем.
    var isWalking: Bool { roamer.isMoving }

    /// Служебно: сразу идти гулять, считать кадры и рывки, через seconds — напечатать итог.
    func runRoamCheck(seconds: TimeInterval) {
        // Окна других программ находятся: рамка переднего окна каждой видимой программы.
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            if let frame = frontWindow(of: app.processIdentifier) {
                print("прогулка: окно «\(app.localizedName ?? "?")» — \(Int(frame.minX)),\(Int(frame.minY)) \(Int(frame.width))×\(Int(frame.height))")
            }
        }
        // Приветствие с кнопками ответа держало бы её на месте — в проверке его убираем.
        bubbleTimer?.invalidate()
        bubble.isHidden = true
        replyBar.isHidden = true
        restUntil = Date()
        shortRests = true
        // Первые секунды после запуска приложение ещё загружается — их не считаем.
        let measureFrom = Date().addingTimeInterval(4)
        var frames = 0, time: CGFloat = 0, longest: CGFloat = 0, biggest: CGFloat = 0, jerk: CGFloat = 0
        var hitches = 0, walks = 0
        var last: NSPoint?, lastStep: CGFloat = 0
        // Служебно: NORA_PET_ROAM_SHOTS=<папка> — три снимка на полном ходу (наклон и шаги — на модели слоёв).
        let shotsFolder = ProcessInfo.processInfo.environment["NORA_PET_ROAM_SHOTS"]
        var shots = 0, lastShot = Date.distantPast
        roamProbe = { [weak self] dt, origin in
            if let folder = shotsFolder, shots < 3, let self, self.roamer.speed > 70,
               Date().timeIntervalSince(lastShot) > 0.17,
               let view = self.window?.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?
                    .write(to: URL(fileURLWithPath: folder + "/walk-\(shots).png"))
                print(String(format: "прогулка: снимок %d — скорость %.0f т/с", shots, self.roamer.speed))
                shots += 1
                lastShot = Date()
            }
            guard Date() >= measureFrom else { return }
            if last == nil || dt > 0.25 { walks += 0 }
            if dt > 0.025 { hitches += 1 }
            frames += 1
            time += dt
            longest = max(longest, dt)
            if let last {
                let step = hypot(origin.x - last.x, origin.y - last.y)
                biggest = max(biggest, step)
                // Рывок — резкая разница между соседними шагами (нормировано на время кадра).
                if dt > 0 { jerk = max(jerk, abs(step - lastStep) / dt) }
                lastStep = step
            }
            last = origin
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            let fps = time > 0 ? CGFloat(frames) / time : 0
            _ = walks
            print(String(format: "прогулка вживую: %d кадров, %.0f кадров в секунду, самый долгий кадр %.1f мс, "
                         + "кадров дольше 25 мс: %d, шаг до %.2f точки, смена шага до %.0f т/с",
                         frames, fps, longest * 1000, hitches, biggest, jerk))
            print("прогулка вживую: идёт сейчас — \(self?.roamer.isMoving == true ? "да" : "нет"), план — \(self?.roamer.plan.rawValue ?? "-")")
            if frames == 0, let self, let window = self.window {
                let monitor = Monitor.shared
                print("прогулка вживую: мешает — гулять \(Self.wanders), видно \(window.isVisible), "
                      + "экран выключен \(self.screenOff), тихо \(monitor.quietMode), "
                      + "меньше движения \(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion), "
                      + "разговор \(monitor.conversation), ответы \(!self.replyBar.isHidden), меню \(self.menuOpen)")
            }
            NSApp.terminate(nil)
        }
    }

    /// Идёт к окну программы, на которую переключились: встаёт у его нижнего правого угла.
    private func follow(_ pid: pid_t) {
        guard Self.followsWindows, let window, canMove(window), let target = frontWindow(of: pid) else { return }
        let screen = NSScreen.screens.first { $0.frame.intersects(target) } ?? window.screen ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return }
        let size = window.frame.size
        // Ноги — на нижнем крае окна, сама — у правого края; окно целиком на экране.
        var origin = CGPoint(x: target.maxX - size.width * 0.75, y: target.minY - 18)
        origin.x = min(max(origin.x, visible.minX + 8), visible.maxX - size.width - 8)
        origin.y = min(max(origin.y, visible.minY), visible.maxY - size.height)
        // Окно в середине экрана — Нора ждёт у ближнего края, а не посреди работы.
        origin = PetRoamer.edge(origin, visible: visible, size: size)
        guard hypot(origin.x - window.frame.minX, origin.y - window.frame.minY) > 30 else { return }
        pendingWalk = (origin, .follow, 170, Date().addingTimeInterval(0.25))
        if !clock.running { clock.start() }
    }

    /// Рамка переднего окна программы на экране (координаты Cocoa, начало снизу). Без разрешений:
    /// система отдаёт рамки окон всем, а их содержимое и названия не нужны.
    private func frontWindow(of pid: pid_t) -> CGRect? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]],
              let mainHeight = NSScreen.screens.first?.frame.height else { return nil }
        for info in list {
            guard (info[kCGWindowOwnerPID as String] as? pid_t) == pid,
                  (info[kCGWindowLayer as String] as? Int) == 0,
                  let raw = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: raw),
                  bounds.width > 200, bounds.height > 150 else { continue }
            // Список идёт спереди назад: первое подходящее окно — переднее.
            return CGRect(x: bounds.minX, y: mainHeight - bounds.maxY, width: bounds.width, height: bounds.height)
        }
        return nil
    }

    @objc private func toggleFollow() {
        Self.followsWindows.toggle()
        Monitor.shared.toast(Self.followsWindows ? "Нора ходит за окнами" : "Нора больше не ходит за окнами")
    }

    /// Нажали на Нору: стоит на месте, пока её держат или тащат.
    private func pressBegan() {
        pressing = true
        living.setHeld(true)
        pendingWalk = nil
        if roamer.isMoving, let window { roamer.sync(to: window.frame.origin) }
    }

    /// Кнопку отпустили. Перенесли в новое место — постоит там подольше: место выбрал человек.
    private func pressEnded() {
        pressing = false
        living.setHeld(false)
        guard dragging else {
            restUntil = max(restUntil, Date().addingTimeInterval(6))
            return
        }
        dragging = false
        living.setDragged(false)
        if let window {
            roamer.sync(to: window.frame.origin)
            if !Self.isServiceRun { Self.savedOrigin = window.frame.origin }
        }
        restUntil = Date().addingTimeInterval(.random(in: 120...240))
    }

    /// Погладили: радуется, краснеет, сердечки и ласка +8.
    /// Сердечко от человека: сердечки над Норой, радость и тёплая реплика в ответ.
    @objc private func receiveHeart() {
        replyBar.isHidden = true
        Monitor.shared.petIt()
        happyUntil = Date().addingTimeInterval(2.4)
        living.setExpression(.happy)
        let pink = NSColor(srgbRed: 1, green: 0.38, blue: 0.55, alpha: 1)
        for delay in [0, 0.25, 0.5] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.living.emit("♥", color: pink) }
        }
        say(Self.heartLines.randomElement() ?? "♥", seconds: 4)
    }

    static let heartLines = ["И тебе сердечко! ♥", "Ой, приятно! ♥", "Ты самый лучший ♥", "Обнимаю! ♥",
                             "Теперь у меня отличное настроение ♥", "Спасибо, мне очень приятно ♥"]

    private func pat() {
        let previous = Monitor.shared.petAffection
        Monitor.shared.petIt()
        let gained = Monitor.shared.petAffection - previous
        happyUntil = Date().addingTimeInterval(1.6)
        living.setExpression(.happy)
        living.emit("♥", color: NSColor(srgbRed: 1, green: 0.38, blue: 0.55, alpha: 1))
        say(gained > 0 ? "Ласка +\(gained)" : "Мур ♥", seconds: 2.2)
    }

    private func playHoldSurprise() {
        guard window?.isVisible == true, !miniChatOpen else { return }
        restUntil = max(restUntil, Date().addingTimeInterval(6))
        nextIdleSurprise = Date().addingTimeInterval(.random(in: 240...480))
        living.playSurprise()
    }

    private func makeMenu() -> NSMenu {
        let menu = NSMenu()
        func item(_ title: String, _ symbol: String, _ action: Selector) {
            let entry = NSMenuItem(title: title, action: action, keyEquivalent: "")
            entry.target = self
            entry.image = NSImage(compatSymbol: symbol, accessibilityDescription: nil)
            menu.addItem(entry)
        }
        item("Поговорить", "mic.fill", #selector(talk))
        item("Погладить", "hand.raised.fill", #selector(menuPat))
        item("Отправить сердечко", "heart", #selector(receiveHeart))
        item("Открыть Нору", "macwindow", #selector(openNora))
        let pixel = accessory.selectedKey == Pet3D.pixelKey
        if pixel || accessory.selectedKey == Pet3D.teddyKey {
            let actions = NSMenuItem(title: pixel ? "Действия Пикселя" : "Действия Тедди", action: nil, keyEquivalent: "")
            let submenu = NSMenu()
            let gestures = pixel ? [
                ("Помахать рукой", "hand.wave", "Wave"),
                ("Подмигнуть", "eye", "Wink"),
                ("Зажмуриться", "eyes", "Squint"),
                ("Пройтись на месте", "figure.walk", "Walk"),
                ("Пробежаться", "hare", "Run"),
                ("Подпрыгнуть", "arrow.up", "Happy_Jump"),
                ("Потанцевать", "music.note", "Dance"),
                ("Потянуться", "sunrise", "Stretch"),
                ("Зевнуть", "moon", "Yawn"),
                ("Вздремнуть", "moon.zzz", "Sleep"),
            ] : [
                ("Найти пуфик", "moon.zzz", "FindPuff"),
                ("Повернуться", "arrow.clockwise", "Rotate"),
                ("Сигарета", "smoke", "SmokeCigarette"),
                ("Бонг", "cloud", "SmokeBong"),
            ]
            for (title, symbol, clip) in gestures {
                let entry = NSMenuItem(title: title, action: #selector(playPetAction(_:)), keyEquivalent: "")
                entry.target = self
                entry.image = NSImage(compatSymbol: symbol, accessibilityDescription: nil)
                entry.representedObject = clip
                submenu.addItem(entry)
            }
            actions.submenu = submenu
            menu.addItem(actions)
        }
        menu.addItem(.separator())
        let outfits = NSMenuItem(title: "Образ", action: nil, keyEquivalent: "")
        outfits.image = NSImage(compatSymbol: "tshirt", accessibilityDescription: nil)
        let submenu = NSMenu()
        for option in accessory.options {
            let entry = NSMenuItem(title: option.title, action: #selector(chooseOutfit(_:)), keyEquivalent: "")
            entry.target = self
            entry.representedObject = option.key
            entry.state = option.key == accessory.selectedKey ? .on : .off
            submenu.addItem(entry)
        }
        outfits.submenu = submenu
        menu.addItem(outfits)
        let addOutfit = NSMenuItem(title: "Добавить свой образ…", action: #selector(addCustomOutfit), keyEquivalent: "")
        addOutfit.target = self
        let fromVideo = NSMenuItem(title: "Сделать из видео…", action: #selector(makeFromVideo), keyEquivalent: "")
        fromVideo.target = self
        submenu.addItem(.separator())
        submenu.addItem(addOutfit)
        submenu.addItem(fromVideo)
        let quiet = NSMenuItem(title: "Не беспокоить", action: #selector(toggleQuiet), keyEquivalent: "")
        quiet.target = self
        quiet.state = Monitor.shared.quietPreference.isActive(at: Date()) ? .on : .off
        quiet.image = NSImage(compatSymbol: "moon.fill", accessibilityDescription: nil)
        menu.addItem(quiet)
        let phrases = NSMenuItem(title: "Фразы Норы…", action: #selector(openPhrases), keyEquivalent: "")
        phrases.target = self
        menu.addItem(phrases)
        let folder = NSMenuItem(title: "Папка с видео человека…", action: #selector(openPersonFolder), keyEquivalent: "")
        folder.target = self
        submenu.addItem(folder)
        if let custom = CustomOutfit.find(accessory.selectedKey) {
            let editItem = NSMenuItem(title: "Редактировать образ…", action: #selector(editOutfit), keyEquivalent: "")
            editItem.target = self
            submenu.addItem(editItem)
            if !custom.isVideo {
                let face = NSMenuItem(title: "Разметить лицо…", action: #selector(editFace), keyEquivalent: "")
                face.target = self
                submenu.addItem(face)
            }
            let remove = NSMenuItem(title: "Удалить этот образ", action: #selector(removeCustom), keyEquivalent: "")
            remove.target = self
            submenu.addItem(remove)
        }
        let sizes = NSMenuItem(title: "Размер", action: nil, keyEquivalent: "")
        sizes.image = NSImage(compatSymbol: "arrow.up.left.and.arrow.down.right", accessibilityDescription: nil)
        let sizeMenu = NSMenu()
        let currentPercent = Int((Self.scale * 100).rounded())
        for percent in PetScale.presets {
            let title = percent == PetScale.minimumPercent ? "\(percent)% · Мини" : "\(percent)%"
            let entry = NSMenuItem(title: title, action: #selector(chooseSize(_:)), keyEquivalent: "")
            entry.target = self
            entry.tag = percent
            entry.state = currentPercent == percent ? .on : .off
            sizeMenu.addItem(entry)
        }
        sizes.submenu = sizeMenu
        menu.addItem(sizes)
        let room = NSMenuItem(title: "Комната за Норой", action: #selector(toggleRoom), keyEquivalent: "")
        room.target = self
        room.state = Self.showsRoom ? .on : .off
        menu.addItem(room)
        let aloud = NSMenuItem(title: "Болтать вслух", action: #selector(toggleAloud), keyEquivalent: "")
        aloud.target = self
        aloud.state = Self.chatterAloud ? .on : .off
        menu.addItem(aloud)
        menu.addItem(stayItem())
        let wander = NSMenuItem(title: "Гулять по экрану", action: #selector(toggleWander), keyEquivalent: "")
        wander.target = self
        wander.state = Self.wanders ? .on : .off
        menu.addItem(wander)
        let follow = NSMenuItem(title: "Ходить за окнами", action: #selector(toggleFollow), keyEquivalent: "")
        follow.target = self
        follow.state = Self.followsWindows ? .on : .off
        menu.addItem(follow)
        menu.addItem(.separator())
        item("Спрятать", "eye.slash", #selector(hideFromMenu))
        return menu
    }

    @objc private func talk() {
        let reply = Monitor.shared.toggleListening()
        if !reply.isEmpty { say(reply) }
    }

    @objc private func menuPat() { pat() }

    @objc private func playPetAction(_ sender: NSMenuItem) {
        guard [Pet3D.pixelKey, Pet3D.teddyKey].contains(accessory.selectedKey),
              let name = sender.representedObject as? String else { return }
        living.play(name)
    }

    @objc private func openNora() {
        NotificationCenter.default.post(name: .noraOpenAssistant, object: nil)
    }

    var canOpenMiniChat: Bool { window?.isVisible == true && !miniChatOpen }

    func openChat() {
        guard canOpenMiniChat, let window else { return }
        miniChatOpen = true
        pendingWalk = nil
        roamer.sync(to: window.frame.origin)
        let avatarFrame = window.convertToScreen(living.convert(living.bounds, to: nil))
        let origin = window.frame.origin
        if !replyBar.typing {
            bubbleTimer?.invalidate()
            typingTimer?.invalidate()
            bubble.isHidden = true
            replyBar.isHidden = true
        }
        PetChatPanel.shared.show(from: avatarFrame, on: window.screen) { [weak self] in
            self?.restoreAfterChat(at: origin)
        }
        if Motion.off {
            hidePet()
        } else {
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.18
                window.animator().alphaValue = 0
            }, completionHandler: { [weak self] in
                if self?.miniChatOpen == true { self?.hidePet() }
            })
        }
        Monitor.shared.logCommand("Открыт чат с Норой по щелчку на питомце")
    }

    private func restoreAfterChat(at origin: NSPoint) {
        miniChatOpen = false
        guard let window, canPresentOutfit else { return }
        let frame = Self.clamped(NSRect(origin: origin, size: window.frame.size))
        window.setFrame(frame, display: true)
        roamer.sync(to: frame.origin)
        restUntil = max(restUntil, Date().addingTimeInterval(8))
        window.alphaValue = Motion.off ? 1 : 0
        bringToFront()
        living.resume3D()
        if !Motion.off {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.16
                window.animator().alphaValue = 1
            }
        }
    }

    @objc private func chooseOutfit(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        accessory.selectedKey = key
        applyAvatar()
        remark("Как тебе мой новый образ?")
    }

    @objc private func toggleWander() {
        Self.wanders.toggle()
        movingChanged()
    }

    /// «Стоять на месте»: галочка — когда Нора никуда не ходит.
    private func stayItem() -> NSMenuItem {
        let stay = NSMenuItem(title: "Стоять на месте", action: #selector(toggleMoving), keyEquivalent: "")
        stay.target = self
        stay.image = NSImage(compatSymbol: "figure.stand", accessibilityDescription: nil)
        stay.state = Self.moves ? .off : .on
        return stay
    }

    @objc private func toggleMoving() { Self.setMoving(!Self.moves) }

    /// Прогулки включили — пойдёт чуть погодя; выключили — тормозит, где идёт.
    private func movingChanged() {
        if Self.moves {
            restUntil = Date().addingTimeInterval(2)
        } else {
            pendingWalk = nil
            roamer.brake()
        }
    }

    /// Комната за Норой — из «Настроек»: сразу меняет вид Норы на столе.
    static func setShowsRoom(_ on: Bool) {
        showsRoom = on
        live?.resizeToOutfit()
    }

    @objc private func toggleRoom() {
        Self.showsRoom.toggle()
        resizeToOutfit()
    }

    @objc private func toggleAloud() { Self.chatterAloud.toggle() }

    @objc private func chooseSize(_ sender: NSMenuItem) {
        Self.setScale(Double(sender.tag) / 100)
    }

    @objc private func addCustomOutfit() { Self.addCustomOutfit() }

    @objc private func makeFromVideo() { VideoAvatarProgress.start() }

    @objc private func openPersonFolder() { PersonFolderWatcher.reveal() }

    @objc private func openPhrases() { PhrasesWindow.show() }

    @objc private func toggleQuiet() {
        let monitor = Monitor.shared
        monitor.setQuietMode(!monitor.quietPreference.isActive(at: Date()))
    }

    /// Добавить свой образ: выбрать картинку, отметить глаза и рот — и Нора в нём.
    /// Видео (.mov, .mp4…) тоже можно: из него получится живой аватар.
    static func addCustomOutfit() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image] + VideoAvatarProgress.videoTypes
        panel.allowsMultipleSelection = false
        panel.message = "Фото или видео с человеком, лучше в полный рост. Из видео (.mov, .mp4) получится живой аватар"
        panel.prompt = "Добавить"
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if VideoAvatarProgress.isVideo(url) {
            VideoAvatarProgress.start(with: url)
            return
        }
        guard let added = CustomOutfit.add(from: url) else { return }
        Monitor.shared.toast("Вырезаю фигуру из фона…")
        // Сначала вырезаем фигуру — лицо размечаем уже на ней.
        DispatchQueue.global(qos: .userInitiated).async {
            let outfit = CustomOutfit.prepareCutout(added) ?? added
            DispatchQueue.main.async {
                PetAccessory.select(outfit.key)
                reloadOutfit()
                // Сразу — редактор: обрезать лишнее, назвать; лицо уже найдено само.
                AvatarEditorWindow.show(outfit) {
                    live?.remark("Как тебе мой новый образ?")
                }
            }
        }
    }

    @objc private func editOutfit() { AvatarEditorWindow.showSelected() }

    @objc private func editFace() {
        guard let outfit = CustomOutfit.find(accessory.selectedKey) else { return }
        FaceSetupWindow.show(outfit) { [weak self] in self?.applyAvatar() }
    }

    @objc private func removeCustom() {
        let key = accessory.selectedKey
        guard CustomOutfit.find(key) != nil else { return }
        CustomOutfit.remove(key)
        PetAccessory.select(accessory.options.first?.key ?? "")
        applyAvatar()
    }

    @objc private func hideFromMenu() { PetWindowController.setEnabled(false) }

    private func allows(_ app: NSRunningApplication?) -> Bool {
        if Self.isPetCapture { return true }
        return PetDisplayMode.current.allows(
            isNora: app?.processIdentifier == ProcessInfo.processInfo.processIdentifier,
            bundleID: app?.bundleIdentifier, selected: PetDisplayMode.applications,
            isFinderDesktop: app.map { frontWindow(of: $0.processIdentifier) == nil } ?? false)
    }

    private var canShowWindow: Bool {
        let enabled = Self.isRoamCheck || (Monitor.shared.petEnabled && ProcessInfo.processInfo.environment["NORA_HIDE_PET"] == nil)
        return visibility.allowsWindow(enabled: enabled, focused: FocusMode.isOn, miniChat: miniChatOpen,
                                       frontAllowed: allows(NSWorkspace.shared.frontmostApplication))
    }

    private var canPresentOutfit: Bool {
        canShowWindow && !renderedOutfitKey.isEmpty && renderedOutfitKey == accessory.selectedKey
    }

    private var canShowRemark: Bool {
        window?.isVisible == true && (!living.is3D || living.solid.isReady) && canPresentOutfit
    }

    func updateDisplayVisibility() {
        guard !miniChatOpen, let window else { return }
        if !canShowWindow {
            if window.isVisible { hidePet() }
        } else if !window.isVisible, !renderedOutfitKey.isEmpty {
            showPet()
        }
    }

    /// Показываем прозрачное окно уже во время загрузки, иначе WebKit может заморозить страницу.
    /// Реплика ждёт готовности самой модели.
    func showPet() {
        guard let window, canPresentOutfit else { return }
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let size = window.frame.size
        if let origin = Self.savedOrigin {
            restingFrame = Self.clamped(NSRect(origin: origin, size: size))
        } else {
            restingFrame = NSRect(x: screen.maxX - size.width - 16, y: screen.minY + 8,
                                  width: size.width, height: size.height)
        }
        // Служебно: NORA_PET_AT=x,y — поставить окно в точку (для проверки на экране).
        if let raw = ProcessInfo.processInfo.environment["NORA_PET_AT"] {
            let parts = raw.split(separator: ",").compactMap { Double($0) }
            if parts.count == 2 { restingFrame.origin = NSPoint(x: parts[0], y: parts[1]) }
        }
        window.alphaValue = 1
        window.setFrame(restingFrame, display: true)
        roamer.sync(to: restingFrame.origin)
        window.orderFrontRegardless()
        updatePointerCapture()
        living.isPaused = false
        living.resume3D()
    }

    private func clearRemark() {
        presentationID = UUID()
        replyBar.dismiss()
        typingTimer?.invalidate()
        bubbleTimer?.invalidate()
        bubble.isHidden = true
        bubble.revealed = nil
        bubble.bubbleText = ""
        bubble.toolTip = nil
    }

    @objc func hidePet() {
        living.cancelPress()
        if pressing { pressEnded() }
        pendingWalk = nil
        if let window { roamer.sync(to: window.frame.origin) }
        window?.orderOut(nil)
        clearRemark()
        living.isPaused = true
    }

    @objc func bringToFront() {
        guard canPresentOutfit else { return }
        window?.orderFrontRegardless()
        living.isPaused = false
        updatePointerCapture()
    }

    /// При появлении — сердечко и улыбка.
    func animate() {
        happyUntil = Date().addingTimeInterval(1.2)
        living.emit("♥", color: NSColor(srgbRed: 1, green: 0.45, blue: 0.6, alpha: 1), count: 1)
    }

    /// Реплика в пузыре над Норой.
    func say(_ text: String, seconds: TimeInterval = 6, style: PetBubbleView.Style = .nora,
             typing: TimeInterval? = nil, replyable: Bool = false) {
        // Человек пишет ответ — облачко с вопросом не трогаем.
        guard canShowRemark, !replyBar.typing else { return }
        typingTimer?.invalidate()
        replyBar.isHidden = !replyable
        if replyable { replyBar.show(for: text) }
        bubble.style = style
        bubble.bubbleText = Self.displayedRemark(text)
        bubble.toolTip = text
        // Печать по словам: облачко сразу нужного размера, текст проявляется за время речи.
        if let typing, bubble.bubbleText.count > 1 {
            let total = bubble.bubbleText.count
            let step = 0.03
            let perTick = max(1, Int(ceil(Double(total) * step / typing)))
            bubble.revealed = 0
            typingTimer = Timer.scheduledTimer(withTimeInterval: step, repeats: true) { [weak self] timer in
                guard let self else { timer.invalidate(); return }
                let next = min(total, (self.bubble.revealed ?? total) + perTick)
                self.bubble.revealed = next
                if next >= total {
                    self.bubble.revealed = nil
                    timer.invalidate()
                }
            }
        } else {
            bubble.revealed = nil
        }
        bubble.isHidden = false
        scheduleBubbleHide(after: seconds)
    }

    static func displayedRemark(_ text: String) -> String {
        let line = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let lower = line.lowercased()
        if lower.hasPrefix("уже девять вечера"), lower.contains("посид") { return "Уже 21:00. Ещё посидим?" }
        if lower.hasPrefix("три часа"), lower.contains("кофе") { return "Пауза на кофе?" }
        guard line.count > 70 else { return line }
        let prefix = line.prefix(68)
        let cut = prefix.lastIndex(of: " ").map { line.distance(from: line.startIndex, to: $0) } ?? 68
        return String(line.prefix(cut >= 52 ? cut : 68)) + "…"
    }

    private func scheduleBubbleHide(after seconds: TimeInterval) {
        bubbleTimer?.invalidate()
        bubbleTimer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in
            guard let self, !self.replyBar.typing else { return }
            self.bubble.isHidden = true
            self.replyBar.isHidden = true
        }
    }

    func refresh() { applyAvatar() }

    /// Снимок аватара для проверки: образ и выражение без окна.
    static func renderSnapshot(outfit: String, expression: LivingAvatarView.Expression,
                               mouth: CGFloat, blink: Bool, hour: Int,
                               conversation: Monitor.Conversation = .idle) -> NSBitmapImageRep? {
        let view = LivingAvatarView()
        view.frame = NSRect(origin: .zero, size: cardSize)
        let accessory = PetAccessory.shared
        guard let option = accessory.options.first(where: { $0.key == outfit }),
              let image = option.rawImage else { return nil }
        view.setOutfit(outfit, image: image)
        view.applyTimeOfDay(hour: hour)
        // Снимок «noroom» — Нора без комнаты, на прозрачном фоне.
        view.showsRoom = ProcessInfo.processInfo.environment["NORA_PET_NOROOM"] == nil
        view.setExpression(blink ? .happy : expression)
        view.setMouth(mouth)
        view.setConversation(conversation)
        // Без комнаты окно повторяет форму фигуры — как настоящее окно Норы.
        var size = cardSize
        if !view.showsRoom { size = NSSize(width: min(max(cardSize.height * view.imageAspect, 120), 460), height: cardSize.height) }
        view.frame = NSRect(origin: .zero, size: size)
        // Снимаем вид в невидимом окне — так же, как он рисуется на экране.
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        view.display()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep
    }

    /// Снимок живого аватара из кадров видео: покой (mouth 0) или речь (mouth > 0), без комнаты.
    static func renderFrames(_ library: FrameLibrary, mouth: CGFloat) -> NSBitmapImageRep? {
        let view = LivingAvatarView()
        let first = library.rest[0]
        let size = NSSize(width: min(max(cardSize.height * CGFloat(first.width) / CGFloat(first.height), 120), 460),
                          height: cardSize.height)
        view.frame = NSRect(origin: .zero, size: size)
        view.showsRoom = false
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = view
        view.setFrameLibrary(library)
        view.setMouth(mouth)
        view.layoutSubtreeIfNeeded()
        view.display()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep
    }

    /// Действующий контроллер окна питомца. Сильная ссылка: иначе weak-обнулился
/// бы сразу после создания из статического метода, и включить питомца нельзя.
    static var live: PetWindowController?

    /// Смена образа из экрана: применяет выбранный арт к живому окну.
    static func reloadOutfit() {
        live?.applyAvatar()
        syncAffectionVisibility()
    }

    static var hasVisibleOutfit: Bool {
        !PetAccessory.shared.selectedKey.isEmpty
    }

    /// Видимость любого образа задают общие настройки питомца.
    static func syncAffectionVisibility() {
        if !Monitor.shared.petEnabled || ProcessInfo.processInfo.environment["NORA_HIDE_PET"] != nil || !hasVisibleOutfit {
            live?.hidePet()
        } else if let live, live.window?.isVisible == true {
            // Уже на экране — остаётся там, куда её поставили.
            live.bringToFront()
        } else {
            if live == nil {
                live = PetWindowController()
                live?.animate()
            }
            live?.showPet()
        }
    }

    /// Включает/выключает аватара на рабочем столе: показывает или прячет окно.
    /// Если питомца выключили и окна ещё нет — создать его нельзя из экрана,
    /// поэтому сообщаем приложению переподключить. Простое и надёжное:
    /// скрыть/показать уже живое окно.
    static func setEnabled(_ on: Bool) {
        Monitor.shared.petEnabled = on
        if on {
            guard !PetAccessory.shared.selectedKey.isEmpty else { return }
            if let live { live.bringToFront() } else { live = PetWindowController() }
            live?.showPet()
            live?.animate()
        } else {
            if live?.miniChatOpen == true { PetChatPanel.shared.dismiss() }
            live?.hidePet()
        }
    }
}

/// Кастомизация внешнего вида питомца.
///
/// Пользователь хотел красивую девушку, которую можно менять. Кандинский
/// даёт разные позы на разных картинках, поэтому «переодевание слоями» не
/// сойдётся. Вместо этого держим несколько ЦЕЛЬНЫХ образов одной девушки и
/// кастомизация — это выбор образа (база, повседневный, коктейльное, зимний).
extension Notification.Name {
    static let noraTodoCompleted = Notification.Name("noraTodoCompleted")
    /// Открыть полный экран «Ассистент» из меню питомца.
    static let noraOpenAssistant = Notification.Name("noraOpenAssistant")
    /// Открыть раздел по номеру экрана (object — Int): кнопки на плитках «Виджетов».
    static let noraOpenScreen = Notification.Name("noraOpenScreen")
}

struct PetAccessory {

    struct Option {
        let key: String
        let title: String
        let path: String

        var rawImage: NSImage? { NSImage(contentsOfFile: path) }
        /// Миниатюра без фона. Вырезать фон дорого — готовую миниатюру помним, пока файл образа тот же.
        var thumbnail: NSImage? {
            let modified = (try? FileManager.default.attributesOfItem(atPath: path)[.modificationDate]) as? Date
            let key = path + "|\(modified?.timeIntervalSince1970 ?? 0)"
            if let cached = PetAccessory.thumbnails[key] { return cached }
            guard let raw = NSImage(contentsOfFile: path) else { return nil }
            var rect = NSRect(origin: .zero, size: raw.size)
            guard let cg = raw.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { return raw }
            // Фигура уже вырезана (есть прозрачность) — второй раз фон не убираем.
            let alpha = cg.alphaInfo
            let cut = alpha != .none && alpha != .noneSkipFirst && alpha != .noneSkipLast
            let image = cut ? raw : (PetAssets.removeBackground(cg).map { NSImage(cgImage: $0, size: raw.size) } ?? raw)
            PetAccessory.thumbnails[key] = image
            return image
        }
    }

    static private(set) var shared = PetAccessory()
    /// Готовые миниатюры своих образов: путь и время изменения файла → картинка без фона.
    fileprivate static var thumbnails: [String: NSImage] = [:]

    var options: [Option] {
        Self.builtIn + CustomOutfit.all.map { Option(key: $0.key, title: $0.title, path: $0.displayURL.path) }
    }

    /// Вшитые в приложение питомцы: живые 3D-модели. Их не вырезают и не удаляют.
    static var builtIn: [Option] { Pet3D.options }

    static func select(_ key: String) { UserDefaults.standard.set(key, forKey: "nora_pet_outfit") }

    var selectedKey: String {
        get {
            let saved = UserDefaults.standard.string(forKey: "nora_pet_outfit")
            if let saved, !saved.isEmpty { return Self.resolveSelection(saved, keys: options.map(\.key)) }
            return Self.resolveSelection(Self.defaultKey, keys: options.map(\.key))
        }
        set { Self.select(newValue) }
    }

    static func resolveSelection(_ saved: String?, keys: [String]) -> String {
        if let saved, keys.contains(saved) { return saved }
        // Человек уже выбрал образ раньше (например, свою девушку) — его и оставляем.
        // Вшитые питомцы первые только до первого выбора.
        return keys.first ?? ""
    }

    /// По умолчанию — живой мишка: он появляется у всех, кто Нору ещё не настраивал.
    static var defaultKey: String { Pet3D.bearKey }

    var selectedImage: NSImage? {
        options.first(where: { $0.key == selectedKey })?.thumbnail
    }
}

enum PetAssets {
    /// Убирает голубой фон. Фон — только голубоватое (синего заметно больше красного),
    /// близкое к цвету неба и связанное с краем картинки. Раньше удалялся любой
    /// голубоватый пиксель — вместе со светлой кожей и платьем, и сквозь лицо
    /// просвечивал рабочий стол; кремовые шапка и шарф теперь тоже остаются.
    /// Фигура с фото без фона — системным выделением объекта (как «Скопировать объект»
    /// в «Фото»), а на старых macOS — выделением человека. Работает на этом Mac, без сети.
    /// Картинка того же размера: фон прозрачный.
    static func liftSubject(_ cg: CGImage) -> CGImage? {
        let handler = VNImageRequestHandler(cgImage: cg, options: [:])
        let context = CIContext()
        if #available(macOS 14, *) {
            let request = VNGenerateForegroundInstanceMaskRequest()
            if (try? handler.perform([request])) != nil, let result = request.results?.first,
               let buffer = try? result.generateMaskedImage(ofInstances: result.allInstances, from: handler,
                                                             croppedToInstancesExtent: false) {
                let image = CIImage(cvPixelBuffer: buffer)
                return context.createCGImage(image, from: image.extent)
            }
        }
        // Запасной путь: маска человека.
        let person = VNGeneratePersonSegmentationRequest()
        person.qualityLevel = .accurate
        guard (try? handler.perform([person])) != nil, let mask = person.results?.first?.pixelBuffer else { return nil }
        let original = CIImage(cgImage: cg)
        var maskImage = CIImage(cvPixelBuffer: mask)
        maskImage = maskImage.transformed(by: CGAffineTransform(scaleX: original.extent.width / maskImage.extent.width,
                                                                y: original.extent.height / maskImage.extent.height))
        let blend = CIFilter(name: "CIBlendWithMask", parameters: [
            kCIInputImageKey: original, kCIInputBackgroundImageKey: CIImage.empty(), kCIInputMaskImageKey: maskImage.clampedToExtent().applyingGaussianBlur(sigma: 0.85).cropped(to: original.extent),
        ])
        guard let output = blend?.outputImage else { return nil }
        return context.createCGImage(output, from: original.extent)
    }

    /// Где на картинке непрозрачное — доли картинки сверху вниз, с небольшим запасом.
    static func opaqueBox(_ cg: CGImage) -> CGRect? {
        let width = cg.width, height = cg.height
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = context.data else { return nil }
        context.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
        let buffer = data.bindMemory(to: UInt8.self, capacity: width * height * 4)
        var minX = width, minY = height, maxX = -1, maxY = -1
        for y in 0..<height {
            for x in 0..<width where buffer[(y * width + x) * 4 + 3] > 40 {
                minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
            }
        }
        guard maxX > minX, maxY > minY else { return nil }
        let pad = 0.03
        let box = CGRect(x: Double(minX) / Double(width) - pad, y: Double(minY) / Double(height) - pad,
                         width: Double(maxX - minX) / Double(width) + pad * 2,
                         height: Double(maxY - minY) / Double(height) + pad * 2)
        return box.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
    }

    static func removeBackground(_ cg: CGImage) -> CGImage? {
        let width = cg.width, height = cg.height
        guard width > 2, height > 2,
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = context.data else { return nil }
        context.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
        let buffer = data.bindMemory(to: UInt8.self, capacity: width * height * 4)

        func rgb(_ index: Int) -> (Int, Int, Int) {
            let o = index * 4
            return (Int(buffer[o]), Int(buffer[o + 1]), Int(buffer[o + 2]))
        }
        // Картинка уже с прозрачным фоном (PNG) — ничего не трогаем.
        if buffer[3] < 16 && buffer[(width - 1) * 4 + 3] < 16 { return context.makeImage() }
        // Цвет неба — по голубым точкам верхнего края: внизу бывает голубая одежда
        // (джинсовая куртка), и средний цвет уезжал к ней. Если сверху неба нет —
        // обычный голубой фон образов.
        var sum = (0, 0, 0), count = 0
        for fraction in [0.0, 0.1, 0.2, 0.8, 0.9, 1.0] {
            let x = min(width - 3, max(2, Int(Double(width) * fraction)))
            let (r, g, b) = rgb(2 * width + x)
            if b - r > 20 { sum.0 += r; sum.1 += g; sum.2 += b; count += 1 }
        }
        var bg = count > 0 ? (sum.0 / count, sum.1 / count, sum.2 / count) : (201, 227, 248)
        // Фон не голубой (белый, серый, однотонный) — берём цвет верхнего левого угла
        // и убираем по похожести цвета, без проверки «голубизны».
        let topLeft = rgb(2 * width + 2)
        let plain = count == 0 && abs(topLeft.0 - topLeft.2) < 40
        if plain { bg = topLeft }

        func distance(_ c: (Int, Int, Int)) -> Int {
            let dr = c.0 - bg.0, dg = c.1 - bg.1, db = c.2 - bg.2
            return Int(Double(dr * dr + dg * dg + db * db).squareRoot())
        }

        let near = 36, soft = 74
        var visited = [Bool](repeating: false, count: width * height)
        var stack: [Int] = []
        for x in 0..<width { stack.append(x); stack.append((height - 1) * width + x) }
        for y in 0..<height { stack.append(y * width); stack.append(y * width + width - 1) }
        while let index = stack.popLast() {
            guard !visited[index] else { continue }
            visited[index] = true
            let color = rgb(index)
            let bluish = color.2 - color.0
            let d = distance(color)
            guard d < soft, plain || bluish > 8 else { continue }
            // Мягкая кромка: ближе к цвету фона — прозрачнее.
            let alpha = (d < near && (plain || bluish > 18)) ? 0 : max(0, min(255, (d - near / 2) * 255 / (soft - near / 2)))
            // Кромка: вычитаем цвет фона, а не просто гасим пиксель, — иначе вокруг
            // волос остаётся голубая кайма. Значения уже «умножены на прозрачность».
            let o = index * 4
            let rest = 1 - Double(alpha) / 255
            let background = [bg.0, bg.1, bg.2]
            for channel in 0..<3 {
                let value = Double(buffer[o + channel]) - rest * Double(background[channel])
                buffer[o + channel] = UInt8(max(0, min(Double(alpha), value)))
            }
            buffer[o + 3] = UInt8(alpha)
            guard alpha == 0 else { continue }
            let x = index % width, y = index / width
            if x > 0 { stack.append(index - 1) }
            if x < width - 1 { stack.append(index + 1) }
            if y > 0 { stack.append(index - width) }
            if y < height - 1 { stack.append(index + width) }
        }
        return context.makeImage()
    }


}

/// Компактная реплика над питомцем.
final class PetBubbleView: NSView {

    enum Style { case nora, user }

    var style: Style = .nora { didSet { needsDisplay = true } }
    /// Сколько знаков уже «напечатано»; nil — весь текст.
    var revealed: Int? { didSet { needsDisplay = true } }

    var bubbleText: String = "" {
        didSet {
            needsDisplay = true
            toolTip = bubbleText
            let size = intrinsicContentSize
            widthConstraint?.constant = size.width
            heightConstraint?.constant = size.height
            needsLayout = true
        }
    }

    private var widthConstraint: NSLayoutConstraint?
    private var heightConstraint: NSLayoutConstraint?
    private static let maxTextWidth: CGFloat = 185
    private static let padding = NSSize(width: 9, height: 5)
    static let surface = NSColor(srgbRed: 0.13, green: 0.14, blue: 0.16, alpha: 0.98)
    static let speechColor = NSColor(srgbRed: 0.92, green: 0.94, blue: 0.95, alpha: 1)

    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        widthConstraint = widthAnchor.constraint(equalToConstant: 0)
        heightConstraint = heightAnchor.constraint(equalToConstant: 0)
        widthConstraint?.isActive = true
        heightConstraint?.isActive = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    private var attributes: [NSAttributedString.Key: Any] {
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        style.lineSpacing = 1.5
        let color = self.style == .nora ? Self.speechColor : NSColor(calibratedWhite: 0.92, alpha: 1)
        let font = Theme.text(11.5, self.style == .nora ? .medium : .regular)
        return [.font: font, .foregroundColor: color, .paragraphStyle: style]
    }

    private var textSize: NSSize {
        let rect = (bubbleText as NSString).boundingRect(with: NSSize(width: Self.maxTextWidth, height: 260),
                                                         options: [.usesLineFragmentOrigin], attributes: attributes)
        return NSSize(width: min(Self.maxTextWidth, ceil(rect.width) + 1), height: min(30, ceil(rect.height) + 1))
    }

    override func draw(_ dirtyRect: NSRect) {
        guard !bubbleText.isEmpty else { return }
        let text = textSize
        let box = NSRect(x: 1, y: 1, width: text.width + Self.padding.width * 2,
                         height: text.height + Self.padding.height * 2)
        let path = NSBezierPath(roundedRect: box, xRadius: 12, yRadius: 12)
        Self.surface.setFill()
        path.fill()
        Self.speechColor.withAlphaComponent(0.16).setStroke()
        path.lineWidth = 0.75
        path.stroke()
        // Пока печатается — видна только напечатанная часть, остальное прозрачное:
        // строки не прыгают, облачко сразу нужного размера.
        let shown = NSMutableAttributedString(string: bubbleText, attributes: attributes)
        if let revealed, revealed < bubbleText.count {
            let end = bubbleText.index(bubbleText.startIndex, offsetBy: revealed)
            shown.addAttribute(.foregroundColor, value: NSColor.clear,
                               range: NSRange(end..<bubbleText.endIndex, in: bubbleText))
        }
        shown.draw(with: NSRect(x: box.minX + Self.padding.width, y: box.minY + Self.padding.height,
                                     width: text.width, height: text.height),
                   options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }

    override var intrinsicContentSize: NSSize {
        let text = textSize
        return NSSize(width: text.width + Self.padding.width * 2 + 2,
                      height: text.height + Self.padding.height * 2 + 2)
    }
}
