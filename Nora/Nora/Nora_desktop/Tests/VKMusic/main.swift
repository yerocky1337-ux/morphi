import Foundation
import JavaScriptCore

func fails(_ code: () throws -> Void) {
    do { try code(); fatalError("Expected VK metadata rejection") }
    catch is VKMusic.Issue {}
    catch { fatalError("Wrong error \(error)") }
}
let song = "https://vk.com/audio-42_832"
let list = "https://vk.com/music/playlist/-42_80"
for sample in ["vk.com/audio-42_832?access_key=hidden", "https://m.vk.ru/music/track/-42_832",
               "vk.com/audio-42_832_key123"] {
    precondition(VKMusic.canonical(sample) == song)
}
for sample in ["vk.ru/music/album/-42_80_share", "https://vk.com/audio_playlist-42_80",
               "vk.com/music?z=audio_playlist-42_80_token", "https://vk.ru/music/playlist/-42_80/?utm=link"] {
    precondition(VKMusic.canonical(sample) == list)
}
for sample in ["http://vk.com/audio-42_832", "https://vk.com.evil.example/audio-42_832","vk.com/x/audio-42_832",
               "https://p@vk.com/audio-42_832", "vk.com:81/audio-42_832","vk.ru/%61udio-42_832",
               "vk.com/music/playlist/-42_0","vk.com/music?z=audio-42_832&z=audio-42_1", "vk.com/music/playlist/-42_80/../-42_81",
               "vk.com/music?z=audio-42_832%3Fx","vk.com/audio-42_832#bad\npath"] {
    precondition(VKMusic.canonical(sample) == nil, sample)
}
let songMeta = #"""
<meta content='music.song' property='og:type'><meta property="og:url" content="https://vk.ru/audio-42_832">
<meta property="og:title" content="Дуэт &amp; Гости — Закат"><meta property="music:duration" content="2:06">
<meta property="music:explicit" content="true"><meta property="og:image" content="https://img.userapi.com/a/b.jpg?token=hidden">
"""#
let one = try VKMusic.parse(Data(songMeta.utf8), source:song)
precondition(one.tracks.count == 1 && one.title == "Закат" && one.tracks[0].artist == "Дуэт & Гости")
precondition(one.tracks[0].explicit == true && one.tracks[0].duration == 126 && one.coverURL == "https://img.userapi.com/a/b.jpg")
let json = #"""
<script type='application/ld+json'>
{"@graph":[{"@type":"MusicPlaylist","url":"/music/playlist/-42_80_key","name":"Для дороги","numTracks":2,
"track":{"itemListElement":[{"position":1,"item":{"url":"/audio-42_832","name":"Город","byArtist":{"name":"Гость"},"duration":"PT2M3S","isExplicit":true}},
{"position":2,"item":{"url":"https://vk.ru/audio1_2","byArtist":[{"name":"Нора"},{"name":"Тедди"}],"name":"Свет","duration":95,"image":"https://notvk.ru/cover.png"}}]}}]}
</script>
"""#
let playlist = try VKMusic.parse(Data(json.utf8),source:list)
precondition(playlist.tracks.map(\.title) == ["Город","Свет"] && playlist.tracks.map(\.duration) == [123,95])
precondition(playlist.tracks[1].artist == "Нора, Тедди" && playlist.tracks[1].coverURL == nil && playlist.tracks[1].explicit == nil)
let item = #"{"@type":"MusicRecording","url":"/audio-42_832","name":"Город","byArtist":{"name":"Гость"},"duration":"PT2M3S","isExplicit":false}"#
let rendered = try VKMusic.parse(Data(("<script type='application/ld+json'>"+item+"</script>").utf8),source:song)
precondition(rendered.tracks[0].explicit == false && rendered.tracks[0].duration == 123)
for (key,replacement) in [(#""numTracks":2"#,#""numTracks":3"#),("audio1_2","audio-42_832"),
                          ("audio1_2","audioINVALID"),("PT2M3S","not time"),(#""position":2"#,#""position":3"#)] {
    fails { _ = try VKMusic.parse(Data(json.replacingOccurrences(of:key,with:replacement).utf8),source:list) }
}
fails { _ = try VKMusic.parse(Data(songMeta.utf8),source:"vk.com/audio1_2") }
fails { _ = try VKMusic.parse(Data("<h1>Войдите</h1>".utf8),source:song) }
let rows: [[String:Any]] = (1...2343).map { ["id":"1_\($0)", "title":"Трек \($0)", "artist":"Нора", "duration":"1:55"] }
let payload: [String:Any] = ["page":list,"rows":rows,"title":"Коллекция","count":2343]
let large = try VKMusic.parseVisible(payload,source:list)
precondition(large.tracks.count == 2343 && large.tracks.last?.webURL.hasSuffix("audio1_2343") == true)
fails { _ = try VKMusic.parseVisibleRows(rows,source:list,title:"Нора",expectedCount:2344) }
fails { _ = try VKMusic.parseVisible(payload,source:song) }
precondition(VKMusic.redirect(URL(string:"https://m.vk.ru/audio-42_832?access_key=123")!,source:song)?.absoluteString == "https://m.vk.ru/audio-42_832")
precondition(VKMusic.redirect(URL(string:"https://other.invalid/audio-42_832")!,source:song) == nil)
let js = JSContext()!
js.evaluateScript("new Function("+String(data:try JSONEncoder().encode(VKMusic.visibleRowsScript),encoding:.utf8)!+")")
precondition(js.exception == nil)
print("PASS: VK aliases, public metadata, isolated DOM, playlist completeness, 2343 rows, redirects and share key removal")
