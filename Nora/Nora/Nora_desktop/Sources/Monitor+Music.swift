import AppKit
import AVFoundation
import Speech
import UniformTypeIdentifiers
import CoreServices

extension Monitor {
    private func rememberMusic(_ path: String) {
        recentMusic.removeAll { $0 == path }
        recentMusic.insert(path, at: 0)
        if recentMusic.count > 30 { recentMusic.removeLast() }
    }

    func shuffleUpcoming() {
        guard playlistIndex < playlistQueue.count else { return }
        playlistQueue[playlistIndex...].shuffle()
        notifyObservers()
    }

    func importMatched(_ tracks: [PlaylistTrack]) -> String {
        let id = UUID().uuidString
        playlists.insert(Playlist(id: id, name: "Из списка", tracks: tracks), at: 0)
        savePlaylists()
        notifyObservers()
        return id
    }

    /// Откуда то, что сейчас играет: Music/Spotify, сервис в Норе или файл; nil — ничего не открыто.
    var nowPlayingSource: String? {
        externalSource
            ?? remoteTrackPath.map { MusicImport.service(for: playingLink ?? $0)?.title ?? "Музыка" }
            ?? (openedFileName != nil ? "Файл" : nil)
    }

    var lyricsPlaybackPosition: TimeInterval {
        if externalSource == nil, remoteTrackPath == nil, let player { return player.currentTime }
        return trackPosition
    }

    // MARK: - Звук

    var volume: Double { max(0, nora_audio_volume()) }
    var isMuted: Bool { nora_audio_muted() == 1 }

    @discardableResult
    func setVolume(_ value: Double) -> Bool {
        nora_audio_set_volume(value) == 0
    }

    @discardableResult
    func setMuted(_ muted: Bool) -> Bool {
        nora_audio_set_muted(muted ? 1 : 0) == 0
    }

    var musicVolume: Double { defaults.object(forKey: "nora_music_player_volume") as? Double ?? 1 }
    var isMusicMuted: Bool { defaults.bool(forKey: "nora_music_player_muted") }

    private var musicPlaybackGain: Double { isMusicMuted ? 0 : musicVolume * musicSleepGain }

    func setMusicVolume(_ value: Double) {
        guard value.isFinite else { return }
        defaults.set(min(max(value, 0), 1), forKey: "nora_music_player_volume")
        applyMusicGain()
    }

    func setMusicMuted(_ muted: Bool) {
        defaults.set(muted, forKey: "nora_music_player_muted")
        applyMusicGain()
    }

    private func applyMusicGain() {
        player?.volume = Float(musicPlaybackGain)
        if remoteTrackPath != nil { ServicePlayer.shared.setPlaybackGain(musicPlaybackGain) }
    }

    // MARK: - Плеер

    /// Плейлист: название, треки, закреплён ли и цвет обложки (RGB hex).
    struct Playlist: Codable {
        var id: String
        var name: String
        var tracks: [PlaylistTrack]
        /// Закреплённый плейлист показывается вверху списка.
        var isPinned: Bool = false
        /// Цвет обложки (RRGGBB). Пусто — акцентный градиент по умолчанию.
        var artHex: String = ""
        /// Своя картинка обложки: имя файла в папке обложек. Важнее цвета.
        var artImage: String?
        var remoteCover: String?
        var hiddenRemoteArt: Bool?

        var coverLinks: [String] {
            guard hiddenRemoteArt != true, artHex.isEmpty, artImage == nil else { return [] }
            if let remoteCover { return [remoteCover] }
            var links = [String]()
            for track in tracks.prefix(16) {
                guard let link = track.coverURL, !links.contains(link) else { continue }
                links.append(link)
                if links.count == 4 { break }
            }
            return links.count == 4 ? links : Array(links.prefix(1))
        }
        /// Ссылка на плейлист в Яндекс Музыке, Spotify или SoundCloud, из которого он импортирован.
        var source: String?
        var syncedAt: Date?
        /// Своё описание плейлиста — под названием.
        var note: String?
        /// Название дал человек: обновление из сервиса его не перезаписывает.
        var renamed: Bool?

        /// Импортирован из сервиса (а не собран из файлов).
        var isImported: Bool { source != nil }
        var service: MusicService? { source.flatMap(MusicImport.service(for:)) }
    }

    struct PlaylistTrack: Codable, Equatable {
        var path: String
        var displayName: String
        /// «Мне нравится» и «Мне не нравится» прямо в плейлисте.
        var liked: Bool = false
        var disliked: Bool = false
        /// Исполнитель и длительность из тегов файла (для строки как в сервисах).
        var artist: String?
        var duration: Double?
        /// Исходная ссылка остаётся ключом для синхронизации, очереди и отметок.
        var coverURL: String?
        var explicit: Bool?
        var unavailable: Bool?
        var alternate: MusicVersion?
        var preferOriginal: Bool?
        var album: String?

        var versionQuery: MusicVersion.Query {
            MusicVersion.Query(title:displayName,artist:artist ?? "",seconds:duration ?? 0)
        }

        var explicitPlayback: MusicVersion? {
            guard isRemote, preferOriginal != true, explicit != true, let alternate,
                  alternate.source == .yandex, alternate.matches(versionQuery) else { return nil }
            return alternate
        }

        var skipInQueue: Bool { disliked || (unavailable == true && explicitPlayback == nil) }

        init(path: String, displayName: String, liked: Bool = false, disliked: Bool = false,
             artist: String? = nil, duration: Double? = nil, coverURL: String? = nil, album: String? = nil) {
            self.album = album
            self.path = path
            self.displayName = displayName
            self.liked = liked
            self.disliked = disliked
            self.artist = artist
            self.duration = duration
            self.coverURL = coverURL
        }

        /// Трек из сервиса (Яндекс Музыка, Spotify, SoundCloud): вместо пути к файлу — ссылка.
        var isRemote: Bool { path.hasPrefix("http") }

