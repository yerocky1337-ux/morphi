// Скомпилировано в одном файле с моделями и методами из Monitor (см. run.sh).
final class MemoryDefaults {
    var data: Data?
    func set(_ data: Data, forKey key: String) {
        precondition(key == "nora_playlists")
        self.data = data
    }
}

extension Monitor {
    func seed() {
        playlists = [Playlist(id: "nora-likes", name: "Мне нравится",
                              tracks: [PlaylistTrack(path: "/local", displayName: "Локальный")], isPinned: true)]
    }

    func markImported() {
        playlists[1].tracks[1].liked = true
        playlists[1].name = "Мой список"
        playlists[1].renamed = true
        playlists[1].note = "Заметка"
        playlists[1].artImage = "custom.jpg"
    }

    func logCommand(_ message: String) {}
    func setPlaylistCover(imageAt: URL, at: Int, save: Bool) { fatalError("Не ожидали обложку") }
}

// Заглушки зависимостей SoundCloud. Тест не обращается к связке ключей.
struct KeychainStore {
    let service: String
    func get(_ key: String) -> String? { fatalError() }
    func set(_ value: String, for key: String) { fatalError() }
}
enum ApiKeyStore {
    static let all: [(baseURL: String, id: String)] = []
    static func secret(_ id: String) -> String? { fatalError() }
}

// Локальный тип затеняет Foundation.URLSession во всём тестовом модуле.
final class URLSession {
    static let shared = URLSession()
    var body = ""
    var profileBody = #"{"result":[]}"#
    var status = 200
    var error: Error?

    func dataTask(with request: URLRequest, completionHandler: (Data?, URLResponse?, Error?) -> Void) -> URLSession {
        let url = request.url!
        precondition(url.host == "api.music.yandex.net")
        precondition(request.cachePolicy == .reloadIgnoringLocalCacheData)
        precondition(request.value(forHTTPHeaderField: "Cache-Control") == "no-cache")
        let profile = url.path == "/users/test/playlists/list"
        precondition(profile || ["/users/test/playlists/3","/users/test/playlists/4","/users/test/playlists/5","/tracks/7"].contains(url.path))
        let payload = profile ? profileBody : body
        completionHandler(Data(payload.utf8), HTTPURLResponse(url: url, statusCode: status,
                                                             httpVersion: nil, headerFields: nil), error)
        return self
    }
    func dataTask(with url: URL, completionHandler: (Data?, URLResponse?, Error?) -> Void) -> URLSession {
        fatalError("Загрузка обложек в тесте запрещена")
    }
    func resume() {}
}

let monitor = Monitor()
let source = "https://music.yandex.ru/users/test/playlists/3"
typealias ImportResult = Result<(id: String, note: String?, ids: [String]), Error>

func sync(_ body: String, link: String = source, status: Int = 200, error: Error? = nil) -> ImportResult {
    URLSession.shared.body = body
    URLSession.shared.status = status
    URLSession.shared.error = error
    var result: ImportResult?
    monitor.importMusic(link) { result = $0 }
    let deadline = Date().addingTimeInterval(5)
    while result == nil && Date() < deadline {
        RunLoop.main.run(until: Date().addingTimeInterval(0.01))
    }
    guard let result else { fatalError("Нет ответа на importMusic") }
    monitor.playlistWrites.flush()
    return result
}

