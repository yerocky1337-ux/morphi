import AppKit
import AVFoundation
import Accelerate

/// Плотность звука в равномерных окнах по всему файлу, без декодирования песни целиком.
enum MusicEnvelope {
    static let count = 128
    private static let cache: NSCache<NSString, NSArray> = {
        let cache = NSCache<NSString, NSArray>()
        cache.countLimit = 96
        return cache
    }()

    static func read(path: String, cancelled: () -> Bool) -> [CGFloat]? {
        guard path.hasPrefix("/"), !path.hasPrefix("//"), !cancelled() else { return nil }
        let url = URL(fileURLWithPath: path)
        guard let meta = try? url.resourceValues(forKeys: [.isRegularFileKey, .volumeIsLocalKey,
                                                            .contentModificationDateKey, .fileSizeKey]),
              meta.isRegularFile == true, meta.volumeIsLocal != false,
              let modified = meta.contentModificationDate, let size = meta.fileSize, size > 0 else { return nil }
        let key = "\(modified.timeIntervalSince1970)-\(size)-\(path)" as NSString
        if let hit = cache.object(forKey: key) as? [CGFloat] { return hit }
        guard !cancelled(), let file = try? AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32,
                                                       interleaved: false) else { return nil }
        let format = file.processingFormat
        let frames = file.length
        guard frames > 0, (1...8).contains(format.channelCount),
              Double(frames) <= format.sampleRate * 7200,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1024),
              let channels = buffer.floatChannelData else { return nil }
        let deadline = ProcessInfo.processInfo.systemUptime + 2
        var energy = [Float](repeating: 0, count: count)
        for i in energy.indices {
            guard !cancelled(), ProcessInfo.processInfo.systemUptime < deadline else { return nil }
            let start = Int64(Double(i) / Double(count) * Double(frames))
            let length = min(Int64(buffer.frameCapacity), max(1, frames / Int64(count)), frames - start)
            if file.framePosition != start { file.framePosition = start }
            do { try file.read(into: buffer, frameCount: AVAudioFrameCount(length)) } catch { return nil }
            guard buffer.frameLength > 0 else { return nil }
            for channel in 0..<Int(format.channelCount) {
                var rms: Float = 0
                vDSP_rmsqv(channels[channel], 1, &rms, vDSP_Length(buffer.frameLength))
                if rms.isFinite { energy[i] = max(energy[i], rms) }
            }
        }
        let peak = max(energy.max() ?? 0, 0.0001)
        let values = energy.map { CGFloat(sqrt($0 / peak)) }
        if !cancelled() { cache.setObject(values as NSArray, forKey: key) }
        return values
    }
}

