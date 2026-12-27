import Foundation

/// Медиаклавиши и жесты наушников. AirPods при двойном нажатии шлют системе
/// ту же команду, что клавиша ⏭ на клавиатуре, — событие NSSystemDefined
/// (тип 14) с подтипом NX_SUBTYPE_AUX_CONTROL_BUTTONS (8).
/// Разбор чистый: его проверяет Tests/MediaKeys без запуска приложения.
enum MediaKeyCode {

    /// Тип события NSSystemDefined.
    static let systemDefined: UInt32 = 14
    /// Подтип вспомогательных кнопок: громкость, ⏯, ⏭, яркость.
    static let auxSubtype: Int16 = 8

    enum Action: Equatable {
        case playPause
        case next
        case previous
    }

    /// Клавиша ⏯ (16), ⏭ (17), ⏮ (18). nil — клавиша не наша: громкость, яркость, ⌘.
    /// Действие только на нажатие: отпускание нужно лишь чтобы не отдать событие системе.
    static func action(keyCode: Int, down: Bool) -> Action? {
        guard down else { return nil }
        switch keyCode {
        case 16: return .playPause
        case 17: return .next
        case 18: return .previous
        default: return nil
        }
    }

    /// Номер клавиши лежит в старших двух байтах data1.
    static func keyCode(_ data1: Int) -> Int { (data1 & 0xFFFF_0000) >> 16 }

    /// 0xA — нажатие, 0xB — отпускание.
    static func isDown(_ data1: Int) -> Bool { (data1 & 0x0000_FF00) >> 8 == 0xA }
    static func isUp(_ data1: Int) -> Bool { (data1 & 0x0000_FF00) >> 8 == 0xB }
}
