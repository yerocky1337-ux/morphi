import AppKit
import PDFKit
import UniformTypeIdentifiers

/// The citation is attached locally after review. Local paths and URL query strings stay private.
enum ReadingImport {
    private static let cap = 30000
    @MainActor private static var job: Task<Void, Never>?

    @MainActor static func file() {
        guard !AppLock.shared.isLocked else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf, .plainText]
        panel.message = "Выберите PDF с текстом или текстовый файл до 20 МБ. Перед отправкой Нора покажет отрывок."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        load { try read(url) }
    }

    @MainActor static func link() {
        guard !AppLock.shared.isLocked else { return }
        let dialog = NSAlert()
        dialog.messageText = "Конспект по ссылке"
        dialog.informativeText = "Нора загрузит статью с сайта. Перед отправкой модели можно проверить текст."
        let address = NSTextField(frame: NSRect(x: 0, y: 0, width: 360, height: 32))
        address.placeholderString = "https://…"
        address.setAccessibilityLabel("Ссылка на статью")
        dialog.accessoryView = address
        dialog.window.initialFirstResponder = address
        dialog.addButton(withTitle: "Загрузить")
        dialog.addButton(withTitle: "Отмена")
        guard dialog.runModal() == .alertFirstButtonReturn else { return }
        guard let url = URL(string: address.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)),
              MusicDiscovery.isWebsite(url) else {
            Monitor.shared.toast("Введите ссылку HTTPS на статью.")
            return
        }
        load { try await article(url) }
    }

    @MainActor static func cancel() {
        job?.cancel()
        job = nil
    }

    @MainActor private static func load(_ work: @escaping @Sendable () async throws -> (String, String)) {
        guard !AppLock.shared.isLocked else { return }
        cancel()
        Monitor.shared.toast("Готовлю текст для просмотра…")
        let worker = Task.detached(priority: .userInitiated, operation: work)
        job = Task {
            defer { if !Task.isCancelled { job = nil } }
            do {
                let (raw, citation) = try await withTaskCancellationHandler(operation: {
                    try await worker.value
                }, onCancel: { worker.cancel() })
                guard !Task.isCancelled, !AppLock.shared.isLocked else { return }
                let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { throw ScreenText.Failure.empty }
                let excerpt = String(text.prefix(cap)) + (text.count > cap ? "\n[Текст сокращён]" : "")
                guard ScreenText.prepared(excerpt) != nil else { throw ScreenText.Failure.unreadable }
                CapturePanel.shared.present(excerpt, action: .digest, citation: citation)
            } catch {
                if !Task.isCancelled, !AppLock.shared.isLocked {
                    Monitor.shared.toast("Не удалось извлечь текст. Для сканов используйте «Текст с экрана».")
                }
            }
        }
    }

    static func read(_ url: URL) throws -> (String, String) {
        let properties = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard properties.isRegularFile == true, let size = properties.fileSize, size <= 20_000_000 else {
            throw ScreenText.Failure.unreadable
        }
        let source = url.lastPathComponent
        if url.pathExtension.lowercased() != "pdf" {
            return (try String(contentsOf: url, encoding: .utf8), source)
        }
        guard let pdf = PDFDocument(url: url), !pdf.isLocked else { throw ScreenText.Failure.unreadable }
        var body = ""
        for i in 0..<pdf.pageCount {
            try Task.checkCancellation()
            if let text = pdf.page(at: i)?.string?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
                body += "\n[Страница \(i + 1)]\n" + String(text.prefix(cap + 1))
            }
            if body.count > cap { break }
        }
        return (body, source)
    }

    static func fixtureCheck() -> Bool {
        let root = URL(fileURLWithPath: "/NoraDemo/Чтение", isDirectory: true)
        guard FolderContents.allowed(root.appendingPathComponent("план.pdf"), in: [root]),
              !FolderContents.allowed(root.appendingPathComponent("план.command"), in: [root]),
              !FolderContents.allowed(root.appendingPathComponent("../Чтение2/отчёт.pdf"), in: [root]),
              !FolderContents.allowed(root.appendingPathComponent(".private/тайна.txt"), in: [root]) else { return false }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let file = folder.appendingPathComponent("Статья.txt")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            try "Проверка".write(to: file, atomically: true, encoding: .utf8)
            let source = try read(file)
            guard source == ("Проверка", "Статья.txt") else { return false }
            let pdf = folder.appendingPathComponent("Доклад.pdf")
            guard let graphics = CGContext(pdf as CFURL, mediaBox: nil, nil) else { return false }
            graphics.beginPDFPage(nil)
            graphics.textPosition = CGPoint(x: 50, y: 450)
            CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: "Nora fixture")), graphics)
            graphics.endPDFPage()
            graphics.closePDF()
            let extracted = try read(pdf)
            guard extracted.0.contains("Nora fixture"), extracted.0.contains("[Страница 1]"),
                  extracted.1 == "Доклад.pdf" else { return false }
            print("PASS: folder scope, PDF pages and text attribution without local paths")
            return true
        } catch { return false }
    }

    static func article(_ url: URL) async throws -> (String, String) {
        guard MusicDiscovery.isWebsite(url) else { throw ScreenText.Failure.unreadable }
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = 15
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let (bytes, reply) = try await session.bytes(for: URLRequest(url: url), delegate: MusicWebsiteRedirect(host: url.host))
        guard let response = reply as? HTTPURLResponse, (200..<300).contains(response.statusCode),
              ["text/html", "application/xhtml+xml"].contains(response.mimeType ?? ""),
              let page = response.url, MusicDiscovery.isWebsite(page), MusicDiscovery.sameWebsiteHost(page.host, url.host),
              var parts = URLComponents(url: page, resolvingAgainstBaseURL: false) else { throw ScreenText.Failure.unreadable }
        parts.query = nil
        parts.fragment = nil
        guard let citation = parts.url?.absoluteString else { throw ScreenText.Failure.unreadable }
        var data = Data()
        for try await byte in bytes {
            guard data.count < 2_000_000 else { throw ScreenText.Failure.unreadable }
            data.append(byte)
        }
        try Task.checkCancellation()
        let article = NewsReader.extractArticle(html: String(decoding: data, as: UTF8.self),
                                                link: citation, fallbackTitle: page.host ?? "")
        guard !article.paragraphs.isEmpty else { throw ScreenText.Failure.empty }
        return (([article.title] + article.paragraphs).joined(separator: "\n\n"), citation)
    }
}
