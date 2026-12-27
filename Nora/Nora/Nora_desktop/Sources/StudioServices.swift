import Foundation

struct StudioServiceError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

private final class StudioRedirectPolicy: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

enum StudioServices {
    static let voiceBaseURL = URL(string: "http://127.0.0.1:3900/elevenlabs/v1")!
    static let voiceDownload = URL(string: "https://github.com/debpalash/VoiceStudio/releases/latest")!
    static let resendURL = URL(string: "https://api.resend.com/emails")!
    static let resendSetup = URL(string: "https://resend.com/domains")!

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpShouldSetCookies = false
        config.timeoutIntervalForRequest = 90
        config.timeoutIntervalForResource = 120
        return URLSession(configuration: config, delegate: StudioRedirectPolicy(), delegateQueue: nil)
    }()

    struct Voice: Codable, Identifiable {
        let voice_id: String
        let name: String
        var id: String { voice_id }
    }

    private struct Voices: Decodable { let voices: [Voice] }
    private struct Speech: Encodable { let text: String }
    private struct Email: Encodable {
        let from: String
        let to: [String]
        let subject: String
        let text: String
    }
    private struct Message: Decodable { let id: String }

    static func voices() async throws -> [Voice] {
        let request = URLRequest(url: voiceBaseURL.appendingPathComponent("voices"))
        let data = try await requestData(request, service: "VoiceStudio")
        return try JSONDecoder().decode(Voices.self, from: data).voices
    }

    static func speechRequest(text: String, voice: String) throws -> URLRequest {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean.unicodeScalars.count <= 4_096 else {
            throw StudioServiceError(message: "Введите от 1 до 4096 символов.")
        }
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-")
        guard !voice.isEmpty, voice.unicodeScalars.allSatisfy(allowed.contains) else {
            throw StudioServiceError(message: "Выберите голос из VoiceStudio.")
        }
        let path = voiceBaseURL.appendingPathComponent("text-to-speech").appendingPathComponent(voice)
        let invalidAddress = StudioServiceError(message: "Не удалось создать адрес VoiceStudio.")
        guard var url = URLComponents(url: path, resolvingAgainstBaseURL: false) else { throw invalidAddress }
        url.queryItems = [URLQueryItem(name: "output_format", value: "mp3_44100_128")]
        guard let endpoint = url.url else { throw invalidAddress }
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("audio/mpeg", forHTTPHeaderField: "Accept")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(Speech(text: clean))
        return request
    }

    static func synthesize(text: String, voice: String) async throws -> Data {
        let data = try await requestData(speechRequest(text: text, voice: voice), service: "VoiceStudio")
        guard !data.isEmpty else { throw StudioServiceError(message: "VoiceStudio вернул пустой аудиофайл.") }
        return data
    }

    static func emailRequest(from: String, to: String, subject: String, text: String,
                             key: String, attempt: UUID) throws -> URLRequest {
        let from = from.trimmingCharacters(in: .whitespacesAndNewlines)
        let recipients = to.split(whereSeparator: { $0 == "," || $0 == ";" || $0.isNewline })
            .map { $0.trimmingCharacters(in: .whitespaces) }
        let subject = subject.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, !key.contains(where: \.isWhitespace) else {
            throw StudioServiceError(message: "Добавьте действующий ключ Resend в разделе «Устройство → Ключи».")
        }
        guard looksLikeEmail(from), !recipients.isEmpty, recipients.count <= 50, recipients.allSatisfy(looksLikeEmail) else {
            throw StudioServiceError(message: "Укажите адрес отправителя и от одного до 50 адресов получателей.")
        }
        guard !subject.isEmpty, !subject.contains(where: \.isNewline), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw StudioServiceError(message: "Введите тему и текст письма.")
        }
        var request = URLRequest(url: resendURL)
        request.httpMethod = "POST"
        request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(attempt.uuidString, forHTTPHeaderField: "Idempotency-Key")
        request.httpBody = try JSONEncoder().encode(Email(from: from, to: recipients, subject: subject, text: text))
        return request
    }

    static func sendEmail(from: String, to: String, subject: String, text: String, key: String, attempt: UUID) async throws {
        let request = try emailRequest(from: from, to: to, subject: subject, text: text, key: key, attempt: attempt)
        let response = try await requestData(request, service: "Resend")
        guard let message = try? JSONDecoder().decode(Message.self, from: response), !message.id.isEmpty else {
            throw StudioServiceError(message: "Resend не подтвердил приём письма. Повтори отправку из этого черновика.")
        }
    }

    private static func looksLikeEmail(_ address: String) -> Bool {
        guard !address.contains(where: \.isWhitespace),
              !address.contains(where: { "<>,;".contains($0) }) else { return false }
        let parts = address.split(separator: "@", omittingEmptySubsequences: false)
        return parts.count == 2 && !parts[0].isEmpty && !parts[1].isEmpty
    }

    private static func requestData(_ request: URLRequest, service: String) async throws -> Data {
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            if Task.isCancelled { throw CancellationError() }
            let message = service == "VoiceStudio" ? "Запусти локальный VoiceStudio и проверь, что его API доступен на порту 3900."
                                                  : "Нет ответа от Resend. Проверь подключение к интернету."
            throw StudioServiceError(message: message)
        }
        guard let response = response as? HTTPURLResponse else {
            throw StudioServiceError(message: "Не удалось получить ответ от \(service).")
        }
        switch response.statusCode {
        case 200...299: return data
        case 401, 403:
            let message = service == "Resend" ? "Resend отклонил запрос. Проверь ключ и подтверждение домена отправителя."
                                               : "VoiceStudio ограничил доступ к локальному API."
            throw StudioServiceError(message: message)
        case 429: throw StudioServiceError(message: "\(service) временно ограничил запросы. Попробуй позже.")
        default: throw StudioServiceError(message: "\(service) вернул ошибку HTTP \(response.statusCode).")
        }
    }
}
