import Foundation

/// Runs independently of the visible screen. Playback never waits for catalogue lookup.
@MainActor
final class MusicMatchJob {
    static let shared = MusicMatchJob()
    static let changed = Notification.Name("noraMusicMatching")
    private var task: Task<Void,Never>?
    private var generation = UUID()
    private(set) var progress: Double = 0
    private(set) var label: String?
    private var waiting: [String] = []

    func matchList(_ text: String, in lists: [Monitor.Playlist]) async -> (tracks: [Monitor.PlaylistTrack], missing: [String]) {
        await Task.detached(priority: .userInitiated) { MusicImportPlan.matchList(text, in: lists) }.value
    }

    func cancel() {
        task?.cancel()
        task = nil
        waiting.removeAll()
        generation = UUID()
        display(nil,0)
    }
    private func display(_ message: String?, _ fraction: Double) {
        label = message
        progress = max(0,min(1,fraction))
        NotificationCenter.default.post(name:Self.changed,object:nil)
    }
    func enqueue(_ id: String) {
        guard !waiting.contains(id) else { return }
        waiting.append(id)
        next()
    }
    private func next() {
        guard task == nil, !waiting.isEmpty else { return }
        let id = waiting.removeFirst()
        guard let playlist = Monitor.shared.playlists.first(where: { $0.id == id }) else { next(); return }
        let token = UUID()
        generation = token
        display("Проверяю пометки Explicit · можно слушать",0)
        task = Task { [weak self] in
            guard let self else { return }
            let tracks = playlist.tracks
            let count = tracks.count
            var verified = 0, unknown = 0, checked = 0, consecutiveErrors = 0
            var edits: [String:MusicVersion] = [:]
            var lastSave = ProcessInfo.processInfo.systemUptime
            var previousUpdate = lastSave-1
            for track in tracks {
                guard self.generation == token, !Task.isCancelled else { return }
                if AppLock.shared.isLocked { self.cancel(); return }
                if track.explicit == true || track.explicitPlayback != nil {
                    verified += 1
                } else if track.isRemote, track.preferOriginal != true, track.versionQuery.searchable {
                    do {
                        if let choice = try await MusicCatalog.shared.resolve(track.versionQuery) {
                            edits[track.path] = choice
                            verified += 1
                        } else { unknown += 1 }
                        consecutiveErrors = 0
                    } catch MusicCatalog.Failure.rejected {
                        consecutiveErrors = 3
                    } catch {
                        consecutiveErrors += 1
                    }
                } else { unknown += 1 }
                guard self.generation == token, !Task.isCancelled else { return }
                if consecutiveErrors >= 3 { break }
                checked += 1
                let time = ProcessInfo.processInfo.systemUptime
                if time-previousUpdate > 0.3 {
                    guard Monitor.shared.playlists.contains(where: { $0.id == id && $0.syncedAt == playlist.syncedAt }) else { break }
                    self.display("Ищу Explicit · \(checked) из \(count) проверено · можно слушать", Double(checked)/Double(max(count,1)))
                    previousUpdate = time
                    await Task.yield()
                }
                if !edits.isEmpty, (time-lastSave > 12 || edits.count >= 24) {
                    Monitor.shared.applyVersions(edits)
                    edits.removeAll(keepingCapacity:true)
                    lastSave = time
                }
            }
            guard self.generation == token, !Task.isCancelled else { return }
            self.task = nil
            self.display(nil,0)
            if !AppLock.shared.isLocked, Monitor.shared.playlists.contains(where: { $0.id == id && $0.syncedAt == playlist.syncedAt }) {
                Monitor.shared.applyVersions(edits)
                let suffix = consecutiveErrors > 0 ? "Каталог недоступен. Остались исходные записи."
                    : unknown > 0 ? "Без подтверждения оставил исходную запись." : ""
                Monitor.shared.toast("Explicit · подтверждено \(verified) из \(count). " + suffix)
            }
            self.next()
        }
    }
}
