import Foundation

func check(_ name: String, _ value: @autoclosure () -> Bool) {
    guard value() else { fatalError("FAIL: " + name) }
    print("PASS: " + name)
}
func json(_ object: Any) throws -> Data { try JSONSerialization.data(withJSONObject: object) }

let search = MusicDiscovery.searchURL("AC/DC & \"live\" OR *:*")
let parameters = URLComponents(url: search, resolvingAgainstBaseURL: false)!.queryItems!
check("query stays in one parameter", parameters.filter { $0.name == "q" }.count == 1 && parameters.count == 4)
check("query quotes escaped", parameters[0].value!.contains("\\\"live\\\""))
let ids = try MusicDiscovery.itemIDs(json(["response": ["docs": [["identifier": "valid-item"], ["identifier": "../escape"], ["identifier": ".."], ["identifier": "https://example.com"]]]]))
check("invalid identifiers excluded", ids == ["valid-item"])
let validMeta: [String: Any] = ["mediatype": "audio", "creator": ["Artist", "Band"], "licenseurl": "https://creativecommons.org/licenses/by/4.0/"]
let files: [[String: Any]] = [
    ["name": "song.flac", "size": "20000", "title": "Song"],
    ["name": "song.mp3", "original": "song.flac", "size": "10000", "title": "Song"],
    ["name": "../outside.mp3", "size": "100"],
    ["name": "huge.mp3", "size": "999999999999"],
    ["name": "image.jpg", "size": "100"],
    ["name": "private.mp3", "size": "100", "private": "true"],
]
let tracks = try MusicDiscovery.tracks(json(["metadata": validMeta, "files": files]), itemID: "album")
check("only one playable version per track", tracks.count == 1 && tracks[0].file == "song.mp3")
check("creator array preserved", tracks[0].artist == "Artist, Band")
check("source kept", tracks[0].source.absoluteString == "https://archive.org/details/album")
check("filename stable and safe", tracks[0].filename == tracks[0].filename && !tracks[0].filename.contains("/") && tracks[0].filename.hasSuffix(".mp3"))
var fakeLicense = validMeta
fakeLicense["licenseurl"] = "https://creativecommons.org.evil.test/licenses/by/4.0/"
let fake = try MusicDiscovery.tracks(json(["metadata": fakeLicense, "files": files]), itemID: "album")
check("license host checked", fake.isEmpty)
let restricted = try MusicDiscovery.tracks(json(["metadata": validMeta, "files": files, "nodownload": true]), itemID: "album")
check("download restriction honored", restricted.isEmpty)
let dark = try MusicDiscovery.tracks(json(["metadata": validMeta, "files": files, "is_dark": "true"]), itemID: "album")
check("unavailable recording excluded", dark.isEmpty)
check("archive CDN permitted", MusicDiscoveryDownload.allowed(URL(string: "https://ia800123.us.archive.org/file.mp3")))
check("unrelated redirect rejected", !MusicDiscoveryDownload.allowed(URL(string: "https://archive.org.evil.test/file.mp3")))
check("plain HTTP rejected", !MusicDiscoveryDownload.allowed(URL(string: "http://archive.org/file.mp3")))
do {
    _ = try MusicDiscovery.itemIDs(json(["unexpected": true]))
    fatalError("malformed response accepted")
} catch { print("PASS: malformed response rejected") }
print("Music discovery checks passed")

let page = URL(string: "https://music.example.org/search?q=test")!
let html = """
<a href="/audio/band-song.mp3">Band — Song</a>
<a href='https://foreign.example.org/band-song.mp3'>Band Song</a>
<a href="/audio/another.mp3">Another track</a>
<a href="/audio/band-song.mp3">Band Song duplicate</a>
"""
let websiteHits = MusicDiscovery.websiteTracks(html, page: page, query: "band song")
check("custom site only returns matching audio links on the same host", websiteHits.map(\.downloadURL.path) == ["/audio/band-song.mp3"])
let embeddedHTML = """
<audio controls src="/audio/embedded-song.mp3"></audio>
<audio><source src='https://www.music.example.org/audio/embedded-live.m4a'></audio>
<audio><source src='https://foreign.example.org/embedded-song.mp3'></audio>
<source src="/audio/embedded-song.mp3">
"""
let embeddedHits = MusicDiscovery.websiteTracks(embeddedHTML, page: page, query: "embedded")
check("embedded audio found once and restricted to the site", embeddedHits.map(\.downloadURL.path) ==
      ["/audio/embedded-song.mp3", "/audio/embedded-live.m4a"])
