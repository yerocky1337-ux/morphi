import Foundation

// MARK: - F29: Home Gateway Setup Wizard & Single-Bot-Mode Guard (Risk R8)

enum GatewayBotMode: String, Codable, CaseIterable, Sendable {
    case disabled
    case localPolling
    case gatewayWebhook

    var title: String {
        switch self {
        case .disabled: return "Выключен"
        case .localPolling: return "Локальный опрос (polling)"
        case .gatewayWebhook: return "Вебхук шлюза (HTTPS)"
        }
    }
}

struct GatewayWizardConfig: Codable, Equatable, Sendable {
    var httpsURL: String
    var botToken: String
    var gatewayAuthToken: String
    var wakeOnLanMAC: String
    var localBotMode: GatewayBotMode
    var remoteBotMode: GatewayBotMode
    var secondaryBotToken: String?

    init(
        httpsURL: String = "",
        botToken: String = "",
        gatewayAuthToken: String = "",
        wakeOnLanMAC: String = "",
        localBotMode: GatewayBotMode = .disabled,
        remoteBotMode: GatewayBotMode = .disabled,
        secondaryBotToken: String? = nil
    ) {
        self.httpsURL = httpsURL
        self.botToken = botToken
        self.gatewayAuthToken = gatewayAuthToken
        self.wakeOnLanMAC = wakeOnLanMAC
        self.localBotMode = localBotMode
        self.remoteBotMode = remoteBotMode
        self.secondaryBotToken = secondaryBotToken
    }
}

struct GatewayDiagnosticItem: Equatable, Sendable {
    enum Severity: String, Sendable { case ok, warning, error }
    let key: String
    let severity: Severity
    let message: String
}

struct GatewayDiagnosticReport: Equatable, Sendable {
    let items: [GatewayDiagnosticItem]
    let reachable: Bool?

    var hasErrors: Bool { items.contains { $0.severity == .error } }
    var isReadyForMiniApp: Bool { !hasErrors && reachable == true }

    var summary: String {
        if isReadyForMiniApp { return "Шлюз готов к работе с Mini App." }
        if hasErrors { return items.first(where: { $0.severity == .error })?.message ?? "Есть ошибки настройки." }
        if reachable == false { return "Связь со шлюзом не подтверждена." }
        return "Проверка конфигурации пройдена. Нажмите «Проверить связь»."
    }
}

enum GatewayWizardValidator {
    static func isValidHTTPSURL(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              url.scheme?.lowercased() == "https",
              let host = url.host, !host.isEmpty else {
            return false
        }
        return true
    }

    static func isValidBotToken(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // Telegram bot token shape: <digits>:<30+ url-safe chars>
        return trimmed.range(of: #"^[0-9]{5,15}:[A-Za-z0-9_-]{20,}$"#, options: .regularExpression) != nil
    }

    static func isValidMAC(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return true } // optional
        return trimmed.range(of: #"^([0-9A-Fa-f]{2}[:\-]){5}[0-9A-Fa-f]{2}$"#, options: .regularExpression) != nil
    }

    /// Strict guard (Risk R8): one Telegram bot token must never run in two modes simultaneously.
    static func hasSingleBotModeConflict(_ config: GatewayWizardConfig) -> Bool {
        guard config.localBotMode != .disabled, config.remoteBotMode != .disabled else {
            return false
        }
        let primary = config.botToken.trimmingCharacters(in: .whitespacesAndNewlines)
        let secondary = (config.secondaryBotToken ?? config.botToken).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !primary.isEmpty else { return false }
        return primary == secondary
    }

    static func validate(
        _ config: GatewayWizardConfig,
        connectivityProbe: ((URL, String) -> Bool)? = nil
    ) -> GatewayDiagnosticReport {
        var items: [GatewayDiagnosticItem] = []

        let urlValid = isValidHTTPSURL(config.httpsURL)
        if urlValid {
            items.append(GatewayDiagnosticItem(key: "https", severity: .ok, message: "HTTPS-адрес указан корректно."))
        } else {
            items.append(GatewayDiagnosticItem(key: "https", severity: .error, message: "Требуется корректный HTTPS-адрес шлюза."))
        }

        if isValidBotToken(config.botToken) {
            items.append(GatewayDiagnosticItem(key: "bot_token", severity: .ok, message: "Формат токена бота корректный."))
        } else if config.localBotMode != .disabled || config.remoteBotMode != .disabled {
            items.append(GatewayDiagnosticItem(key: "bot_token", severity: .error, message: "Некорректный формат токена Telegram-бота."))
        } else {
            items.append(GatewayDiagnosticItem(key: "bot_token", severity: .warning, message: "Токен бота не задан (бот выключен)."))
        }

        let authToken = config.gatewayAuthToken.trimmingCharacters(in: .whitespacesAndNewlines)
        if authToken.count >= 16 {
            items.append(GatewayDiagnosticItem(key: "gateway_token", severity: .ok, message: "Токен доступа шлюза задан."))
        } else {
            items.append(GatewayDiagnosticItem(key: "gateway_token", severity: .error, message: "Токен доступа шлюза должен быть не короче 16 символов."))
        }

        if isValidMAC(config.wakeOnLanMAC) {
            let msg = config.wakeOnLanMAC.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? "Wake-on-LAN не настроен (необязательно)."
                : "MAC-адрес для Wake-on-LAN корректный."
            items.append(GatewayDiagnosticItem(key: "wol", severity: .ok, message: msg))
        } else {
            items.append(GatewayDiagnosticItem(key: "wol", severity: .error, message: "Некорректный MAC-адрес (ожидается AA:BB:CC:DD:EE:FF)."))
        }

        if hasSingleBotModeConflict(config) {
            items.append(GatewayDiagnosticItem(
                key: "single_bot_guard",
                severity: .error,
                message: "Один токен Telegram нельзя использовать одновременно в режимах «\(config.localBotMode.title)» и «\(config.remoteBotMode.title)»."
            ))
        } else {
            items.append(GatewayDiagnosticItem(key: "single_bot_guard", severity: .ok, message: "Конфликта режимов Telegram-бота нет."))
        }

        var reachable: Bool? = nil
        if urlValid, let url = URL(string: config.httpsURL.trimmingCharacters(in: .whitespacesAndNewlines)), let probe = connectivityProbe {
            let ok = probe(url, authToken)
            reachable = ok
            items.append(GatewayDiagnosticItem(
                key: "connectivity",
                severity: ok ? .ok : .error,
                message: ok ? "Шлюз отвечает по HTTPS." : "Шлюз недоступен или отклонил токен."
            ))
        }

        return GatewayDiagnosticReport(items: items, reachable: reachable)
    }
}
