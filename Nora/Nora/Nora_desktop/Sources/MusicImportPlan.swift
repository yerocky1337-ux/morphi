import Foundation

/// Prepare a playlist off the UI thread. The UI only installs it if the
/// library is still the snapshot used for matching likes and editions.
struct MusicImportPlan {
    typealias List = Monitor.Playlist
    typealias Track = Monitor.PlaylistTrack
    let list: List
    let note: String?

    private static func identity(_ path: String) -> String {
        guard let url = MusicImport.yandexURL(path), url.path.contains("/track/") else { return path }
        return url.lastPathComponent
    }

    init(_ remote: MusicImport.Playlist, link: String, previous: List?) {
        let yandex = previous != nil && MusicImport.service(for:link) == .yandex
        let key: (String) -> String = yandex ? Self.identity : { $0 }
        var old = [String:Track]()
        if let previous {
            old.reserveCapacity(previous.tracks.count)
            for track in previous.tracks {
                let id = key(track.path)
                if old[id] == nil { old[id] = track }
            }
        }
        var current = Set<String>()
        if yandex { current.reserveCapacity(remote.tracks.count) }
        let tracks = remote.tracks.map { entry -> Track in
            let id = key(entry.webURL)
            if yandex { current.insert(id) }
            let previous = old[id]
            var value = Track(path:entry.webURL,displayName:entry.title,liked:previous?.liked ?? false,
                disliked:previous?.disliked ?? false,artist:entry.artists,duration:entry.duration,coverURL:entry.coverURL)
            value.explicit = entry.explicit
            value.unavailable = entry.available ? nil : true
            value.preferOriginal = previous?.preferOriginal
            if entry.explicit != true, let prior = previous?.alternate, prior.matches(value.versionQuery) {
                value.alternate = prior
            }
            return value
        }
        var item = previous ?? List(id:UUID().uuidString,name:remote.title,tracks:[])
        if item.renamed != true { item.name = remote.title }
        item.source = link
        item.tracks = tracks
        item.syncedAt = Date()
        // The original, optional URL is cached by MusicArtwork when a tile first
        // becomes visible. A user's image or colour always has priority.
        if let url = remote.coverURL { item.remoteCover = url }
        list = item
        if yandex {
            let removed = old.keys.reduce(0) { $0 + (current.contains($1) ? 0 : 1) }
            let added = current.count-old.count+removed
            note = added == 0 && removed == 0 ? "Яндекс Музыка: список актуален (\(tracks.count))"
                : "Яндекс Музыка: добавлено \(added), убрано \(removed), всего \(tracks.count)"
        } else { note = remote.note }
    }

    struct Fetched {
        let link: String
        let remote: MusicImport.Playlist
    }

    /// Keep a bounded number of blocking service requests out of the main
    /// queue. Completion order must not change profile ordering or selection.
    static func fetch(_ source: String, progress: @escaping (Int,Int) -> Void) throws -> ([Fetched],Int) {
        let links = try MusicImport.links(for:source)
        guard !links.isEmpty else { throw AgentError(message:"В профиле нет открытых плейлистов") }
        var results = [Result<Fetched,Error>?](repeating:nil,count:links.count)
        let lock = NSLock()
        let count = min(3,links.count)
        var finished = 0
        DispatchQueue.concurrentPerform(iterations:count) { worker in
            for i in stride(from:worker,to:links.count,by:count) {
                let response = Result { try Fetched(link:links[i],remote:MusicImport.fetch(links[i])) }
                lock.lock()
                results[i] = response
                finished += 1
                if links.count > 1 { progress(finished,links.count) }
                lock.unlock()
            }
        }
        let valid = results.compactMap { try? $0?.get() }
        guard !valid.isEmpty else {
            if case .failure(let error)? = results.first { throw error }
            throw AgentError(message:"Не получилось загрузить треки")
        }
        return (valid,links.count)
    }

    static func prepare(_ fetched: [Fetched], library: [List]) -> [MusicImportPlan] {
        var existing = [String:List]()
        for list in library {
            if let source = list.source {
                let link = MusicImport.canonical(source)
                if existing[link] == nil { existing[link] = list }
            }
        }
        return fetched.map { Self($0.remote,link:$0.link,previous:existing[$0.link]) }
    }
}

/// At most two snapshots are retained even if the user likes many songs at once.
/// The in-flight write always finishes before the latest one. Termination and
/// deletion flush the serial writer before reading or clearing the defaults.
final class MusicPlaylistWrites {
    private let queue = DispatchQueue(label:"ru.nora.music.save",qos:.utility)
    private let lock = NSLock()
    private var running = false
    private var latest: (() -> Void)?

    func submit(_ body: @escaping () -> Void) {
        lock.lock()
        latest = body
        if !running {
            running = true
            queue.async { [self] in
                while let next = take() { autoreleasepool(invoking:next) }
            }
        }
        lock.unlock()
    }
    private func take() -> (() -> Void)? {
        lock.lock()
        defer { lock.unlock() }
        if latest == nil { running = false }
        let action = latest
        latest = nil
        return action
    }
    func flush() { queue.sync {} }
}
