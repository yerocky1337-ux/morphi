import Foundation

struct ScreenCaptureRequest: Sendable {
    enum Target: Sendable { case screen, document }
    let target: Target
    let allowPersist: Bool

    init(target: Target, allowPersist: Bool = false) {
        self.target = target
        self.allowPersist = allowPersist
    }
}

struct ScreenContextResponse: Equatable, Sendable {
    let text: String
    let persisted: Bool
}

struct ScreenUnderstandingController {
    // Capture must fill the supplied buffer in memory. Consumers borrow its bytes
    // synchronously and must not retain copies outside the consented save action.
    typealias Capture = (ScreenCaptureRequest.Target, inout Data) throws -> Void
    typealias Analyze = (UnsafeRawBufferPointer) throws -> String
    typealias Persist = (UnsafeRawBufferPointer) throws -> Void

    private let capture: Capture
    private let analyze: Analyze
    private let persist: Persist?

    init(capture: @escaping Capture, analyze: @escaping Analyze, persist: Persist? = nil) {
        self.capture = capture
        self.analyze = analyze
        self.persist = persist
    }

    func executeCommand(_ request: ScreenCaptureRequest) throws -> ScreenContextResponse {
        var frame = Data()
        defer {
            frame.resetBytes(in: frame.indices)
            frame.removeAll(keepingCapacity: false)
        }
        try capture(request.target, &frame)
        guard !frame.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
        let text = try frame.withUnsafeBytes(analyze)
        if request.allowPersist, let persist {
            try frame.withUnsafeBytes(persist)
            return ScreenContextResponse(text: text, persisted: true)
        }
        return ScreenContextResponse(text: text, persisted: false)
    }
}
