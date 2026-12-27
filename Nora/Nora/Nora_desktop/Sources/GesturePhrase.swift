import Foundation

struct GesturePhrase {
    private(set) var text = ""
    private var undoStack: [(text: String, letter: Bool)] = []
    private var lastWasLetter = false

    mutating func sync(_ edited: String) {
        guard edited != text else { return }
        text = edited
        undoStack.removeAll()
        lastWasLetter = false
    }

    private mutating func change(_ value: String, letter: Bool) {
        guard value != text else { return }
        undoStack.append((text, lastWasLetter))
        if undoStack.count > 100 { undoStack.removeFirst() }
        text = value
        lastWasLetter = letter
    }

    mutating func append(_ word: String, letter: Bool) {
        let value = word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        let needsSpace = !text.isEmpty && text.last?.isWhitespace == false && !(letter && lastWasLetter)
        change(text + (needsSpace ? " " : "") + (letter ? value.lowercased() : value), letter: letter)
    }

    mutating func space() {
        guard !text.isEmpty, text.last?.isWhitespace == false else { return }
        change(text + " ", letter: false)
    }

    mutating func punctuation(_ mark: String) {
        guard [".", ",", "?", "!"].contains(mark), !text.isEmpty else { return }
        let trimmed = String(text.reversed().drop(while: { $0.isWhitespace }).reversed())
        guard !trimmed.isEmpty else { return }
        change(trimmed + mark, letter: false)
    }

    mutating func undo() {
        if let previous = undoStack.popLast() {
            text = previous.text
            lastWasLetter = previous.letter
        } else if !text.isEmpty {
            text.removeLast()
            lastWasLetter = false
        }
    }

    private func safeRange(_ selection: NSRange) -> NSRange {
        let source = text as NSString
        let location = min(max(0, selection.location), source.length)
        let length = min(max(0, selection.length), source.length - location)
        if length > 0 { return source.rangeOfComposedCharacterSequences(for: NSRange(location: location, length: length)) }
        if location < source.length {
            let character = source.rangeOfComposedCharacterSequence(at: location)
            return NSRange(location: character.location, length: 0)
        }
        return NSRange(location: location, length: 0)
    }

    @discardableResult
    mutating func insertLiteral(_ value: String, at selection: NSRange) -> Int {
        let range = safeRange(selection)
        let source = text as NSString
        change(source.replacingCharacters(in: range, with: value), letter: false)
        return range.location + (value as NSString).length
    }

    @discardableResult
    mutating func insert(_ word: String, letter: Bool, at selection: NSRange) -> Int {
        let value = word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return min(selection.location, (text as NSString).length) }
        let range = safeRange(selection)
        let source = text as NSString
        let before = source.substring(to: range.location)
        let after = source.substring(from: NSMaxRange(range))
        let atEnd = NSMaxRange(range) == source.length
        let joinsLetters = letter && (lastWasLetter || !atEnd)
        let leading = !before.isEmpty && before.last?.isWhitespace == false && !joinsLetters ? " " : ""
        let trailing = !after.isEmpty && after.first?.isWhitespace == false && !".,!?;:)".contains(after.first!) && !letter ? " " : ""
        let trimmed = before.trimmingCharacters(in: .whitespacesAndNewlines)
        let startsSentence = trimmed.isEmpty || trimmed.last.map { ".!?".contains($0) } == true
        var inserted = letter ? value.lowercased() : value
        if startsSentence { inserted = inserted.prefix(1).uppercased() + inserted.dropFirst() }
        change(before + leading + inserted + trailing + after, letter: letter)
        return (before + leading + inserted + trailing as NSString).length
    }

    @discardableResult
    mutating func insertPunctuation(_ mark: String, at selection: NSRange) -> Int {
        guard [".", ",", "?", "!"].contains(mark) else { return selection.location }
        let range = safeRange(selection)
        let source = text as NSString
        let before = String(source.substring(to: range.location).reversed().drop(while: { $0.isWhitespace }).reversed())
        guard !before.isEmpty else { return range.location }
        let after = source.substring(from: NSMaxRange(range))
        let separator = !after.isEmpty && after.first?.isWhitespace == false ? " " : ""
        change(before + mark + separator + after, letter: false)
        return (before + mark + separator as NSString).length
    }

    @discardableResult
    mutating func deleteWord(at selection: NSRange) -> Int {
        let range = safeRange(selection)
        if range.length > 0 { return insertLiteral("", at: range) }
        let source = text as NSString
        var before = source.substring(to: range.location)
        let after = source.substring(from: range.location)
        while before.last?.isWhitespace == true { before.removeLast() }
        while let last = before.last, !last.isWhitespace { before.removeLast() }
        change(before + after, letter: false)
        return (before as NSString).length
    }

    mutating func clear() { change("", letter: false) }
}

struct GestureEmissionGate {
    private var labels: [String] = []
    private var emitted = Set<String>()
    private var armed = true

    mutating func requireNeutral() {
        labels.removeAll()
        emitted.removeAll()
        armed = false
    }

    mutating func accept(_ label: String, neutral: Bool, needed: Int) -> Bool {
        labels.append(neutral ? "—" : label)
        if labels.count > 10 { labels.removeFirst(labels.count - 10) }
        if neutral {
            if labels.count >= 4 && labels.suffix(4).allSatisfy({ $0 == "—" }) {
                emitted.removeAll()
                armed = true
            }
            return false
        }
        guard armed, label != "?", labels.count >= needed,
              labels.suffix(needed).allSatisfy({ $0 == label }), !emitted.contains(label) else { return false }
        emitted.insert(label)
        return true
    }
}
