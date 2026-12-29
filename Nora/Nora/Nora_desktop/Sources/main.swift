import AppKit

// MARK: - Точка входа

prepareForLaunch()

/// Время старта процесса — для служебного замера скорости запуска.
let launchClock = CACurrentMediaTime()
let application = NSApplication.shared
// Точка входа уже выполняется в главном потоке — говорим об этом компилятору.
MainActor.assumeIsolated {
    let delegate = AppDelegate()
    application.delegate = delegate
    application.setActivationPolicy(.regular)
    Theme.applyAppearance()
    withExtendedLifetime(delegate) { application.run() }
}
