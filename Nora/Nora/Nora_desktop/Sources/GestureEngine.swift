import AppKit
import AVFoundation
import Vision

// MARK: - Рука

/// Рука в кадре: 21 точка суставов в долях кадра (как отдаёт Vision: отсчёт снизу слева).
struct Hand {
    /// Порядок: запястье, большой (4), указательный (4), средний (4), безымянный (4), мизинец (4);
    /// у каждого пальца — от основания к кончику.
    var points: [CGPoint]
    /// Левая ли рука (с точки зрения человека). nil — не определилась.
    var isLeft: Bool?

    static let jointOrder: [VNHumanHandPoseObservation.JointName] = [
        .wrist,
        .thumbCMC, .thumbMP, .thumbIP, .thumbTip,
        .indexMCP, .indexPIP, .indexDIP, .indexTip,
        .middleMCP, .middlePIP, .middleDIP, .middleTip,
        .ringMCP, .ringPIP, .ringDIP, .ringTip,
        .littleMCP, .littlePIP, .littleDIP, .littleTip,
    ]

    /// Кости — пары точек для рисования скелета.
    static let bones: [(Int, Int)] = {
        var list: [(Int, Int)] = []
        for finger in 0..<5 {
            let base = 1 + finger * 4
            list.append((0, base))
            for joint in 0..<3 { list.append((base + joint, base + joint + 1)) }
        }
        return list + [(5, 9), (9, 13), (13, 17)]
    }()

    init(points: [CGPoint], isLeft: Bool?) {
        self.points = points
        self.isLeft = isLeft
    }

    init?(_ observation: VNHumanHandPoseObservation) {
        guard let all = try? observation.recognizedPoints(.all),
              let wrist = all[.wrist], wrist.confidence > 0.3 else { return nil }
        points = Self.jointOrder.map { name in
            guard let point = all[name], point.confidence > 0.3 else { return wrist.location }
            return point.location
        }
        switch observation.chirality {
        case .left: isLeft = true
        case .right: isLeft = false
        default: isLeft = nil
        }
    }

    var wrist: CGPoint { points[0] }
    /// Размер руки — расстояние от запястья до основания среднего пальца.
    var scale: CGFloat { max(0.0001, Self.distance(points[0], points[9])) }

    static func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }

    /// Выпрямлен ли палец: кончик дальше от запястья, чем средний сустав, заметно.
    func extended(_ finger: Int) -> Bool {
        let base = 1 + finger * 4
        if finger == 0 {
            // Большой: кончик заметно дальше от запястья, чем его средний сустав,
            // и не прижат к кулаку.
            return Self.distance(points[4], wrist) > Self.distance(points[2], wrist) * 1.3
                && Self.distance(points[4], points[5]) > scale * 0.45
        }
        return Self.distance(points[base + 3], wrist) > Self.distance(points[base + 1], wrist) * 1.2
    }
}

// MARK: - Встроенные жесты

/// Служебные жесты, которые Нора понимает без обучения.
enum BuiltInGesture: String {
    case thumbsUp = "👍"
    case thumbsDown = "👎"

    var meaning: String {
        switch self {
        case .thumbsUp: return "отправить фразу"
        case .thumbsDown: return "стереть слово"
        }
    }

    /// Большой палец вверх или вниз, остальные сжаты.
    static func detect(_ hand: Hand) -> BuiltInGesture? {
        guard hand.extended(0), !(1...4).contains(where: hand.extended) else { return nil }
        let rise = (hand.points[4].y - hand.points[2].y) / hand.scale
        if rise > 0.45 { return .thumbsUp }
        if rise < -0.45 { return .thumbsDown }
        return nil
    }
}

// MARK: - Признаки и обучаемые жесты

enum GestureFeatures {

    /// Вектор жеста: для левой и правой руки — есть ли она и форма кисти
    /// (точки от запястья, в размерах руки), плюс движение запястья.
    static func vector(_ hands: [Hand], motion: CGVector = .zero) -> [Double] {
        var left: Hand?, right: Hand?
        let sorted = hands.sorted { $0.wrist.x < $1.wrist.x }
        for hand in sorted {
            if hand.isLeft == true, left == nil { left = hand }
            else if hand.isLeft == false, right == nil { right = hand }
            else if right == nil { right = hand } else if left == nil { left = hand }
        }
        var result: [Double] = []
        for hand in [left, right] {
            guard let hand else {
                result += [Double](repeating: 0, count: 43)
                continue
            }
            result.append(2)  // «рука есть» — весомо: одна рука против двух — разные жесты
            let scale = hand.scale
            for point in hand.points {
                result.append(Double((point.x - hand.wrist.x) / scale))
                result.append(Double((point.y - hand.wrist.y) / scale))
            }
        }
        // Движение: жесты с движением отличаются от неподвижных.
        result.append(Double(motion.dx) * 3)
        result.append(Double(motion.dy) * 3)
        return result
    }

