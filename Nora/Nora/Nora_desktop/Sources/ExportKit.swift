import AppKit
import UniformTypeIdentifiers

/// Экспорт разговора и заметки в Markdown или PDF.
/// Markdown копирует вложения рядом с файлом, PDF сохраняет форматирование текста.
enum ExportKit {
    typealias Message = ExportMarkdown.Message

    private static var stamp: DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ru_RU")
        formatter.dateFormat = "d MMMM yyyy, HH:mm"
        return formatter
    }

    static func exportChat(title: String, messages: [Message], asPDF: Bool) {
        guard !messages.isEmpty else {
            Monitor.shared.toast("В разговоре пока нечего экспортировать.")
            return
        }
        let name = safeName(title.isEmpty ? "Разговор" : title)
        if asPDF {
            guard let url = choose(name: name, type: .pdf) else { return }
            let body = ExportMarkdown.chat(title: title, messages: messages)
            writePDF(attributed: document(title: title, body: body), to: url)
        } else {
            guard let url = choose(name: name, type: markdownType) else { return }
            let folder = url.deletingLastPathComponent()
                .appendingPathComponent(url.deletingPathExtension().lastPathComponent + "-attachments")
            let links = copyAttachments(messages.flatMap(\.attachments), into: folder)
            let text = ExportMarkdown.chat(title: title, messages: messages, links: links)
            write(text, to: url)
        }
    }

    static func exportNote(_ note: NoteDocument, attributed: NSAttributedString?, asPDF: Bool) {
        let name = safeName(note.title)
        if asPDF {
            guard let url = choose(name: name, type: .pdf) else { return }
            let source = attributed ?? NSAttributedString(string: note.text, attributes: [
                .font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.labelColor,
            ])
            let result = NSMutableAttributedString(attributedString: document(title: note.title, body: ""))
            result.append(source)
            writePDF(attributed: result, to: url)
        } else {
            guard let url = choose(name: name, type: markdownType) else { return }
            let text = ExportMarkdown.note(title: note.title, date: note.modified, text: note.text,
                                           folder: note.folder, tags: note.tags)
            write(text, to: url)
        }
    }

    private static var markdownType: UTType { UTType(filenameExtension: "md") ?? .plainText }

    private static func choose(name: String, type: UTType) -> URL? {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [type]
        panel.nameFieldStringValue = name + (type == .pdf ? ".pdf" : ".md")
        panel.canCreateDirectories = true
        return panel.runModal() == .OK ? panel.url : nil
    }

    private static func write(_ text: String, to url: URL) {
        do {
            try Data(text.utf8).write(to: url, options: .atomic)
            Monitor.shared.toast("Экспортировано: \(url.lastPathComponent)")
        } catch {
            Monitor.shared.toast("Не удалось сохранить: \(error.localizedDescription)")
        }
    }

    private static func copyAttachments(_ urls: [URL], into folder: URL) -> [URL: String] {
        guard !urls.isEmpty else { return [:] }
        var links: [URL: String] = [:]
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            return links
        }
        var used = Set<String>()
        for url in urls {
            var name = url.lastPathComponent
            var counter = 2
            while used.contains(name) {
                let base = url.deletingPathExtension().lastPathComponent
                let ext = url.pathExtension
                name = ext.isEmpty ? "\(base)-\(counter)" : "\(base)-\(counter).\(ext)"
                counter += 1
            }
            used.insert(name)
            let target = folder.appendingPathComponent(name)
            do {
                try FileManager.default.copyItem(at: url, to: target)
                links[url] = folder.lastPathComponent + "/" + name
            } catch {
                continue
            }
        }
        return links
    }

    private static func document(title: String, body: String) -> NSAttributedString {
        let result = NSMutableAttributedString()
        result.append(NSAttributedString(string: title + "\n", attributes: [
            .font: NSFont.systemFont(ofSize: 20, weight: .semibold),
            .foregroundColor: NSColor.labelColor,
        ]))
        result.append(NSAttributedString(string: "Экспорт из Nora · \(stamp.string(from: Date()))\n\n", attributes: [
            .font: NSFont.systemFont(ofSize: 10),
            .foregroundColor: NSColor.secondaryLabelColor,
        ]))
        if !body.isEmpty {
            result.append(NSAttributedString(string: body, attributes: [
                .font: NSFont.systemFont(ofSize: 12),
                .foregroundColor: NSColor.labelColor,
            ]))
        }
        return result
    }

    private static func writePDF(attributed: NSAttributedString, to url: URL) {
        let width: CGFloat = 499
        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: width, height: 742))
        textView.isEditable = false
        textView.drawsBackground = false
        textView.textContainerInset = .zero
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(width: width, height: .greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.maxSize = NSSize(width: width, height: .greatestFiniteMagnitude)
        textView.textStorage?.setAttributedString(attributed)

        let info = NSPrintInfo()
        info.paperSize = NSSize(width: 595, height: 842)
        info.topMargin = 48
        info.bottomMargin = 48
        info.leftMargin = 48
        info.rightMargin = 48
        info.jobDisposition = .save
        info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = url
        let operation = NSPrintOperation(view: textView, printInfo: info)
        operation.showsPrintPanel = false
        operation.showsProgressPanel = false
        if operation.run() {
            Monitor.shared.toast("Экспортировано: \(url.lastPathComponent)")
        } else {
            Monitor.shared.toast("Не удалось сохранить PDF.")
        }
    }

    private static func safeName(_ name: String) -> String {
        let cleaned = name.replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "Экспорт" : String(cleaned.prefix(80))
    }
}