monitor.seed()
let local = monitor.playlists[0]
let first = try sync(#"""
{"result":{"title":"Мне нравится","kind":3,"trackCount":2,"tracks":[
  {"id":"10","albumId":"1","track":{"id":10,"title":"Первый","albums":[{"id":1}]}},
  {"id":"20","albumId":"2","track":{"id":"20","title":"Второй","albums":[{"id":2}]}}
]}}
"""#, link: "music.yandex.ru/users/test").get()
precondition(monitor.playlists.count == 2 && monitor.playlists[1].source == source)
precondition(monitor.playlists[1].tracks.map(\.displayName) == ["Первый", "Второй"])
monitor.markImported()
let revision = monitor.playlistRevision
let changed = #"""
{"result":{"title":"Мне нравится","trackCount":2,"tracks":[
  {"track":{"id":"30","title":"Новый","artists":[{"name":"Артист"}],"durationMs":125000}},
  {"track":{"id":20,"title":"Второй","albums":[{"id":22}]}}
]}}
"""#
let updated = try sync(changed, link: source + "?utm_source=share").get()
precondition(updated.id == first.id && monitor.playlists.count == 2 && monitor.playlistRevision > revision)
precondition(updated.note?.contains("добавлено 1, убрано 1, всего 2") == true)
let saved = try JSONDecoder().decode([Monitor.Playlist].self, from: monitor.defaults.data!)[1]
precondition(saved.name == "Мой список" && saved.note == "Заметка" && saved.artImage == "custom.jpg")
precondition(saved.tracks.map(\.displayName) == ["Новый", "Второй"])
precondition(saved.tracks[0].artist == "Артист" && saved.tracks[0].duration == 125)
precondition(saved.tracks[1].liked && saved.tracks[1].path.hasSuffix("/album/22/track/20"))
let repeated = try sync(changed).get()
precondition(repeated.note?.contains("список актуален") == true && monitor.playlists.count == 2)
print("OK: профиль → плейлист 3, замена при прежней длине, сохранение, повтор")

let empty = #"{"result":{"title":"Мне нравится","trackCount":0,"tracks":[]}}"#
var failures = [String]()
func reject(_ label: String, _ body: String, status: Int = 200, error: Error? = nil) throws {
    let data = monitor.defaults.data
    let revision = monitor.playlistRevision
    if case .failure = sync(body, status: status, error: error),
       monitor.playlistRevision == revision, monitor.defaults.data == data { return }
    failures.append(label)
    _ = try sync(changed).get()
}
try reject("закрытый плейлист", empty, status: 403)
try reject("лимит", empty, status: 429)
try reject("оборванный JSON", "{")
try reject("ошибка в result", #"{"result":{"error":"denied","tracks":[]}}"#)
try reject("ошибка в корне", #"{"error":{"name":"denied"},"result":{"trackCount":0,"tracks":[]}}"#)
try reject("нет tracks", #"{"result":{"trackCount":0}}"#)
try reject("неполный список", #"{"result":{"trackCount":2,"tracks":[{"id":30,"title":"Новый"}]}}"#)
try reject("строковый счётчик", #"{"result":{"trackCount":"2","tracks":[]}}"#)
try reject("противоречивый счётчик", #"{"result":{"trackCount":0,"tracks":[{"id":30,"title":"Новый"}]}}"#)
try reject("только ID", #"{"result":{"tracks":[{"id":20}]}}"#)
try reject("нет ID", #"{"result":{"tracks":[{"track":{"id":null,"title":"Сбой"}}]}}"#)
try reject("частичный HTTP-ответ", empty, status: 206)
try reject("обрыв загрузки", empty, error: URLError(.networkConnectionLost))

let reduced = try sync(#"{"result":{"title":"Мне нравится","trackCount":1,"tracks":[{"id":20,"title":"Второй"}]}}"#).get()
precondition(reduced.note?.contains("добавлено 0, убрано 1, всего 1") == true)
let cleared = try sync(empty).get()
precondition(cleared.id == first.id && monitor.playlists[1].tracks.isEmpty)
let restored = try sync(changed).get()
precondition(restored.note?.contains("добавлено 2, убрано 0, всего 2") == true)
precondition(monitor.playlists[0].id == local.id && monitor.playlists[0].tracks == local.tracks)
print("OK: удаление, пустой список, добавление, локальные лайки")
if !failures.isEmpty {
    print("ОШИБКА: приняты ошибочные ответы или изменена копия — " + failures.joined(separator: ", "))
    exit(1)
}
print("OK: при ошибках сохранённая копия и ревизия не меняются")

let byTrack = "https://music.yandex.ru/track/7"
let byAlbum = "https://music.yandex.kz/album/89/track/7?utm_source=abc"
precondition(MusicImport.canonical(byAlbum) == byTrack)
precondition(YandexMusic.source(from:byAlbum) == .track(id:"7",album:"89"))
for raw in ["music.yandex.ru.evil/track/7", "evilmusic.yandex.ru/track/7","https://me@music.ya.ru/track/7",
            "music.yandex.ru:444/album/3", "music.yandex.ru/users/test/playlists/k", "music.yandex.ru/album/1/track/2/track/3",
            "music.yandex.ru/%2e%2e/track/1", "music.yandex.ru/track/7.foo"] {
    precondition(YandexMusic.source(from:raw) == nil)
}
let trackBody = #"{"result":[{"id":7,"title":"Закат","artists":[{"name":"Иней"}],"albums":[{"id":89}],"durationMs":213000,"explicit":false}]}"#
let id = try sync(trackBody,link:byAlbum).get().id
let again = try sync(trackBody,link:byTrack).get()
precondition(again.id == id)
let original = monitor.playlists.first {$0.id == id}!.tracks[0]
precondition(original.explicit == false && original.path.hasSuffix("/album/89/track/7"))
if case .success = sync(#"{"result":[{"id":9,"title":"Подмена"}]}"#,link:byTrack) { fatalError("wrong id") }
let match = MusicVersion(source:.yandex,link:"https://music.yandex.ru/track/93",title:"Закат",artist:"Иней",seconds:213)
precondition(monitor.applyVersions([original.path:match]) == 1)
_ = try sync(trackBody,link:byAlbum).get()
let selected = try JSONDecoder().decode([Monitor.Playlist].self, from:monitor.defaults.data!).first {$0.id == id}!.tracks[0]
precondition(selected.path == original.path && selected.explicitPlayback == match)
monitor.chooseOriginal(path:original.path,preferred:true)
_ = try sync(trackBody,link:byTrack).get()
precondition(monitor.playlists.first {$0.id == id}!.tracks.first?.explicitPlayback == nil)
let vkList = try VKMusic.parseVisibleRows([["id":"1_7","title":"Песня","artist":"Дуэт","explicit":true]],
                   source:"vk.com/music/playlist/1_11",title:"Из VK",expectedCount:1)
var vkID: String?
monitor.importVK(vkList,from:"https://vk.ru/audio_playlist1_11_secret") { vkID = $0 }
let vkDeadline = Date().addingTimeInterval(4)
while vkID == nil && Date() < vkDeadline { RunLoop.main.run(until:Date().addingTimeInterval(0.01)) }
monitor.playlistWrites.flush()
precondition(vkID != nil)
let reloaded = try JSONDecoder().decode([Monitor.Playlist].self,from:monitor.defaults.data!).first {$0.id == vkID}!
precondition(reloaded.source == "https://vk.com/music/playlist/1_11" && reloaded.tracks.first?.explicit == true)
precondition(reloaded.tracks.first?.path == "https://vk.com/audio1_7")
print("OK: импорт и повторное открытие трека Яндекса, VK, версия Explicit, возврат к исходной записи")

let catalog = MusicCatalog(lookup: { url in
    precondition(url.host == "api.music.yandex.net" && url.path == "/search")
    return Data(#"""
    {"result":{"tracks":{"results":[
        {"id":"101","title":"Закат","artists":[{"name":"Иней"}],"durationMs":213000,"explicit":false},
        {"id":"102","title":"Закат","artists":[{"name":"Иней"}],"durationMs":213000,"available":false,"contentWarning":"explicit"},
        {"id":"103","title":"Закат","artists":[{"name":"Иней"}],"durationMs":212000,"contentWarning":"explicit"},
        {"id":"104","title":"Закат","version":"Live","artists":[{"name":"Иней"}],"durationMs":213000,"contentWarning":"explicit"}
    ]}}}
    """#.utf8)
})
var catalogDone = false
let checkCatalog = Task { @MainActor in
    let choice = try await catalog.resolve(original.versionQuery)
    precondition(choice?.link == "https://music.yandex.ru/track/103")
    let again = try await catalog.resolve(original.versionQuery,apple:true)
    precondition(choice == again)
    let fallback = MusicCatalog(lookup: { url in
        if url.host == "api.music.yandex.net" { throw MusicCatalog.Failure.rejected }
        precondition(url.host == "itunes.apple.com")
        return Data(#"{"results":[{"kind":"song","trackName":"Закат","artistName":"Иней","trackTimeMillis":213000,"trackExplicitness":"explicit","trackId":5,"trackViewUrl":"https://music.apple.com/ru/album/zak/43?i=5"}]}"#.utf8)
    })
    let other = try await fallback.resolve(original.versionQuery,apple:true)
    precondition(other?.source == .apple)
    catalogDone = true
}
let timeout = Date().addingTimeInterval(4)
while !catalogDone && Date() < timeout { RunLoop.main.run(until:Date().addingTimeInterval(0.01)) }
precondition(catalogDone)
print("OK: поиск по метаданным Яндекса, недоступные и live-версии исключены, ссылка на Apple Music по запросу")


URLSession.shared.profileBody = #"{"result":[{"kind":3},{"kind":"4"},{"kind":4},{"kind":"5"},{"kind":"../oops"}]}"#
let profile = try sync(changed,link:"https://music.yandex.ru/users/test").get()
precondition(profile.ids.count == 3 && Set(profile.ids).count == 3 && profile.ids.first == first.id)
precondition(monitor.playlists.first {$0.id == first.id}!.artImage == "custom.jpg")
precondition(monitor.playlists.first {$0.id == profile.ids[1]}!.source?.hasSuffix("/4") == true)
precondition(monitor.playlists.first {$0.id == profile.ids[2]}!.source?.hasSuffix("/5") == true)

let entries = (1...2343).map { "{\"id\":\($0),\"title\":\"Трек \($0)\",\"artists\":[{\"name\":\"Дуэт\"}],\"durationMs\":209000}" }.joined(separator:",")
let largeBody = "{\"result\":{\"title\":\"Тест\",\"cover\":{\"uri\":\"avatars.yandex.net/get-test/10/%%\"},\"trackCount\":2343,\"tracks\":[\(entries)]}}"
let label = Date()
let big = try sync(largeBody).get()
let imported = monitor.playlists.first { $0.id == big.id }!
precondition(imported.tracks.count == 2343 && imported.artImage == "custom.jpg" && imported.coverLinks.isEmpty)
let big2 = try sync(largeBody,link:"https://music.yandex.ru/users/test/playlists/4").get()
let cached = monitor.playlists.first { $0.id == big2.id }!
precondition(cached.remoteCover?.contains("avatars.yandex.net") == true && cached.coverLinks.count == 1)
print("OK: 3 уникальных плейлиста профиля, 2 × 2343 трека без ожидания обложек, \(Int(-label.timeIntervalSinceNow*1000)) мс")

let writer = MusicPlaylistWrites()
let barrier = DispatchSemaphore(value:0), began = DispatchSemaphore(value:0)
var numbers = [Int]()
writer.submit { began.signal(); barrier.wait(); numbers.append(0) }
precondition(began.wait(timeout:.now()+2) == .success)
for n in 1...100 { writer.submit { numbers.append(n) } }
barrier.signal()
writer.flush()
precondition(numbers == [0,100])
var delayed: ImportResult?
let beforeRemoval = monitor.playlistRevision
monitor.importMusic(source) { delayed = $0 }
monitor.prepareForMusicRemoval()
let deadline = Date().addingTimeInterval(5)
while delayed == nil && Date() < deadline { RunLoop.main.run(until:Date().addingTimeInterval(0.01)) }
guard case .failure(is CancellationError)? = delayed else { fatalError("import after removal") }
precondition(beforeRemoval == monitor.playlistRevision)
print("OK: сохранение последней ревизии без обгона, отмена импорта при удалении")

let sampleList = Monitor.Playlist(id:"samples",name:"Test",tracks:[
    .init(path:"/a",displayName:"Песня",artist:"А"),
    .init(path:"/b",displayName:"Песня",artist:"Б")
])
let matched = MusicImportPlan.matchList("а - песня\nА — Песня\nПесня\nБ – Песня\nНет", in:[sampleList])
precondition(matched.tracks.map(\.path) == ["/a","/b"] && matched.missing == ["Песня","Нет"])
print("OK: импорт списка, дубли и неоднозначные названия")

extension Monitor {
    func checkRadioQueue() {
        playlistQueue = ["/played","/first","/second","/third"]
        playlistIndex = 1
        moveInQueue(2, by:-2)
        precondition(playlistQueue == ["/played","/third","/first","/second"])
        moveInQueue(0, by:-1)
        shuffleUpcoming()
        precondition(playlistQueue.first == "/played" && playlistQueue.dropFirst().sorted() == ["/first","/second","/third"])
        radioActive = true
        for _ in 0..<20 {
            let previous = playlistQueue.last
            playlistIndex = playlistQueue.count
            let next = advanceInQueue()
            precondition(next != previous && playlistIndex == 1 && playlistQueue.count == 4)
        }
        clearUpNext()
        precondition(!radioActive && playlistQueue.count == 1)
    }
}
let session = Monitor()
session.checkRadioQueue()
let newListID = session.importMatched(matched.tracks)
precondition(session.playlists.first?.id == newListID && session.playlists.first?.tracks == matched.tracks)
let waveSample = sampleList.tracks + sampleList.tracks + [.init(path:"/c", displayName:"Скрытая",disliked:true)]
let radio = Monitor.waveOrder(seedArtist:"А",seedPath:"/a",tracks:waveSample,artistLog:[:],songLog:[:],random:false)
precondition(radio == ["/b"])
let stream = Monitor.waveOrder(seedArtist:nil,seedPath:nil,tracks:waveSample,artistLog:["day":["Б":60]],songLog:[:],random:false)
precondition(stream == ["/b","/a"])
print("OK: перенос в начало, перемешивание, 20 циклов радио, очистка и персональный порядок")

var record = sampleList
record.tracks[0].album = "I"
record.tracks.append(.init(path:"/c",displayName:"Другая",artist:"а",album:"II"))
let seed = record.tracks[0]
var artists = MusicImportPlan.ArtistIndex()
precondition(!artists.update([]))
var emptyList = record
emptyList.tracks = []
var lateList = record
lateList.tracks = Array(repeating:seed,count:16) + [.init(path:"/late",displayName:"Late",artist:" Б ")]
var fullLibrary = Array(repeating:emptyList,count:12) + [lateList]
precondition(artists.update(fullLibrary) && artists.seeds.last?.path == "/late")
fullLibrary[12].name = "Новое имя"
precondition(!artists.update(fullLibrary))
precondition(artists.update([]) && artists.seeds.isEmpty)
precondition(MusicImportPlan.newTracks([seed,seed],in:emptyList) == [seed])
precondition(MusicImportPlan.newTracks([seed],in:record).isEmpty)
precondition(MusicImportPlan.page(seed,album:false,library:[record,record]).count == 2)
precondition(MusicImportPlan.page(seed,album:true,library:[record]) == [seed])
precondition(MusicImportPlan.page(record.tracks[1],album:true,library:[record]) == [record.tracks[1]])
precondition(MusicImportPlan.visible(1200,top:760,bottom:1520,pitch:76) == 9..<21)
precondition(MusicImportPlan.visible(1200,top:100000,bottom:100100,pitch:76).isEmpty)
let onlineSeed = Monitor.PlaylistTrack(path:byTrack,displayName:"Песня",artist:"А")
precondition(MusicImportPlan.replacement(onlineSeed,in:[record]) == seed)
record.tracks.append(.init(path:"/d",displayName:"Песня",artist:"А"))
precondition(MusicImportPlan.replacement(onlineSeed,in:[record]) == nil)
precondition(MusicImportPlan.matchList(MusicImport.textList(sampleList.tracks),in:[sampleList]).tracks == sampleList.tracks)
let handle = MusicImportPlan.stage([],total:3)
let snapshot = try MusicImportPlan.fetch(handle) { _,_ in }
precondition(snapshot.1 == 3 && snapshot.0.isEmpty)
precondition((try? MusicImportPlan.fetch(handle) { _,_ in }) == nil)
print("OK: исполнитель, альбом, диапазон строк, замена, экспорт и одноразовый план")
var sparse = onlineSeed
sparse.artist = "  "
precondition(MusicImportPlan.page(sparse,album:false,library:[record]) == [sparse])
precondition(MusicImportPlan.replacement(sparse,in:[record]) == nil)
precondition(MusicImportPlan.replacement(onlineSeed,in:[.init(id:"remote",name:"Сервис",tracks:[onlineSeed])]) == nil)
let firstWindow = MusicImportPlan.visible(1200,top:0,bottom:380,pitch:76)
let secondWindow = MusicImportPlan.visible(1200,top:152,bottom:532,pitch:76)
precondition(firstWindow == 0..<6 && Set(secondWindow).subtracting(firstWindow) == [6,7])
precondition(MusicImportPlan.visible(0,top:-120,bottom:480,pitch:76).isEmpty)
precondition(MusicImportPlan.visible(1200,top:91124,bottom:92000,pitch:76) == 1198..<1200)
let previewTrack = MusicImport.Track(title:"Песня",artists:"А",duration:120,coverURL:nil,webURL:byTrack,available:true)
let previewList = MusicImport.Playlist(title:"Проверка",coverURL:nil,tracks:[previewTrack])
let previewHandle = MusicImportPlan.stage([.init(link:byTrack,remote:previewList)],total:2)
let approvedData = try MusicImportPlan.fetch(previewHandle) { _,_ in }
let approvedPlans = MusicImportPlan.prepare(approvedData.0,library:[])
precondition(approvedData.1 == 2 && approvedPlans.first?.list.tracks.first?.path == byTrack)
precondition((try? MusicImportPlan.fetch(previewHandle) { _,_ in }) == nil)
print("OK: границы окна, неполные данные, подтверждённый снимок ссылки")