    static func distance(_ a: [Double], _ b: [Double]) -> Double {
        guard a.count == b.count else { return .infinity }
        var sum = 0.0
        for index in a.indices { let d = a[index] - b[index]; sum += d * d }
        return (sum / Double(a.count)).squareRoot()
    }
}

/// Жест, которому научил человек: слово или фраза и несколько образцов.
struct LearnedSign: Codable, Identifiable {
    var id: String
    var phrase: String
    var samples: [[Double]]

    /// Однобуквенный жест — буква дактиля: пишется без пробела.
    var isLetter: Bool { phrase.count == 1 }
}

/// Словарь жестов человека. Хранится в «Application Support/Nora/gestures.json» —
/// только числа, без видео.
final class GestureBook {

    static let shared = GestureBook()
    private(set) var signs: [LearnedSign] = []

    private var url: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Nora/gestures.json")
    }

    /// Словарь из самотеста живёт только в памяти и не трогает файл человека.
    private let persist: Bool

    init(signs: [LearnedSign]? = nil) {
        persist = signs == nil
        if let signs { self.signs = signs; return }
        if let data = try? Data(contentsOf: url),
           let list = try? JSONDecoder().decode([LearnedSign].self, from: data) { self.signs = list }
    }

    private func save() {
        guard persist, !Monitor.isDemo, let data = try? JSONEncoder().encode(signs) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }

    /// Добавляет образцы к жесту с этим словом (или заводит новый).
    func teach(_ phrase: String, samples: [[Double]]) {
        let clean = phrase.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, !samples.isEmpty else { return }
        if let index = signs.firstIndex(where: { $0.phrase.lowercased() == clean.lowercased() }) {
            signs[index].samples = Array((signs[index].samples + samples).suffix(60))
        } else {
            signs.append(LearnedSign(id: UUID().uuidString, phrase: clean, samples: samples))
        }
        save()
    }

    func remove(_ id: String) {
        signs.removeAll { $0.id == id }
        save()
    }

    /// Ближайший знакомый жест: голосуют три ближайших образца. nil — не узнала.
    func classify(_ vector: [Double], threshold: Double = 0.45) -> (sign: LearnedSign, distance: Double)? {
        var scored: [(sign: LearnedSign, distance: Double)] = []
        for sign in signs {
            for sample in sign.samples { scored.append((sign, GestureFeatures.distance(vector, sample))) }
        }
        let nearest = scored.sorted { $0.distance < $1.distance }.prefix(3)
        guard let best = nearest.first, best.distance < threshold else { return nil }
        let votes = nearest.filter { $0.sign.id == best.sign.id }.count
        return votes >= min(2, nearest.count) ? best : nil
    }
}

// MARK: - Распознавание с устойчивостью

/// Сглаживает поток кадров: жест засчитывается, когда держится полсекунды,
/// а тот же жест повторно — только когда руки убраны из кадра.
final class GestureRecognizer {

    enum Event: Equatable {
        case word(String, letter: Bool)
        case control(BuiltInGesture)
        /// Встроенная форма кисти — в режиме «Фраза» это слово, в режиме «Команды» — действие.
        case shape(Handshape)
    }

    private let wave = WaveDetector()
    /// Узнавать ли встроенные формы кисти (выключено — только выученные жесты, как раньше).
    var builtInShapes = true

    private var emissionGate = GestureEmissionGate()
    private var wrists: [(time: TimeInterval, point: CGPoint, scale: CGFloat)] = []
    let book: GestureBook
    /// Насколько похожим должен быть жест на выученный (меньше — строже).
    var threshold: Double = 0.4

    init(book: GestureBook = .shared) { self.book = book }

    func requireNeutral() {
        emissionGate.requireNeutral()
        wrists.removeAll()
    }

    /// Движение запястья за последние 0,4 секунды — в размерах руки.
    func motion(for hands: [Hand], time: TimeInterval) -> CGVector {
        guard let hand = hands.first else { wrists.removeAll(); return .zero }
        wrists.append((time, hand.wrist, hand.scale))
        wrists.removeAll { time - $0.time > 0.4 }
        guard let first = wrists.first, wrists.count > 2 else { return .zero }
        return CGVector(dx: (hand.wrist.x - first.point.x) / hand.scale, dy: (hand.wrist.y - first.point.y) / hand.scale)
    }

