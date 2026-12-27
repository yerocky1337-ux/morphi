import Foundation

precondition(VoiceCommands.parse("громкость на -10") == .setVolume(0))
precondition(VoiceCommands.parse("громкость на 50 или 70") == nil)
precondition(VoiceCommands.parse("громкость на 25 процентов") == .setVolume(25))
precondition(VoiceCommands.parse("громкость 38%") == .setVolume(38))
precondition(VoiceCommands.parse("громкость 10,5") == nil)
for (engine, name) in [(VoiceCommands.Engine.google, "q"), (.yandex, "text")] {
    let value = "C++ & Swift #4=X"
    let url = URLComponents(string: VoiceCommands.searchURL(value, engine: engine))!
    precondition(url.queryItems == [URLQueryItem(name: name, value: value)])
    precondition(url.percentEncodedQuery?.contains("C%2B%2B") == true)
}
print("PASS: signed volume, ambiguous volume rejected, search query stays intact")

precondition(VoiceCommands.parse("Найди на YouTube обзор Mac") == .youtubeSearch("обзор mac"))
precondition(VoiceCommands.parse("Найди обзор Mac на YouTube") == .youtubeSearch("обзор mac"))
precondition(VoiceCommands.parse("Поищи на ютьюбе обзор Mac") == .youtubeSearch("обзор mac"))
precondition(VoiceCommands.parse("Поищи в ютубе обзор Mac") == .youtubeSearch("обзор mac"))
precondition(VoiceCommands.parse("Загугли обзор Mac") == .webSearch("обзор mac"))
let youtube = URLComponents(string: VoiceCommands.searchURL("C++ & Swift", engine: .youtube))!
precondition(youtube.host == "www.youtube.com" && youtube.path == "/results")
precondition(youtube.queryItems == [URLQueryItem(name: "search_query", value: "C++ & Swift")])
precondition(youtube.percentEncodedQuery?.contains("C%2B%2B") == true)

let guide = VoiceCommands.guideExamples
precondition(Set(guide.map(\.group)) == Set(VoiceCommands.GuideGroup.allCases))
precondition(Set(guide.map(\.phrase)).count == guide.count)
for example in guide {
    precondition(VoiceCommands.parse(example.phrase) == example.intent, example.phrase)
}
print("PASS: YouTube names, query encoding and all \(guide.count) voice guide examples")

let literal = "https://example.com/CaseSensitive?match=C%2B%2B&ref=42"
precondition(VoiceCommands.parse("Открой \(literal)") == .openURL(literal))
precondition(VoiceCommands.parse("Нора, открой-ка, пожалуйста, «\(literal)»") == .openURL(literal))
if case .webSearch = VoiceCommands.parse("Найди \(literal)") {} else { fatalError("Search must not open an address directly") }
precondition(VoiceCommands.parse("Найди файл отчёт-кадры") == .finderSearch("отчет-кадры"))
precondition(VoiceCommands.parse("Найди файл\tгодовой отчёт") == .finderSearch("годовой отчет"))
precondition(VoiceCommands.parse("Открой-ка браузер") == .openBrowser)
print("PASS: full HTTPS addresses, Finder names with hyphens, and whitespace")

precondition(VoiceCommands.parse("Нора, открой музыку!") == .openMusic(nil))
precondition(VoiceCommands.parse("открой музыку в Норе") == .openMusic(.nora))
precondition(VoiceCommands.parse("запусти Яндекс.Музыку") == .openMusic(.yandex))
precondition(VoiceCommands.parse("открой музыку в Яндекс Музыке") == .openMusic(.yandex))
precondition(VoiceCommands.parse("открой сайт Яндекс Музыка") == .openURL(VoiceCommands.yandexMusicWebsite.absoluteString))
precondition(VoiceCommands.parse("открой Apple Music") == .openMusic(.apple))
precondition(VoiceCommands.parse("включи музыку") == .musicPlay)

let musicSuite = "ru.nora.voice-commands-tests.\(UUID().uuidString)"
let musicDefaults = UserDefaults(suiteName: musicSuite)!
defer { musicDefaults.removePersistentDomain(forName: musicSuite) }
typealias Input = VoiceCommands.CommandInput
typealias Destination = VoiceCommands.MusicDestination
precondition(Destination.resolve(nil, input: .voice, defaults: musicDefaults) == .apple)
precondition(Destination.resolve(nil, input: .text, defaults: musicDefaults) == .nora)
Input.voice.setMusicDestination(.yandex, in: musicDefaults)
Input.text.setMusicDestination(.apple, in: musicDefaults)
precondition(Destination.resolve(nil, input: .voice, defaults: musicDefaults) == .yandex)
precondition(Destination.resolve(nil, input: .text, defaults: musicDefaults) == .apple)
precondition(Destination.resolve(.nora, input: .voice, defaults: musicDefaults) == .nora)
precondition(Destination.resolve(.yandex, input: .text, defaults: musicDefaults) == .yandex)
precondition(Destination.resolve(nil, input: nil, defaults: musicDefaults) == .apple)
print("PASS: local music routing, independent input preferences, and explicit service precedence")
