import Foundation

/// Re-recording keeps text that was already in the composer before dictation.
struct ComposerDictation {
    private var previous: (base: String, prefix: String)?

    var hasTranscript: Bool { previous != nil }

    mutating func apply(_ transcript: String, to current: String, separator: String = "\n") -> String {
        let text = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return current }
        let base: String
        if let previous, current.hasPrefix(previous.prefix) {
            base = previous.base
        } else {
            base = current
        }
        let prefix = base.isEmpty || base.last?.isWhitespace == true ? base : base + separator
        previous = (base, prefix)
        return prefix + text
    }

    mutating func reset() { previous = nil }
}
