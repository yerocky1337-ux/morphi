import Foundation

struct TimedLyrics: Codable, Sendable {
    struct Line: Equatable, Identifiable, Codable, Sendable {
        var id: TimeInterval { time }
        let time: TimeInterval
        let text: String
        var cues: [Cue]?

        /// UTF-16 offsets also work with NSRange and multi-code-point emoji.
        struct Cue: Equatable, Codable, Sendable {
            let at: TimeInterval
            let offset: Int
        }
        private static let karaoke = try? NSRegularExpression(pattern: #"<([0-9]{1,5}):([0-5][0-9](?:\.[0-9]{1,3})?)>"#)

        static func parse(_ raw: String, at time: TimeInterval, original: TimeInterval) -> Self {
            let plain = Self(time: time, text: raw)
            guard raw.contains("<"), let karaoke, raw.utf8.count <= 16_384 else { return plain }
            var result = "", start = raw.startIndex
            var cues = [Cue]()
            var invalid = false
            for match in karaoke.matches(in: raw, range: NSRange(raw.startIndex..., in: raw)) {
                guard let range = Range(match.range, in: raw),
                      let m = Range(match.range(at: 1), in: raw), let s = Range(match.range(at: 2), in: raw),
                      let minutes = Double(raw[m]), let seconds = Double(raw[s]) else { continue }
                result += raw[start..<range.lowerBound]
                start = range.upperBound
                let t = time + (minutes * 60 + seconds - original)
                if t + 0.001 < (cues.last?.at ?? time) { invalid = true }
                let cue = Cue(at: max(t, time), offset: result.utf16.count)
                if cues.last?.offset == cue.offset { cues.removeLast() }
                cues.append(cue)
            }
            guard !cues.isEmpty else { return plain }
            result += raw[start...]
            if cues[0].offset > 0 { cues.insert(Cue(at: time, offset: 0), at: 0) }
            return Self(time: time, text: result, cues: invalid ? nil : cues)
        }

        /// Explicit word times take precedence. Ordinary LRC provides line times only.
        /// Fall back to an estimated sweep between those boundaries without changing line timing.
        func highlight(at position: Double, until end: Double) -> Double {
            guard position.isFinite, position >= time else { return 0 }
            let length = Double(text.utf16.count)
            guard length > 0 else { return 0 }
            let finish = end.isFinite && end > time ? end : time + 4
            if position >= finish { return length }
            func interpolate(_ a: Double, _ b: Double, _ x: Double, _ y: Double) -> Double {
                let t = min(1, max(0, (position - a) / max(0.001, b - a)))
                return min(length, max(0, x + (y - x) * t))
            }
            if let cues, let first = cues.first {
                if position < first.at { return 0 }
                var lo = 0, hi = cues.count
                while lo + 1 < hi {
                    let mid = (lo + hi) / 2
                    if cues[mid].at <= position { lo = mid } else { hi = mid }
                }
                let c = cues[lo]
                let next = hi < cues.count ? cues[hi] : Cue(at: finish, offset: Int(length))
                return interpolate(c.at, min(next.at, finish), Double(c.offset), Double(next.offset))
            }
            return interpolate(time, min(finish, time + max(1.2, 0.19 * length)), 0, length)
        }
    }

    func lineEnd(_ index: Int, fallbackDuration: Double = 0) -> Double {
        guard lines.indices.contains(index) else { return 0 }
        if index + 1 < lines.count { return lines[index + 1].time }
        let duration = self.duration ?? fallbackDuration
        return duration > lines[index].time ? duration : lines[index].time + 4
    }

    let lines: [Line]
    let plain: String
    let instrumental: Bool
    let duration: TimeInterval?

