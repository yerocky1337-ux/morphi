import AppKit
import AVFoundation
import PDFKit
import UniformTypeIdentifiers

// MARK: - Вложения в разговоре с Норой

/// Файл, прикреплённый к сообщению: фото, аудио, видео, PDF, текст или что угодно.
/// Картинки (и кадр из видео) Нора видит, текст и PDF читает, остальное — знает имя, размер,
/// длину и путь: помощник может работать с файлом на Mac (переместить, переименовать, открыть).
struct ChatAttachment {

    enum Kind { case image, video, audio, pdf, text, other }

    let url: URL
    let kind: Kind

    init(url: URL) {
        self.url = url
        let type = UTType(filenameExtension: url.pathExtension.lowercased())
        if type?.conforms(to: .image) == true { kind = .image }
        else if type?.conforms(to: .movie) == true || type?.conforms(to: .video) == true { kind = .video }
        else if type?.conforms(to: .audio) == true { kind = .audio }
        else if type?.conforms(to: .pdf) == true { kind = .pdf }
        else if type?.conforms(to: .text) == true || type?.conforms(to: .sourceCode) == true
                    || ["json", "csv", "md", "yaml", "yml", "xml", "log", "swift", "py", "js", "ts"].contains(url.pathExtension.lowercased()) {
            kind = .text
        } else { kind = .other }
    }

    var name: String { url.lastPathComponent }

    var symbol: String {
        switch kind {
        case .image: return "photo"
        case .video: return "film"
        case .audio: return "waveform"
        case .pdf: return "doc.richtext"
        case .text: return "doc.text"
        case .other: return "doc"
        }
    }

    private var kindTitle: String {
        switch kind {
        case .image: return "картинка"
        case .video: return "видео"
        case .audio: return "аудио"
        case .pdf: return "PDF"
        case .text: return "текст"
        case .other: return "файл"
        }
    }

    /// Длина аудио и видео: «3:21».
    private var duration: String? {
        guard kind == .audio || kind == .video, ImportLimits.accepts(url, maxBytes: ImportLimits.media) else { return nil }
        let seconds = CMTimeGetSeconds(AVURLAsset(url: url).duration)
        guard seconds.isFinite, seconds > 0 else { return nil }
        return String(format: "%d:%02d", Int(seconds) / 60, Int(seconds) % 60)
    }

    private var size: String {
        let bytes = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        return ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }

    /// Строка для помощника: что за файл и где лежит.
    var summary: String {
        var parts = [kindTitle, size]
        if let duration { parts.append(duration) }
        return "«\(name)» (\(parts.joined(separator: ", "))), путь: \(url.path)"
    }

    /// Текст файла или PDF — до 15 000 знаков.
    var textContent: String? {
        let limit = 15_000
        switch kind {
        case .text:
            guard let data = ImportLimits.read(url, maxBytes: ImportLimits.text),
                  let text = String(data: data, encoding: .utf8) else { return nil }
            return String(text.prefix(limit))
        case .pdf:
            guard let data = ImportLimits.read(url, maxBytes: ImportLimits.document),
                  let pdf = PDFDocument(data: data) else { return nil }
            var text = ""
            for index in 0..<min(pdf.pageCount, 500) {
                if text.count >= limit { break }
                if let page = pdf.page(at: index)?.string {
                    text += page.prefix(limit - text.count)
                }
            }
            return text.isEmpty ? nil : text
        default:
            return nil
        }
    }

    /// Картинка для модели (JPEG, не больше 1568 px по длинной стороне): само фото или кадр из видео.
    var picture: NSImage? {
        switch kind {
        case .image:
            guard let data = ImportLimits.read(url, maxBytes: ImportLimits.document) else { return nil }
            return NSImage(data: data)
        case .video:
            guard ImportLimits.accepts(url, maxBytes: ImportLimits.media) else { return nil }
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            generator.appliesPreferredTrackTransform = true
            let position = (try? generator.copyCGImage(at: CMTime(seconds: 1, preferredTimescale: 600), actualTime: nil))
                ?? (try? generator.copyCGImage(at: .zero, actualTime: nil))
            guard let frame = position else { return nil }
            return NSImage(cgImage: frame, size: NSSize(width: frame.width, height: frame.height))
        default:
            return nil
        }
    }

