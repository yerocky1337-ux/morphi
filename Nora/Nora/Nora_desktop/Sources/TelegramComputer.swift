import AppKit
import IOKit.ps
import IOKit.pwr_mgt

enum TelegramComputer {
    private static var assertion: IOPMAssertionID?
    private static var awakeUntil: Date?

    static var awakeDescription: String {
        guard assertion != nil, let until = awakeUntil, until > Date() else {
            return "Нора не удерживает Mac от автосна."
        }
        return "Автосон отложен ещё на \(max(1, Int(ceil(until.timeIntervalSinceNow / 60)))) мин."
    }

    static func stopKeepAwake() {
        if let assertion { IOPMAssertionRelease(assertion) }
        assertion = nil
        awakeUntil = nil
    }

    static func response(command: String) -> String? {
        let parts = command.split(maxSplits: 1, whereSeparator: { $0.isWhitespace })
        guard let first = parts.first else { return nil }
        let name = first.lowercased()
        let argument = parts.count > 1 ? String(parts[1]).trimmingCharacters(in: .whitespacesAndNewlines) : ""
        switch name {
        case "/battery":
            guard argument.isEmpty else { return "Используйте /battery без аргументов." }
            guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
                  let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else {
                return "Не удалось прочитать состояние батареи."
            }
            for source in sources {
                guard let item = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                      item[kIOPSTypeKey] as? String == kIOPSInternalBatteryType else { continue }
                return batteryDescription(item)
            }
            return "Встроенная батарея не найдена. На настольном Mac это нормально."
        case "/network":
            guard argument.isEmpty else { return "Используйте /network без аргументов." }
            let monitor = Monitor.shared
            return "🌐 Сеть Mac\nЛокальный IP: \(monitor.localIP)\n"
                + String(format: "Приём: %.2f МБ/с\nОтдача: %.2f МБ/с", monitor.downloadMBs, monitor.uploadMBs)
                + "\nЭто текущий обмен данными, а не тест скорости интернета."
        case "/apps":
            guard argument.isEmpty else { return "Используйте /apps без аргументов." }
            let apps = Monitor.shared.runningApplications().map(\.name)
            if apps.isEmpty { return "Запущенных приложений с окнами не найдено." }
            return "🪟 Открытые приложения\n" + apps.prefix(20).map { "• " + String($0.prefix(100)) }.joined(separator: "\n")
                + (apps.count > 20 ? "\nЕщё \(apps.count - 20) — на Mac." : "")
        case "/keepawake":
            if argument.isEmpty { return awakeDescription + "\n/keepawake 30 — отложить автосон на 30 мин\n/keepawake off — отключить" }
            if argument.lowercased() == "off" {
                stopKeepAwake()
                return "Нора больше не удерживает Mac от автосна."
            }
            guard let minutes = keepAwakeMinutes(argument) else { return "Укажите от 1 до 240 минут: /keepawake 30. Отключить: /keepawake off" }
            let properties: [String: Any] = [
                kIOPMAssertionTypeKey: kIOPMAssertionTypePreventUserIdleSystemSleep,
                kIOPMAssertionNameKey: "Nora · Telegram",
                kIOPMAssertionLevelKey: kIOPMAssertionLevelOn,
                kIOPMAssertionTimeoutKey: Double(minutes * 60),
                kIOPMAssertionTimeoutActionKey: kIOPMAssertionTimeoutActionRelease,
            ]
            var next: IOPMAssertionID = 0
            guard IOPMAssertionCreateWithProperties(properties as CFDictionary, &next) == kIOReturnSuccess else {
                return "macOS не разрешила отложить автосон. Прежний срок, если он был, сохранён."
            }
            stopKeepAwake()
            assertion = next
            awakeUntil = Date().addingTimeInterval(Double(minutes * 60))
            Monitor.shared.logCommand("Telegram: автосон отложен на \(minutes) мин")
            return "☕ Автосон отложен на \(minutes) мин. Экран может погаснуть. Закрытие крышки, сон вручную и разряд батареи по-прежнему могут усыпить Mac."
        default: return nil
        }
    }

    static func keepAwakeMinutes(_ text: String) -> Int? {
        guard let minutes = Int(text), (1...240).contains(minutes) else { return nil }
        return minutes
    }

    static func batteryDescription(_ item: [String: Any]) -> String {
        let current = (item[kIOPSCurrentCapacityKey] as? NSNumber)?.doubleValue
        let maximum = (item[kIOPSMaxCapacityKey] as? NSNumber)?.doubleValue
        let percent: String
        if let current, let maximum, current.isFinite, maximum.isFinite, maximum > 0 {
            percent = String(format: "%.0f%%", min(100, max(0, current / maximum * 100)))
        } else { percent = "заряд неизвестен" }
        let ac = item[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue
        let charging = item[kIOPSIsChargingKey] as? Bool == true
        return "🔋 Батарея: \(percent)\n\(ac ? "Питание от адаптера" : "Питание от батареи")\(charging ? " · заряжается" : "")"
    }
}
