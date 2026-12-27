import Foundation

/// A match is optional. Keeping the original link is essential to sync, likes and the queue.
struct MusicVersion: Codable, Equatable, Sendable {
    enum Source: String, Codable, Sendable { case yandex, apple }
    let source: Source
    let link: String
    let title: String
    let artist: String
    let seconds: Double

    struct Query: Hashable, Sendable {
        let title: String
        let artist: String
        let seconds: Double
        var searchable: Bool {
            !title.isEmpty && !artist.isEmpty && title.utf8.count <= 384 && artist.utf8.count <= 256
                && !title.contains("://") && !artist.contains("://") && (1...86400).contains(seconds)
        }
        var term: String { artist + " " + MusicVersion.untagged(title) }
    }

    private static let qualifier = try? NSRegularExpression(
        pattern: #"(?ix)\s*(?:[\(\[]\s*(?:clean(?:\s+(?:version|edit))?|explicit(?:\s+version)?|uncensored|dirty(?:\s+version)?|без\s+цензуры|с\s+цензурой|цензурная\s+версия)\s*[\)\]]|[-–—]\s*(?:explicit|clean|uncensored|dirty)(?:\s+version)?)\s*$"#)
    private static func untagged(_ value: String) -> String {
        qualifier?.stringByReplacingMatches(in:value,range:NSRange(value.startIndex...,in:value),withTemplate:"") ?? value
    }
    private static func key(_ value: String) -> String {
        value.precomposedStringWithCanonicalMapping.lowercased().replacingOccurrences(of:"ё",with:"е")
            .replacingOccurrences(of:"’",with:"'").replacingOccurrences(of:"–",with:"-")
            .replacingOccurrences(of:"—",with:"-").split(whereSeparator:\.isWhitespace).joined(separator:" ")
    }
    private static func artistKey(_ value: String) -> String {
        // Keep the entire credited lineup. A cover or a missing guest is a different recording.
        key(value).replacingOccurrences(of:#"\s*(?:,|\s+&\s+|\s+feat\.?\s+|\s+ft\.?\s+)\s*"#,
                                          with:",",options:.regularExpression)
    }
    var validatedLink: URL? {
        guard let c = URLComponents(string:link), c.scheme == "https",
              c.user == nil, c.password == nil, c.port == nil, c.fragment == nil,
              c.path.utf8.count <= 768, !c.path.split(separator:"/").contains("..") else { return nil }
        switch source {
        case .yandex:
            guard c.host == "music.yandex.ru", c.query == nil,
                  c.percentEncodedPath.range(of:#"^/(?:album/[0-9]{1,19}/)?track/[0-9]{1,19}\z"#,options:.regularExpression) != nil
            else { return nil }
        case .apple:
            guard c.host == "music.apple.com", let country = c.path.split(separator:"/").first,
                  country.utf8.count == 2, c.path.hasPrefix("/\(country)/album/") || c.path.hasPrefix("/\(country)/song/"),
                  c.queryItems?.allSatisfy({ $0.name == "i" && $0.value?.range(of:#"^[0-9]{1,20}\z"#,options:.regularExpression) != nil }) ?? true
            else { return nil }
        }
        return c.url
    }
    func matches(_ original: Query) -> Bool {
        guard original.searchable, validatedLink != nil, abs(seconds-original.seconds) <= 2,
              seconds.isFinite, !title.isEmpty, !artist.isEmpty, title.utf8.count < 600, artist.utf8.count < 512,
              title.range(of:#"(?i)\b(clean|radio edit|censored|с цензурой|цензурная)\b"#,options:.regularExpression) == nil
        else { return false }
        let sourceTitle = Self.key(Self.untagged(original.title))
        return !sourceTitle.isEmpty && sourceTitle == Self.key(Self.untagged(title)) &&
            Self.artistKey(artist) == Self.artistKey(original.artist)
    }
    static func best(_ choices: [Self], for original: Query) -> Self? {
        choices.filter { $0.matches(original) }.min { a,b in
            if a.source != b.source { return a.source == .yandex }
            return abs(a.seconds-original.seconds) < abs(b.seconds-original.seconds)
        }
    }

    /// The Apple catalogue is for discovery. A preview is never treated as a full recording.
    static func appleResults(_ data: Data) -> [Self] {
        guard let json = try? JSONSerialization.jsonObject(with:data) as? [String:Any],
              let songs = json["results"] as? [[String:Any]] else { return [] }
        return songs.prefix(40).compactMap { song in
            guard song["kind"] as? String == "song", song["trackExplicitness"] as? String == "explicit",
                  let title = song["trackName"] as? String, let artist = song["artistName"] as? String,
                  let length = song["trackTimeMillis"] as? Double, let raw = song["trackViewUrl"] as? String,
                  var c = URLComponents(string:raw), let id = (song["trackId"] as? NSNumber)?.stringValue
            else { return nil }
            c.queryItems = c.queryItems?.filter { $0.name == "i" }
            if c.queryItems?.isEmpty == true { c.query = nil }
            guard c.queryItems?.first?.value == id || c.path.hasSuffix("/"+id) && c.path.contains("/song/"),
                  let link = c.string else { return nil }
            let candidate = Self(source:.apple,link:link,title:title,artist:artist,seconds:length/1000)
            return candidate.validatedLink == nil ? nil : candidate
        }
    }

    static func searchURL(_ query: Query, source: Source) -> URL? {
        guard query.searchable else { return nil }
        let apple = source == .apple
        var c = URLComponents()
        c.scheme = "https"
        c.host = apple ? "itunes.apple.com" : "api.music.yandex.net"
        c.path = "/search"
        let fields = apple
            ? [("entity","song"),("media","music"),("explicit","Yes"),("limit","20"),("term",query.term)]
            : [("type","track"),("page","0"),("nocorrect","true"),("text",query.term)]
        c.queryItems = fields.map { URLQueryItem(name:$0.0,value:$0.1) }
        c.percentEncodedQuery = c.percentEncodedQuery?.replacingOccurrences(of:"+",with:"%2B")
        return c.url
    }
}
