import AppKit

enum SpeechDictionaryEditor {
    static func show() {
        guard !Monitor.isDemo else {
            Monitor.shared.toast("Словарь доступен в обычной версии Норы.")
            return
        }
        let phrases: [String]
        do {
            phrases = try SpeechLexicon.load(from: SpeechLexicon.fileURL)
        } catch {
            Monitor.shared.toast("Не удалось открыть словарь распознавания.")
            return
        }

        let alert = NSAlert()
        alert.messageText = "Словарь распознавания"
        alert.informativeText = "Добавьте имена, названия проектов и термины. Введите по одному слову или фразе на строку."
        alert.addButton(withTitle: "Сохранить")
        alert.addButton(withTitle: "Отмена").keyEquivalent = "\u{1b}"

        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 360, height: 180))
        scroll.borderType = .bezelBorder
        scroll.hasVerticalScroller = true
        let editor = NSTextView(frame: scroll.bounds)
        editor.isRichText = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isVerticallyResizable = true
        editor.autoresizingMask = [.width]
        editor.textContainer?.widthTracksTextView = true
        editor.textContainerInset = NSSize(width: 8, height: 8)
        editor.font = Theme.text(14)
        editor.string = phrases.joined(separator: "\n")
        editor.setAccessibilityLabel("Слова и фразы для распознавания")
        scroll.documentView = editor
        alert.accessoryView = scroll
        alert.window.initialFirstResponder = editor

        while alert.runModal() == .alertFirstButtonReturn {
            do {
                try SpeechLexicon.save(editor.string, to: SpeechLexicon.fileURL)
                Monitor.shared.toast("Словарь сохранён")
                return
            } catch {
                let notice = NSAlert()
                notice.messageText = "Не удалось сохранить словарь"
                notice.informativeText = error.localizedDescription
                notice.addButton(withTitle: "Вернуться к словарю")
                notice.runModal()
            }
        }
    }
}
