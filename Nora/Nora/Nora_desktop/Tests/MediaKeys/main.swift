import AppKit
import Foundation

// Проверка разбора медиаклавиш и того, что Нора действительно их слышит.
// Без Monitor.swift: файл собирается с Sources/MediaKeys.swift и Sources/MediaKeyCode.swift.

// 1. Разбор.
precondition(MediaKeyCode.action(keyCode: 16, down: true) == .playPause, "⏯")
precondition(MediaKeyCode.action(keyCode: 17, down: true) == .next, "⏭")
precondition(MediaKeyCode.action(keyCode: 18, down: true) == .previous, "⏮")
precondition(MediaKeyCode.action(keyCode: 0, down: true) == nil, "громкость — не наша")
precondition(MediaKeyCode.action(keyCode: 17, down: false) == nil, "отпускание — не действие")
precondition(MediaKeyCode.keyCode(17 << 16 | 0xA00) == 17, "номер клавиши")
precondition(MediaKeyCode.isDown(17 << 16 | 0xA00), "нажатие")
precondition(MediaKeyCode.isUp(17 << 16 | 0xB00), "отпускание")

// 2. Приём событий. Как жест AirPods: то же NSSystemDefined-событие, что и ⏭ на клавиатуре.
var received: [MediaKeyCode.Action] = []
MediaKeys.shared.canHandle = { true }
MediaKeys.shared.perform = { received.append($0) }
MediaKeys.shared.start()

guard MediaKeys.shared.isListening else {
    print("MediaKeys: разбор ок, приём событий пропущен — нет доступа «Мониторинг ввода»")
    exit(0)
}

func post(_ keyCode: Int) {
    for down in [true, false] {
        let flags = down ? 0xA00 : 0xB00
        let data1 = keyCode << 16 | flags
        guard let event = NSEvent.otherEvent(with: .systemDefined, location: .zero,
                                             modifierFlags: NSEvent.ModifierFlags(rawValue: UInt(flags)),
                                             timestamp: 0, windowNumber: 0, context: nil,
                                             subtype: 8, data1: data1, data2: -1) else { continue }
        event.cgEvent?.post(tap: .cghidEventTap)
        usleep(20_000)
    }
}

post(17)  // следующий
post(18)  // предыдущий
post(16)  // плей/пауза
post(0)   // громкость — мимо

RunLoop.current.run(until: Date().addingTimeInterval(0.3))
precondition(MediaKeys.shared.consumedRecently(), "мост должен знать, что команду уже выполнили")

RunLoop.current.run(until: Date().addingTimeInterval(0.9))
precondition(received == [.next, .previous, .playPause], "получено: \(received)")
print("MediaKeys: \(received) — громкость пропущена, мост предупреждён")
