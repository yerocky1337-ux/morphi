import AppKit
import QuartzCore

// MARK: - Плавность: пружины и часы кадров

/// Пружина без перелёта (затухание 1.0, как в системе): значение плавно догоняет цель
/// и сохраняет скорость, если цель сменилась на ходу, — движение не дёргается.
struct SmoothSpring {
    var value: CGFloat
    var velocity: CGFloat = 0
    var target: CGFloat
    /// Время отклика в секундах: меньше — быстрее.
    var response: CGFloat

    init(_ value: CGFloat = 0, response: CGFloat) {
        self.value = value
        self.target = value
        self.response = response
    }

    /// Точное решение для критического затухания: устойчиво при любом шаге времени.
    mutating func step(_ dt: CGFloat) {
        guard dt > 0 else { return }
        let omega = 2 * .pi / max(0.01, response)
        let delta = value - target
        let decay = exp(-omega * dt)
        let drive = velocity + omega * delta
        value = target + (delta + drive * dt) * decay
        velocity = (velocity - drive * omega * dt) * decay
    }

    var settled: Bool { abs(value - target) < 0.0008 && abs(velocity) < 0.004 }
}

/// Часы кадров экрана: зовут шаг с частотой экрана (60–120 раз в секунду), пока что-то движется,
/// и останавливаются сами, когда всё замерло, — в покое процессор не тратится.
final class FrameClock: NSObject {

    /// Шаг: прошедшее время → нужно ли продолжать.
    var onFrame: ((CGFloat) -> Bool)?
    private weak var view: NSView?
    private var link: AnyObject?
    private var timer: Timer?
    private var last: CFTimeInterval = 0
    private(set) var running = false
    /// Сколько кадров в секунду просить у экрана: на прогулке — больше, для взгляда хватит 60.
    var preferredRate: Float = 60 {
        didSet { if oldValue != preferredRate { applyRate() } }
    }

    init(view: NSView) {
        self.view = view
    }

    func start() {
        guard !running, let view, view.window != nil else { return }
        running = true
        last = CACurrentMediaTime()
        if #available(macOS 14.0, *) {
            let link = view.displayLink(target: self, selector: #selector(linkFired(_:)))
            link.add(to: .main, forMode: .common)
            self.link = link
            applyRate()
        } else {
            let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
                self?.fire(now: CACurrentMediaTime())
            }
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        }
    }

    func stop() {
        running = false
        if #available(macOS 14.0, *) { (link as? CADisplayLink)?.invalidate() }
        link = nil
        timer?.invalidate()
        timer = nil
    }

    @available(macOS 14.0, *)
    @objc private func linkFired(_ link: CADisplayLink) {
        fire(now: link.timestamp)
    }

    private func fire(now: CFTimeInterval) {
        // Пропущенный кадр не превращается в скачок: шаг не длиннее 1/20 секунды.
        let dt = CGFloat(min(max(now - last, 0), 1.0 / 20))
        last = now
        if onFrame?(dt) == false { stop() }
    }

    private func applyRate() {
        if #available(macOS 14.0, *), let link = link as? CADisplayLink {
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 120, preferred: preferredRate)
        }
    }
}

// MARK: - Прогулки по экрану

/// Как Нора ходит: разгоняется плавно, идёт чуть петляя, тормозит равномерно и встаёт точно в цель.
/// Цель можно сменить на ходу — скорость сохраняется, без рывков.
final class PetRoamer {

    /// Куда она решила пойти.
    enum Plan: String {
        /// Вдоль низа экрана.
        case stroll
        /// Куда угодно.
        case explore
        /// К краю экрана.
        case edge
        /// К курсору — посмотреть, что вы делаете.
        case visit
        /// К окну, на которое человек переключился.
        case follow
        case task
    }

    /// Начало окна на экране.
    private(set) var position: CGPoint = .zero
    private(set) var velocity = CGVector.zero
    private(set) var target: CGPoint?
    private(set) var plan: Plan = .stroll
    private(set) var maxSpeed: CGFloat = 110
    /// Разгон и торможение, точки в секунду за секунду.
    let acceleration: CGFloat = 260
    let deceleration: CGFloat = 70
    private var wobble: CGFloat = 0
    private var wobbleRate: CGFloat = 1

    var speed: CGFloat { hypot(velocity.dx, velocity.dy) }
    var isMoving: Bool { target != nil || speed > 0.5 }

    func begin(from origin: CGPoint, to destination: CGPoint, plan: Plan, speed: CGFloat) {
        if !isMoving { position = origin }
        target = destination
        self.plan = plan
        maxSpeed = speed
        wobble = .random(in: 0...(2 * .pi))
        wobbleRate = .random(in: 0.7...1.3)
    }

    /// Остановиться мягко, где получится.
    func brake() {
        target = nil
    }

    /// Окно передвинули не мы (перетащили, сменили размер) — стоим там, где оно сейчас.
    func sync(to origin: CGPoint) {
        position = origin
        velocity = .zero
        target = nil
    }