    private static let timestamp = try? NSRegularExpression(pattern: #"^\[(\d+):([0-5]\d(?:\.\d{1,3})?)\]"#)

    /// Разбирает LRC: строки с метками времени [mm:ss.xx], несколько меток в строке,
    /// служебные теги [ar:…], [ti:…] пропускаются.
    init(_ lrc: String, duration: TimeInterval? = nil, plain: String? = nil, instrumental: Bool = false) {
        self.duration = duration
        self.instrumental = instrumental
        var result: [Line] = []
        var untimed: [String] = []
        for rawLine in lrc.components(separatedBy: .newlines) {
            var rest = rawLine.trimmingCharacters(in: .whitespaces)
            var times: [TimeInterval] = []
            while let match = Self.timestamp?.firstMatch(in: rest, range: NSRange(rest.startIndex..., in: rest)),
                  let minutesRange = Range(match.range(at: 1), in: rest),
                  let secondsRange = Range(match.range(at: 2), in: rest),
                  let end = Range(match.range, in: rest)?.upperBound,
                  let minutes = Double(rest[minutesRange]), let seconds = Double(rest[secondsRange]),
                  minutes.isFinite, minutes <= 100_000 {
                times.append(minutes * 60 + seconds)
                rest = String(rest[end...])
            }
            let text = rest.trimmingCharacters(in: .whitespaces)
            if !times.isEmpty {
                let original = times[0]
                result += times.map { Line.parse(text, at: $0, original: original) }
            } else if !(text.hasPrefix("[") && text.hasSuffix("]") && text.contains(":")) {
                untimed.append(text)
            }
        }
        let sorted = result.enumerated().sorted {
            ($0.element.time, $0.offset) < ($1.element.time, $1.offset)
        }.map(\.element)
        var grouped: [Line] = []
        for line in sorted {
            if let last = grouped.last, last.time == line.time {
                if line.text.isEmpty || last.text == line.text { continue }
                grouped[grouped.count - 1] = Line(time: line.time, text: last.text.isEmpty ? line.text : last.text + "\n" + line.text)
            } else {
                grouped.append(line)
            }
        }
        lines = grouped
        let timed = sorted.map(\.text)
        if let plain {
            self.plain = Self.normalizedPlain(plain)
        } else if sorted.contains(where: { !$0.text.isEmpty }) {
            self.plain = Self.normalizedPlain(timed.joined(separator: "\n"))
        } else {
            self.plain = Self.normalizedPlain(untimed.joined(separator: "\n"))
        }
    }

    /// Только обычный текст (lrclib отдаёт plainLyrics, если syncedLyrics нет).
    init(plainText: String, duration: TimeInterval? = nil, instrumental: Bool = false) {
        lines = []
        self.duration = duration
        self.instrumental = instrumental
        plain = Self.normalizedPlain(plainText)
    }

    /// Строки без таймкодов: убираем ведущие и хвостовые пустые, подряд идущие пустые схлопываем.
    static func plainLines(_ text: String) -> [String] {
        var result: [String] = []
        var previousWasEmpty = true
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty {
                if previousWasEmpty { continue }
                result.append("")
                previousWasEmpty = true
            } else {
                result.append(line)
                previousWasEmpty = false
            }
        }
        while let last = result.last, last.isEmpty { result.removeLast() }
        return result
    }

    private static func normalizedPlain(_ text: String) -> String {
        plainLines(text).joined(separator: "\n")
    }

    /// Полный текст песни для показа без синхронизации: обычный текст, а если его нет — строки с таймкодами.
    var displayText: String {
        if !plain.isEmpty { return plain }
        return lines.map(\.text).joined(separator: "\n")
    }

    var hasTimedLines: Bool { lines.contains { !$0.text.isEmpty } }

    func activeIndex(at position: TimeInterval) -> Int? {
        guard position.isFinite else { return nil }
        var start = 0
        var end = lines.count
        while start < end {
            let middle = (start + end) / 2
            if lines[middle].time <= position { start = middle + 1 }
            else { end = middle }
        }
        return start == 0 ? nil : start - 1
    }

    func activeIndex(at position: TimeInterval, offset: TimeInterval) -> Int? {
        activeIndex(at: position + offset)
    }

    func nextChange(after position: TimeInterval, offset: TimeInterval = 0) -> TimeInterval? {
        guard position.isFinite, offset.isFinite else { return nil }
        let next = (activeIndex(at: position, offset: offset) ?? -1) + 1
        return lines.indices.contains(next) ? lines[next].time - offset : nil
    }

    static func cleanTitle(_ title: String) -> String {
        var value = title
        for marker in [" (", " [", " feat.", " ft."] {
            if let range = value.range(of: marker, options: .caseInsensitive) { value = String(value[..<range.lowerBound]) }
        }
        return value.replacingOccurrences(of: #"(?i)\s*[-–—]\s*(?:[^-–—]*\s)?(?:mix|remix|edit|version|live|acoustic|instrumental|karaoke)\s*$"#,
                                          with: "", options: .regularExpression).trimmingCharacters(in: .whitespaces)
    }

    private struct Record: Decodable {
        let duration: Double
        let trackName: String?
        let artistName: String?
        let instrumental: Bool?
        let syncedLyrics: String?
        let plainLyrics: String?

