import Foundation

@MainActor
final class LegacySpeechCompletion {
    private var continuation: CheckedContinuation<String, Never>?
    private var timeoutTask: Task<Void, Never>?
    private var cancelRecognition: (() -> Void)?

    init(_ continuation: CheckedContinuation<String, Never>) {
        self.continuation = continuation
    }

    func arm(timeout: TimeInterval, cancel: @escaping () -> Void) {
        cancelRecognition = cancel
        timeoutTask = Task { @MainActor in
            do {
                try await Task.sleep(nanoseconds: UInt64(max(0, timeout) * 1_000_000_000))
            } catch {
                return
            }
            finish("таймаут \(Int(timeout)) с", timedOut: true)
        }
    }

    func finish(_ text: String, timedOut: Bool = false) {
        guard let continuation else { return }
        self.continuation = nil
        timeoutTask?.cancel()
        timeoutTask = nil
        let cancel = cancelRecognition
        cancelRecognition = nil
        if timedOut { cancel?() }
        continuation.resume(returning: text)
    }
}
