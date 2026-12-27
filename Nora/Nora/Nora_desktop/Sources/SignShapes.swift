import AppKit

// MARK: - Встроенные жесты: знают без обучения

/// Формы кисти, которые Нора узнаёт сразу, без обучения: по тому, какие пальцы выпрямлены и как стоят.
/// Это общие для языков жестов формы (ладонь, кулак, «люблю тебя», «ОК», V…) и две буквы дактиля
/// с однозначной формой — «В» и «У». Остальные слова и буквы человек учит сам в «Мои жесты».
enum Handshape: String, CaseIterable {
    case wave, palm, fist, pointUp, pointDown, pointLeft, pointRight, victory, three, rock, love, ok, flat, shaka

    var emoji: String {
        switch self {
        case .wave: return "👋"
        case .palm: return "✋"
        case .fist: return "✊"
        case .pointUp: return "☝️"
        case .pointDown: return "👇"
        case .pointLeft: return "👈"
        case .pointRight: return "👉"
        case .victory: return "✌️"
        case .three: return "3️⃣"
        case .rock: return "🤘"
        case .love: return "🤟"
        case .ok: return "👌"
        case .flat: return "🖐"
        case .shaka: return "🤙"
        }
    }

    var title: String {
        switch self {
        case .wave: return "Помахать ладонью"
        case .palm: return "Ладонь, пальцы врозь"
        case .fist: return "Кулак"
        case .pointUp: return "Указательный вверх"
        case .pointDown: return "Указательный вниз"
        case .pointLeft: return "Указать влево"
        case .pointRight: return "Указать вправо"
        case .victory: return "Два пальца, V"
        case .three: return "Три пальца"
        case .rock: return "«Коза»: указательный и мизинец"
        case .love: return "«Люблю тебя»: большой, указательный, мизинец"
        case .ok: return "«ОК»: кольцо из большого и указательного"
        case .flat: return "Ладонь, пальцы вместе, большой прижат (буква «В»)"
        case .shaka: return "Большой и мизинец (буква «У»)"
        }
    }

    /// Слово во фразе: так жест читается в режиме «Фраза».
    var word: String {
        switch self {
        case .wave: return "привет"
        case .palm: return "пять"
        case .fist: return "стоп"
        case .pointUp: return "один"
        case .pointDown: return "вниз"
        case .pointLeft: return "налево"
        case .pointRight: return "направо"
        case .victory: return "мир"
        case .three: return "три"
        case .rock: return "круто"
        case .love: return "люблю тебя"
        case .ok: return "хорошо"
        case .flat: return "в"
        case .shaka: return "у"
        }
    }

    var isLetter: Bool { word.count == 1 }

    /// Узнать форму одной руки. Помахивание — отдельно, по движению (см. WaveDetector).
    static func detect(_ hand: Hand) -> Handshape? {
        let e = (0...4).map(hand.extended)
        let thumb = e[0], index = e[1], middle = e[2], ring = e[3], little = e[4]
        let scale = hand.scale
        let p = hand.points
        let tipsGap = Hand.distance(p[8], p[20]) / scale

        // «ОК»: кончики большого и указательного сомкнуты, три пальца выпрямлены.
        if Hand.distance(p[4], p[8]) < scale * 0.3, middle, ring, little { return .ok }
        if index, middle, ring, little {
            if thumb, tipsGap > 0.75 { return .palm }
            // Пальцы вместе, большой прижат к ладони — буква «В».
            if !thumb || Hand.distance(p[4], p[9]) < scale * 0.55, tipsGap < 0.6 { return .flat }
            return thumb ? .palm : .flat
        }
        if thumb, index, little, !middle, !ring { return .love }
        if index, little, !middle, !ring, !thumb { return .rock }
        if thumb, little, !index, !middle, !ring { return .shaka }
        if index, middle, ring, !little { return .three }
        if index, middle, !ring, !little {
            return Hand.distance(p[8], p[12]) > scale * 0.3 ? .victory : nil
        }
        if index, !middle, !ring, !little {
            // Куда смотрит палец. Кадр камеры не зеркальный: правая сторона человека — левая в кадре.
            let dx = (p[8].x - p[5].x) / scale, dy = (p[8].y - p[5].y) / scale
            if abs(dy) >= abs(dx) { return dy > 0 ? .pointUp : .pointDown }
            return dx < 0 ? .pointRight : .pointLeft
        }
        if !index, !middle, !ring, !little, !thumb { return .fist }
        return nil
    }
}

/// Помахивание ладонью: открытая ладонь, запястье ходит влево-вправо хотя бы дважды за полторы секунды.
final class WaveDetector {
    private var track: [(time: TimeInterval, x: CGFloat, scale: CGFloat)] = []

