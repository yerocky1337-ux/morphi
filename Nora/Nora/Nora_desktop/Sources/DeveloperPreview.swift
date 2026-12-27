import AppKit

// MARK: - Флаг предпросмотра

/// Флаг сборки-предпросмотра; проверки интерфейса — в DeveloperPreviewChecks.swift.
enum DeveloperPreview {
    static var isEnabled: Bool {
        Bundle.main.object(forInfoDictionaryKey: "NoraDeveloperPreview") as? Bool == true
    }
}
