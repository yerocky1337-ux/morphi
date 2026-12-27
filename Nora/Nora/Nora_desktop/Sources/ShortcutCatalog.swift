import AppKit

struct ShortcutEntry: Equatable {
    let section: String
    let title: String
    let keys: String
}

enum ShortcutCatalog {
    static func entries(from menu: NSMenu?) -> [ShortcutEntry] {
        guard let menu else { return [] }
        return menu.items.flatMap { item -> [ShortcutEntry] in
            guard !item.isHidden, let submenu = item.submenu else { return [] }
            let title = submenu.title.isEmpty ? item.title : submenu.title
            return entries(in: submenu, section: title.isEmpty ? "Нора" : title)
        }
    }

    private static func entries(in menu: NSMenu, section: String) -> [ShortcutEntry] {
        menu.items.flatMap { item -> [ShortcutEntry] in
            guard !item.isSeparatorItem, !item.isHidden else { return [] }
            if let submenu = item.submenu {
                return entries(in: submenu, section: item.title.isEmpty ? section : section + " › " + item.title)
            }
            let keys = keyText(item)
            let title = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty, !keys.isEmpty else { return [] }
            return [ShortcutEntry(section: section, title: title, keys: keys)]
        }
    }

    static func matching(_ query: String, in entries: [ShortcutEntry]) -> [ShortcutEntry] {
        let words = query.split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return entries }
        return entries.filter { entry in
            let text = "\(entry.section) \(entry.title) \(entry.keys)"
            return words.allSatisfy {
                text.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil
            }
        }
    }

    static func keyText(_ item: NSMenuItem) -> String {
        guard !item.keyEquivalent.isEmpty else { return "" }
        return keyString(item.keyEquivalent, modifiers: item.keyEquivalentModifierMask)
    }

    static func keyString(_ key: String, modifiers: NSEvent.ModifierFlags) -> String {
        var text = ""
        if modifiers.contains(.control) { text += "⌃" }
        if modifiers.contains(.option) { text += "⌥" }
        var shift = modifiers.contains(.shift)
        var name = key
        switch key {
        case "\r": name = "↩"
        case "\u{1B}": name = "⎋"
        case "\t": name = "⇥"
        case " ": name = "Пробел"
        case "\u{8}", "\u{7F}": name = "⌫"
        case "\u{F700}": name = "↑"
        case "\u{F701}": name = "↓"
        case "\u{F702}": name = "←"
        case "\u{F703}": name = "→"
        default:
            if key.count == 1, key.lowercased() != key { shift = true }
            name = key.count == 1 ? key.uppercased() : key
        }
        if shift { text += "⇧" }
        if modifiers.contains(.command) { text += "⌘" }
        return text + name
    }
}