    /// Шаг движения. true — на этом шаге дошла до цели.
    func step(_ dt: CGFloat) -> Bool {
        guard dt > 0 else { return false }
        var desired = CGVector.zero
        if let target {
            let dx = target.x - position.x, dy = target.y - position.y
            let distance = hypot(dx, dy)
            if distance < 0.75, speed < 8 {
                position = target
                velocity = .zero
                self.target = nil
                return true
            }
            // Скорость как у тела с постоянным замедлением: к цели ровно и без перелёта.
            let slowing = maxSpeed * maxSpeed / (2 * deceleration)
            let want = distance < slowing ? maxSpeed * sqrt(distance / slowing) : maxSpeed
            let ux = distance > 0 ? dx / distance : 0
            let uy = distance > 0 ? dy / distance : 0
            // Чуть петляет: поперёк пути — медленная волна, у цели она затихает.
            wobble += wobbleRate * dt
            let sway = sin(wobble) * want * 0.16 * min(1, distance / 220)
            desired = CGVector(dx: ux * want - uy * sway, dy: uy * want + ux * sway)
        }
        // Ускорение ограничено: ни рывка на старте, ни резкой остановки.
        var ax = (desired.dx - velocity.dx) / dt
        var ay = (desired.dy - velocity.dy) / dt
        let limit = target == nil ? acceleration * 1.5 : acceleration
        let magnitude = hypot(ax, ay)
        if magnitude > limit {
            ax *= limit / magnitude
            ay *= limit / magnitude
        }
        velocity.dx += ax * dt
        velocity.dy += ay * dt
        position.x += velocity.dx * dt
        position.y += velocity.dy * dt
        if target == nil, speed < 2 { velocity = .zero }
        return false
    }

    // MARK: Куда пойти

    /// Чаще — вдоль низа экрана, иногда — куда угодно, к краю или к курсору.
    static func randomPlan() -> Plan {
        switch Double.random(in: 0..<1) {
        case ..<0.4: return .stroll
        case ..<0.65: return .explore
        case ..<0.85: return .edge
        default: return .visit
        }
    }

    /// Точка для начала окна: окно целиком на экране, не ближе 180 точек от текущего места
    /// (кроме похода к курсору — туда хоть рядом). Середину экрана Нора не занимает — там работают.
    static func destination(plan: Plan, visible: CGRect, size: CGSize, current: CGPoint, mouse: CGPoint?) -> CGPoint {
        let minX = visible.minX + 8, maxX = max(visible.minX + 8, visible.maxX - size.width - 8)
        let minY = visible.minY, maxY = max(visible.minY, visible.maxY - size.height)
        func clamp(_ p: CGPoint) -> CGPoint {
            CGPoint(x: min(max(p.x, minX), maxX), y: min(max(p.y, minY), maxY))
        }
        func far(_ make: () -> CGPoint) -> CGPoint {
            var point = edge(clamp(make()), visible: visible, size: size)
            for _ in 0..<8 where hypot(point.x - current.x, point.y - current.y) < 180 {
                point = edge(clamp(make()), visible: visible, size: size)
            }
            return point
        }
        switch plan {
        case .stroll:
            return far { CGPoint(x: .random(in: minX...maxX), y: minY + .random(in: 0...min(40, maxY - minY))) }
        case .explore:
            // Куда угодно — но вдоль краёв: по низу или вверх-вниз по своему боку,
            // чтобы и путь не шёл через середину.
            let nearLeft = current.x + size.width / 2 < visible.midX
            return far {
                Bool.random() ? CGPoint(x: .random(in: minX...maxX), y: minY)
                    : CGPoint(x: nearLeft ? minX : maxX, y: .random(in: minY...maxY))
            }
        case .edge:
            let toLeft = current.x > (minX + maxX) / 2
            // На другой край — низом экрана, не наискосок через середину.
            return clamp(CGPoint(x: toLeft ? minX : maxX, y: minY + .random(in: 0...((maxY - minY) * 0.15))))
        case .task:
            let screenX = mouse?.x ?? current.x + size.width * 0.5
            return clamp(CGPoint(x: screenX <= visible.midX ? maxX : minX, y: minY))
        case .follow:
            // Цель к окну считает окно Норы само; здесь — как обычная прогулка.
            return destination(plan: .stroll, visible: visible, size: size, current: current, mouse: mouse)
        case .visit:
            guard let mouse, visible.contains(mouse) else {
                return destination(plan: .stroll, visible: visible, size: size, current: current, mouse: nil)
            }
            // Встаёт сбоку от курсора, лицом к нему, и не загораживает его; в середине — у ближнего края.
            let beside = mouse.x > visible.midX ? mouse.x - size.width - 30 : mouse.x + 30
            return edge(clamp(CGPoint(x: beside, y: mouse.y - size.height * 0.45)), visible: visible, size: size)
        }
    }

    /// Если окно Норы попадает в середину экрана — сдвигает его к ближнему краю (левому, правому
    /// или нижнему). Середина — центр дальше 22% ширины от боков, а ноги выше 20% высоты от низа.
    static func edge(_ origin: CGPoint, visible: CGRect, size: CGSize) -> CGPoint {
        let minX = visible.minX + 8, maxX = max(minX, visible.maxX - size.width - 8)
        let minY = visible.minY
        let side = visible.width * 0.22, bottom = visible.height * 0.2
        let center = origin.x + size.width / 2
        let toLeft = center - visible.minX, toRight = visible.maxX - center, toBottom = origin.y - visible.minY
        guard toLeft > side, toRight > side, toBottom > bottom else { return origin }
        if toBottom - bottom < min(toLeft, toRight) - side { return CGPoint(x: origin.x, y: minY) }
        return CGPoint(x: toLeft < toRight ? minX : maxX, y: origin.y)
    }
}
