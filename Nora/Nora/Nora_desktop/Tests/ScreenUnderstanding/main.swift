import Foundation

func testScreen() throws {
    enum Failure: Error { case capture, analysis, persistence }
    var calls = 0
    var saved = 0
    var failure: Failure?
    let controller = ScreenUnderstandingController(capture: { target, buffer in
        precondition(buffer.isEmpty)
        calls += 1
        buffer.append(target == .screen ? 1 : 2)
        if failure == .capture { throw Failure.capture }
    }, analyze: { bytes in
        if failure == .analysis { throw Failure.analysis }
        return String(bytes[0])
    }, persist: { bytes in
        precondition(bytes.count == 1 && bytes[0] == 2)
        if failure == .persistence { throw Failure.persistence }
        saved += 1
    })
    precondition(calls == 0)
    let result = try controller.executeCommand(.init(target: .screen))
    precondition(result.text == "1" && !result.persisted && calls == 1 && saved == 0)
    let request = ScreenCaptureRequest(target: .document, allowPersist: true)
    for reason in [Failure.capture, .analysis, .persistence] {
        failure = reason
        do { _ = try controller.executeCommand(request); fatalError() }
        catch let error as Failure { precondition(error == reason && saved == 0) }
    }
    failure = nil
    let document = try controller.executeCommand(request)
    precondition(document.text == "2" && document.persisted && saved == 1 && calls == 5)
    _ = try controller.executeCommand(.init(target: .screen))
    precondition(saved == 1)
}
try testScreen()
print("ScreenUnderstanding OK")
