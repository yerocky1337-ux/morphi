import AppKit

// MARK: - Значки на старых macOS

/// Нора работает начиная с macOS 12 Monterey, а часть значков SF Symbols появилась позже.
/// Все значки Норы проходят здесь: нет такого в системе — берём похожий старый, а не пустое место.
extension NSImage {
    convenience init?(compatSymbol name: String, accessibilityDescription: String?) {
        self.init(systemSymbolName: SymbolCompat.resolve(name), accessibilityDescription: accessibilityDescription)
    }
}

enum SymbolCompat {
    /// Новый значок → похожий, который есть в macOS 12.
    static let fallbacks: [String: String] = [
        "app.badge.plus": "plus.app",
        "bell.and.waves.left.and.right.fill": "bell.fill",
        "bubble": "bubble.left",
        "cat": "pawprint", "dog": "pawprint",
        "document": "doc", "text.document": "doc.text",
        "dollarsign": "dollarsign.circle", "eurosign": "eurosign.circle", "yensign": "yensign.circle",
        "turkishlirasign": "turkishlirasign.circle", "tengesign": "tengesign.circle", "polishzlotysign": "banknote",
        "film.stack": "film",
        "finder": "folder",
        "gauge.medium": "gauge", "gauge.with.dots.needle.50percent": "gauge",
        "key.horizontal.fill": "key.fill",
        "phone.bubble": "phone.bubble.left",
        "photo.badge.plus": "photo",
        "play.square.stack": "play.rectangle",
        "sun.max.trianglebadge.exclamationmark": "sun.max.fill",
        "text.line.first.and.arrowtriangle.forward": "arrow.turn.down.right",
        "translate": "character.bubble",
        "water.waves": "wave.3.right",
    ]

    private static var cache: [String: String] = [:]

    static func resolve(_ name: String) -> String {
        if let known = cache[name] { return known }
        let resolved: String
        if NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil {
            resolved = name
        } else if let fallback = fallbacks[name], NSImage(systemSymbolName: fallback, accessibilityDescription: nil) != nil {
            resolved = fallback
        } else {
            // Совсем неизвестный значок — нейтральный кружок, но не пустота и не падение.
            resolved = "circle.dashed"
        }
        cache[name] = resolved
        return resolved
    }
}
