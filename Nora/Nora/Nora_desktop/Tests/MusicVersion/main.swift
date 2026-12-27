import Foundation
let q = MusicVersion.Query(title:"Огни (Clean Version)",artist:"Мост & Чай",seconds:190)
func song(_ title: String = "Огни", _ artist: String = "Мост, Чай", _ time: Double = 190,
          _ url: String = "https://music.yandex.ru/album/1/track/2") -> MusicVersion {
    MusicVersion(source:.yandex,link:url,title:title,artist:artist,seconds:time)
}
precondition(song().matches(q) && song("ОГНИ [Explicit]").matches(q))
precondition(song("Огни (без цензуры)").matches(q))
for wrong in [song("Огни (Radio Edit)"),song("Огни Live"),song("Огни (Remix)"),song("Огни (Clean)"),
              song("Огни","Мост"),song("Огни","Мост, Чай",193),song("Огни","Мост, Чай",188,"https://music.yandex.ru.evil/track/2")] {
    precondition(!wrong.matches(q), wrong.title)
}
let apple = MusicVersion.appleResults(Data(#"""
{"results":[
  {"kind":"song","trackId":27,"trackName":"Огни","artistName":"Мост, Чай","trackTimeMillis":190000,
   "trackExplicitness":"explicit","trackViewUrl":"https://music.apple.com/ru/album/light/11?i=27&uo=4","previewUrl":"https://example.org/preview"},
  {"kind":"song","trackId":44,"trackName":"Огни","artistName":"Мост, Чай","trackTimeMillis":190000,
   "collectionExplicitness":"explicit","trackExplicitness":"cleaned","trackViewUrl":"https://music.apple.com/ru/album/light/11?i=44"},
  {"kind":"song","trackId":45,"trackName":"Огни","artistName":"Мост, Чай","trackTimeMillis":190000,
   "trackExplicitness":"explicit","trackViewUrl":"https://malicious.test/ru/album/light/11?i=45"}
]}
"""#.utf8))
precondition(apple.count == 1 && apple[0].matches(q) && apple[0].link.hasSuffix("?i=27"))
precondition(MusicVersion.best(apple + [song()], for:q)?.source == .yandex)
precondition(MusicVersion.best([song("Огни Live")],for:q) == nil)
let test = MusicVersion.Query(title:"A+B ?#&",artist:"L & M",seconds:100)
let link = MusicVersion.searchURL(test,source:.yandex)!
precondition(link.absoluteString.contains("A%2BB") && URLComponents(url:link,resolvingAgainstBaseURL:false)?.queryItems?.last?.value == test.term)
let old = Data(#"{"source":"yandex","link":"https://evil@music.yandex.ru/track/7","title":"X","artist":"X","seconds":42}"#.utf8)
let bad = try JSONDecoder().decode(MusicVersion.self,from:old)
precondition(bad.validatedLink == nil)
print("PASS: explicit recordings only, complete credits, title and duration, rejected clean/live/remix, Apple full links and search encoding")
