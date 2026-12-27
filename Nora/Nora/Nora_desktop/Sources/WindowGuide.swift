import Foundation
import CoreGraphics

/// Поиск только по названиям видимых элементов. Значения полей и содержимое документа не нужны.
enum WindowGuide {
    struct Control: Sendable {
        let labels: [String]
        let role: String
        let secure: Bool
        let enabled: Bool
        let frame: CGRect
    }
    enum Match: Sendable, Equatable {
        case found(CGRect), missing, ambiguous, incomplete
    }

    static let roles: Set<String> = ["AXButton", "AXCheckBox", "AXRadioButton", "AXPopUpButton",
        "AXMenuButton", "AXTextField", "AXComboBox", "AXLink", "AXSlider", "AXDisclosureTriangle",
        "AXMenuItem", "AXTab", "AXSwitch", "AXIncrementor"]
    private static let synonyms = [
        ["поиск", "поиска", "search", "найти", "find"], ["сохранить", "save"],
        ["отмена", "отменить", "cancel"], ["настройки", "настроек", "preferences", "settings"],
        ["открыть", "open"], ["поделиться", "share"], ["далее", "next"], ["назад", "back"],
        ["закрыть", "close"], ["печать", "print"], ["готово", "done"], ["войти", "sign in"]
    ]

    private static func clean(_ s: String) -> String {
        s.lowercased().replacingOccurrences(of: "ё", with: "е")
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber && !"+−-".contains($0) }).joined(separator: " ")
    }

    /// nil — обычный запрос, пустая строка — нужно уточнить цель. Даже неполная
    /// просьба о подсветке не передаётся исполнителю действий.
    static func request(_ text: String, explicit: Bool = false) -> String? {
        var name = clean(text)
        if name.hasPrefix("нора ") { name.removeFirst("нора ".count) }
        let prefixes = ["покажи мне где", "покажи где", "покажи кнопку", "подсвети", "где здесь", "где кнопка",
                        "укажи на", "show me where", "point to", "highlight"]
        if let prefix = prefixes.first(where: { name == $0 || name.hasPrefix($0 + " ") }) {
            name = String(name.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
        } else if !explicit { return nil }
        for word in ["здесь ", "находится ", "кнопка ", "кнопку ", "поле ", "вкладка ", "вкладку ", "the "]
            where name.hasPrefix(word) { name.removeFirst(word.count) }
        if name.hasSuffix(" button") { name.removeLast(7) }
        return name.count <= 100 ? name : ""
    }

    static func match(_ query: String, _ candidates: [Control], in bounds: CGRect) -> Match {
        let needle = clean(query)
        guard !needle.isEmpty else { return .missing }
        let options = synonyms.first { $0.contains(needle) } ?? [needle]
        var best = 0, hits: [CGRect] = []
        for item in candidates {
            let frame = item.frame
            guard item.enabled, !item.secure, roles.contains(item.role),
                  frame.width >= 4, frame.height >= 4, frame.height <= 200,
                  bounds.contains(frame), frame.width * frame.height < bounds.width * bounds.height * 0.6 else { continue }
            for raw in item.labels.prefix(4) {
                let name = clean(String(raw.prefix(180)))
                let score: Int
                if name == needle { score = 4 }
                else if options.contains(name) { score = 3 }
                else if (" " + name + " ").contains(" " + needle + " ") { score = 2 }
                else if options.contains(where: { (" " + name + " ").contains(" " + $0 + " ") }) { score = 1 }
                else { continue }
                if score > best { best = score; hits = [] }
                if score == best, !hits.contains(frame) { hits.append(frame) }
            }
        }
        guard let frame = hits.first else { return .missing }
        return hits.count == 1 ? .found(frame) : .ambiguous
    }

    static func panelRect(_ quartz: CGRect, mainMaxY: CGFloat) -> CGRect {
        CGRect(x: quartz.minX, y: mainMaxY - quartz.maxY, width: quartz.width, height: quartz.height)
    }
}