    /// Кадр: возвращает событие, если жест устоялся, и что видно сейчас (для подписи).
    func feed(_ hands: [Hand], time: TimeInterval, mirroredFrame: Bool = false) -> (event: Event?, current: String?) {
        let move = motion(for: hands, time: time)
        var label = "—"
        var current: String?
        if hands.isEmpty {
            label = "—"
        } else if let builtIn = hands.compactMap(BuiltInGesture.detect).first {
            label = "#" + builtIn.rawValue
            current = builtIn.rawValue + " " + builtIn.meaning
        } else if let match = book.classify(GestureFeatures.vector(hands, motion: move), threshold: threshold) {
            // Выученный жест важнее встроенного: человек мог научить свою форму.
            label = match.sign.phrase
            current = match.sign.phrase
        } else if builtInShapes, wave.feed(hands, time: time) {
            label = "@" + Handshape.wave.rawValue
            current = Handshape.wave.emoji + " " + Handshape.wave.title
        } else if builtInShapes, let detectedShape = hands.compactMap(Handshape.detect).first,
                  !([.palm, .flat].contains(detectedShape) && hypot(move.dx, move.dy) > 0.25) {
            // Ладонь в движении — это начало помахивания, а не «ладонь».
            // Указательный палец читается в сторону зеркального превью.
            let shape: Handshape
            switch (detectedShape, mirroredFrame) {
            case (.pointLeft, true): shape = .pointRight
            case (.pointRight, true): shape = .pointLeft
            default: shape = detectedShape
            }
            label = "@" + shape.rawValue
            current = shape.emoji + " " + shape.title
        } else {
            label = "?"
        }
        let need = label.hasPrefix("#") ? 9 : 7
        guard emissionGate.accept(label, neutral: hands.isEmpty, needed: need) else { return (nil, current) }
        if label.hasPrefix("#"), let builtIn = BuiltInGesture(rawValue: String(label.dropFirst())) {
            return (.control(builtIn), current)
        }
        if label.hasPrefix("@"), let shape = Handshape(rawValue: String(label.dropFirst())) {
            return (.shape(shape), current)
        }
        return (.word(label, letter: label.count == 1), current)
    }
}

// MARK: - Камера

/// Камера и поиск рук. Кадры не сохраняются: из каждого берутся только точки суставов.
final class GestureCamera: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {

    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "nora.gestures.camera")
    private let request: VNDetectHumanHandPoseRequest = {
        let request = VNDetectHumanHandPoseRequest()
        request.maximumHandCount = 2
        return request
    }()
    private var lastFrame: TimeInterval = 0
    /// Руки и отражение исходного кадра — в главном потоке, ~15 раз в секунду.
    var onHands: (([Hand], Bool) -> Void)?

    static func captureDevicePoint(for visionPoint: CGPoint, mirroredFrame: Bool) -> CGPoint {
        CGPoint(x: mirroredFrame ? 1 - visionPoint.x : visionPoint.x, y: 1 - visionPoint.y)
    }

    /// Запускает камеру. completion: nil — всё хорошо, иначе — что сказать человеку.
    func start(preview: AVCaptureVideoPreviewLayer, completion: @escaping (String?) -> Void) {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            configureAndRun(preview: preview, completion: completion)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { granted in
                DispatchQueue.main.async {
                    if granted { self.configureAndRun(preview: preview, completion: completion) }
                    else { completion("Нет доступа к камере. Разрешите его в «Конфиденциальность» → «Камера».") }
                }
            }
        default:
            completion("Нет доступа к камере. Разрешите его в «Системных настройках» → «Конфиденциальность» → «Камера».")
        }
    }

    private func configureAndRun(preview: AVCaptureVideoPreviewLayer, completion: @escaping (String?) -> Void) {
        queue.async {
            if self.session.inputs.isEmpty {
                guard let device = AVCaptureDevice.default(for: .video),
                      let input = try? AVCaptureDeviceInput(device: device),
                      self.session.canAddInput(input) else {
                    DispatchQueue.main.async { completion("Камера не найдена.") }
                    return
                }
                self.session.beginConfiguration()
                self.session.sessionPreset = .vga640x480
                self.session.addInput(input)
                let output = AVCaptureVideoDataOutput()
                output.alwaysDiscardsLateVideoFrames = true
                output.setSampleBufferDelegate(self, queue: self.queue)
                if self.session.canAddOutput(output) { self.session.addOutput(output) }
                self.session.commitConfiguration()
            }
            // Подключение появляется после добавления камеры. Отражение делает общий слой превью и скелета.
            if let connection = preview.connection, connection.isVideoMirroringSupported {
                connection.automaticallyAdjustsVideoMirroring = false
                connection.isVideoMirrored = false
            }
            self.session.startRunning()
            DispatchQueue.main.async { completion(nil) }
        }
    }

    func stop() {
        queue.async { self.session.stopRunning() }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        let now = CACurrentMediaTime()
        guard now - lastFrame > 1.0 / 15, let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        lastFrame = now
        let handler = VNImageRequestHandler(cvPixelBuffer: pixels, orientation: .up)
        try? handler.perform([request])
        let hands = (request.results ?? []).compactMap(Hand.init)
        let mirroredFrame = connection.isVideoMirrored
        DispatchQueue.main.async { self.onHands?(hands, mirroredFrame) }
    }
}