/// Обычный NSSlider для плеера и текста. Его диапазон измеряется в секундах.
class MusicWaveform: NSSlider {
    private static let worker: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "ru.nora.music.waveform"
        queue.qualityOfService = .utility
        queue.maxConcurrentOperationCount = 1
        return queue
    }()

    // Для потоков нет доступа к PCM. Этот рисунок остаётся неподвижным во время перемотки.
    private static let fallback: [CGFloat] = (0..<MusicEnvelope.count).map { i in
        let x = Double(i)
        let beat = 0.5 + 0.5 * sin(x * 0.43 - 1.5)
        let detail = 0.5 + 0.5 * cos(x * 1.83 + sin(x))
        return CGFloat(0.13 + beat * 0.45 + detail * 0.36)
    }

    private var path: String?
    private var operation: BlockOperation?
    private var samples = MusicWaveform.fallback
    private var bars = NSBezierPath()
    private var renderedSize = NSSize.zero
    private(set) var isScrubbing = false
    var onPreview: ((Double) -> Void)?

    deinit { operation?.cancel() }

    func setTrack(path: String?) {
        guard self.path != path else { return }
        self.path = path
        operation?.cancel()
        operation = nil
        setSamples(Self.fallback)
        guard let path, path.hasPrefix("/") else { return }
        let task = BlockOperation()
        task.addExecutionBlock { [weak self, weak task] in
            guard let task, let values = MusicEnvelope.read(path: path, cancelled: { task.isCancelled }) else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.operation === task, !task.isCancelled else { return }
                self.setSamples(values)
            }
        }
        operation = task
        Self.worker.addOperation(task)
    }

    private func setSamples(_ values: [CGFloat]) {
        samples = values
        renderedSize = .zero
        needsDisplay = true
    }

    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: 44) }
    override var alignmentRectInsets: NSEdgeInsets { .init() }
    override var mouseDownCanMoveWindow: Bool { false }
    override var acceptsFirstResponder: Bool { isEnabled }
    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() {
        NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
    }
    override func resetCursorRects() {
        if isEnabled { addCursorRect(bounds, cursor: .pointingHand) }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard bounds.width > 0, bounds.height > 0 else { return }
        if renderedSize != bounds.size {
            renderedSize = bounds.size
            bars.removeAllPoints()
            let count = max(1, min(samples.count, Int(bounds.width / 6)))
            let stride = bounds.width / CGFloat(count)
            let width = min(4, stride * 0.47)
            for i in 0..<count {
                let peak = samples[i * samples.count / count..<(i + 1) * samples.count / count].max() ?? 0
                let height = min(bounds.height, 4 + peak * min(32, bounds.height * 0.76))
                let x = bounds.minX + (CGFloat(i) + 0.5) * stride - width / 2
                let rect = NSRect(x: x, y: bounds.midY - height / 2, width: width, height: height)
                bars.appendRoundedRect(rect, xRadius: width / 2, yRadius: width / 2)
            }
        }
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        (dark ? NSColor.white : .black).withAlphaComponent(isEnabled ? 0.25 : 0.13).setFill()
        bars.fill()
        guard maxValue > minValue, doubleValue.isFinite else { return }
        let range = highlightedRange
        let fraction = min(1, max(0, (range.upperBound - minValue) / (maxValue - minValue)))
        let start = min(fraction, max(0, (range.lowerBound - minValue) / (maxValue - minValue)))
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: NSRect(x: bounds.minX + bounds.width*start, y: bounds.minY, width: bounds.width * (fraction-start),
                                  height: bounds.height)).addClip()
        (trackFillColor ?? .controlAccentColor).setFill()
        bars.fill()
        NSGraphicsContext.restoreGraphicsState()
    }

    var highlightedRange: ClosedRange<Double> { minValue...max(minValue,doubleValue) }

    func value(at x: CGFloat) -> Double {
        guard bounds.width > 0, x.isFinite, maxValue > minValue else { return minValue }
        return minValue + min(1, max(0, (x - bounds.minX) / bounds.width)) * (maxValue - minValue)
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled, let window, maxValue > minValue else { return }
        window.makeFirstResponder(self)
        let startPath = path
        isScrubbing = true
        defer { isScrubbing = false }
        var input: NSEvent? = event
        while let current = input, isEnabled, path == startPath, self.window === window {
            doubleValue = value(at: convert(current.locationInWindow, from: nil).x)
            onPreview?(doubleValue)
            needsDisplay = true
            if isContinuous || current.type == .leftMouseUp { sendAction(action, to: target) }
            if current.type == .leftMouseUp { break }
            input = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp], until: .distantFuture,
                                     inMode: .eventTracking, dequeue: true)
        }
    }

    override func keyDown(with event: NSEvent) {
        guard isEnabled, maxValue > minValue else { return }
        let step = min(event.modifierFlags.contains(.option) ? 1 : 5, (maxValue - minValue) / 10)
        let next: Double
        switch event.keyCode {
        case 123, 125: next = doubleValue - step
        case 124, 126: next = doubleValue + step
        case 115: next = minValue
        case 119: next = maxValue
        default: super.keyDown(with: event); return
        }
        doubleValue = min(maxValue, max(minValue, next))
        needsDisplay = true
        sendAction(action, to: target)
    }
}