    /// Блок картинки в формате Claude: {type: image, source: {base64…}}.
    var imageBlock: [String: Any]? {
        guard let picture, let source = picture.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let scale = min(1, 1568 / CGFloat(max(source.width, source.height)))
        let width = max(1, Int(CGFloat(source.width) * scale)), height = max(1, Int(CGFloat(source.height) * scale))
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGraphicsContext.current?.imageInterpolation = .high
        NSImage(cgImage: source, size: NSSize(width: width, height: height)).draw(in: NSRect(x: 0, y: 0, width: width, height: height))
        NSGraphicsContext.restoreGraphicsState()
        guard let jpeg = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.82]) else { return nil }
        return ["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": jpeg.base64EncodedString()]]
    }

    /// Вложения → текст просьбы для помощника (описания и содержимое текстов).
    static func prompt(for attachments: [ChatAttachment]) -> String {
        guard !attachments.isEmpty else { return "" }
        var text = "\n\nПользователь прикрепил файлы:\n" + attachments.map { "- " + $0.summary }.joined(separator: "\n")
        for file in attachments {
            if let content = file.textContent { text += "\n\nСодержимое «\(file.name)»:\n\(content)" }
        }
        let seen = attachments.filter { $0.kind == .image || $0.kind == .video }
        if !seen.isEmpty { text += "\n\nКартинки (и кадр из видео) приложены ниже — опиши или используй их, если просят." }
        return text
    }
}

/// Shared input for Finder files, copied screenshots and media, and ordinary text paste.
enum ChatAttachmentInput {
    static let maximum = ChatDrafts.attachmentLimit
    static let folder = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Nora/Attachments", isDirectory: true)

    private static let clipboardTypes: [(UTType, String)] = [
        (.png, "png"), (.jpeg, "jpg"), (.tiff, "tiff"), (.heic, "heic"), (.gif, "gif"),
        (.mpeg4Movie, "mp4"), (.quickTimeMovie, "mov"), (.mp3, "mp3"), (.pdf, "pdf"),
    ]
    static let types: [NSPasteboard.PasteboardType] = [.fileURL]
        + clipboardTypes.map { NSPasteboard.PasteboardType($0.0.identifier) }

    static func canRead(_ board: NSPasteboard) -> Bool {
        board.availableType(from: types) != nil
    }

    @discardableResult
    static func read(_ board: NSPasteboard, receive: ([URL], URL?) -> Bool) -> Bool {
        let urls = (board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? [])
            .filter { url in
                var isDirectory = ObjCBool(false)
                return url.isFileURL && FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
                    && !isDirectory.boolValue
            }
        if !urls.isEmpty { return receive(urls, nil) }
        guard let (type, suffix) = clipboardTypes.first(where: { board.types?.contains(.init($0.0.identifier)) == true }),
              let data = board.data(forType: .init(type.identifier)), !data.isEmpty else { return false }
        let directory = folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let local = directory.appendingPathComponent("Из буфера.\(suffix)")
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            try data.write(to: local, options: .atomic)
            if receive([local], local) { return true }
        } catch { }
        try? FileManager.default.removeItem(at: directory)
        return false
    }

    static func isManaged(_ url: URL) -> Bool {
        let directory = url.deletingLastPathComponent()
        let name = url.lastPathComponent
        return url.isFileURL && (name == "Снимок экрана.png" || clipboardTypes.contains { name == "Из буфера.\($0.1)" })
            && UUID(uuidString: directory.lastPathComponent) != nil
            && url.resolvingSymlinksInPath().deletingLastPathComponent().deletingLastPathComponent().path
                == folder.resolvingSymlinksInPath().path
    }

    static func removeManaged(_ url: URL) {
        guard isManaged(url) else { return }
        try? FileManager.default.removeItem(at: url)
    }

    static func strip(for row: NSStackView) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.drawsBackground = false
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        let document = NSView()
        document.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = document
        document.addSubview(row)
        row.pin(to: document)
        let width = document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor)
        width.priority = .defaultLow
        NSLayoutConstraint.activate([
            document.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            document.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            document.heightAnchor.constraint(equalTo: scroll.contentView.heightAnchor),
            document.widthAnchor.constraint(greaterThanOrEqualTo: scroll.contentView.widthAnchor),
            width,
        ])
        return scroll
    }
}

final class ChatPasteTextView: NSTextView {
    var onPasteAttachments: ((NSPasteboard) -> Bool)?

    override func paste(_ sender: Any?) {
        if onPasteAttachments?(NSPasteboard.general) != true { super.paste(sender) }
    }
}

final class ChatAttachmentDropView: NSView {
    var onAttachments: (([URL], URL?) -> Bool)?
    var onTargeted: ((Bool) -> Void)?

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        registerForDraggedTypes(ChatAttachmentInput.types)
    }

    required init?(coder: NSCoder) { nil }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard sender.draggingSourceOperationMask.contains(.copy), ChatAttachmentInput.canRead(sender.draggingPasteboard) else { return [] }
        onTargeted?(true)
        return .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) { onTargeted?(false) }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        defer { onTargeted?(false) }
        guard let onAttachments else { return false }
        return ChatAttachmentInput.read(sender.draggingPasteboard, receive: onAttachments)
    }
}
