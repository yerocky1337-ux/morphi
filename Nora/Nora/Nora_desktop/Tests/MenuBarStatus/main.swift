import Foundation

func check(_ condition: Bool, _ message: String) {
    precondition(condition, "FAIL: \(message)")
}

// 1. Locked snapshot hides details.
let locked = MenuBarStatusFormatter.present(MenuBarSnapshot(
    isLocked: true,
    activeTimerRemainingSeconds: 90,
    modelProviderName: "OpenAI",
    modelName: "gpt-4o"
))
check(locked.symbolName == "lock", "Locked icon must be lock")
check(locked.compactTitle.isEmpty, "Locked title must hide timer")

// 2. Active timer formats compact countdown.
let timer = MenuBarStatusFormatter.present(MenuBarSnapshot(
    isListening: false,
    isMicMuted: false,
    activeTimerRemainingSeconds: 125,
    activeTimerLabel: "Чай",
    modelProviderName: "Ollama",
    modelName: "llama3",
    modelReady: true
))
check(timer.symbolName == "timer", "Expected timer symbol")
check(timer.compactTitle == "02:05", "Unexpected compact countdown: \(timer.compactTitle)")
check(timer.timerLine == "Таймер (Чай): 02:05", "Unexpected timer line")
check(timer.modelLine.contains("Ollama · llama3"), "Model line should include provider and model")

// 3. Hour countdown.
check(MenuBarStatusFormatter.formatCountdown(3661) == "1:01:01", "Unexpected hour countdown")

// 4. Mic muted state.
let muted = MenuBarStatusFormatter.present(MenuBarSnapshot(isMicMuted: true, modelReady: false))
check(muted.symbolName == "mic.slash", "Expected mic.slash")
check(muted.micLine == "Микрофон: выключен", "Unexpected muted mic line")

print("PASS: MenuBarStatus tests passed")
