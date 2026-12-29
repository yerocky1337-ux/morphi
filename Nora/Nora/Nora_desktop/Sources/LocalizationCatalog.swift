import Foundation

/// Immutable RU/EN catalog. Unknown locales use Russian, unknown keys echo the key.
struct LocalizationCatalog: Sendable {
    private struct Catalog: Decodable {
        let strings: [String: Entry]
        struct Entry: Decodable { let localizations: [String: Translation] }
        struct Translation: Decodable {
            let stringUnit: UnitValue?
            let variations: Variations?
        }
        struct UnitValue: Decodable { let value: String }
        struct Form: Decodable { let stringUnit: UnitValue }
        struct Variations: Decodable { let plural: [String: Form] }
    }

    private struct Table: Sendable {
        var strings: [String: String] = [:]
        var plurals: [String: [String: String]] = [:]
    }
    private let tables: [String: Table]

    init(url: URL) throws {
        let catalog = try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: url))
        var result: [String: Table] = [:]
        for (key, entry) in catalog.strings {
            for (language, translation) in entry.localizations {
                if let unit = translation.stringUnit {
                    result[language, default: Table()].strings[key] = unit.value
                } else if let forms = translation.variations?.plural {
                    result[language, default: Table()].plurals[key] = forms.mapValues { $0.stringUnit.value }
                }
            }
        }
        tables = result
    }

    init(bundle: Bundle = .main) throws {
        if let source = bundle.url(forResource: "Localizable", withExtension: "xcstrings") {
            try self.init(url: source)
        } else {
            try self.init(compiledBundle: bundle)
        }
    }

    // Xcode compiles this catalog's single-count variations into a "value" dictionary.
    private init(compiledBundle bundle: Bundle) throws {
        struct Rule: Decodable { let value: [String: String] }
        guard let root = bundle.resourceURL else { throw CocoaError(.fileNoSuchFile) }
        let decoder = PropertyListDecoder()
        var result: [String: Table] = [:]
        for language in ["ru", "en"] {
            let directory = root.appendingPathComponent("\(language).lproj")
            let strings = try Data(contentsOf: directory.appendingPathComponent("Localizable.strings"))
            let rules = try Data(contentsOf: directory.appendingPathComponent("Localizable.stringsdict"))
            result[language] = Table(
                strings: try decoder.decode([String: String].self, from: strings),
                plurals: try decoder.decode([String: Rule].self, from: rules).mapValues(\.value)
            )
        }
        tables = result
    }

    private func language(_ locale: String) -> String {
        locale.lowercased().prefix { $0 != "-" && $0 != "_" } == "en" ? "en" : "ru"
    }

    func localized(_ key: String, locale: String = "ru") -> String {
        tables[language(locale)]?.strings[key] ?? tables["ru"]?.strings[key] ?? key
    }

    /// Use count.messages, count.minutes, count.reminders, count.files,
    /// count.notes, count.items, count.tracks or count.days.
    func localizedPlural(_ key: String, count: Int, locale: String = "ru") -> String {
        let requested = language(locale)
        let lang = tables[requested]?.plurals[key] == nil ? "ru" : requested
        guard let forms = tables[lang]?.plurals[key] else { return localized(key, locale: locale) }
        let n = count.magnitude
        let category: String
        if lang == "en" {
            category = n == 1 ? "one" : "other"
        } else if (11...14).contains(n % 100) {
            category = "many"
        } else {
            switch n % 10 {
            case 1: category = "one"
            case 2...4: category = "few"
            default: category = "many"
            }
        }
        return (forms[category] ?? forms["other"] ?? key).replacingOccurrences(of: "%lld", with: String(count))
    }
}
