import Foundation

// All requests, including unexpected ones, terminate inside this protocol.
final class MockURLProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let url = request.url!
        let route = url.lastPathComponent
        if route == "timeout" {
            client?.urlProtocol(self, didFailWithError: URLError(.timedOut))
            return
        }
        let response = HTTPURLResponse(url: url, statusCode: Int(route) ?? 200,
                                       httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": "text/event-stream"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        if route == "pending" { return }
        let body: String
        switch route {
        case "stream":
            body = "data: {\"choices\":[{\"delta\":{\"content\":\"Привет\"}}]}\r\n\r\n"
                + "data: {\"choices\":[{\"delta\":{\"content\":\"!\"}}]}\n\ndata: [DONE]\n\ndata: broken\n\n"
        case "invalid": body = "data: {\n\n"
        case "empty", "429", "500": body = ""
        default: fatalError("Unexpected mock route")
        }
        // Split even UTF-8 code points and CRLF pairs.
        for byte in body.utf8 { client?.urlProtocol(self, didLoad: Data([byte])) }
        client?.urlProtocolDidFinishLoading(self)
    }
}

enum StreamOutcome: Equatable {
    case complete(String), empty, invalid, http(Int), timeout
}

func readStream(_ route: String) async throws -> StreamOutcome {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [MockURLProtocol.self]
    config.timeoutIntervalForResource = 5
    let session = URLSession(configuration: config)
    defer { session.invalidateAndCancel() }
    do {
        let (bytes, response) = try await session.bytes(from: URL(string: "https://mock.invalid/" + route)!)
        let status = (response as! HTTPURLResponse).statusCode
        guard status == 200 else { return .http(status) }
        var line = Data()
        var payload: [String] = []
        var text = ""
        for try await byte in bytes {
            if byte != 10 { line.append(byte); continue }
            if line.last == 13 { line.removeLast() }
            guard let field = String(data: line, encoding: .utf8) else { return .invalid }
            line.removeAll(keepingCapacity: true)
            if field.hasPrefix("data:") {
                payload.append(field.dropFirst(5).trimmingCharacters(in: .whitespaces))
            }
            guard field.isEmpty, !payload.isEmpty else { continue }
            let event = payload.joined(separator: "\n")
            payload.removeAll()
            if event == "[DONE]" { return .complete(text) }
            guard let json = try? JSONSerialization.jsonObject(with: Data(event.utf8)) as? [String: Any],
                  let choices = json["choices"] as? [[String: Any]],
                  let delta = choices.first?["delta"] as? [String: String],
                  let token = delta["content"] else { return .invalid }
            text += token
        }
        return text.isEmpty && line.isEmpty && payload.isEmpty ? .empty : .invalid
    } catch let error as URLError where error.code == .timedOut {
        return .timeout
    }
}

let cases: [(String, StreamOutcome)] = [
    ("stream", .complete("Привет!")), ("invalid", .invalid), ("empty", .empty),
    ("timeout", .timeout), ("429", .http(429)), ("500", .http(500))
]
for (route, expected) in cases {
    let actual = try await readStream(route)
    precondition(actual == expected, "\(route): \(actual)")
}
// Wait for response headers before cancelling a live request.
let config = URLSessionConfiguration.ephemeral
config.protocolClasses = [MockURLProtocol.self]
let session = URLSession(configuration: config)
let (pending, _) = try await session.bytes(from: URL(string: "https://mock.invalid/pending")!)
pending.task.cancel()
do {
    for try await _ in pending { fatalError("Unexpected data") }
    fatalError("Expected cancellation")
} catch let error as URLError where error.code == .cancelled {
} catch is CancellationError {}
session.invalidateAndCancel()
print("NetworkLayer PASS")
