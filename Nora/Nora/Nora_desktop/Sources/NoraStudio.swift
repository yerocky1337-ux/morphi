import AppKit
import AVKit
import WebKit
import UniformTypeIdentifiers

@MainActor
final class NoraStudioWindow: NSWindowController, NSWindowDelegate, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
    private static var current: NoraStudioWindow?
    static func show() {
        if current == nil { current = NoraStudioWindow() }
        current?.showWindow(nil)
        current?.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private let mode = NSSegmentedControl(labels: ["Изображение", "Видео", "Сайт Google"], trackingMode: .selectOne, target: nil, action: nil)
    private let prompt = NSTextView()
    private let status = makeFlowLabel("Выберите режим и опишите результат.", font: Theme.text(12), color: Theme.textMuted, lines: 3)
    private let image = NSImageView()
    private let player = AVPlayerView()
    private let web = WKWebView()
    private let modelPicker = NSPopUpButton(frame: .zero, pullsDown: false)
    private let websiteControls = NSStackView.vertical(spacing: 8, alignment: .leading)
    private let websiteStatus = makeFlowLabel("Nano Banana работает на сайте Gemini. Если сайт требует вход, откройте его в браузере. Сохранённый результат можно добавить как образ.", font: Theme.text(11), color: Theme.textMuted, lines: 2)
    private var availableModels: Set<String>?
    private var catalogTask: URLSessionDataTask?
    private var catalogOperation = UUID()
    private let generationControls = NSStackView.vertical(spacing: 12, alignment: .leading)
    private let footer = NSStackView.horizontal(spacing: 8)
    private var headerHeight: NSLayoutConstraint!
    private var previewEditorBottom: NSLayoutConstraint!
    private var previewWebsiteBottom: NSLayoutConstraint!
    private var downloads: [WKDownload] = []
    private var downloadFiles: [ObjectIdentifier: (temporary: URL, destination: URL)] = [:]
    private var task: URLSessionTask?
    private var operation = UUID()
    private var output: Data?
    private var outputMIME = ""
    private var reference: Data?
    private var referenceMIME: String?
    private let referenceLabel = makeFlowLabel("Без исходного файла", font: Theme.text(11), color: Theme.textMuted, lines: 2)
    private var temporaryVideo: URL?
    private let network = URLSession(configuration: .ephemeral, delegate: StudioNoRedirect(), delegateQueue: nil)

    init() {
        let available = NSScreen.main?.visibleFrame.size ?? NSSize(width: 1100, height: 850)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: min(1000, available.width - 48), height: min(760, available.height - 72)),
                              styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        window.title = "Nora · Студия аватара"
        window.minSize = NSSize(width: 680, height: 600)
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
        let root = NSView()
        window.contentView = root
        let column = NSStackView.vertical(spacing: 12, alignment: .leading)
        column.detachesHiddenViews = true
        column.setHuggingPriority(NSLayoutConstraint.Priority(999), for: .vertical)
        generationControls.setHuggingPriority(NSLayoutConstraint.Priority(999), for: .vertical)
        websiteControls.setHuggingPriority(NSLayoutConstraint.Priority(999), for: .vertical)
        footer.setHuggingPriority(NSLayoutConstraint.Priority(999), for: .vertical)
        root.addSubview(column)
        NSLayoutConstraint.activate([
            column.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 22),
            column.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -22),
            column.topAnchor.constraint(equalTo: root.topAnchor, constant: 20)
        ])
        headerHeight = column.heightAnchor.constraint(equalToConstant: 400)
        headerHeight.isActive = true
        mode.selectedSegment = 2
        mode.target = self
        mode.action = #selector(changeStudioMode)
        column.addArrangedSubview(mode)
        let note = makeFlowLabel("Nano Banana создаёт изображения, Gemini Omni — видео. Вход Google открывается в системном браузере; это не отдельный аккаунт Nora.", font: Theme.text(12), color: Theme.textMuted, lines: 3)
        generationControls.addArrangedSubview(note)
        note.widthAnchor.constraint(equalTo: generationControls.widthAnchor).isActive = true
        column.addArrangedSubview(generationControls)
        generationControls.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        let modelRow = NSStackView.horizontal(spacing: 8)
        modelRow.addArrangedSubview(makeLabel("Модель:", font: Theme.text(12), color: Theme.textDim))
        modelPicker.translatesAutoresizingMaskIntoConstraints = false
        modelPicker.widthAnchor.constraint(equalToConstant: 210).isActive = true
        modelPicker.setAccessibilityLabel("Модель генерации")
        modelPicker.toolTip = "Совместимые модели Google. Кнопка «Обновить» запрашивает список по сохранённому ключу Gemini."
        modelPicker.target = self
        modelPicker.action = #selector(selectGenerationModel)
        modelRow.addArrangedSubview(modelPicker)
        modelRow.addArrangedSubview(makePillButton("Обновить", height: 30, target: self, action: #selector(refreshModels)))
        modelRow.addArrangedSubview(makePillButton("Ключи ИИ…", height: 30, target: self, action: #selector(configureKeys)))
        generationControls.addArrangedSubview(modelRow)
        refreshModelChoices()
        prompt.font = Theme.text(14)
        prompt.setAccessibilityLabel("Описание изображения или видео")
        prompt.isRichText = false
        prompt.isVerticallyResizable = true
        prompt.textContainerInset = NSSize(width: 8, height: 8)
        let textScroll = NSScrollView()
        textScroll.documentView = prompt
        textScroll.borderType = .bezelBorder
        textScroll.hasVerticalScroller = true
        textScroll.translatesAutoresizingMaskIntoConstraints = false
        generationControls.addArrangedSubview(textScroll)
        textScroll.widthAnchor.constraint(equalTo: generationControls.widthAnchor).isActive = true
        textScroll.heightAnchor.constraint(equalToConstant: 90).isActive = true
        let buttons = NSStackView.horizontal(spacing: 8)
        buttons.addArrangedSubview(makePillButton("Исходный файл…", height: 30, target: self, action: #selector(chooseReference)))
        buttons.addArrangedSubview(makePillButton("Убрать", height: 30, target: self, action: #selector(clearReference)))
        buttons.addArrangedSubview(makePillButton("Создать", symbol: "sparkles", style: .accent, height: 30, target: self, action: #selector(generate)))
        buttons.addArrangedSubview(makePillButton("Отмена", height: 30, target: self, action: #selector(cancel)))
        generationControls.addArrangedSubview(buttons)
        generationControls.addArrangedSubview(referenceLabel)
        referenceLabel.widthAnchor.constraint(equalTo: generationControls.widthAnchor).isActive = true
        generationControls.addArrangedSubview(status)
        status.widthAnchor.constraint(equalTo: generationControls.widthAnchor).isActive = true
        column.addArrangedSubview(websiteControls)
        websiteControls.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        let navigation = NSStackView.horizontal(spacing: 7)
        navigation.addArrangedSubview(makePillButton("Назад", height: 30, target: self, action: #selector(websiteBack)))
        navigation.addArrangedSubview(makePillButton("Вперёд", height: 30, target: self, action: #selector(websiteForward)))
        navigation.addArrangedSubview(makePillButton("Обновить", height: 30, target: self, action: #selector(websiteReload)))
        navigation.addArrangedSubview(makePillButton("−", height: 30, target: self, action: #selector(websiteZoomOut)))
        navigation.addArrangedSubview(makePillButton("+", height: 30, target: self, action: #selector(websiteZoomIn)))
        navigation.addArrangedSubview(makePillButton("В браузере", height: 30, target: self, action: #selector(websiteExternal)))
        websiteControls.addArrangedSubview(navigation)
        websiteControls.addArrangedSubview(makePillButton("Добавить скачанный файл…", symbol: "square.and.arrow.down",
            height: 28, target: self, action: #selector(importWebsiteAvatar)))
        websiteControls.addArrangedSubview(websiteStatus)
        websiteStatus.widthAnchor.constraint(equalTo: websiteControls.widthAnchor).isActive = true
        websiteControls.isHidden = true
        let preview = NSView()
        preview.translatesAutoresizingMaskIntoConstraints = false
        preview.wantsLayer = true
        preview.layer?.backgroundColor = Theme.cardStrong.cgColor
        preview.layer?.cornerRadius = 12
        preview.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .vertical)
        root.addSubview(preview)
        root.addSubview(footer)
        NSLayoutConstraint.activate([
            preview.leadingAnchor.constraint(equalTo: column.leadingAnchor),
            preview.trailingAnchor.constraint(equalTo: column.trailingAnchor),
            preview.topAnchor.constraint(equalTo: column.bottomAnchor, constant: 12),
            preview.heightAnchor.constraint(greaterThanOrEqualToConstant: 80),
            footer.leadingAnchor.constraint(equalTo: column.leadingAnchor),
            footer.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -20)
        ])
        previewEditorBottom = preview.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -12)
        previewWebsiteBottom = preview.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -20)
        previewEditorBottom.isActive = true
        for view in [image, player, web] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            preview.addSubview(view)
            view.pin(to: preview)
        }
        image.imageScaling = .scaleProportionallyUpOrDown
        web.navigationDelegate = self
        web.uiDelegate = self
        player.isHidden = true
        web.isHidden = true
        footer.addArrangedSubview(makePillButton("Сохранить…", symbol: "square.and.arrow.down", height: 30, target: self, action: #selector(save)))
        footer.addArrangedSubview(makePillButton("Создать образ", symbol: "person.crop.square", height: 30, target: self, action: #selector(makeAvatar)))
        footer.addArrangedSubview(makePillButton("Аватар из кода…", symbol: "curlybraces", height: 30, target: self, action: #selector(openAvatarCode)))
        changeStudioMode()
        window.center()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }
    func windowWillClose(_ notification: Notification) {
        cancel()
        catalogOperation = UUID()
        catalogTask?.cancel()
        web.stopLoading()
        for download in downloads { download.cancel { _ in } }
        downloads.removeAll()
        for files in downloadFiles.values { try? FileManager.default.removeItem(at: files.temporary) }
        downloadFiles.removeAll()
        player.player?.pause()
        if let temporaryVideo { try? FileManager.default.removeItem(at: temporaryVideo) }
        Self.current = nil
    }
    @objc private func changeStudioMode() {
        let website = mode.selectedSegment == 2
        if website { window?.makeFirstResponder(mode) }
        generationControls.isHidden = website
        websiteControls.isHidden = !website
        if !website { refreshModelChoices() }
        footer.isHidden = website
        previewEditorBottom.isActive = false
        previewWebsiteBottom.isActive = false
        (website ? previewWebsiteBottom : previewEditorBottom)?.isActive = true
        updateHeaderHeight()
        web.isHidden = !website
        image.isHidden = website || outputMIME == "video/mp4"
        player.isHidden = website || outputMIME != "video/mp4"
        if website && web.url == nil { web.load(URLRequest(url: URL(string: "https://gemini.google.com/app")!)) }
    }
    private func updateHeaderHeight() {
        func lines(_ count: Int, size: CGFloat) -> CGFloat {
            let font = Theme.text(size)
            return ceil(font.ascender - font.descender + font.leading) * CGFloat(count) + 4
        }
        let segmentHeight = max(24, mode.fittingSize.height)
        if mode.selectedSegment == 2 {
            headerHeight.constant = segmentHeight + 12 + 30 + 8 + 28 + 8 + lines(2, size: 11)
        } else {
            headerHeight.constant = segmentHeight + 12 + lines(3, size: 12) + 30 + 90 + 30
                + lines(2, size: 11) + lines(3, size: 12) + 5 * 12
        }
    }

    private var geminiProvider: AIProvider? {
        let official = "https://generativelanguage.googleapis.com/v1beta/openai"
        return ([AIProviders.current] + AIProviders.saved + [AIProvider(id: "gemini", baseURL: official, model: "gemini-flash-latest")]).first {
            $0.id == "gemini" && $0.baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/")) == official && AIProviders.key(of: $0)?.isEmpty == false
        }
    }

    private func refreshModelChoices() {
        let kind: GeminiStudioProtocol.Kind = mode.selectedSegment == 1 ? .video : .image
        let storage = kind == .image ? "nora_studio_image_model" : "nora_studio_video_model"
        let selected = UserDefaults.standard.string(forKey: storage)
        modelPicker.removeAllItems()
        for model in GeminiStudioProtocol.models where model.kind == kind && (availableModels?.contains(model.id) ?? true) {
            modelPicker.addItem(withTitle: model.title)
            modelPicker.lastItem?.representedObject = model.id
            modelPicker.lastItem?.toolTip = model.id
            if selected == model.id { modelPicker.select(modelPicker.lastItem) }
        }
        if modelPicker.numberOfItems == 0 { modelPicker.addItem(withTitle: "Нет доступных моделей") }
        modelPicker.isEnabled = modelPicker.selectedItem?.representedObject != nil
    }

    @objc private func selectGenerationModel() {
        guard let selected = modelPicker.selectedItem?.representedObject as? String else { return }
        UserDefaults.standard.set(selected, forKey: mode.selectedSegment == 1 ? "nora_studio_video_model" : "nora_studio_image_model")
    }

    @objc private func configureKeys() {
        catalogOperation = UUID()
        catalogTask?.cancel()
        AIProviders.showSettings(adding: true) { [weak self] in
            self?.availableModels = nil
            self?.refreshModelChoices()
            self?.status.stringValue = "Ключ используется из настроек Gemini. Нажмите «Обновить», чтобы запросить каталог моделей."
        }
    }

    @objc private func refreshModels() {
        guard let provider = geminiProvider, let key = AIProviders.key(of: provider) else {
            status.stringValue = "Сначала добавьте ключ Google Gemini через «Ключи ИИ…»."
            return
        }
        catalogTask?.cancel()
        catalogOperation = UUID()
        status.stringValue = "Запрашиваю список моделей Google…"
        loadModels(key: key, token: nil, ids: [], page: 0, operation: catalogOperation)
    }

    private func loadModels(key: String, token: String?, ids: Set<String>, page: Int, operation: UUID) {
        guard page < 20, let request = GeminiStudioProtocol.modelListRequest(key: key, pageToken: token) else {
            status.stringValue = "Каталог слишком велик. Попробуйте обновить список позже."
            return
        }
        catalogTask = network.dataTask(with: request) { [weak self] data, response, error in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.catalogOperation == operation else { return }
                guard error == nil, let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                      let data, let result = GeminiStudioProtocol.modelPage(data) else {
                    self.status.stringValue = "Не удалось получить каталог. Проверьте ключ и подключение."
                    return
                }
                let collected = ids.union(result.ids)
                if let next = result.next {
                    self.loadModels(key: key, token: next, ids: collected, page: page + 1, operation: operation)
                } else {
                    self.availableModels = collected
                    self.refreshModelChoices()
                    self.status.stringValue = collected.isEmpty ? "Google не вернул совместимых моделей. Проверьте доступ аккаунта." : "Список обновлён из Google. Возможность генерации зависит от квоты и доступа аккаунта."
                    self.catalogTask = nil
                }
            }
        }
        catalogTask?.resume()
    }

    @objc private func openAvatarCode() { AvatarCodeWindow.show() }
    @objc private func importWebsiteAvatar() { PetWindowController.addCustomOutfit() }
    @objc private func websiteBack() { if web.canGoBack { web.goBack() } }
    @objc private func websiteForward() { if web.canGoForward { web.goForward() } }
    @objc private func websiteReload() { web.reload() }
    @objc private func websiteZoomOut() { web.pageZoom = max(0.5, web.pageZoom - 0.1) }
    @objc private func websiteZoomIn() { web.pageZoom = min(1.5, web.pageZoom + 0.1) }
    @objc private func websiteExternal() {
        let url = web.url ?? URL(string: "https://gemini.google.com/app")!
        if url.scheme == "https", ["aistudio.google.com", "gemini.google.com"].contains(url.host?.lowercased() ?? "") { NSWorkspace.shared.open(url) }
    }
    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        websiteStatus.stringValue = "Загружаю сайт Google…"
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        websiteStatus.stringValue = "Сайт Google · масштаб \(Int((web.pageZoom * 100).rounded()))%. Для входа можно продолжить в браузере."
    }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if (error as NSError).code != NSURLErrorCancelled { websiteStatus.stringValue = "Не удалось открыть страницу. Нажмите «Обновить» или «В браузере»." }
    }

    @objc private func chooseReference() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg, .mpeg4Movie]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let mime = ["png": "image/png", "jpg": "image/jpeg", "jpeg": "image/jpeg", "mp4": "video/mp4"][url.pathExtension.lowercased()]
        guard let mime, let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              size > 0, size <= GeminiStudioProtocol.maxReference, let data = try? Data(contentsOf: url) else {
            status.stringValue = "Выберите PNG, JPEG или MP4 размером до 10 МБ."
            return
        }
        reference = data
        referenceMIME = mime
        referenceLabel.stringValue = "Исходный файл: " + url.lastPathComponent
    }
    @objc private func clearReference() { reference = nil; referenceMIME = nil; referenceLabel.stringValue = "Без исходного файла" }
    @objc private func generate() {
        guard mode.selectedSegment != 2 else { status.stringValue = "На сайте используйте элементы управления Google."; return }
        guard let provider = geminiProvider, let key = AIProviders.key(of: provider), !key.isEmpty else {
            status.stringValue = "Добавьте Google Gemini и его ключ через «Ключи ИИ…». Модель разговора Норы можно оставить другой."
            return
        }
        let kind: GeminiStudioProtocol.Kind = mode.selectedSegment == 0 ? .image : .video
        guard let selectedModel = modelPicker.selectedItem?.representedObject as? String else {
            status.stringValue = "Нет подходящей модели. Проверьте ключ и обновите список."
            return
        }
        guard let request = GeminiStudioProtocol.request(kind: kind, prompt: prompt.string, reference: reference, mime: referenceMIME, key: key, model: selectedModel) else {
            status.stringValue = "Введите описание до 20 000 байт и проверьте исходный файл."
            return
        }
        let alert = NSAlert()
        alert.messageText = "Отправить запрос в Google Gemini?"
        alert.informativeText = "Google получит описание" + (reference == nil ? "" : " и выбранный исходный файл")
            + ". Модель: " + selectedModel + ". Используется ключ Gemini, сохранённый в Норе. Генерация может быть платной; стоимость зависит от аккаунта Google."
        alert.addButton(withTitle: "Создать")
        alert.addButton(withTitle: "Отмена")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        cancel()
        output = nil
        outputMIME = ""
        image.image = nil
        player.player?.pause()
        player.player = nil
        if let temporaryVideo { try? FileManager.default.removeItem(at: temporaryVideo) }
        temporaryVideo = nil
        changeStudioMode()
        let id = UUID()
        operation = id
        status.stringValue = "Создаю… Это может занять несколько минут."
        task = network.dataTask(with: request) { [weak self] data, response, error in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.operation == id else { return }
                guard error == nil, let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                      let data, let result = GeminiStudioProtocol.output(data, kind: kind) else {
                    self.status.stringValue = "Google не вернул результат. Проверьте доступ модели и ключ."
                    self.task = nil
                    return
                }
                switch result {
                case .data(let data, let mime): self.showOutput(data, mime: mime)
                case .file(let file): self.poll(file, key: key, id: id, attempts: 0)
                }
            }
        }
        task?.resume()
    }
    private func poll(_ file: String, key: String, id: UUID, attempts: Int) {
        guard operation == id else { return }
        guard attempts < 60, let request = GeminiStudioProtocol.fileRequest(id: file, download: false, key: key) else {
            status.stringValue = "Время ожидания видео истекло."
            return
        }
        task = network.dataTask(with: request) { [weak self] data, response, error in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.operation == id else { return }
                guard error == nil, let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                      let data, let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let state = json["state"] as? String else { self.status.stringValue = "Не удалось проверить готовность видео."; return }
                if state == "ACTIVE", let download = GeminiStudioProtocol.fileRequest(id: file, download: true, key: key) {
                    self.download(download, id: id)
                } else if state == "FAILED" {
                    self.status.stringValue = "Google не смог подготовить видео."
                } else {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in self?.poll(file, key: key, id: id, attempts: attempts + 1) }
                }
            }
        }
        task?.resume()
    }
    private func download(_ request: URLRequest, id: UUID) {
        task = network.dataTask(with: request) { [weak self] data, response, error in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.operation == id else { return }
                guard error == nil, let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                      let data, data.count <= GeminiStudioProtocol.maxResponse else { self.status.stringValue = "Не удалось скачать видео или файл слишком велик."; return }
                self.showOutput(data, mime: "video/mp4")
            }
        }
        task?.resume()
    }
    private func showOutput(_ data: Data, mime: String) {
        guard !data.isEmpty, data.count <= GeminiStudioProtocol.maxResponse else { status.stringValue = "Файл результата слишком велик или пуст."; return }
        if mime == "video/mp4" {
            guard data.count >= 12, String(data: data.subdata(in: 4..<8), encoding: .ascii) == "ftyp" else { status.stringValue = "Google вернул некорректное видео."; return }
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("Nora-Studio-\(UUID().uuidString).mp4")
            guard (try? data.write(to: file, options: .atomic)) != nil else { status.stringValue = "Не удалось открыть видео."; return }
            if let temporaryVideo { try? FileManager.default.removeItem(at: temporaryVideo) }
            temporaryVideo = file
            player.player = AVPlayer(url: file)
        } else {
            guard let result = NSImage(data: data), result.isValid else { status.stringValue = "Google вернул некорректное изображение."; return }
            image.image = result
        }
        output = data
        outputMIME = mime
        task = nil
        status.stringValue = "Готово. Сохраните результат или создайте образ."
        changeStudioMode()
    }
    @objc private func cancel() {
        operation = UUID()
        task?.cancel()
        task = nil
        status.stringValue = "Остановлено. Если запрос уже принят Google, он может быть тарифицирован."
    }
    @objc private func save() {
        guard let output else { status.stringValue = "Сначала создайте изображение или видео."; return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = outputMIME == "video/mp4" ? [.mpeg4Movie] : (outputMIME == "image/jpeg" ? [.jpeg] : [.png])
        panel.nameFieldStringValue = outputMIME == "video/mp4" ? "Nora-video.mp4" : (outputMIME == "image/jpeg" ? "Nora-image.jpg" : "Nora-image.png")
        if panel.runModal() == .OK, let url = panel.url {
            do { try output.write(to: url, options: .atomic); status.stringValue = "Результат сохранён." }
            catch { status.stringValue = "Не удалось сохранить: " + error.localizedDescription }
        }
    }
    @objc private func makeAvatar() {
        guard let output else { status.stringValue = "Сначала создайте изображение или видео."; return }
        if outputMIME == "video/mp4" {
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("Nora-Studio-avatar-\(UUID().uuidString).mp4")
            do {
                try output.write(to: file, options: .atomic)
                VideoAvatarProgress.start(with: file, removeAfterProcessing: true)
            } catch { status.stringValue = "Не удалось подготовить видео: " + error.localizedDescription }
            return
        }
        let ext = outputMIME == "image/jpeg" ? "jpg" : "png"
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("Nora-Studio-\(UUID().uuidString).\(ext)")
        do {
            try output.write(to: file, options: .atomic)
            defer { try? FileManager.default.removeItem(at: file) }
            guard let outfit = CustomOutfit.add(from: file) else { status.stringValue = "Не удалось создать образ."; return }
            AvatarEditorWindow.show(outfit) { PetAccessory.select(outfit.key); PetWindowController.reloadOutfit() }
        } catch { status.stringValue = "Не удалось создать образ: " + error.localizedDescription }
    }
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
        if let url = navigationAction.request.url, navigationAction.shouldPerformDownload,
           url.absoluteString.hasPrefix("blob:https://aistudio.google.com/") || url.absoluteString.hasPrefix("blob:https://gemini.google.com/") {
            decisionHandler(.download)
            return
        }
        guard let url = navigationAction.request.url, url.scheme == "https", let host = url.host?.lowercased() else { decisionHandler(.cancel); return }
        if host == "accounts.google.com" {
            websiteStatus.stringValue = "Вход открыт в системном браузере. Его сессия может отличаться от встроенной. Продолжите генерацию в браузере и добавьте сохранённый файл в образы Норы."
            NSWorkspace.shared.open(url); decisionHandler(.cancel); return
        }
        guard host == "aistudio.google.com" || host == "gemini.google.com" else { decisionHandler(.cancel); return }
        decisionHandler(navigationAction.shouldPerformDownload ? .download : .allow)
    }
    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = self
        downloads.append(download)
    }
    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String,
                  completionHandler: @escaping @MainActor @Sendable (URL?) -> Void) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = (suggestedFilename as NSString).lastPathComponent
        panel.title = "Сохранить файл для аватара"
        guard panel.runModal() == .OK, let destination = panel.url else {
            completionHandler(nil)
            downloads.removeAll { $0 === download }
            return
        }
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("Nora-Web-" + UUID().uuidString)
        downloadFiles[ObjectIdentifier(download)] = (temporary, destination)
        websiteStatus.stringValue = "Скачиваю файл…"
        completionHandler(temporary)
    }
    func downloadDidFinish(_ download: WKDownload) {
        defer { downloads.removeAll { $0 === download } }
        guard let files = downloadFiles.removeValue(forKey: ObjectIdentifier(download)) else { return }
        defer { try? FileManager.default.removeItem(at: files.temporary) }
        do {
            if FileManager.default.fileExists(atPath: files.destination.path) {
                _ = try FileManager.default.replaceItemAt(files.destination, withItemAt: files.temporary)
            } else {
                try FileManager.default.moveItem(at: files.temporary, to: files.destination)
            }
            websiteStatus.stringValue = "Файл сохранён: " + files.destination.lastPathComponent
        } catch { websiteStatus.stringValue = "Не удалось сохранить файл. Повторите скачивание и выберите другую папку." }
    }
    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        downloads.removeAll { $0 === download }
        if let files = downloadFiles.removeValue(forKey: ObjectIdentifier(download)) { try? FileManager.default.removeItem(at: files.temporary) }
        websiteStatus.stringValue = "Скачивание не завершено. Повторите его на сайте."
    }
    func download(_ download: WKDownload, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                  decisionHandler: @escaping @MainActor @Sendable (WKDownload.RedirectPolicy) -> Void) {
        decisionHandler(request.url?.scheme == "https" ? .allow : .cancel)
    }
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = navigationAction.request.url, url.scheme == "https", url.host?.lowercased() == "accounts.google.com" { NSWorkspace.shared.open(url) }
        return nil
    }
}

private final class StudioNoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}
