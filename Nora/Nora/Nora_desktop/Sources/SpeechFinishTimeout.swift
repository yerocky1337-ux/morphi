import Foundation

private final class SpeechFinishGate: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Bool, Never>?

    init(_ continuation: CheckedContinuation<Bool, Never>) {
        self.continuation = continuation
    }

    func resolve(_ completed: Bool) {
        lock.lock()
        let pending = continuation
        continuation = nil
        lock.unlock()
        pending?.resume(returning: completed)
    }
}

func waitForSpeechFinish(_ work: Task<Void, Never>, timeoutNanoseconds: UInt64) async -> Bool {
    await withCheckedContinuation { continuation in
        let gate = SpeechFinishGate(continuation)
        Task {
            await work.value
            gate.resolve(true)
        }
        Task {
            try? await Task.sleep(nanoseconds: timeoutNanoseconds)
            gate.resolve(false)
        }
    }
}