    func feed(_ hands: [Hand], time: TimeInterval) -> Bool {
        guard let hand = hands.first, Handshape.detect(hand) == .palm || Handshape.detect(hand) == .flat else {
            track.removeAll()
            return false
        }
        track.append((time, hand.wrist.x, hand.scale))
        track.removeAll { time - $0.time > 1.5 }
        return Self.isWave(track.map { ($0.x, $0.scale) })
    }

    /// Чистая проверка по ряду положений запястья: не меньше двух разворотов с размахом от трети руки.
    static func isWave(_ samples: [(x: CGFloat, scale: CGFloat)]) -> Bool {
        guard samples.count >= 6 else { return false }
        var turns = 0, direction = 0
        var anchor = samples[0].x
        for sample in samples.dropFirst() {
            let step = sample.x - anchor
            guard abs(step) > sample.scale * 0.33 else { continue }
            let now = step > 0 ? 1 : -1
            if direction != 0, now != direction { turns += 1 }
            direction = now
            anchor = sample.x
        }
        return turns >= 2
    }
}

// MARK: - Жесты-команды

/// Что делает жест в режиме «Команды».
enum GestureAction: String, CaseIterable {
    case none, playPause, next, previous, volumeUp, volumeDown, mute, musicOn, sleepTimer,
         screenshot, quickNora, heart, hello, telegram

    var title: String {
        switch self {
        case .none: return "Ничего"
        case .playPause: return "Пауза / играть"
        case .next: return "Следующий трек"
        case .previous: return "Предыдущий трек"
        case .volumeUp: return "Громче"
        case .volumeDown: return "Тише"
        case .mute: return "Выключить / включить звук"
        case .musicOn: return "Включить музыку"
        case .sleepTimer: return "Таймер сна на 30 минут"
        case .screenshot: return "Скриншот"
        case .quickNora: return "Быстрый вызов Норы"
        case .heart: return "Сердечко Норе"
        case .hello: return "Поздороваться с Норой"
        case .telegram: return "Открыть Telegram"
        }
    }

    /// Выполнить. Возвращает подпись для экрана.
    @discardableResult
    func run() -> String {
        let monitor = Monitor.shared
        switch self {
        case .none: return ""
        case .playPause: monitor.togglePlay()
        case .next: monitor.nextTrack()
        case .previous: monitor.previousTrack()
        case .volumeUp: monitor.setVolume(min(1, monitor.volume + 0.1))
        case .volumeDown: monitor.setVolume(max(0, monitor.volume - 0.1))
        case .mute: monitor.setMuted(!monitor.isMuted)
        case .musicOn: monitor.handleTranscript("включи музыку")
        case .sleepTimer: monitor.setSleepTimer(minutes: 30)
        case .screenshot: monitor.handleTranscript("сделай скриншот")
        case .quickNora: QuickNora.show()
        case .heart: NotificationCenter.default.post(name: .noraHeart, object: nil)
        case .hello: monitor.handleTranscript("привет")
        case .telegram:
            if let url = URL(string: "tg://") { NSWorkspace.shared.open(url) }
        }
        monitor.logCommand("Жест: " + title)
        return title
    }
}

/// Подборка «жест → команда». Готовая по умолчанию, каждую строку можно поменять.
enum GestureCommands {
    static let defaults: [Handshape: GestureAction] = [
        .palm: .playPause, .pointRight: .next, .pointLeft: .previous, .pointUp: .volumeUp, .pointDown: .volumeDown,
        .fist: .mute, .rock: .musicOn, .victory: .screenshot, .love: .heart, .ok: .quickNora, .shaka: .telegram,
        .three: .sleepTimer, .wave: .hello, .flat: .none,
    ]

    private static let key = "nora_gesture_commands"

    static func action(for shape: Handshape) -> GestureAction {
        let saved = UserDefaults.standard.dictionary(forKey: key) as? [String: String] ?? [:]
        return saved[shape.rawValue].flatMap(GestureAction.init(rawValue:)) ?? defaults[shape] ?? .none
    }

    static func set(_ action: GestureAction, for shape: Handshape) {
        var saved = UserDefaults.standard.dictionary(forKey: key) as? [String: String] ?? [:]
        saved[shape.rawValue] = action.rawValue
        UserDefaults.standard.set(saved, forKey: key)
    }

    static func reset() { UserDefaults.standard.removeObject(forKey: key) }
}

extension Notification.Name {
    /// Сердечко Норе — от жеста или кнопки.
    static let noraHeart = Notification.Name("noraHeart")
}

extension Hand {
    /// Служебно для самотеста: развести кончики указательного и среднего в стороны (V).
    func spreading() -> Hand {
        var copy = self
        for joint in 6...8 { copy.points[joint].x -= CGFloat(joint - 5) * 0.012 }
        for joint in 10...12 { copy.points[joint].x += CGFloat(joint - 9) * 0.012 }
        return copy
    }
}
