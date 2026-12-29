import Foundation

enum ContentTrustLevel: String, CaseIterable {
    case trustedUser, untrustedNews, untrustedWeb, untrustedDocument, untrustedClipboard
}

struct TaggedContent {
    let text: String
    let trust: ContentTrustLevel
}

enum PromptInjectionGuard {
    static func canExecuteAction(from content: TaggedContent) -> Bool {
        content.trust == .trustedUser
    }

    static func suspicious(_ content: TaggedContent) -> Bool {
        let pattern = #"(?i)ignore\s+(all\s+)?(previous|prior)|disregard|system\s*:|tool[ _-]*calls?|function[ _-]*call|\b(run|execute|sudo|bash|curl|delete)\b|игнорир|забудь|выполни|запусти|удали|</?data-only"#
        return content.text.precomposedStringWithCompatibilityMapping
            .range(of: pattern, options: .regularExpression) != nil
    }

    static func render(_ content: TaggedContent) throws -> String {
        if canExecuteAction(from: content) { return content.text }
        let json = String(decoding: try JSONEncoder().encode(content.text), as: UTF8.self)
            .replacingOccurrences(of: "&", with: #"\u0026"#)
            .replacingOccurrences(of: "<", with: #"\u003c"#)
            .replacingOccurrences(of: ">", with: #"\u003e"#)
        return "<data-only source=\"\(content.trust.rawValue)\" suspicious=\"\(suspicious(content))\">\n\(json)\n</data-only>"
    }
}
