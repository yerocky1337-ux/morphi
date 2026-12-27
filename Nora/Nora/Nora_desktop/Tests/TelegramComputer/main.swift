import Foundation
import IOKit.ps

func check(_ value: @autoclosure () -> Bool, _ message: String) {
    if !value() { fatalError(message) }
}
for raw in ["", "0", "241", "-1", "3.5", "30; shutdown", "999999999999999999999"] {
    check(TelegramComputer.keepAwakeMinutes(raw) == nil, "invalid duration: \(raw)")
}
check(TelegramComputer.keepAwakeMinutes("1") == 1, "lower duration")
check(TelegramComputer.keepAwakeMinutes("240") == 240, "upper duration")
check(TelegramComputer.response(command: "/keepawake 241")!.contains("1 до 240"), "duration boundary")
check(TelegramComputer.response(command: "/battery extra")!.contains("без аргументов"), "battery arguments")
check(TelegramComputer.response(command: "/network extra")!.contains("без аргументов"), "network arguments")
check(TelegramComputer.response(command: "/apps extra")!.contains("без аргументов"), "apps arguments")
check(TelegramComputer.response(command: "/network")!.contains("192.168.1.2"), "network from monitor")
check(TelegramComputer.response(command: "/unknown") == nil, "unknown command")
let battery: [String: Any] = [kIOPSCurrentCapacityKey: 40, kIOPSMaxCapacityKey: 80,
    kIOPSPowerSourceStateKey: kIOPSACPowerValue, kIOPSIsChargingKey: true]
let description = TelegramComputer.batteryDescription(battery)
check(description.contains("50%") && description.contains("адаптера") && description.contains("заряжается"), "battery normalization")
check(TelegramComputer.batteryDescription([kIOPSCurrentCapacityKey: 1, kIOPSMaxCapacityKey: 0]).contains("неизвестен"), "zero capacity")
check(TelegramComputer.batteryDescription([kIOPSCurrentCapacityKey: 200, kIOPSMaxCapacityKey: 100]).contains("100%"), "capacity clamp")
for raw in ["https://t.me/test_bot", "123456:secret", "@@test_bot", "ботbot", "ab", "@", "test-user_bot"] {
    check(!TelegramWakeSettings.isValidBotName(raw), "invalid bot: \(raw)")
}
for raw in ["", "@test_bot", "TestBot", "abc_bot_123bot"] {
    check(TelegramWakeSettings.isValidBotName(raw), "valid bot: \(raw)")
}
print("Telegram computer and wake-name checks passed without power assertions")
