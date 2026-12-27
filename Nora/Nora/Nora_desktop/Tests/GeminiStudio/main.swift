import Foundation
func check(_ b: @autoclosure () -> Bool, _ message: String) { if !b() { fatalError(message) } }
let request = GeminiStudioProtocol.request(kind: .image, prompt: " Нарисуй ", reference: Data([1,2,3]), mime: "image/png", key: "test-key")!
check(request.url!.absoluteString == "https://generativelanguage.googleapis.com/v1beta/interactions", "endpoint")
check(request.value(forHTTPHeaderField: "x-goog-api-key") == "test-key" && !request.url!.absoluteString.contains("test-key"), "key header")
let body = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String: Any]
check(body["model"] as? String == GeminiStudioProtocol.imageModel, "image model")
let blocks = body["input"] as! [[String: Any]]
check(blocks.count == 2 && blocks[1]["mime_type"] as? String == "image/png", "reference")
check(GeminiStudioProtocol.request(kind: .image, prompt: " ", reference: nil, mime: nil, key: "key") == nil, "empty prompt")
let video = GeminiStudioProtocol.request(kind: .video, prompt: "video", reference: nil, mime: nil, key: "key")!
let videoBody = try JSONSerialization.jsonObject(with: video.httpBody!) as! [String: Any]
check(videoBody["model"] as? String == GeminiStudioProtocol.videoModel, "video model")
let response: [String: Any] = ["status": "completed", "steps": [["type": "model_output", "content": [["type": "image", "mime_type": "image/png", "data": Data([1,2,3]).base64EncodedString()]]]]]
let data = try JSONSerialization.data(withJSONObject: response)
if case let .data(decoded, mime)? = GeminiStudioProtocol.output(data, kind: .image) { check(decoded == Data([1,2,3]) && mime == "image/png", "image output") } else { fatalError("image missing") }
let trusted = "https://generativelanguage.googleapis.com/v1beta/files/abc-123:download?alt=media"
check(GeminiStudioProtocol.fileID(trusted) == "abc-123", "valid file URI")
check(GeminiStudioProtocol.fileID("files/abc-123") == "abc-123", "relative file resource")
for uri in ["files/../evil", "files/abc?x=1", "files/abc%2fdef", "files/abc:download", "files/"] {
    check(GeminiStudioProtocol.fileID(uri) == nil, "invalid relative resource")
}
for uri in ["https://evil.example/v1beta/files/abc", "https://generativelanguage.googleapis.com.evil.example/v1beta/files/abc", "http://generativelanguage.googleapis.com/v1beta/files/abc", "https://generativelanguage.googleapis.com/v1beta/files/../x", "https://generativelanguage.googleapis.com/v1beta/files/abc?key=x"] {
    check(GeminiStudioProtocol.fileID(uri) == nil, "untrusted URI")
}
check(GeminiStudioProtocol.fileRequest(id: "../x", download: true, key: "key") == nil, "invalid file ID")
print("GeminiStudioProtocol checks passed")

let pro = GeminiStudioProtocol.request(kind: .image, prompt: "test", reference: nil, mime: nil, key: "fake", model: "gemini-3-pro-image")!
let proBody = try JSONSerialization.jsonObject(with: pro.httpBody!) as! [String: Any]
check(proBody["model"] as? String == "gemini-3-pro-image", "selected generation model")
check(GeminiStudioProtocol.request(kind: .video, prompt: "test", reference: nil, mime: nil, key: "fake", model: "gemini-3-pro-image") == nil, "incompatible mode")
check(GeminiStudioProtocol.request(kind: .image, prompt: "test", reference: nil, mime: nil, key: "fake", model: "chat-model") == nil, "unsupported generation model")
let listing = GeminiStudioProtocol.modelListRequest(key: "fake", pageToken: "a+b/c=?")!
let parts = URLComponents(url: listing.url!, resolvingAgainstBaseURL: false)!
check(parts.queryItems?.first(where: { $0.name == "pageToken" })?.value == "a+b/c=?", "page token encoded")
check(!listing.url!.absoluteString.contains("fake") && listing.value(forHTTPHeaderField: "x-goog-api-key") == "fake", "catalog auth header")
let pageData = try JSONSerialization.data(withJSONObject: ["models": [["name":"models/gemini-3-pro-image"],["name":"models/chat-only"]], "nextPageToken":"next"])
let page = GeminiStudioProtocol.modelPage(pageData)!
check(page.ids == ["gemini-3-pro-image"] && page.next == "next", "catalog filters compatible models")
check(GeminiStudioProtocol.modelPage(Data("{}".utf8)) == nil, "invalid catalog")
print("Studio model selection checks passed")
