import AppKit
import AVFoundation
import UniformTypeIdentifiers

/// Edits a user-selected video with the Gemini key already used by Nora.
final class GeminiAvatarVideo: NSObject, URLSessionTaskDelegate {
    private static var active: GeminiAvatarVideo?
    private let window: NSWindow
    private var task: URLSessionDataTask?
    private var session: URLSession?
    private var cancelled = false

    static func start() {
        guard active == nil else { return }
        let provider = AIProviders.current
        if AvatarVisionProtocol.supportsKimi(model: provider.model, baseURL: provider.baseURL) {
            guard let key = AIProviders.key(of: provider), !key.isEmpty else {
                showError("Добавьте ключ выбранной модели в настройках ИИ Норы.")
                return
            }
            VideoAvatarProgress.start()
            return
        }
        guard provider.id == "gemini",
              provider.baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/")) == "https://generativelanguage.googleapis.com/v1beta/openai",
              let key = AIProviders.key(of: provider), !key.isEmpty else {
            let alert = NSAlert()
            alert.messageText = "Создать аватар из видео"
            alert.informativeText = "Выбранная модель не поддерживает этот способ обработки в Норе или её ключ не сохранён. Можно создать аватар на Mac из кадров видео."
            alert.addButton(withTitle: "Создать на Mac")
            alert.addButton(withTitle: "Отмена")
            if alert.runModal() == .alertFirstButtonReturn { VideoAvatarProgress.start() }
            return
        }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.mpeg4Movie]
        panel.allowsMultipleSelection = false
        panel.message = "Выберите MP4 до 10 секунд и 12 МБ. Лучше использовать видео с неподвижной камерой."
        panel.prompt = "Выбрать видео"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let duration = CMTimeGetSeconds(AVURLAsset(url: url).duration)
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard duration.isFinite, duration > 0.3, duration <= 10, size > 0, size <= 12 * 1024 * 1024 else {
            showError("Нужно читаемое видео MP4 длительностью до 10 секунд и размером до 12 МБ.")
            return
        }
        let alert = NSAlert()
        alert.messageText = "Улучшить видео с Gemini?"
        alert.informativeText = "Выбранное видео будет отправлено в Google Gemini с ключом, который уже подключён к Норе. Генерация может быть платной и недоступной для вашего аккаунта или региона. Результат может отличаться от исходного образа."
        alert.addButton(withTitle: "Отправить и улучшить")
        alert.addButton(withTitle: "Отмена")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let controller = GeminiAvatarVideo()
        active = controller
        controller.window.center()
        controller.window.makeKeyAndOrderFront(nil)
        controller.generate(url: url, key: key)
    }

    private override init() {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 140),
                          styleMask: [.titled], backing: .buffered, defer: false)
        window.title = "Gemini · видео для аватара"
        window.isReleasedWhenClosed = false
        super.init()
        let stack = NSStackView.vertical(spacing: 12, alignment: .leading)
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 16, right: 20)
        window.contentView = stack
        stack.addArrangedSubview(makeLabel("Gemini обрабатывает видео…", font: Theme.text(13, .medium)))
        stack.addArrangedSubview(makeLabel("Это может занять несколько минут.", font: Theme.text(11), color: Theme.textMuted))
        stack.addArrangedSubview(makePillButton("Отмена", height: 28, target: self, action: #selector(cancel)))
    }

    private func generate(url: URL, key: String) {
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let bytes = try Data(contentsOf: url, options: .mappedIfSafe)
                guard !bytes.isEmpty, bytes.count <= 12 * 1024 * 1024 else { throw AgentError(message: "Видео слишком большое или пустое.") }
                let request = try GeminiVideoProtocol.request(video: bytes, key: key)
                DispatchQueue.main.async {
                    guard !self.cancelled else { return }
                    let session = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: nil)
                    self.session = session
                    let task = session.dataTask(with: request) { data, response, error in
                        DispatchQueue.main.async { self.finish(data: data, response: response, error: error) }
                    }
                    self.task = task
                    task.resume()
                }
            } catch {
                DispatchQueue.main.async { self.finishError("Не удалось прочитать выбранное видео.") }
            }
        }
    }

    private func finish(data: Data?, response: URLResponse?, error: Error?) {
        guard !cancelled else { return }
        guard error == nil, let response = response as? HTTPURLResponse else {
            finishError("Не удалось связаться с Google Gemini. Проверьте интернет и попробуйте снова.")
            return
        }
        guard (200..<300).contains(response.statusCode) else {
            finishError("Google Gemini вернул ошибку HTTP \(response.statusCode). Проверьте ключ, доступ к модели, регион и баланс Google AI Studio.")
            return
        }
        guard let data, let video = GeminiVideoProtocol.output(from: data) else {
            finishError("Gemini не вернул готовое видео. Проверьте доступность модели и попробуйте другое видео.")
            return
        }
        let output = FileManager.default.temporaryDirectory.appendingPathComponent("nora-gemini-\(UUID().uuidString).mp4")
        do {
            try video.write(to: output, options: .atomic)
            guard !AVURLAsset(url: output).tracks(withMediaType: .video).isEmpty else {
                try? FileManager.default.removeItem(at: output)
                finishError("Gemini вернул файл без видеодорожки. Попробуйте ещё раз.")
                return
            }
            close()
            VideoAvatarProgress.start(with: output, removeAfterProcessing: true)
        } catch {
            finishError("Не удалось сохранить видео для создания аватара.")
        }
    }

    @objc private func cancel() {
        cancelled = true
        task?.cancel()
        close()
        Monitor.shared.toast("Запрос отменён. Если Google уже начал обработку, списание всё ещё возможно.")
    }

    private func finishError(_ message: String) {
        guard !cancelled else { return }
        close()
        Self.showError(message)
    }

    private func close() {
        session?.invalidateAndCancel()
        window.orderOut(nil)
        Self.active = nil
    }

    private static func showError(_ message: String) {
        let alert = NSAlert()
        alert.messageText = "Не удалось улучшить видео"
        alert.informativeText = message
        alert.addButton(withTitle: "ОК")
        alert.runModal()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
