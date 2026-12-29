import Foundation

func check(_ condition: Bool, _ message: String) {
    precondition(condition, "FAIL: \(message)")
}

let validConfig = GatewayWizardConfig(
    httpsURL: "https://nora.example.com/gateway",
    botToken: "123456789:ABCDEFGHIJKLMNOPQRSTUVWXYZ1234",
    gatewayAuthToken: "super-secret-gateway-token-2026",
    wakeOnLanMAC: "AA:BB:CC:DD:EE:FF",
    localBotMode: .disabled,
    remoteBotMode: .gatewayWebhook
)

let okReport = GatewayWizardValidator.validate(validConfig) { url, token in
    url.scheme == "https" && token.count >= 16
}
check(!okReport.hasErrors, "Valid config must have no errors: \(okReport.items)")
check(okReport.isReadyForMiniApp, "Valid reachable config should be ready for Mini App")

// Reject HTTP URL.
var httpConfig = validConfig
httpConfig.httpsURL = "http://nora.example.com/gateway"
check(GatewayWizardValidator.validate(httpConfig).hasErrors, "HTTP URL must be rejected")

// Enforce single-bot-single-mode guard (Risk R8).
var conflictConfig = validConfig
conflictConfig.localBotMode = .localPolling
conflictConfig.remoteBotMode = .gatewayWebhook
check(GatewayWizardValidator.hasSingleBotModeConflict(conflictConfig), "Same token in two modes must conflict")
let conflictReport = GatewayWizardValidator.validate(conflictConfig)
check(conflictReport.items.contains { $0.key == "single_bot_guard" && $0.severity == .error }, "Conflict must report error")

// Distinct tokens allowed.
conflictConfig.secondaryBotToken = "987654321:ZYXWVUTSRQPONMLKJIHGFEDCBA9876"
check(!GatewayWizardValidator.hasSingleBotModeConflict(conflictConfig), "Different tokens must not conflict")

// Invalid MAC rejected.
var badMAC = validConfig
badMAC.wakeOnLanMAC = "not-a-mac"
check(GatewayWizardValidator.validate(badMAC).hasErrors, "Invalid MAC must be rejected")

// Short gateway token rejected.
var shortToken = validConfig
shortToken.gatewayAuthToken = "short"
check(GatewayWizardValidator.validate(shortToken).hasErrors, "Short gateway token must be rejected")

print("PASS: GatewayWizard tests passed")