        /// Старые сохранения не знают этих полей — читаем их как «нет».
        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            path = try container.decode(String.self, forKey: .path)
            displayName = try container.decode(String.self, forKey: .displayName)
            liked = try container.decodeIfPresent(Bool.self, forKey: .liked) ?? false
            disliked = try container.decodeIfPresent(Bool.self, forKey: .disliked) ?? false
            artist = try container.decodeIfPresent(String.self, forKey: .artist)
            duration = try container.decodeIfPresent(Double.self, forKey: .duration)
            coverURL = try container.decodeIfPresent(String.self, forKey: .coverURL)
            explicit = try container.decodeIfPresent(Bool.self, forKey: .explicit)
            unavailable = try container.decodeIfPresent(Bool.self, forKey: .unavailable)
            preferOriginal = try container.decodeIfPresent(Bool.self, forKey: .preferOriginal)
            if let stored = try? container.decode(MusicVersion.self, forKey:.alternate), stored.matches(versionQuery) {
                alternate = stored
            }
        }
    }

    func loadPlaylists() {
        /* Служебно: NORA_MUSIC_DEMO=1 — примерные плейлисты для снимков экрана.
           Только в памяти: пока их не трогают, на диск ничего не пишется. */
        if Monitor.isDemo {
            func t(_ name: String, _ artist: String, _ sec: Double, liked: Bool = false,
                   disliked: Bool = false) -> PlaylistTrack {
                PlaylistTrack(path: "/tmp/nora-demo/\(name).mp3", displayName: name,
                              liked: liked, disliked: disliked, artist: artist, duration: sec)
            }
            playlists = [
                Playlist(id: "nora-likes", name: Monitor.likesPlaylistName, tracks: [
                    t("Северное сияние", "Лёгкий ветер", 214, liked: true),
                    t("Ночной город", "Огни", 187, liked: true),
                    t("Тёплый дождь", "Лёгкий ветер", 243, liked: true),
                    t("Дорога домой", "Маяк", 199, liked: true),
                    t("Старый двор", "Огни", 176, disliked: true),
                    t("Полёт", "Высота", 265, liked: true),
                ], isPinned: true, artHex: Monitor.likesDefaultArtHex),
                Playlist(id: "demo-run", name: "Тренировка", tracks: [
                    t("Пульс", "Высота", 201), t("Быстрее", "Маяк", 189),
                ], artHex: "2BB673"),
                Playlist(id: "demo-focus", name: "Для работы", tracks: [
                    t("Тишина", "Лёгкий ветер", 300),
                ], artHex: "3E7BFA"),
            ]
            // Служебно: NORA_DEMO_COVER=<картинка> — обложка «Тренировки» для снимков.
            if let cover = ProcessInfo.processInfo.environment["NORA_DEMO_COVER"] {
                setPlaylistCover(imageAt: URL(fileURLWithPath: cover), at: 1)
            }
            return
        }
        guard let data = defaults.data(forKey: "nora_playlists"),
              let list = try? JSONDecoder().decode([Playlist].self, from: data) else {
            playlists = []
            return
        }
        playlists = list
        repairDuplicateLocalLikesIDs()
        // Свой «Мне нравится» удалили — при запуске не возвращаем; появится снова с первым лайком.
        if !defaults.bool(forKey: "nora_likes_removed") { ensureLikesPlaylist() }
    }

    private func ensureLikesPlaylist() {
        defaults.set(false, forKey: "nora_likes_removed")
        guard !playlists.contains(where: { $0.id == Self.localLikesID && !$0.isImported }),
              !playlists.contains(where: { $0.name == Self.likesPlaylistName && !$0.isImported }) else { return }
        playlists.insert(Playlist(id: Self.localLikesID,
                                  name: Monitor.likesPlaylistName,
                                  tracks: [],
                                  isPinned: true,
                                  artHex: Monitor.likesDefaultArtHex), at: 0)
        savePlaylists()
    }

    private func repairDuplicateLocalLikesIDs() {
        let duplicates = playlists.indices.filter { playlists[$0].id == Self.localLikesID }
        guard duplicates.count > 1, let canonical = duplicates.first(where: {
            !playlists[$0].isImported && playlists[$0].name == Self.likesPlaylistName
        }) ?? duplicates.first else { return }
        // Preserve the tracks, cover and title of both preexisting lists.
        for index in duplicates where index != canonical { playlists[index].id = UUID().uuidString }
        savePlaylists()
    }

    func savePlaylists() {
        guard !Monitor.isDemo else { return }
        let library = playlists
        playlistWrites.submit { [defaults] in
            if let data = try? JSONEncoder().encode(library) {
                defaults.set(data,forKey:"nora_playlists")
            }
        }
    }

    func prepareForMusicRemoval() {
        musicImportEpoch = UUID()
        playlistWrites.flush()
    }

    // MARK: - Импорт музыки

    /// A profile may contain several playlists. Report every successfully installed
    /// ID so an explicitly requested edition lookup includes all of them.
    func importMusic(_ link: String, progress: ((Int,Int) -> Void)? = nil,
                     completion: @escaping (Result<(id:String,note:String?,ids:[String]),Error>) -> Void) {
        let epoch = musicImportEpoch
        DispatchQueue.global(qos:.userInitiated).async { [weak self] in
            do {
                let (fetched,total) = try MusicImportPlan.fetch(link) { done,total in
                    DispatchQueue.main.async { progress?(done,total) }
                }
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.prepareMusic(fetched,total:total,epoch:epoch,completion:completion)
                }
            } catch {
                DispatchQueue.main.async { completion(.failure(error)) }
            }
        }
    }

    private func prepareMusic(_ fetched: [MusicImportPlan.Fetched], total: Int, epoch: UUID,
                              completion: @escaping (Result<(id:String,note:String?,ids:[String]),Error>) -> Void) {
        guard musicImportEpoch == epoch else { completion(.failure(CancellationError())); return }
        let library = playlists, revision = playlistRevision
        DispatchQueue.global(qos:.userInitiated).async { [weak self] in
            let plans = MusicImportPlan.prepare(fetched,library:library)
            DispatchQueue.main.async {
                guard let self, self.musicImportEpoch == epoch, let first = plans.first else {
                    completion(.failure(CancellationError()))
                    return
                }
                // A like, title edit or edition choice may have arrived while preparing.
                // Rebase on the new library, without fetching a second time.
                guard revision == self.playlistRevision else {
                    self.prepareMusic(fetched,total:total,epoch:epoch,completion:completion)
                    return
                }
                var updated = self.playlists
                var positions = [String:Int]()
                for (i,p) in updated.enumerated() { positions[p.id] = i }
                var new = [Playlist]()
                for plan in plans {
                    if let i = positions[plan.list.id] { updated[i] = plan.list }
                    else { new.append(plan.list) }
                }
                updated.insert(contentsOf:new,at:updated.firstIndex { !$0.isPinned } ?? updated.count)
                self.playlists = updated
                self.savePlaylists()
                let ids = plans.map { $0.list.id }
                let service = first.list.service?.title ?? "Музыка"
                let note = total > 1 ? "Добавлено плейлистов \(ids.count) из \(total)" : first.note
                self.logCommand("\(service): импорт «\(first.list.name)»" + (total > 1 ? ", плейлистов \(ids.count)" : ""))
                completion(.success((first.list.id,note,ids)))
            }
        }
    }

    func importVK(_ remote: VKMusic.Playlist, from source: String, completion: @escaping (String?) -> Void) {
        guard let link = VKMusic.canonical(source), !remote.tracks.isEmpty else { completion(nil); return }
        let epoch = musicImportEpoch
        DispatchQueue.global(qos:.userInitiated).async { [weak self] in
            let item = MusicImportPlan.Fetched(link:link,remote:MusicImport.importedVK(remote))
            DispatchQueue.main.async {
                self?.prepareMusic([item],total:1,epoch:epoch) { result in completion(try? result.get().id) }
            }
        }
    }

    /// Reject stale lookup results and update duplicate entries together. Save one batch at a time.
    @discardableResult
    func applyVersions(_ matches: [String:MusicVersion], manually: Bool = false) -> Int {
        guard !matches.isEmpty else { return 0 }
        var changed = Set<String>()
        for p in playlists.indices {
            let entries = playlists[p].tracks
            var edits = [(Int,PlaylistTrack)]()
            for (i,track) in entries.enumerated() {
                guard let choice = matches[track.path], track.isRemote, track.explicit != true,
                      choice.matches(track.versionQuery), choice.link != track.path else { continue }
                var value = track
                if !manually && (value.preferOriginal == true || value.alternate != nil) { continue }
                value.alternate = choice
                value.preferOriginal = nil
                guard value != track else { continue }
                changed.insert(track.path)
                edits.append((i,value))
            }
            if !edits.isEmpty {
                var copy = entries
                for (i,track) in edits { copy[i] = track }
                playlists[p].tracks = copy
            }
        }
        if !changed.isEmpty { savePlaylists() }
        return changed.count
    }

    func chooseOriginal(path: String, preferred: Bool) {
        for p in playlists.indices {
            for i in playlists[p].tracks.indices where playlists[p].tracks[i].path == path {
                playlists[p].tracks[i].preferOriginal = preferred
            }
        }
        savePlaylists()
    }

    /// Новое название и описание плейлиста (пустое описание — убрать).
    func editPlaylist(_ id: String, name: String, note: String) {
        guard let index = playlists.firstIndex(where: { $0.id == id }) else { return }
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !clean.isEmpty, clean != playlists[index].name {
            playlists[index].name = clean
            playlists[index].renamed = true
        }
        let text = note.trimmingCharacters(in: .whitespacesAndNewlines)
        playlists[index].note = text.isEmpty ? nil : text
        savePlaylists()
    }

    /// Создаёт плейлист с заданным названием. Дубли id не создаём.
    @discardableResult
    func addPlaylist(name: String) -> String {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return "Введите название плейлиста." }
        playlists.insert(Playlist(id: UUID().uuidString, name: clean, tracks: []), at: 0)
        savePlaylists()
        logCommand("Плейлист: создан «\(clean)»")
        return "Плейлист «\(clean)» создан."
    }

    /// Исполнитель и длительность из тегов аудиофайла.
    static func trackMetadata(_ url: URL) -> (artist: String?, duration: Double?, album: String?) {
        let asset = AVURLAsset(url: url)
        var artist: String?
        var duration: Double?
        var album: String?
        for item in asset.commonMetadata {
            if item.commonKey == .commonKeyAlbumName { album = item.stringValue }
            if item.commonKey == .commonKeyArtist, let v = item.value as? String {
                artist = v
            }
        }
        let seconds = CMTimeGetSeconds(asset.duration)
        if seconds.isFinite, seconds > 0 { duration = seconds }
        return (artist, duration, album)
    }

    /// Добавляет трек (файл) в плейлист по индексу.
    @discardableResult
    func addTrack(_ url: URL, toPlaylist index: Int, title: String? = nil, artist: String? = nil) -> String {
        guard playlists.indices.contains(index) else { return "Плейлист не найден." }
        guard !playlists[index].tracks.contains(where: { $0.path == url.path }) else { return "Трек уже есть в плейлисте." }
        let name = title ?? url.deletingPathExtension().lastPathComponent
        let meta = Monitor.trackMetadata(url)
        playlists[index].tracks.append(PlaylistTrack(path: url.path, displayName: name,
                                                     artist: artist ?? meta.artist, duration: meta.duration, album: meta.album))
        savePlaylists()
        logCommand("Плейлист: трек +\(name)")
        return "Добавлен трек: \(name)"
    }

    @discardableResult
    func appendAlbum(_ tracks: [PlaylistTrack], to id: String) -> String {
        guard !AppLock.shared.isLocked,
              let index = playlists.firstIndex(where: { $0.id == id && !$0.isImported })
        else { return "Плейлист недоступен." }
        let fresh = MusicImportPlan.newTracks(tracks, in: playlists[index])
        guard !fresh.isEmpty else { return "Все треки уже в плейлисте." }
        playlists[index].tracks.append(contentsOf: fresh)
        savePlaylists()
        notifyObservers()
        return "Добавлено в «\(playlists[index].name)» · \(fresh.count)"
    }

    func copyTrackToPlaylist(_ track: PlaylistTrack, at index: Int) -> String {
        guard playlists.indices.contains(index), !playlists[index].isImported else { return "Выберите свой плейлист." }
        guard !playlists[index].tracks.contains(where: { $0.path == track.path }) else { return "Трек уже есть в плейлисте." }
        playlists[index].tracks.append(track)
        savePlaylists()
        return "Добавлен трек: \(track.displayName)"
    }

    /// Ищет трек «Мне нравится» по пути файла.
    private func likesIndex() -> Int? {
        playlists.firstIndex { $0.id == Self.localLikesID && !$0.isImported }
            ?? playlists.firstIndex { $0.name == Self.likesPlaylistName && !$0.isImported }
            ?? playlists.firstIndex { $0.name == Monitor.likesPlaylistName }
    }

    /// Добавляет текущий трек в «Мне нравится». Внешние плееры (Music, Spotify)
    /// не отдают файл, поэтому для них честно говорим, что добавить нечего.
    @discardableResult
    func addCurrentToLikes() -> String {
        guard let path = openedFileURL?.path else {
            return "Этот трек играет другой плеер, файл добавить нельзя."
        }
        ensureLikesPlaylist()
        guard let index = likesIndex() else { return "Плейлист «\(Monitor.likesPlaylistName)» не найден." }
        if playlists[index].tracks.contains(where: { $0.path == path }) {
            return "Трек уже в «\(Monitor.likesPlaylistName)»."
        }
        let name = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
        playlists[index].tracks.append(PlaylistTrack(path: path, displayName: name, liked: true))
        savePlaylists()
        logCommand("Музыка: в избранное +" + name)
        return "Добавлено в «\(Monitor.likesPlaylistName)»: \(name)"
    }

    /// «Мне нравится» из плеера: текущий файл попадает в избранное.
    @discardableResult
    func markCurrentLiked() -> String {
        guard let path = openedFileURL?.path else {
            return "Этот трек играет другой плеер, отметить его нельзя."
        }
        ensureLikesPlaylist()
        guard let index = likesIndex() else { return "Плейлист «\(Monitor.likesPlaylistName)» не найден." }
        if let trackIndex = playlists[index].tracks.firstIndex(where: { $0.path == path }) {
            playlists[index].tracks[trackIndex].liked = true
            playlists[index].tracks[trackIndex].disliked = false
            savePlaylists()
            return "Снова в «\(Monitor.likesPlaylistName)»."
        }
        let name = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
        playlists[index].tracks.append(PlaylistTrack(path: path, displayName: name, liked: true))
        savePlaylists()
        logCommand("Музыка: в избранное +" + name)
        return "Добавлено в «\(Monitor.likesPlaylistName)»: \(name)"
    }

    /// «Мне не нравится»: трек гаснет в плейлистах и теряет обложку.
    @discardableResult
    func markCurrentDisliked() -> String {
        guard let path = openedFileURL?.path else {
            return "Этот трек играет другой плеер, отметить его нельзя."
        }
        var found = false
        for (playlistIndex, playlist) in playlists.enumerated() {
            for (trackIndex, track) in playlist.tracks.enumerated() where track.path == path {
                playlists[playlistIndex].tracks[trackIndex].disliked = true
                playlists[playlistIndex].tracks[trackIndex].liked = false
                found = true
            }
        }
        if !found, let index = likesIndex() {
            let name = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
            playlists[index].tracks.append(PlaylistTrack(path: path, displayName: name, disliked: true))
            found = true
        }
        savePlaylists()
        return found ? "Трек скрыт в плейлистах" : "Не нашла трек в плейлистах"
    }

    /// Переключает «нравится» у трека плейлиста.
    func toggleLiked(playlist: Int, track: Int) {
        guard playlists.indices.contains(playlist),
              playlists[playlist].tracks.indices.contains(track) else { return }
        playlists[playlist].tracks[track].liked.toggle()
        if playlists[playlist].tracks[track].liked {
            playlists[playlist].tracks[track].disliked = false
        }
        savePlaylists()
    }

    /// «Нравится» по пути файла: сердечко одинаково во всех плейлистах,
    /// а сам трек появляется в «Мне нравится» (сверху) или уходит оттуда.
    @discardableResult
    func setTrackLiked(path: String, _ liked: Bool) -> String {
        ensureLikesPlaylist()
        var source: PlaylistTrack?
        for p in playlists.indices {
            for t in playlists[p].tracks.indices where playlists[p].tracks[t].path == path {
                playlists[p].tracks[t].liked = liked
                if liked { playlists[p].tracks[t].disliked = false }
                if source == nil { source = playlists[p].tracks[t] }
            }
        }
        let name = source?.displayName
            ?? URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
        if let index = likesIndex() {
            if liked, !playlists[index].tracks.contains(where: { $0.path == path }) {
                var copy = source ?? PlaylistTrack(path: path, displayName: name)
                copy.liked = true
                copy.disliked = false
                playlists[index].tracks.insert(copy, at: 0)
            } else if !liked {
                playlists[index].tracks.removeAll { $0.path == path }
            }
        }
        savePlaylists()
        logCommand("Музыка: " + (liked ? "нравится " : "не в избранном ") + name)
        return liked ? "Добавлено в «\(Monitor.likesPlaylistName)»: \(name)"
                     : "Убрано из «\(Monitor.likesPlaylistName)»: \(name)"
    }

    /// Отмечен ли трек сердечком.
    func isTrackLiked(path: String) -> Bool {
        playlists.contains { $0.tracks.contains { $0.path == path && $0.liked } }
    }

    /// One preference for every copy of a song. Skipping is reversible and
    /// leaves the files, links and each playlist's order intact.
    func toggleCurrentDislike() -> String {
        guard let path = currentTrackPath, externalSource == nil else {
            return "Для этого трека отметки недоступны."
        }
        let hidden = !playlists.contains { $0.tracks.contains { $0.path == path && $0.disliked } }
        var found = false
        for p in playlists.indices {
            for i in playlists[p].tracks.indices where playlists[p].tracks[i].path == path {
                found = true
                playlists[p].tracks[i].disliked = hidden
                if hidden { playlists[p].tracks[i].liked = false }
            }
        }
        guard found else { return markCurrentDisliked() }
        savePlaylists()
        return hidden ? "Буду пропускать этот трек в подборках." : "Вернула трек в подборки."
    }

    /// Переключает «не нравится»: трек остаётся в списке, но гаснет и теряет обложку.
    func toggleDisliked(playlist: Int, track: Int) {
        guard playlists.indices.contains(playlist),
              playlists[playlist].tracks.indices.contains(track) else { return }
        playlists[playlist].tracks[track].disliked.toggle()
        if playlists[playlist].tracks[track].disliked {
            playlists[playlist].tracks[track].liked = false
        }
        savePlaylists()
    }

    // MARK: - Повтор трека

    /// Выключен / повторять один трек / повторять всё.
    enum RepeatMode: String {
        case off, one, all

        var title: String {
            switch self {
            case .off: return "Повтор выключен"
            case .one: return "Повторять трек"
            case .all: return "Повторять всё"
            }
        }

        var symbol: String {
            switch self {
            case .off, .all: return "repeat"
            case .one: return "repeat.1"
            }
        }
    }

    var repeatMode: RepeatMode {
        get { RepeatMode(rawValue: defaults.string(forKey: "nora_repeat_mode") ?? "off") ?? .off }
        set {
            defaults.set(newValue.rawValue, forKey: "nora_repeat_mode")
            applyRepeatToExternal(newValue)
        }
    }

    /// Переключает по кругу: выкл → трек → всё → выкл.
    @discardableResult
    func cycleRepeat() -> String {
        switch repeatMode {
        case .off: repeatMode = .one
        case .one: repeatMode = .all
        case .all: repeatMode = .off
        }
        return repeatMode.title
    }

    private func applyRepeatToExternal(_ mode: RepeatMode) {
        guard let external = externalSource else { return }
        if external == "Music" {
            let value = mode == .off ? "off" : (mode == .one ? "one" : "all")
            runAppleScript("tell application \"Music\" to set song repeat to \(value)")
        } else if external == "Spotify" {
            runAppleScript("tell application \"Spotify\" to set repeating to \(mode == .all ? "true" : "false")")
            runAppleScript("tell application \"Spotify\" to set repeating track to \(mode == .one ? "true" : "false")")
        }
    }

    /// Дошёл конец трека, который играет сама Нора.
    private func handleLocalTrackFinished() {
        switch repeatMode {
        case .one:
            replayCurrentFile()
        case .all:
            if !playlistQueue.isEmpty {
                _ = advanceInQueue()
            } else {
                replayCurrentFile()
            }
        case .off:
            // Очередь без повтора доигрывается до конца: в ней могут быть треки «играть следующим».
            if !playlistQueue.isEmpty, radioActive || playlistIndex < playlistQueue.count {
                _ = advanceInQueue()
            } else {
                isPlaying = false
                trackPosition = 0
            }
        }
    }

    // MARK: - Треки сервисов в Норе

    /// Включает трек сервиса через его официальный плеер внутри Норы.
    private func playRemote(_ path: String, original: Bool = false) -> String {
        prepareMediaKeys()
        let track = playlists.lazy.flatMap(\.tracks).first { $0.path == path }
        let blend = crossfadeNext
        crossfadeNext = false
        let service = ServicePlayer.shared
        service.setPlaybackGain(musicPlaybackGain)
        let edition = original ? nil : track?.explicitPlayback
        let actualLink = edition?.link ?? path
        guard service.play(actualLink, duration: edition?.seconds ?? track?.duration ?? 0, crossfade: blend) else {
            // VK открывает свою страницу в Норе и сам запрашивает доступ к аудио.
            if MusicImport.service(for:path) == .vk {
                stopRemote()
                player?.pause()
                if player != nil { isPlaying = false }
                DispatchQueue.main.async { VKMusicPanel.show(path) }
                return "Открываю в VK Музыке · \(track?.displayName ?? "трек")"
            }
            MusicImport.service(for: path)?.open(path)
            return "Открываю: \(track?.displayName ?? path)"
        }
        player?.stop()
        player = nil
        openedFileName = nil
        openedFileURL = nil
        externalSource = nil
        remoteTrackPath = path
        service.onStarted = { [weak self] in
            guard let self, self.remoteTrackPath == path else { return }
            self.rememberMusic(path)
        }
        playingLink = actualLink
        trackAlbum = ""
        trackTitle = edition?.title ?? track?.displayName ?? "Трек"
        trackArtist = edition?.artist ?? track?.artist ?? MusicImport.service(for:path)?.title ?? ""
        trackDuration = max(edition?.seconds ?? track?.duration ?? 0, 1)
        trackPosition = 0
        isPlaying = true
        trackArtwork = nil
        if let cover = track?.coverURL {
            // Сначала маленькая из кэша — сразу, потом та же обложка в 1000×1000 для плеера и большой обложки.
            YandexMusic.loadCover(cover) { [weak self] image in
                guard let self, self.remoteTrackPath == path, self.trackArtwork == nil else { return }
                self.trackArtwork = image
                self.notifyObservers()
            }
            if let big = YandexMusic.bigCover(cover) {
                YandexMusic.loadCover(big) { [weak self] image in
                    guard let self, self.remoteTrackPath == path, let image else { return }
                    self.trackArtwork = image
                    self.notifyObservers()
                }
            }
        }
        service.onState = { [weak self] playing, position, length in
            guard let self, self.remoteTrackPath == path else { return }
            self.isPlaying = playing
            // Длина и время — прямо у плеера, а не из плейлиста: полоса идёт ровно со звуком.
            if let length { self.trackDuration = length }
            if let position { self.trackPosition = min(position, self.trackDuration) }
        }
        service.onPreview = { [weak self] length in
            guard let self, self.remoteTrackPath == path else { return }
            self.toast("Без входа Яндекс даёт только \(Int(length)) секунд трека. Войдите: «Музыка» → источники → «Войти в Яндекс Музыка»")
        }
        service.onEnded = { [weak self] in
            guard let self, self.remoteTrackPath == path else { return }
            self.remoteTrackFinished()
        }
        // Как в Spotify: следующий трек плавно входит, пока этот затихает.
        service.onNearEnd = { [weak self] in
            guard let self, self.remoteTrackPath == path, self.repeatMode != .one,
                  !self.playlistQueue.isEmpty, self.repeatMode == .all || self.playlistIndex < self.playlistQueue.count
            else { return }
            let next = self.playlistQueue[self.playlistIndex < self.playlistQueue.count ? self.playlistIndex : 0]
            guard next.hasPrefix("http") else { return }
            self.crossfadeNext = true
            _ = self.advanceInQueue()
        }
        service.onFailed = { [weak self] in
            guard let self, self.remoteTrackPath == path else { return }
            self.remoteTrackPath = nil
            self.playingLink = nil
            self.isPlaying = false
            guard !AppLock.shared.isLocked else { return }
            if edition != nil {
                self.toast("Версия Explicit недоступна. Пробую исходную запись.")
                _ = self.playRemote(path,original:true)
                return
            }
            if let track, let local = MusicImportPlan.replacement(track,in:self.playlists),
               FileManager.default.isReadableFile(atPath:local.path) {
                let revision = self.playlistRevision, playback = self.playbackRevision
                let dialog = NSAlert()
                dialog.messageText = "Сервис недоступен. Включить файл с Mac?"
                dialog.informativeText = MusicImport.textList([local]) + "\n" + local.path
                dialog.addButton(withTitle:"Играть локально")
                dialog.addButton(withTitle:"Открыть сервис")
                dialog.addButton(withTitle:"Отмена")
                let answer = dialog.runModal()
                guard !AppLock.shared.isLocked, self.currentTrackPath == nil,
                      self.playlistRevision == revision, self.playbackRevision == playback,
                      answer == .alertFirstButtonReturn || answer == .alertSecondButtonReturn else { return }
                if answer == .alertFirstButtonReturn {
                    self.toast("Файл с Mac · " + self.playFile(at:URL(fileURLWithPath:local.path)))
                    return
                }
            }
            self.toast("Трек не заиграл в Норе. Открываю страницу сервиса.")
            MusicImport.service(for: path)?.open(path)
        }
        logCommand("Плеер: \(trackArtist) — \(trackTitle)")
        return "Играет: \(trackTitle)"
    }

    private func remoteTrackFinished() {
        switch repeatMode {
        case .one:
            if let path = remoteTrackPath { _ = playRemote(path) }
        case .all, .off:
            // Плейлист из сервиса идёт дальше по очереди, как в самом сервисе.
            if !playlistQueue.isEmpty, radioActive || repeatMode == .all || playlistIndex < playlistQueue.count {
                _ = advanceInQueue()
            } else {
                isPlaying = false
                trackPosition = 0
            }
        }
    }

    private func stopRemote() {
        guard remoteTrackPath != nil else { return }
        ServicePlayer.shared.stop()
        remoteTrackPath = nil
        playingLink = nil
    }

    private func replayCurrentFile() {
        guard let url = openedFileURL else { return }
        _ = playFile(at: url)
    }

    // MARK: - Эквалайзер (только для файлов, которые играет сама Нора)

    /// Полосы: бас, низ, середина, верх, «воздух». Значения в децибелах.
    var equalizerEnabled: Bool {
        get { defaults.bool(forKey: "nora_eq_enabled") }
        set {
            defaults.set(newValue, forKey: "nora_eq_enabled")
            player?.applyEqualizer(enabled: newValue, gains: equalizerGains)
        }
    }

    var equalizerGains: [Float] {
        let stored = (defaults.array(forKey: "nora_eq_gains") as? [Double]) ?? []
        guard stored.count == LocalPlayer.bandFrequencies.count else {
            return Array(repeating: 0, count: LocalPlayer.bandFrequencies.count)
        }
        return stored.map { Float($0) }
    }

    func setEqualizerGain(band: Int, value: Float) {
        var gains = equalizerGains
        guard gains.indices.contains(band) else { return }
        gains[band] = min(12, max(-12, value))
        defaults.set(gains.map { Double($0) }, forKey: "nora_eq_gains")
        player?.applyEqualizer(enabled: equalizerEnabled || true, gains: gains)
    }

    func applyEqualizerPreset(_ index: Int) {
        guard Monitor.equalizerPresets.indices.contains(index) else { return }
        let gains = Monitor.equalizerPresets[index].1
        defaults.set(gains.map { Double($0) }, forKey: "nora_eq_gains")
        equalizerEnabled = true
        player?.applyEqualizer(enabled: true, gains: gains)
    }

    /// Перемешивание: у внешних плееров это их собственная настройка.
    var shuffleEnabled: Bool {
        get { defaults.bool(forKey: "nora_player_shuffle") }
        set {
            defaults.set(newValue, forKey: "nora_player_shuffle")
            applyShuffleToExternal(newValue)
        }
    }

    private func applyShuffleToExternal(_ on: Bool) {
        if let external = externalSource {
            let value = on ? "true" : "false"
            runAppleScript("tell application \"\(external)\" to set shuffle enabled to \(value)")
        }
    }

    /// Убирает трек из плейлиста.
    @discardableResult
    func removeTrack(fromPlaylist index: Int, trackIndex: Int, undoable: Bool = false) -> Bool {
        guard playlists.indices.contains(index),
              playlists[index].tracks.indices.contains(trackIndex) else { return false }
        let track = playlists[index].tracks.remove(at: trackIndex)
        savePlaylists()
        if undoable {
            pushUndo(.playlistTrack(id: playlists[index].id, track: track, index: trackIndex, after: playlists[index].tracks))
            toastWithUndo("Трек убран из плейлиста")
        }
        return true
    }

    /// Закрепляет/открепляет плейлист. Закреплённые держатся вверху списка.
    func togglePin(at index: Int) {
        guard playlists.indices.contains(index) else { return }
        playlists[index].isPinned.toggle()
        playlists.sort { ($0.isPinned ? 1 : 0) > ($1.isPinned ? 1 : 0) }
        savePlaylists()
    }

    /// Задаёт цвет обложки плейлиста (RRGGBB). Пустая строка — сброс.
    func setPlaylistArt(_ hex: String, at index: Int) {
        guard playlists.indices.contains(index) else { return }
        playlists[index].artHex = hex
        savePlaylists()
    }

    /// Папка своих обложек плейлистов. В демо-режиме — временная.
    static var coversFolder: URL {
        let base = Monitor.isDemo
            ? FileManager.default.temporaryDirectory.appendingPathComponent("nora-demo")
            : FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support/Nora")
        return base.appendingPathComponent("covers", isDirectory: true)
    }

    /// Картинка обложки плейлиста, если её задали.
    func coverImage(of playlist: Playlist) -> NSImage? {
        guard let name = playlist.artImage, !name.isEmpty else { return nil }
        return NSImage(contentsOf: Monitor.coversFolder.appendingPathComponent(name))
    }

    /// Ставит картинку обложкой: квадрат из середины, до 600 точек, в JPEG.
    /// Копию держим у себя — исходный файл можно потом удалить или переместить.
    @discardableResult
    func setPlaylistCover(imageAt url: URL, at index: Int, save: Bool = true) -> String {
        guard playlists.indices.contains(index) else { return "Плейлист не найден." }
        guard let source = NSImage(contentsOf: url),
              let rep = source.representations.first, rep.pixelsWide > 0 || source.size.width > 0 else {
            return "Не получилось открыть картинку."
        }
        let pixels = NSSize(width: rep.pixelsWide > 0 ? CGFloat(rep.pixelsWide) : source.size.width,
                            height: rep.pixelsHigh > 0 ? CGFloat(rep.pixelsHigh) : source.size.height)
        let side = min(pixels.width, pixels.height)
        let target = min(600, side)
        let crop = NSRect(x: (pixels.width - side) / 2, y: (pixels.height - side) / 2,
                          width: side, height: side)
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(target),
                                            pixelsHigh: Int(target), bitsPerSample: 8,
                                            samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        else { return "Не получилось обработать картинку." }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        NSGraphicsContext.current?.imageInterpolation = .high
        // Исходник рисуем в пиксельных координатах: так кадр не зависит от DPI файла.
        source.size = pixels
        source.draw(in: NSRect(x: 0, y: 0, width: target, height: target),
                    from: crop, operation: .copy, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        guard let data = bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.88])
        else { return "Не получилось сохранить картинку." }

        let folder = Monitor.coversFolder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Новое имя каждый раз: экран узнаёт смену обложки по имени файла.
        let name = playlists[index].id + "-" + UUID().uuidString.prefix(8) + ".jpg"
        do {
            try data.write(to: folder.appendingPathComponent(name))
        } catch {
            return "Не получилось сохранить картинку: \(error.localizedDescription)"
        }
        removeCoverFile(playlists[index].artImage)
        playlists[index].artImage = name
        if save { savePlaylists() }
        return "Обложка «\(playlists[index].name)» обновлена"
    }

    /// Убирает свою картинку — обложка снова цветная.
    func clearPlaylistCover(at index: Int) {
        guard playlists.indices.contains(index) else { return }
        removeCoverFile(playlists[index].artImage)
        playlists[index].artImage = nil
        playlists[index].hiddenRemoteArt = true
        savePlaylists()
    }

    private func removeCoverFile(_ name: String?) {
        guard let name, !name.isEmpty else { return }
        try? FileManager.default.removeItem(at: Monitor.coversFolder.appendingPathComponent(name))
    }

    /// Удаляет плейлист целиком.
    @discardableResult
    func removePlaylist(at index: Int, undoable: Bool = false) -> Bool {
        guard playlists.indices.contains(index) else { return false }
        let playlist = playlists[index]
        var cover: Data?
        if undoable, let name = playlist.artImage, name == (name as NSString).lastPathComponent {
            let url = Monitor.coversFolder.appendingPathComponent(name)
            do {
                cover = try Data(contentsOf: url)
            } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
                // Older playlists can reference an image that is already missing.
            } catch {
                toast("Не удалось прочитать обложку. Плейлист сохранён.")
                return false
            }
        }
        let likesPreference = (playlist.id == Self.localLikesID || playlist.name == Self.likesPlaylistName) && !playlist.isImported
            ? defaults.bool(forKey: "nora_likes_removed") : nil
        if likesPreference != nil { defaults.set(true, forKey: "nora_likes_removed") }
        if let name = playlist.artImage, name == (name as NSString).lastPathComponent { removeCoverFile(name) }
        playlists.remove(at: index)
        savePlaylists()
        if undoable {
            pushUndo(.playlist(item: playlist, index: index, cover: cover, likesPreference: likesPreference))
            toastWithUndo("Плейлист «\(playlist.name)» удалён")
        }
        return true
    }

    /// Открывает звуковой файл с диска и сразу включает его.
    func openAudioFile() -> String {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowedContentTypes = [.audio]
        panel.message = "Выберите звуковой файл для Норы"
        panel.prompt = "Играть"
        guard panel.runModal() == .OK, let url = panel.url else { return "Файл не выбран." }
        return playFile(at: url)
    }

    /// Жесты наушников Нора ловит сама (MediaKeys): музыка из сервисов звучит внутри
    /// страницы, и система отдаёт команды ей, а не Норе. Без «Мониторинга ввода»
    /// жесты до Норы не доходят — просим доступ один раз и объясняем, что включить.
    private func prepareMediaKeys() {
        guard !MediaKeys.shared.isListening else { return }
        MediaKeys.shared.requestAccess()
        guard !defaults.bool(forKey: "nora_media_keys_hint") else { return }
        defaults.set(true, forKey: "nora_media_keys_hint")
        toast("Чтобы наушники переключали треки, разрешите Норе «Мониторинг ввода» "
              + "в Системных настройках → «Конфиденциальность и безопасность»")
    }

    func playFile(at url: URL) -> String {
        prepareMediaKeys()
        do {
            let fresh = LocalPlayer()
            try fresh.load(url)
            fresh.applyEqualizer(enabled: equalizerEnabled, gains: equalizerGains)
            fresh.volume = Float(musicPlaybackGain)
            fresh.onFinished = { [weak self] in self?.handleLocalTrackFinished() }
            player?.stop()
            player = fresh
            externalSource = nil
            stopRemote()
            openedFileName = url.lastPathComponent
            openedFileURL = url
            trackArtwork = nil
            loadArtwork(for: url)
            trackAlbum = ""
            trackTitle = url.deletingPathExtension().lastPathComponent
            trackArtist = "Файл на этом Mac"
            trackDuration = max(fresh.duration, 1)
            trackPosition = 0
            fresh.play()
            rememberMusic(url.path)
            isPlaying = true
            logCommand("Плеер: открыт файл " + url.lastPathComponent)
            toast("Играет: " + url.lastPathComponent)
            return "Играет: " + url.lastPathComponent
        } catch {
            return "Не удалось открыть файл: \(error.localizedDescription)"
        }
    }

    /// Вытаскивает обложку (artwork) и имя/исполнителя из метаданных файла
    /// в фоне — чтение больших файлов занимает время и не должно вешать UI.
    private func loadArtwork(for url: URL) {
        let asset = AVURLAsset(url: url)
        asset.loadValuesAsynchronously(forKeys: ["commonMetadata"]) { [weak self] in
            var art: NSImage?
            var title: String?
            var artist: String?
            var album: String?
            for item in asset.commonMetadata {
                switch item.commonKey?.rawValue ?? "" {
                case AVMetadataKey.commonKeyArtwork.rawValue:
                    if let data = item.dataValue, let img = NSImage(data: data) { art = img }
                case AVMetadataKey.commonKeyTitle.rawValue:
                    title = item.stringValue
                case AVMetadataKey.commonKeyAlbumName.rawValue:
                    album = item.stringValue
                case AVMetadataKey.commonKeyArtist.rawValue:
                    artist = item.stringValue
                default: break
                }
            }
            DispatchQueue.main.async {
                guard let self, self.openedFileURL == url else { return }
                self.trackAlbum = album ?? ""
                if let art { self.trackArtwork = art }
                if let title, !title.isEmpty { self.trackTitle = title }
                if let artist, !artist.isEmpty { self.trackArtist = artist }
                self.notifyObservers()
            }
        }
    }

    /// Обложка из Music: берём artwork текущего трека через AppleScript.
    /// Best-effort — если приложение не отдаёт данные, остаётся градиент.
    private func loadExternalArtwork() {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let script = "tell application \"Music\"\n"
                + "if player state is playing then\n"
                + "return data of artwork 1 of current track\n"
                + "end if\nend tell"
            guard let appleScript = NSAppleScript(source: script) else { return }
            var error: NSDictionary?
            let result = appleScript.executeAndReturnError(&error)
            guard error == nil else { return }
            let data = result.data
            guard !data.isEmpty, let img = NSImage(data: data) else { return }
            DispatchQueue.main.async {
                guard let self, self.externalSource == "Music" else { return }
                self.trackArtwork = img
                self.notifyObservers()
            }
        }
    }

    /// Закрывает открытый файл и возвращает плеер в исходное «ничего не играет».
    func closeAudioFile() {
        player?.stop()
        player = nil
        stopRemote()
        openedFileName = nil
        openedFileURL = nil
        externalSource = nil
        trackAlbum = ""
        trackTitle = ""
        trackArtist = ""
        trackDuration = 0
        trackPosition = 0
        isPlaying = false
        trackArtwork = nil
        logCommand("Плеер: файл закрыт")
    }

    func playMood(_ mood: DailyPlan.Mood) {
        let id = UUID()
        moodRequest = id
        let library = playlists
        let revision = playlistRevision
        let snapshot = currentTrackPath
        let heard = Dictionary(uniqueKeysWithValues: ListeningStats.top(listeningLog, period: .month).map { ($0.artist, $0.seconds) })
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var scores: [String: Double] = [:]
            let disliked = Set(library.flatMap { $0.tracks.filter(\.skipInQueue).map(\.path) })
            for list in library {
                for track in list.tracks where !disliked.contains(track.path) {
                    let artist = track.artist ?? ""
                    let score = mood.score(list.name + " " + track.displayName + " " + artist,
                                           liked: track.liked, heard: heard[artist] ?? 0)
                    if score > 0 { scores[track.path] = max(score, scores[track.path] ?? 0) }
                }
            }
            let order = scores.shuffled().sorted { $0.value > $1.value }.prefix(32).map(\.key)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.moodRequest == id, revision == self.playlistRevision,
                      self.currentTrackPath == snapshot, !AppLock.shared.isLocked else { return }
                guard !order.isEmpty else { self.toast("Нет подходящих треков. Добавьте музыку в плейлисты."); return }
                self.playlistQueue = order
                self.playlistIndex = 0
                self.playlistName = mood.rawValue
                self.toast(self.advanceInQueue())
            }
        }
    }

    /// Запускает плейлист по индексу с начала очереди. Сообщает тост поэтому
    /// возвращает строку, как playFile.
    @discardableResult
    func playMusicPage(_ tracks: [PlaylistTrack], name: String) -> String {
        let known = Set(playlists.flatMap { $0.tracks.map(\.path) })
        let paths = tracks.enumerated().compactMap { index, track in
            known.contains(track.path) && (index == 0 || !track.skipInQueue) ? track.path : nil
        }
        guard !paths.isEmpty else { return "Сначала добавьте запись в медиатеку" }
        moodRequest = nil
        radioActive = false
        playlistName = name
        playlistQueue = paths
        playlistIndex = 0
        return advanceInQueue()
    }

    func playPlaylist(at index: Int, startingAt start: Int = 0) -> String {
        moodRequest = nil
        guard playlists.indices.contains(index), !playlists[index].tracks.isEmpty else {
            return "В плейлисте нет треков."
        }
        let tracks = playlists[index].tracks
        // Треки сервисов играют в Норе так же, как файлы: очередь общая (см. advanceInQueue).
        let first = tracks.indices.contains(start) ? start : 0
        // «Не нравится» в очередь не попадают — как в музыкальных сервисах.
        // Трек, выбранный явно, играет всё равно.
        var rest = tracks.indices.filter { $0 != first && !tracks[$0].skipInQueue }
        if shuffleEnabled {
            rest.shuffle()
        } else {
            // Без перемешивания очередь идёт по порядку, начиная с выбранного трека.
            rest = rest.filter { $0 > first } + rest.filter { $0 < first }
        }
        playlistQueue = ([first] + rest).map { tracks[$0].path }
        playlistIndex = 0
        playlistName = playlists[index].name
        return advanceInQueue()
    }

    // MARK: - Мой топ: слушать и плейлисты месяцев

    /// Трек из плейлистов Норы по строке топа «Название — Исполнитель»; nil — такого трека в плейлистах нет
    /// (например, он играл в Music или Spotify).
    func libraryTrack(forTop key: String) -> PlaylistTrack? {
        guard let range = key.range(of: " — ", options: .backwards) else { return nil }
        let title = key[..<range.lowerBound].lowercased(), artist = key[range.upperBound...].lowercased()
        var byTitle: PlaylistTrack?
        for playlist in playlists {
            for track in playlist.tracks where track.displayName.lowercased() == title {
                if (track.artist?.lowercased() ?? artist) == artist { return track }
                if byTitle == nil { byTitle = track }
            }
        }
        return byTitle
    }

    /// Включить топ с выбранной песни: дальше — остальные песни топа, что есть в плейлистах.
    @discardableResult
    func playTop(_ keys: [String], startingAt index: Int) -> String {
        guard !keys.isEmpty else { return "Топ пока пуст." }
        let start = keys.indices.contains(index) ? index : 0
        let picked = keys[start]
        guard let first = libraryTrack(forTop: picked) else {
            // Трека нет в плейлистах — ищем его в Яндекс Музыке.
            let query = picked.replacingOccurrences(of: " — ", with: " ")
            if let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
               let url = URL(string: "https://music.yandex.ru/search?text=\(encoded)") {
                NSWorkspace.shared.open(url)
            }
            toast("«\(picked)» нет в плейлистах Норы, поэтому я открыла поиск в Яндекс Музыке")
            return "Открываю поиск: \(picked)"
        }
        let after: [String] = Array(keys[(start + 1)...])
        let before: [String] = Array(keys[..<start])
        var order: [String] = [first.path]
        for key in after + before {
            if let path = libraryTrack(forTop: key)?.path, !order.contains(path) { order.append(path) }
        }
        playlistQueue = order
        playlistIndex = 0
        playlistName = "Мой топ"
        return advanceInQueue()
    }

    /// Песни месяца «2026-10» по убыванию времени.
    static func monthTop(_ log: [String: [String: Double]], month: String) -> [ListeningEntry] {
        var sums: [String: Double] = [:]
        for (day, songs) in log where day.hasPrefix(month + "-") {
            for (song, seconds) in songs { sums[song, default: 0] += seconds }
        }
        return sums.filter { $0.value >= 30 }.map { ListeningEntry(artist: $0.key, seconds: $0.value) }
            .sorted { $0.seconds != $1.seconds ? $0.seconds > $1.seconds : $0.artist < $1.artist }
    }

    /// «Топ · Октябрь 2026» для «2026-10».
    static func monthTitle(_ month: String) -> String {
        guard let date = monthKeyFormatter.date(from: month) else { return "Топ · \(month)" }
        let f = DateFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.dateFormat = "LLLL yyyy"
        let name = f.string(from: date)
        return "Топ · " + name.prefix(1).uppercased() + name.dropFirst()
    }

    /// «Топ · 2026» для «2026».
    static func yearTitle(_ year: String) -> String { "Топ · \(year)" }

    /// Пора ли собирать топ периода: месяц или год закончился, или идёт его последний день после 21:00.
    /// Возвращает true и для «вечера последнего дня» — тогда плейлист потом уточняется, когда период закончится.
    static func topIsDue(_ period: String, now: Date, calendar: Calendar = .current) -> (due: Bool, final: Bool) {
        let current = period.count == 4 ? String(monthKeyFormatter.string(from: now).prefix(4))
                                        : monthKeyFormatter.string(from: now)
        if period < current { return (true, true) }
        guard period == current, calendar.component(.hour, from: now) >= 21,
              let tomorrow = calendar.date(byAdding: .day, value: 1, to: now) else { return (false, false) }
        let lastDay = period.count == 4 ? calendar.component(.year, from: tomorrow) != calendar.component(.year, from: now)
                                        : calendar.component(.month, from: tomorrow) != calendar.component(.month, from: now)
        return (lastDay, false)
    }

    /// Каждый месяц и каждый год — свой плейлист из топа песен: собирается вечером последнего дня (после 21:00)
    /// и уточняется, когда период закончился. Месяц — до 30 треков, год — до 50, только треки из плейлистов Норы.
    func makeMonthlyTopPlaylists(now: Date = Date()) {
        var done = Set(defaults.stringArray(forKey: "nora_month_tops_done") ?? [])
        var drafts = defaults.dictionary(forKey: "nora_month_tops_draft") as? [String: String] ?? [:]
        let months = Set(trackListeningLog.keys.map { String($0.prefix(7)) })
        let years = Set(months.map { String($0.prefix(4)) })
        var made: [String] = []
        var changed = false
        for period in (months.sorted() + years.sorted()) where !done.contains(period) {
            let (due, final) = Self.topIsDue(period, now: now)
            guard due else { continue }
            if !final, drafts[period] != nil { continue }
            let isYear = period.count == 4
            var sums: [String: Double] = [:]
            for (day, songs) in trackListeningLog where day.hasPrefix(period + "-") {
                for (song, seconds) in songs { sums[song, default: 0] += seconds }
            }
            let top = sums.filter { $0.value >= 30 }.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            var seen = Set<String>()
            let tracks = top.compactMap { libraryTrack(forTop: $0.key) }.filter { seen.insert($0.path).inserted }
                .prefix(isYear ? 50 : 30)
            if final { done.insert(period) }
            let title = isYear ? Self.yearTitle(period) : Self.monthTitle(period)
            if let draftID = drafts[period], let index = playlists.firstIndex(where: { $0.id == draftID }) {
                // Вечерний черновик: дополняем тем, что дослушали до конца периода.
                if !tracks.isEmpty { playlists[index].tracks = Array(tracks) }
                if final { drafts[period] = nil }
                changed = true
                continue
            }
            guard !tracks.isEmpty else { continue }
            var playlist = Playlist(id: UUID().uuidString, name: title, tracks: Array(tracks))
            playlist.artHex = isYear ? "F5A623" : "1DB954"
            playlist.note = isYear ? "Самое слушаемое за \(period) год. Нора собрала сама"
                                   : "Самое слушаемое за \(title.dropFirst(6).lowercased()). Нора собрала сама"
            playlists.insert(playlist, at: 0)
            if !final { drafts[period] = playlist.id }
            made.append(title)
            changed = true
        }
        defaults.set(Array(done), forKey: "nora_month_tops_done")
        defaults.set(drafts, forKey: "nora_month_tops_draft")
        guard changed else { return }
        savePlaylists()
        notifyObservers()
        guard let last = made.last else { return }
        logCommand("Плейлист топа: " + made.joined(separator: ", "))
        toast("Готов плейлист «\(last)». Это самое слушаемое за \(last.dropFirst(6).count == 4 ? "год" : "месяц")")
    }

    /// Путь трека, который сейчас играет сама Нора (для подсветки строки).
    var currentTrackPath: String? { openedFileURL?.path ?? remoteTrackPath }

    /// Переводит очередь на следующий трек. Возвращает строку-сообщение.
    private func advanceInQueue() -> String {
        guard !playlistQueue.isEmpty else { return "Плейлист пуст." }
        if playlistIndex >= playlistQueue.count {
            if radioActive {
                let last = playlistQueue.last
                playlistQueue.shuffle()
                if playlistQueue.first == last, let other = playlistQueue.firstIndex(where: { $0 != last }) {
                    playlistQueue.swapAt(0, other)
                }
            }
            playlistIndex = 0
        }
        let path = playlistQueue[playlistIndex]
        playlistIndex += 1
        return path.hasPrefix("http") ? playRemote(path) : playFile(at: URL(fileURLWithPath: path))
    }

    // MARK: - Волна: бесконечная подборка по треку

    /// Порядок «Волны» от трека-затравки: тот же исполнитель, исполнители, которых слушают в те же дни,
    /// любимые и часто слушаемые песни. Чистая функция — самотест проверяет её без звука.
    static func waveOrder(seedArtist: String?, seedPath: String?, tracks: [PlaylistTrack],
                          artistLog: [String: [String: Double]], songLog: [String: [String: Double]],
                          limit: Int = 60, random: Bool = true) -> [String] {
        let seed = seedArtist?.lowercased() ?? ""
        // С кем слушают вместе: в дни, когда играл исполнитель-затравка.
        // Без затравки («Моя волна») — просто кого вы слушаете больше всего.
        var together: [String: Double] = [:]
        for (_, artists) in artistLog where seed.isEmpty || artists.keys.contains(where: { $0.lowercased() == seed }) {
            for (artist, seconds) in artists where artist.lowercased() != seed { together[artist.lowercased(), default: 0] += seconds }
        }
        let maxTogether = max(together.values.max() ?? 1, 1)
        var songTotals: [String: Double] = [:]
        for (_, songs) in songLog { for (song, seconds) in songs { songTotals[song.lowercased(), default: 0] += seconds } }
        let maxSong = max(songTotals.values.max() ?? 1, 1)

        var seen = Set<String>()
        var scored: [(path: String, score: Double)] = []
        for track in tracks where !track.skipInQueue && track.path != seedPath && seen.insert(track.path).inserted {
            let artist = (track.artist ?? "").lowercased()
            var score = 0.0
            if !seed.isEmpty, !artist.isEmpty, artist.contains(seed) || seed.contains(artist) { score += 3 }
            score += 2.5 * (together[artist] ?? 0) / maxTogether
            score += 1.5 * (songTotals["\(track.displayName) — \(track.artist ?? "")".lowercased()] ?? 0) / maxSong
            if track.liked { score += 1.2 }
            // Немного случайности: каждая «Волна» звучит по-своему.
            if random { score += Double.random(in: 0...1.2) }
            scored.append((track.path, score))
        }
        return scored.sorted { $0.score > $1.score }.prefix(limit).map(\.path)
    }

    /// Включить «Волну» по треку (по умолчанию — по тому, что играет; ничего не играет — по любимому исполнителю).
    @discardableResult
    func startWave(from path: String? = nil) -> String {
        let seedTrack = (path ?? currentTrackPath).flatMap { track(at: $0) }
        let topArtist = listeningLog.values.reduce(into: [String: Double]()) { sums, day in
            for (artist, seconds) in day { sums[artist, default: 0] += seconds }
        }.max { $0.value < $1.value }?.key
        let artist = seedTrack?.artist ?? (trackArtist.isEmpty ? topArtist : trackArtist)
        let all = playlists.flatMap(\.tracks)
        let order = Self.waveOrder(seedArtist: artist, seedPath: seedTrack?.path, tracks: all,
                                   artistLog: listeningLog, songLog: trackListeningLog)
        guard !order.isEmpty else { return "Для «Волны» нужны треки в плейлистах Норы." }
        // Затравку оставляем играть, если это она сейчас; выбрали другой трек — он идёт первым.
        if let seed = seedTrack, seed.path != currentTrackPath {
            playlistQueue = [seed.path] + order
        } else if let current = currentTrackPath, nowPlayingSource != nil, externalSource == nil {
            // Сразу включаем первое похожее — раньше кнопка только тихо меняла очередь и казалась сломанной.
            playlistQueue = [current] + order
            playlistIndex = 1
            playlistName = "Волна"; radioActive = true
            logCommand("Волна: " + (artist ?? "мой вкус"))
            _ = advanceInQueue()
            return "Волна по «\(seedTrack?.displayName ?? "этому треку")», играет похожее"
        } else {
            playlistQueue = order
        }
        playlistIndex = 0
        playlistName = "Волна"; radioActive = true
        logCommand("Волна: " + (artist ?? "мой вкус"))
        _ = advanceInQueue()
        return seedTrack.map { "Волна по «\($0.displayName)»" } ?? "Волна по вашему вкусу"
    }

    /// The banner must react immediately even for very large libraries. Do
    /// not take over playback after another selection or an app lock.
    func startStream() {
        let request = UUID(), library = playlists, revision = playlistRevision
        let path = currentTrackPath, playing = isPlaying
        let artists = listeningLog, songs = trackListeningLog
        moodRequest = request
        DispatchQueue.global(qos:.userInitiated).async { [weak self] in
            let order = Self.waveOrder(seedArtist:nil,seedPath:nil,tracks:library.flatMap(\.tracks),
                                       artistLog:artists,songLog:songs,limit:80)
            DispatchQueue.main.async {
                guard let self, self.moodRequest == request, self.currentTrackPath == path,
                      self.isPlaying == playing, !AppLock.shared.isLocked else { return }
                self.moodRequest = nil
                guard revision == self.playlistRevision else {
                    self.toast("Медиатека обновилась. Включите поток ещё раз.")
                    return
                }
                guard !order.isEmpty else { self.toast("Добавьте треки в медиатеку, чтобы включить поток."); return }
                self.playlistQueue = order
                self.playlistIndex = 0
                self.playlistName = "Моя волна"; self.radioActive = true
                self.logCommand("Мой поток")
                self.toast(self.advanceInQueue())
            }
        }
    }

    /// «Моя волна» — по вашим трекам целиком: любимые исполнители, любимые и часто слушаемые песни.
    @discardableResult
    func startMyWave() -> String {
        let order = Self.waveOrder(seedArtist: nil, seedPath: nil, tracks: playlists.flatMap(\.tracks),
                                   artistLog: listeningLog, songLog: trackListeningLog, limit: 80)
        guard !order.isEmpty else { return "Для «Моей волны» нужны треки в плейлистах Норы." }
        playlistQueue = order
        playlistIndex = 0
        playlistName = "Моя волна"; radioActive = true
        logCommand("Моя волна")
        _ = advanceInQueue()
        return "Моя волна по вашим трекам"
    }

    // MARK: - Очередь: «играть следующим» и «в очередь»

    /// Что заиграет дальше — пути треков после текущего.
    var upNext: [String] { playlistIndex < playlistQueue.count ? Array(playlistQueue[playlistIndex...]) : [] }

    /// Трек плейлистов Норы по пути (для подписи строк очереди).
    func track(at path: String) -> PlaylistTrack? {
        playlists.lazy.flatMap(\.tracks).first { $0.path == path }
    }

    /// Поставить трек сразу после текущего. Ничего не играет — включаем его сейчас.
    @discardableResult
    func playNext(_ path: String) -> String {
        let name = track(at: path)?.displayName ?? "Трек"
        guard nowPlayingSource != nil, externalSource == nil else {
            playlistQueue = [path]
            playlistIndex = 0
            playlistName = nil
            return advanceInQueue()
        }
        if playlistQueue.isEmpty {
            // Играет одиночный трек: очередь начинается с него, чтобы «назад» к нему вернул.
            playlistQueue = [currentTrackPath].compactMap { $0 }
            playlistIndex = playlistQueue.count
        }
        playlistQueue.insert(path, at: min(playlistIndex, playlistQueue.count))
        notifyObservers()
        return "«\(name)» заиграет следующим"
    }

    /// Добавить трек в конец очереди.
    @discardableResult
    func addToQueue(_ path: String) -> String {
        let name = track(at: path)?.displayName ?? "Трек"
        guard nowPlayingSource != nil, externalSource == nil else { return playNext(path) }
        if playlistQueue.isEmpty {
            playlistQueue = [currentTrackPath].compactMap { $0 }
            playlistIndex = playlistQueue.count
        }
        playlistQueue.append(path)
        notifyObservers()
        return "«\(name)» добавлен в очередь"
    }

    /// Убрать трек из очереди: offset — номер в upNext.
    func removeFromQueue(_ offset: Int) {
        let index = playlistIndex + offset
        guard playlistQueue.indices.contains(index), offset >= 0 else { return }
        playlistQueue.remove(at: index)
        notifyObservers()
    }

    /// Переставить трек очереди на шаг вверх или вниз.
    func moveInQueue(_ offset: Int, by step: Int) {
        let from = playlistIndex + offset, to = from + step
        guard offset >= 0, playlistQueue.indices.contains(from), playlistQueue.indices.contains(to),
              to >= playlistIndex else { return }
        let moved = playlistQueue.remove(at: from)
        playlistQueue.insert(moved, at: to)
        notifyObservers()
    }

    /// Сразу включить трек из очереди; те, что были перед ним, пропускаются.
    func playFromQueue(_ offset: Int) {
        let index = playlistIndex + offset
        guard offset >= 0, playlistQueue.indices.contains(index) else { return }
        playlistIndex = index
        _ = advanceInQueue()
    }

    /// Очистить то, что ещё не играло.
    func clearUpNext() {
        radioActive = false
        guard playlistIndex < playlistQueue.count else { return }
        playlistQueue.removeSubrange(playlistIndex...)
        notifyObservers()
    }

    func editQueueWithUndo(_ message: String, edit: () -> Void) {
        let before = playlistQueue
        let position = playlistIndex
        edit()
        guard before != playlistQueue, position == playlistIndex else { return }
        pushUndo(.queue(before: before, position: position, after: playlistQueue))
        toastWithUndo(message)
    }

    // MARK: - Таймер сна

    var sleepTimerActive: Bool { sleepTimerEnd != nil || sleepAfterTrack }

    /// Остаток таймера сна для подписи: «24 мин», «до конца трека» или nil.
    var sleepTimerLeft: String? {
        if sleepAfterTrack { return "до конца трека" }
        guard let end = sleepTimerEnd else { return nil }
        let minutes = max(1, Int((end.timeIntervalSinceNow / 60).rounded(.up)))
        return "\(minutes) мин"
    }

    /// Включить таймер сна: minutes > 0 — через столько минут, 0 — после текущего трека, nil — выключить.
    func setSleepTimer(minutes: Int?) {
        sleepTimer?.invalidate()
        sleepTimer = nil
        sleepTimerEnd = nil
        sleepAfterTrack = false
        sleepTrackPath = nil
        if let minutes {
            if minutes > 0 {
                sleepTimerEnd = Date().addingTimeInterval(Double(minutes) * 60)
            } else {
                sleepAfterTrack = true
                sleepTrackPath = currentTrackPath ?? trackTitle
            }
            // Проверка раз в несколько секунд: последние 15 секунд музыка мягко стихает.
            sleepTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.sleepTick() }
            logCommand(minutes > 0 ? "Таймер сна: \(minutes) мин" : "Таймер сна: до конца трека")
        } else {
            restoreSleepVolume()
            logCommand("Таймер сна выключен")
        }
        notifyObservers()
    }

    private func sleepTick() {
        let left: Double
        if sleepAfterTrack {
            // Трек сменился — значит, прошлый доиграл: пора спать.
            if (currentTrackPath ?? trackTitle) != sleepTrackPath { left = 0 }
            else { left = trackDuration > 1 ? trackDuration - trackPosition : 60 }
        } else {
            left = sleepTimerEnd?.timeIntervalSinceNow ?? 0
        }
        if left <= 15, left > 0, isPlaying, externalSource == nil {
            musicSleepGain = left / 15
            applyMusicGain()
        }
        guard left <= 0.5 else { return }
        if isPlaying { togglePlay() }
        sleepTimer?.invalidate()
        sleepTimer = nil
        sleepTimerEnd = nil
        sleepAfterTrack = false
        restoreSleepVolume()
        logCommand("Таймер сна: музыка остановлена")
        toast("Таймер сна: музыка выключена. Спокойной ночи")
        notifyObservers()
    }

    private func restoreSleepVolume() {
        guard musicSleepGain != 1 else { return }
        musicSleepGain = 1
        applyMusicGain()
    }

    func togglePlay() {
        if remoteTrackPath != nil {
            if isPlaying { ServicePlayer.shared.pause() } else { ServicePlayer.shared.resume() }
            isPlaying.toggle()
            logCommand(isPlaying ? "Плеер: воспроизведение" : "Плеер: пауза")
            return
        }
        if let external = externalSource {
            runAppleScript("tell application \"\(external)\" to playpause")
            isPlaying.toggle()
            logCommand(isPlaying ? "Плеер \(external): воспроизведение" : "Плеер \(external): пауза")
            return
        }
        if let player {
            if player.isPlaying {
                player.pause()
                isPlaying = false
                logCommand("Плеер: пауза")
            } else {
                player.play()
                isPlaying = true
                logCommand("Плеер: воспроизведение")
            }
            return
        }
        isPlaying.toggle()
        logCommand(isPlaying ? "Плеер: воспроизведение" : "Плеер: пауза")
    }

    func nextTrack() {
        if let external = externalSource {
            runAppleScript("tell application \"\(external)\" to next track")
            logCommand("Плеер: следующий трек")
            return
        }
        if !playlistQueue.isEmpty {
            _ = advanceInQueue()
            return
        }
        if player != nil {
            player?.seek(to: 0)
            trackPosition = 0
        } else {
            trackPosition = 0
        }
        logCommand("Плеер: следующий трек")
    }

    func previousTrack() {
        if let external = externalSource {
            runAppleScript("tell application \"\(external)\" to previous track")
        } else if !playlistQueue.isEmpty, trackPosition < 3, playlistIndex >= 2 {
            // В начале трека «назад» ведёт к предыдущему в очереди,
            // дальше трёх секунд — к началу текущего.
            playlistIndex -= 2
            _ = advanceInQueue()
        } else if player != nil {
            player?.seek(to: 0)
            trackPosition = 0
        } else {
            trackPosition = 0
        }
        logCommand("Плеер: предыдущий трек")
    }

    func seek(to value: Double) {
        guard value.isFinite, trackDuration.isFinite, trackDuration > 0 else { return }
        defer { NotificationCenter.default.post(name: Self.playbackDidUpdate, object: self) }
        let target = max(0, min(trackDuration, value))
        if remoteTrackPath != nil {
            ServicePlayer.shared.seek(to: target)
            trackPosition = target
            return
        }
        if let external = externalSource {
            runAppleScript("tell application \"\(external)\" to set player position to \(Int(target))")
        } else if let player {
            player.seek(to: target)
        }
        trackPosition = target
    }

    // MARK: - Учёт прослушивания

    /// Исполнитель, которого сейчас реально слышно, или nil, если ничего не играет.
    private var listeningArtist: String? {
        guard isPlaying, !trackTitle.isEmpty else { return nil }
        if externalSource != nil {
            guard Date().timeIntervalSince(externalSeenAt) < 40 else { return nil }
        } else if player?.isPlaying != true && remoteTrackPath == nil {
            return nil
        }
        var artist = trackArtist.trimmingCharacters(in: .whitespacesAndNewlines)
        if artist == "Файл на этом Mac" { artist = "" }
        // У файла без тега исполнителя он мог быть записан в плейлисте.
        if artist.isEmpty, let path = currentTrackPath {
            artist = playlists.lazy.flatMap { $0.tracks }
                .first { $0.path == path && !($0.artist ?? "").isEmpty }?.artist ?? ""
        }
        return artist.isEmpty ? ListeningStats.unknownArtist : artist
    }

    /// Прибавляет прошедшее с прошлого тика время исполнителю, который играет.
    /// Считаем по часам, а не по числу тиков: в фоне тик бывает раз в 5 секунд.
    func accountListening() {
        let now = Date()
        defer { listenStamp = now }
        guard let last = listenStamp, let artist = listeningArtist else { return }
        let delta = now.timeIntervalSince(last)
        // Большой разрыв — Mac спал или приложение висело: такое время не слушали.
        guard delta > 0, delta < 15 else { return }
        let song = trackTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        addListening(artist: artist, track: song.isEmpty ? nil : "\(song) — \(artist)", seconds: delta, on: now)
    }

    func addListening(artist: String, track: String? = nil, seconds: Double, on date: Date) {
        let day = ListeningStats.dayKey(date)
        listeningLog[day, default: [:]][artist, default: 0] += seconds
        if let track { trackListeningLog[day, default: [:]][track, default: 0] += seconds }
        listeningRevision += 1
        listenUnsaved += seconds
        if listenUnsaved >= 30 { saveListening() }
    }

    func loadListening() {
        if Monitor.isDemo {
            listeningLog = ListeningStats.demoLog(now: Date())
            return
        }
        if let data = defaults.data(forKey: "nora_listening_tracks"),
           let log = try? JSONDecoder().decode([String: [String: Double]].self, from: data) {
            trackListeningLog = log
        }
        guard let data = defaults.data(forKey: "nora_listening"),
              let log = try? JSONDecoder().decode([String: [String: Double]].self, from: data) else { return }
        listeningLog = log
    }

    /// Сохраняет накопленное. Вызывается сама каждые 30 секунд звука и при выходе.
    func saveListening() {
        listenUnsaved = 0
        if Monitor.isDemo { return }
        if let data = try? JSONEncoder().encode(listeningLog) {
            defaults.set(data, forKey: "nora_listening")
        }
        if let data = try? JSONEncoder().encode(trackListeningLog) {
            defaults.set(data, forKey: "nora_listening_tracks")
        }
    }

    // MARK: - Внешний плеер (Music, Spotify)

    /// Результат опроса чужого плеера.
    private enum PlayerQuery {
        case playing(name: String, title: String, artist: String, duration: Double, position: Double)
        case idle(String)
        case denied(String)
        case nobody
    }

    /// Опрос идёт в фоне. `NSAppleScript` умеет ждать ответа на запрос разрешения,
    /// а раньше он вызывался в главном потоке каждые три секунды — окно подвисало,
    /// и трек так и не появлялся. Вдобавок обращение к незапущенному плееру
    /// его запускает, поэтому сначала проверяем, что он вообще работает.
    func refreshNowPlaying() {
        guard !nowPlayingBusy else { return }
        nowPlayingBusy = true
        nowPlayingQueries += 1
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let result = Monitor.queryExternalPlayer()
            DispatchQueue.main.async {
                guard let self else { return }
                self.nowPlayingBusy = false
                self.applyPlayerQuery(result)
            }
        }
    }

    private static func queryExternalPlayer() -> PlayerQuery {
        // Запоминаем первого «простойного» плеера: если ни у кого не идёт трек,
        // вернём «idle» первого встреченного. Но idle НЕ прерывает цикл:
        // если Music запущен и молчит, а из Spotify играет трек — должны показать Spotify.
        var firstIdle: String?
        var denied: String?
        for candidate in externalPlayers {
            let running = !NSRunningApplication
                .runningApplications(withBundleIdentifier: candidate.bundle).isEmpty
            guard running else { continue }

            // Строку собираем склейкой: у многострочного литерала Swift
            // придирается к отступам, а перенос внутри ломает их.
            let script = "tell application \"\(candidate.name)\"\n"
                + "if player state is playing then\n"
                + "return (name of current track) & \"\\n\" & (artist of current track)"
                + " & \"\\n\" & (duration of current track) & \"\\n\" & (player position)\n"
                + "end if\n"
                + "end tell"

            guard let appleScript = NSAppleScript(source: script) else { continue }
            var error: NSDictionary?
            let result = appleScript.executeAndReturnError(&error)

            if let error {
                // -1743 — пользователь не разрешил управление этим приложением.
                let code = (error["NSAppleScriptErrorNumber"] as? Int) ?? 0
                if code == -1743 {
                    denied = denied ?? candidate.name
                } else {
                    firstIdle = firstIdle ?? candidate.name
                }
                continue
            }

            let raw = result.stringValue ?? ""
            guard let parsed = Monitor.parseNowPlaying(raw, durationFactor: candidate.durationFactor)
            else {
                // Плеер работает, но вернул пусто — значит ничего не играет.
                firstIdle = firstIdle ?? candidate.name
                continue
            }

            return .playing(name: candidate.name, title: parsed.title, artist: parsed.artist,
                            duration: parsed.duration, position: parsed.position)
        }
        if let denied { return .denied(denied) }
        if let idle = firstIdle { return .idle(idle) }
        return .nobody
    }

    /// Разбор ответа чужого плеера: четыре строки — название, исполнитель,
    /// длительность и позиция. Вынесено отдельно от опроса, чтобы проверять
    /// без запуска самого плеера.
    static func parseNowPlaying(_ raw: String, durationFactor: Double)
        -> (title: String, artist: String, duration: Double, position: Double)? {
        let parts = raw.components(separatedBy: "\n")
        guard parts.count >= 4 else { return nil }

        func number(_ text: String) -> Double {
            Double(text.replacingOccurrences(of: ",", with: ".")) ?? 0
        }

        let title = parts[0].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }
        return (title,
                parts[1].trimmingCharacters(in: .whitespacesAndNewlines),
                max(number(parts[2]) * durationFactor, 1),
                number(parts[3]))
    }

    private func applyPlayerQuery(_ query: PlayerQuery) {
        switch query {
        case let .playing(name, title, artist, duration, position):
            let newTitle = title.isEmpty ? name : title
            // Сменился трек или плеер — старая обложка больше не актуальна.
            if newTitle != trackTitle || name != externalSource {
                trackArtwork = nil
                if name == "Music" { loadExternalArtwork() }
            }
            externalSource = name
            externalSeenAt = Date()
            trackAlbum = ""
            trackTitle = newTitle
            trackArtist = artist
            trackDuration = duration
            trackPosition = position
            isPlaying = true
            nowPlayingNote = ""
        case let .idle(name):
            if externalSource != nil { restoreDemoTrack() }
            nowPlayingNote = "\(name) запущен, но сейчас ничего не играет"
        case let .denied(name):
            if externalSource != nil { restoreDemoTrack() }
            nowPlayingNote = "Нет разрешения управлять \(name): включите Нору в «Системных настройках» "
                + "→ «Конфиденциальность и безопасность» → «Автоматизация»"
        case .nobody:
            if externalSource != nil { restoreDemoTrack() }
            nowPlayingNote = "Music и Spotify не запущены. Включите плеер или откройте файл"
        }
    }

    private func restoreDemoTrack() {
        externalSource = nil
        trackAlbum = ""
        trackTitle = ""
        trackArtist = ""
        trackDuration = 0
        trackPosition = 0
        isPlaying = false
        trackArtwork = nil
    }

    @discardableResult
    func runAppleScript(_ source: String) -> NSAppleScript? {
        guard let script = NSAppleScript(source: source) else { return nil }
        var error: NSDictionary?
        script.executeAndReturnError(&error)
        return script
    }

    private func runAppleScriptString(_ source: String) -> String? {
        guard let script = NSAppleScript(source: source) else { return nil }
        var error: NSDictionary?
        let result = script.executeAndReturnError(&error)
        if error != nil { return nil }
        return result.stringValue
    }

}
