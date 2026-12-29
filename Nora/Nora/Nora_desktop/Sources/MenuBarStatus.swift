import Foundation

// MARK: - F32: Menu Bar Status Formatter (Mic, Timer, Model)

struct MenuBarSnapshot: Equatable, Sendable {
    var isLocked: Bool
    var isListening: Bool
    var isMicMuted: Bool
    var isThinking: Bool
    var isQuietMode: Bool
    var activeTimerRemainingSeconds: Int?
    var activeTimerLabel: String?
    var modelProviderName: String
    var modelName: String
    var modelReady: Bool

    init(
        isLocked: Bool = false,
        isListening: Bool = false,
        isMicMuted: Bool = false,
        isThinking: Bool = false,
        isQuietMode: Bool = false,
        activeTimerRemainingSeconds: Int? = nil,
        activeTimerLabel: String? = nil,
        modelProviderName: String = "",
        modelName: String = "",
        modelReady: Bool = true
    ) {
        self.isLocked = isLocked
        self.isListening = isListening
        self.isMicMuted = isMicMuted
        self.isThinking = isThinking
        self.isQuietMode = isQuietMode
        self.activeTimerRemainingSeconds = activeTimerRemainingSeconds
        self.activeTimerLabel = activeTimerLabel
        self.modelProviderName = modelProviderName
        self.modelName = modelName
        self.modelReady = modelReady
    }
}

struct MenuBarPresentation: Equatable, Sendable {
    let symbolName: String
    let toolTip: String
    let compactTitle: String
    let micLine: String
    let timerLine: String
    let modelLine: String
}

enum MenuBarStatusFormatter {
    static func formatCountdown(_ totalSeconds: Int) -> String {
        let clamped = max(0, totalSeconds)
        let hours = clamped / 3600
        let minutes = (clamped % 3600) / 60
        let seconds = clamped % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%02d:%02d", minutes, seconds)
    }

    static func present(_ snapshot: MenuBarSnapshot) -> MenuBarPresentation {
        if snapshot.isLocked {
            return MenuBarPresentation(
                symbolName: "lock",
                toolTip: "Нора заблокирована",
                compactTitle: "",
                micLine: "Микрофон: скрыто (блокировка)",
                timerLine: "Таймер: скрыто (блокировка)",
                modelLine: "Модель: скрыто (блокировка)"
            )
        }

        let symbol: String
        let tip: String
        if snapshot.isListening {
            symbol = "waveform"
            tip = "Нора слушает"
        } else if snapshot.isThinking {
            symbol = "ellipsis.bubble"
            tip = "Нора думает"
        } else if snapshot.activeTimerRemainingSeconds != nil {
            symbol = "timer"
            tip = "Таймер запущен"
        } else if snapshot.isMicMuted {
            symbol = "mic.slash"
            tip = "Микрофон выключен"
        } else if snapshot.isQuietMode {
            symbol = "moon"
            tip = "Не беспокоить"
        } else {
            symbol = "sparkles"
            tip = "Нора"
        }

        let compactTitle: String
        if let remaining = snapshot.activeTimerRemainingSeconds, remaining > 0 {
            compactTitle = formatCountdown(remaining)
        } else {
            compactTitle = ""
        }

        let micLine: String
        if snapshot.isMicMuted {
            micLine = "Микрофон: выключен"
        } else if snapshot.isListening {
            micLine = "Микрофон: слушает"
        } else {
            micLine = "Микрофон: готов"
        }

        let timerLine: String
        if let remaining = snapshot.activeTimerRemainingSeconds {
            let label = snapshot.activeTimerLabel?.trimmingCharacters(in: .whitespacesAndNewlines)
            if let label, !label.isEmpty {
                timerLine = "Таймер (\(label)): \(formatCountdown(remaining))"
            } else {
                timerLine = "Таймер: \(formatCountdown(remaining))"
            }
        } else {
            timerLine = "Таймер: нет активных"
        }

        let modelDesc = [snapshot.modelProviderName, snapshot.modelName]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
        let modelLine: String
        if modelDesc.isEmpty {
            modelLine = snapshot.modelReady ? "Модель: не выбрана" : "Модель: требуется настройка"
        } else {
            modelLine = snapshot.modelReady ? "Модель: \(modelDesc) (готова)" : "Модель: \(modelDesc) (ошибка)"
        }

        return MenuBarPresentation(
            symbolName: symbol,
            toolTip: tip,
            compactTitle: compactTitle,
            micLine: micLine,
            timerLine: timerLine,
            modelLine: modelLine
        )
    }
}
