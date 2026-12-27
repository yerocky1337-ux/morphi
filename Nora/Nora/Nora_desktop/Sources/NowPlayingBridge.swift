import AppKit
import MediaPlayer

// MARK: - Музыка Норы в Пункте управления

/// Трек, который играет сама Нора (файл или сервис), виден в Пункте управления и на клавишах
/// ⏯ ⏭ ⏮: оттуда же ставят паузу, переключают и перематывают. Music и Spotify показывают себя сами.
final class NowPlayingBridge {

    static let shared = NowPlayingBridge()
    private var timer: Timer?
    private var lastKey = ""

    func start() {
        let center = MPRemoteCommandCenter.shared()
        let monitor = Monitor.shared
        // Жест наушников Нора уже поймала сама (MediaKeys) — второй раз не переключаем.
        center.togglePlayPauseCommand.addTarget { _ in
            guard self.owns else { return .noActionableNowPlayingItem }
            guard !MediaKeys.shared.consumedRecently() else { return .success }
            monitor.togglePlay()
            self.update()
            return .success
        }
        center.playCommand.addTarget { _ in
            guard self.owns else { return .noActionableNowPlayingItem }
            guard !MediaKeys.shared.consumedRecently() else { return .success }
            if !monitor.isPlaying { monitor.togglePlay() }
            self.update()
            return .success
        }
        center.pauseCommand.addTarget { _ in
            guard self.owns else { return .noActionableNowPlayingItem }
            guard !MediaKeys.shared.consumedRecently() else { return .success }
            if monitor.isPlaying { monitor.togglePlay() }
            self.update()
            return .success
        }
        center.nextTrackCommand.addTarget { _ in
            guard self.owns else { return .noActionableNowPlayingItem }
            guard !MediaKeys.shared.consumedRecently() else { return .success }
            monitor.nextTrack()
            return .success
        }
        center.previousTrackCommand.addTarget { _ in
            guard self.owns else { return .noActionableNowPlayingItem }
            guard !MediaKeys.shared.consumedRecently() else { return .success }
            monitor.previousTrack()
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { event in
            guard self.owns, let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            monitor.seek(to: event.positionTime)
            self.update()
            return .success
        }
        // Кнопки явно включены: иначе виджет «Сейчас играет» рисует ⏮ ⏸ ⏭ серыми, будто их нельзя нажать.
        for command in [center.togglePlayPauseCommand, center.playCommand, center.pauseCommand,
                        center.nextTrackCommand, center.previousTrackCommand, center.changePlaybackPositionCommand] {
            command.isEnabled = true
        }
        center.skipForwardCommand.isEnabled = false
        center.skipBackwardCommand.isEnabled = false
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.update() }
        update()
    }

    /// Играет сама Нора, а не Music или Spotify.
    private var owns: Bool {
        let monitor = Monitor.shared
        return monitor.externalSource == nil && monitor.currentTrackPath != nil
    }

    private func update() {
        let info = MPNowPlayingInfoCenter.default()
        let monitor = Monitor.shared
        guard owns, !monitor.trackTitle.isEmpty else {
            if info.nowPlayingInfo != nil {
                info.nowPlayingInfo = nil
                info.playbackState = .stopped
                lastKey = ""
            }
            return
        }
        var data: [String: Any] = [
            MPMediaItemPropertyTitle: monitor.trackTitle,
            MPMediaItemPropertyArtist: monitor.trackArtist,
            MPMediaItemPropertyPlaybackDuration: monitor.trackDuration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: monitor.trackPosition,
            MPNowPlayingInfoPropertyPlaybackRate: monitor.isPlaying ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
        ]
        if let name = monitor.playlistName { data[MPMediaItemPropertyAlbumTitle] = name }
        if let art = monitor.trackArtwork {
            data[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: art.size) { _ in art }
        }
        info.nowPlayingInfo = data
        info.playbackState = monitor.isPlaying ? .playing : .paused
        lastKey = monitor.trackTitle + monitor.trackArtist
    }
}
