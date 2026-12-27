import Foundation

/// Ошибка с готовым текстом для человека — помощник показывает его как есть.
struct AgentError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}