check("www redirects accepted without accepting arbitrary subdomains",
      MusicDiscovery.sameWebsiteHost("music.example.org", "www.music.example.org") &&
      !MusicDiscovery.sameWebsiteHost("music.example.org", "foreign.music.example.org"))
let expanded = MusicDiscovery.websiteURL("music.example.org/search?q={query}", query: "AC/DC & test")!
check("search template encodes query", URLComponents(url: expanded, resolvingAgainstBaseURL: false)?.queryItems?.first?.value == "AC/DC & test")
let hitmox = MusicDiscovery.websiteURL("https://ru.hitmox.net", query: "Исполнитель & трек")!
check("saved Hitmox homepage searches by title", hitmox.path == "/search" &&
      URLComponents(url: hitmox, resolvingAgainstBaseURL: false)?.queryItems == [URLQueryItem(name: "q", value: "Исполнитель & трек")])
check("pasted Hitmox homepage still opens as a page", MusicDiscovery.websiteURL("https://ru.hitmox.net")?.path == "")
let hitmoxHTML = """
<li data-musmeta='{&quot;title&quot;:&quot;Track&quot;,&quot;artist&quot;:&quot;Band &amp; Friends&quot;,&quot;url&quot;:&quot;/get/cuts/100.mp3&quot;}'>
<a href="/get/music/100.mp3">Download</a></li>
<li data-musmeta='{"title":"Track","artist":"Band"}'>
<a href="https://foreign.example.org/get/music/200.mp3">Download</a></li>
"""
let hitmoxTracks = MusicDiscovery.websiteTracks(hitmoxHTML, page: hitmox, query: "band track")
check("Hitmox uses track metadata and the same-site download link",
      hitmoxTracks.count == 1 && hitmoxTracks[0].title == "Track" &&
      hitmoxTracks[0].artist == "Band & Friends" && hitmoxTracks[0].downloadURL.path == "/get/music/100.mp3")
let audioOrigin = hitmoxTracks[0].downloadURL
let hitmoxCDN = URL(string: "https://cdn19.deliciousoranges.com/files/100.mp3")!
check("Hitmox MP3 downloads can follow their CDN redirect",
      MusicDiscoveryDownload.allowsWebsiteDownload(hitmoxCDN, from: audioOrigin))
check("download redirect exception is restricted to Hitmox and its HTTPS MP3 CDN",
      !MusicDiscoveryDownload.allowsWebsiteDownload(hitmoxCDN, from: websiteHits[0].downloadURL) &&
      !MusicDiscoveryDownload.allowsWebsiteDownload(URL(string: "https://cdn19.deliciousoranges.com.example.org/files/100.mp3"), from: audioOrigin) &&
      !MusicDiscoveryDownload.allowsWebsiteDownload(URL(string: "http://cdn19.deliciousoranges.com/files/100.mp3"), from: audioOrigin) &&
      !MusicDiscoveryDownload.allowsWebsiteDownload(URL(string: "https://cdn19.deliciousoranges.com/files/100.html"), from: audioOrigin))
check("local address rejected", MusicDiscovery.websiteURL("https://127.0.0.1/test.mp3") == nil)
check("direct audio link recognized", MusicDiscovery.directTrack(URL(string: "https://music.example.org/audio/test.mp3")!) != nil)
var visited = [Int]()
let fallback = try await MusicDiscovery.firstAvailable([1, 2, 3, 4]) { source in
    visited.append(source)
    if source == 1 { throw MusicDiscovery.Failure.unavailable }
    if source == 2 { return [] }
    return websiteHits
}
check("ordered fallback skips errors and empty sources and stops at a match", visited == [1, 2, 3] && fallback.count == 1)
