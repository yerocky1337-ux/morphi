import AVFoundation

/// Проигрывание файлов внутри Норы с собственным эквалайзером.
///
/// Раньше файлы шли через `AVAudioPlayer` — у него нет фильтров, поэтому
/// эквалайзер был невозможен. Здесь тот же звук идёт через `AVAudioEngine`,
/// а между проигрывателем и выходом стоит пятиполосный `AVAudioUnitEQ`.
final class LocalPlayer {

    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private let equalizer = AVAudioUnitEQ(numberOfBands: 5)
    private var file: AVAudioFile?

    /// Позиция, с которой начали текущий отрезок (после перемотки).
    private var segmentStart: Double = 0
    private var pausedAt: Double = 0
    private var playing = false

    private(set) var duration: Double = 0
    /// Вызывается, когда трек доиграл до конца (для повтора и перехода дальше).
    var onFinished: (() -> Void)?

    /// Полосы: бас, низ, середина, верх, «воздух».
    static let bandNames = ["Бас", "Низ", "Середина", "Верх", "Воздух"]
    static let bandFrequencies: [Float] = [60, 230, 910, 3600, 14000]

    init() {
        engine.attach(node)
        engine.attach(equalizer)
        engine.connect(node, to: equalizer, format: nil)
        engine.connect(equalizer, to: engine.mainMixerNode, format: nil)
        for (index, frequency) in Self.bandFrequencies.enumerated() {
            let band = equalizer.bands[index]
            band.filterType = .parametric
            band.frequency = frequency
            band.bandwidth = 1.2
            band.gain = 0
            band.bypass = true
        }
        equalizer.bypass = true
        engine.prepare()
    }

    func load(_ url: URL) throws {
        stop()
        let opened = try AVAudioFile(forReading: url)
        file = opened
        duration = Double(opened.length) / opened.processingFormat.sampleRate
        segmentStart = 0
        pausedAt = 0
    }

    var isPlaying: Bool { playing }

    /// Номер текущего запуска. Остановка узла (пауза, перемотка, стоп) тоже вызывает
    /// «доиграл» у запланированного куска — раньше пауза из-за этого считалась концом
    /// трека, и трек начинался заново. Теперь «доиграл» верим, только если номер не сменился.
    private var segmentID = 0

    var currentTime: Double {
        guard let file, playing,
              let nodeTime = node.lastRenderTime,
              let playerTime = node.playerTime(forNodeTime: nodeTime) else { return pausedAt }
        let played = Double(playerTime.sampleTime) / file.processingFormat.sampleRate
        return min(duration, max(0, segmentStart + played))
    }

    func play() {
        guard let file else { return }
        startEngine()
        segmentID += 1
        node.stop()
        let rate = file.processingFormat.sampleRate
        let startFrame = AVAudioFramePosition(max(0, min(duration, pausedAt)) * rate)
        let remaining = file.length - startFrame
        guard remaining > 0 else { return }
        segmentStart = Double(startFrame) / rate
        segmentID += 1
        let id = segmentID
        node.scheduleSegment(file,
                             startingFrame: startFrame,
                             frameCount: AVAudioFrameCount(remaining),
                             at: nil,
                             completionCallbackType: .dataPlayedBack) { [weak self] _ in
            DispatchQueue.main.async {
                guard let self, id == self.segmentID, self.playing else { return }
                self.playing = false
                self.pausedAt = self.duration
                self.onFinished?()
            }
        }
        node.play()
        playing = true
    }

    func pause() {
        guard playing else { return }
        pausedAt = currentTime
        segmentID += 1
        node.stop()
        playing = false
    }

    func seek(to time: Double) {
        let target = max(0, min(duration, time))
        let wasPlaying = playing
        segmentID += 1
        node.stop()
        playing = false
        pausedAt = target
        segmentStart = target
        if wasPlaying { play() }
    }

    func stop() {
        segmentID += 1
        node.stop()
        playing = false
        pausedAt = 0
        segmentStart = 0
    }

    var volume: Float {
        get { engine.mainMixerNode.outputVolume }
        set { engine.mainMixerNode.outputVolume = min(1, max(0, newValue)) }
    }

    /// Включает эквалайзер и задаёт усиления по полосам (в децибелах).
    func applyEqualizer(enabled: Bool, gains: [Float]) {
        equalizer.bypass = !enabled
        for (index, value) in gains.enumerated() where index < equalizer.bands.count {
            let band = equalizer.bands[index]
            band.bypass = !enabled
            band.gain = min(24, max(-24, value))
        }
    }

    private func startEngine() {
        guard !engine.isRunning else { return }
        try? engine.start()
    }
}