        func result(_ length: Double, allowsPlain: Bool) -> TimedLyrics? {
            guard duration >= 0, length <= 0 || abs(duration - length) <= 2 else { return nil }
            if instrumental == true { return allowsPlain ? TimedLyrics("", duration: duration, instrumental: true) : nil }
            if let source = syncedLyrics {
                let lyrics = TimedLyrics(source, duration: duration, plain: plainLyrics)
                if lyrics.hasTimedLines { return lyrics }
            }
            guard allowsPlain, let text = plainLyrics else { return nil }
            let lyrics = TimedLyrics(plainText: text, duration: duration)
            return lyrics.plain.isEmpty ? nil : lyrics
        }
    }

    static func response(_ data: Data, duration: TimeInterval, allowsPlain: Bool = false) -> TimedLyrics? {
        (try? JSONDecoder().decode(Record.self, from: data))?.result(duration, allowsPlain: allowsPlain)
    }

    static func searchResponse(_ data: Data, duration: Double, title: String, artist: String) -> TimedLyrics? {
        guard let records = try? JSONDecoder().decode([Record].self, from: data) else { return nil }
        func mainArtist(_ name: String) -> String {
            String(name.lowercased().prefix(while: { $0 != "," && $0 != "&" })).trimmingCharacters(in: .whitespaces)
        }
        let candidates = records.filter { item in
            if let name = item.trackName, cleanTitle(name).lowercased() != cleanTitle(title).lowercased() { return false }
            if let by = item.artistName, !artist.isEmpty, mainArtist(by) != mainArtist(artist) { return false }
            return item.instrumental != true && (duration <= 0 || abs(item.duration - duration) <= 2)
        }.sorted { abs($0.duration - duration) < abs($1.duration - duration) }
        var fallback: TimedLyrics?
        for item in candidates {
            guard let value = item.result(duration, allowsPlain: true) else { continue }
            if value.hasTimedLines { return value }
            if fallback == nil { fallback = value }
        }
        return fallback
    }

    /// Импортированный файл: .lrc с метками времени или обычный текст; BOM и кодировка Windows-1251 учитываются.
    static func imported(from data: Data, duration: TimeInterval?) -> TimedLyrics? {
        guard data.count <= 1_048_576 else { return nil }
        let utf16 = data.starts(with: [0xff, 0xfe]) || data.starts(with: [0xfe, 0xff])
        guard var text = utf16 ? String(data: data, encoding: .utf16)
            : (String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1251)),
              !text.contains("\0"), text.split(whereSeparator: \.isNewline).allSatisfy({ $0.count <= 4096 }) else { return nil }
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
        let lyrics = TimedLyrics(text, duration: duration)
        return lyrics.hasTimedLines || !lyrics.displayText.isEmpty ? lyrics : nil
    }
}

struct LyricsLoadState<Track: Equatable> {
    private(set) var track: Track?
    private var requestID = UUID()

    mutating func begin(_ track: Track) -> UUID {
        self.track = track
        requestID = UUID()
        return requestID
    }

    mutating func invalidate() {
        track = nil
        requestID = UUID()
    }

    func isCurrent(_ id: UUID) -> Bool { id == requestID }

    func accepts(_ id: UUID, for track: Track?) -> Bool {
        isCurrent(id) && self.track == track
    }
}

struct LyricsSeekState {
    private(set) var scrub: Double?
    private var pending: (id: UUID, value: Double, until: Double)?
    var pendingID: UUID? { pending?.id }

    static func position(_ value: Double, duration: Double, canSeek: Bool) -> Double? {
        guard canSeek, value.isFinite, duration.isFinite, duration > 0 else { return nil }
        return min(duration, max(0, value))
    }

    mutating func preview(_ value: Double, duration: Double, canSeek: Bool) {
        pending = nil
        scrub = Self.position(value, duration: duration, canSeek: canSeek)
    }

    mutating func commit(now: Double) -> Double? {
        guard let value = scrub else { return nil }
        scrub = nil
        pending = (UUID(), value, now + 1.5)
        return value
    }

    mutating func visible(_ player: Double, now: Double) -> Double {
        if let scrub { return scrub }
        if let pending, now < pending.until && abs(pending.value - player) > 0.75 { return pending.value }
        pending = nil
        return player.isFinite ? player : 0
    }

    mutating func cancel() {
        pending = nil
        scrub = nil
    }
}

extension TimedLyrics {
    static func translation(_ input: String, expected: Int) -> [String]? {
        guard (1...24).contains(expected), input.utf8.count <= 64_000,
              let list = try? JSONDecoder().decode([String].self, from: Data(input.utf8)),
              list.count == expected, list.allSatisfy({ !$0.isEmpty && $0.count <= 1200 }) else { return nil }
        return list
    }
}
