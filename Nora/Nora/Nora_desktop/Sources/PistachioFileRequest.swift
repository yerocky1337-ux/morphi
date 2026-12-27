import Foundation

struct PistachioFileResult: Equatable, Sendable {
    let url: URL
    let modified: Date?
    let folder: Bool
}

struct PistachioFileRequest: Equatable {
    let index: Int
    let timer: Int?

    static func query(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: #"^(?:последн(?:ий|юю|ее|ие)|свеж(?:ий|ую|ее|ие))\s+"#,
                                  with: "", options: [.regularExpression, .caseInsensitive])
            .trimmingCharacters(in: CharacterSet(charactersIn: "«»“”\" "))
    }

    /// Only a literal follow-up in the same live conversation can reference a result.
    static func choice(_ raw: String, since: Date, count: Int, now: Date = Date()) -> Self? {
        guard count > 0, (0..<120).contains(now.timeIntervalSince(since)),
              !raw.contains("\n"), !raw.contains("?") else { return nil }
        let source = LocalRequest.body(raw).lowercased()
            .trimmingCharacters(in: CharacterSet(charactersIn: "!. "))
        let halves = source.components(separatedBy: " и ")
        guard let command = halves.first, halves.count <= 2 else { return nil }
        let ordinal = ["первый", "второй", "третий", "четвертый", "пятый"]
        guard let index = ordinal.firstIndex(where: { command == "открой " + $0 || command == "открой " + $0 + " файл" }),
              index < count else { return nil }
        if halves.count == 1 { return Self(index: index, timer: nil) }
        guard let action = halves.last, action.hasPrefix("поставь таймер ") || action.hasPrefix("запусти таймер "),
              case .timer(let seconds) = LocalRequest.parse(action), seconds > 0 else { return nil }
        return Self(index: index, timer: seconds)
    }
}
