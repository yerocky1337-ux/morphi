import Foundation

let source = Data([0, 1, 2, 255])
let request = try GeminiVideoProtocol.request(video: source, key: "test-key")
precondition(request.url?.absoluteString == "https://generativelanguage.googleapis.com/v1beta/interactions")
precondition(request.value(forHTTPHeaderField: "x-goog-api-key") == "test-key")
let body = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String: Any]
let input = body["input"] as! [[String: Any]]
let content = input[0]["content"] as! [[String: Any]]
precondition(body["model"] as? String == "gemini-omni-1.1-flash")
precondition(content[0]["data"] as? String == source.base64EncodedString())
let format = body["response_format"] as! [String: String]
precondition(format["type"] == "video" && format["delivery"] == "inline")
precondition(body["store"] as? Bool == false)

func response(status: String, step: String = "model_output", video: String = "AQID") -> Data {
    let object: [String: Any] = ["status": status, "steps": [["type": step, "content": [["type": "video", "data": video]]]]]
    return try! JSONSerialization.data(withJSONObject: object)
}
precondition(GeminiVideoProtocol.output(from: response(status: "completed")) == Data([1, 2, 3]))
precondition(GeminiVideoProtocol.output(from: response(status: "failed")) == nil)
precondition(GeminiVideoProtocol.output(from: response(status: "completed", step: "user_input")) == nil)
precondition(GeminiVideoProtocol.output(from: response(status: "completed", video: "invalid!")) == nil)
precondition(GeminiVideoProtocol.output(from: Data("{}".utf8)) == nil)
let multiple: [String: Any] = ["status": "completed", "steps": [["type": "model_output", "content": [
    ["type": "video", "mime_type": "video/webm", "data": "AQID"],
    ["type": "video", "mime_type": "video/mp4", "data": "BAUG"]
]]]]
let multiData = try JSONSerialization.data(withJSONObject: multiple)
precondition(GeminiVideoProtocol.output(from: multiData) == Data([4, 5, 6]))
print("Gemini video request and response checks passed")

precondition(AvatarVisionProtocol.supportsKimi(model: "kimi-k3.1-pro", baseURL: "https://api.moonshot.ai/v1"))
precondition(AvatarVisionProtocol.supportsKimi(model: "moonshotai/kimi-k3.1-pro", baseURL: "https://openrouter.ai/api/v1/"))
precondition(!AvatarVisionProtocol.supportsKimi(model: "kimi-k3.1-pro", baseURL: "http://api.moonshot.ai/v1"))
precondition(!AvatarVisionProtocol.supportsKimi(model: "other", baseURL: "https://api.moonshot.ai/v1"))
precondition(!AvatarVisionProtocol.supportsKimi(model: "kimi-k3.1-pro", baseURL: "https://user:pass@api.moonshot.ai/v1"))
let vision = try AvatarVisionProtocol.request(baseURL: "https://api.moonshot.ai/v1", model: "kimi-k3.1-pro", key: "kimi-key", content: [["type": "text", "text": "test"]])!
precondition(vision.url?.absoluteString == "https://api.moonshot.ai/v1/chat/completions")
precondition(vision.value(forHTTPHeaderField: "Authorization") == "Bearer kimi-key")
let recommendation = AvatarVisionProtocol.recommendation("{\"frame\":2,\"exposure\":0.2}", count: 3)
precondition(recommendation?.index == 1 && recommendation?.exposure == 0.2)
precondition(AvatarVisionProtocol.recommendation("{\"frame\":2,\"exposure\":9}", count: 3) == nil)
precondition(AvatarVisionProtocol.recommendation("{\"frame\":4,\"exposure\":0}", count: 3) == nil)
precondition(AvatarVisionProtocol.recommendation("{}", count: 0) == nil)
print("Selected-provider avatar vision checks passed")
