import AppKit
import AudioToolbox
import AVFoundation
import UniformTypeIdentifiers
import Vision

// MARK: - Живой человек из папки с видео

/// Папка «Нора — видео» в Документах: человек кидает туда видео с собой, а Нора
/// из каждого нового видео берёт лучшие кусочки — спокойный и тот, где человек говорит, —
/// и речь человека для голоса. Чем больше видео, тем лучше аватар и тем похожее голос:
/// слабые кусочки вытесняются лучшими. Всё обрабатывается на этом Mac.
struct PersonClip: Codable {
    /// calm и talk — кусочки видео, photo — поза с фото (один кадр).
    enum Kind: String, Codable { case calm, talk, photo }
    var id: String
    var video: String
    var kind: Kind
    var frameCount: Int
    var fps: Double
    /// 0…1: лицо видно на всех кадрах, камера не дрожит, человек крупно.
    var quality: Double
    /// Поза с фото: глаза и рот (доли кадра, сверху вниз) — чтобы моргала и говорила губами.
    var leftEye: CGPoint?
    var rightEye: CGPoint?
    var mouth: CGPoint?
    var eyeSize: CGSize?
    var mouthSize: CGFloat?

    /// Разметка лица позы — так же, как у своего образа с фото.
    var face: PetFace {
        var outfit = CustomOutfit(key: id, title: "", file: "")
        outfit.leftEye = leftEye
        outfit.rightEye = rightEye
        outfit.mouth = mouth
        outfit.eyeSize = eyeSize
        outfit.mouthSize = mouthSize
        return outfit.face(imageSize: PersonProfile.canvas)
    }
}

struct PersonVideo: Codable {
    var name: String
    var size: Int
    var modified: Double
    var added: Date
    /// Сколько секунд речи взято из видео для голоса.
    var speech: Double
    /// Сколько кусочков дало видео (до отбора лучших).
    var clips: Int
}

struct PersonProfile: Codable {
    var videos: [PersonVideo] = []
    var clips: [PersonClip] = []

    static let outfitKey = "person"
    /// Сколько кусочков каждого вида хранить: лучшие остаются, худшие уходят.
    static let keepPerKind = 4
    static let keepPhotos = 6
    /// Кадр всех кусочков один — фигура не прыгает при смене кусочка.
    static let canvas = CGSize(width: 360, height: 480)

    static var root: URL { CustomOutfit.folder.appendingPathComponent(outfitKey, isDirectory: true) }
    static var clipsFolder: URL { root.appendingPathComponent("clips", isDirectory: true) }
    static var voiceFolder: URL { root.appendingPathComponent("voice", isDirectory: true) }
    private static var file: URL { root.appendingPathComponent("profile.json") }

    /// Папка, куда человек кидает видео.
    static var inbox: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Documents/Нора — видео", isDirectory: true)
    }

    static func load() -> PersonProfile {
        guard let data = try? Data(contentsOf: file),
              let profile = try? JSONDecoder().decode(PersonProfile.self, from: data) else { return PersonProfile() }
        return profile
    }

    func save() {
        try? FileManager.default.createDirectory(at: Self.root, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(self) { try? data.write(to: Self.file, options: .atomic) }
    }

    func clips(_ kind: PersonClip.Kind) -> [PersonClip] {
        clips.filter { $0.kind == kind }.sorted { $0.quality > $1.quality }
    }

    /// Секунды речи человека, собранные для голоса.
    var voiceSeconds: Double { videos.reduce(0) { $0 + $1.speech } }

    static func folder(of clip: PersonClip) -> URL { clipsFolder.appendingPathComponent(clip.id, isDirectory: true) }

    static func frames(of clip: PersonClip) -> [CGImage] {
        let folder = folder(of: clip)
        return (0..<clip.frameCount).compactMap { index in
            let url = folder.appendingPathComponent(String(format: "f%03d.png", index))
            guard let image = NSImage(contentsOf: url) else { return nil }
            var rect = NSRect(origin: .zero, size: image.size)
            return image.cgImage(forProposedRect: &rect, context: nil, hints: nil)
        }
    }

    /// Обновить образ «живого человека» в списке образов: показывается лучший спокойный кусочек.
    func publishOutfit() {
        guard let best = clips(.calm).first ?? clips(.photo).first ?? clips(.talk).first else { return }
        var outfit = CustomOutfit.find(Self.outfitKey)
            ?? CustomOutfit(key: Self.outfitKey, title: "Живой человек", file: "")
        outfit.file = "\(Self.outfitKey)/clips/\(best.id)/f000.png"
        outfit.cutout = outfit.file
        outfit.faceChecked = true
        outfit.frameCount = best.frameCount
        outfit.fps = best.fps
        outfit.mouthTrack = nil
        outfit.mouthSize = nil
        outfit.subjectBox = nil
        CustomOutfit.update(outfit)
    }

    /// Образ удалили: кусочки и голос стираем, а список видео оставляем —
    /// иначе Нора тут же соберёт аватар заново из той же папки.
    static func forgetMedia() {
        var profile = load()
        try? FileManager.default.removeItem(at: clipsFolder)
        try? FileManager.default.removeItem(at: voiceFolder)
        profile.clips = []
        for index in profile.videos.indices { profile.videos[index].speech = 0 }
        profile.save()
        if Monitor.shared.voiceChoice == PersonVoice.choice { Monitor.shared.voiceChoice = "silero:xenia" }
    }
}

// MARK: - Обработка одного видео

enum PersonVideoProcessor {

    struct Result {
        var clips: [PersonClip]
        var speech: Double
    }

    private static let fps = 12.0
    private static let clipSeconds = 4.0
    private static let analysisFPS = 4.0
    /// Дольше этого видео не разбираем — хватает, чтобы найти лучшие кусочки.
    private static let maxSeconds = 90.0
    /// Речи из одного видео для голоса — не больше минуты.
    private static let maxSpeech = 60.0

    /// Блокирует — вызывать в фоне.
    static func process(_ url: URL, id: String, progress: @escaping (String) -> Void) throws -> Result {
        let asset = AVURLAsset(url: url)
        let duration = min(CMTimeGetSeconds(asset.duration), maxSeconds)
        guard duration.isFinite, duration > 1 else { throw AgentError(message: "видео слишком короткое или не читается") }

        // 1. Звук: где человек говорит. Речь же идёт в голос.
        progress("слушаю речь")
        let audio = readAudio(asset, seconds: duration)
        let speech = speechMask(audio)
        var speechSeconds = 0.0
        if !audio.isEmpty {
            speechSeconds = saveSpeech(audio, mask: speech, to: PersonProfile.voiceFolder.appendingPathComponent(id + ".wav"))
        }

        // 2. Где лицо и не дрожит ли камера — по редким кадрам.
        progress("ищу лицо")
        let looks = analyse(asset, seconds: duration)
        guard looks.contains(where: { $0.face != nil }) else {
            throw AgentError(message: "не нашла человека в кадре")
        }

        // 3. Лучшие окна: спокойное (почти без речи) и с речью.
        let length = min(clipSeconds, duration)
        var calm: (start: Double, score: Double, quality: Double)?
        var talk: (start: Double, score: Double, quality: Double)?
        var start = 0.0
        while start + length <= duration + 0.01 {
            let window = looks.filter { $0.time >= start && $0.time < start + length }
            let quality = Self.quality(window)
            let talking = speechShare(speech, from: start, length: length)
            if quality > 0.35 {
                let calmScore = quality * (1 - talking)
                if talking < 0.4, calmScore > (calm?.score ?? 0) { calm = (start, calmScore, quality) }
                let talkScore = quality * talking
                if talking > 0.5, talkScore > (talk?.score ?? 0) { talk = (start, talkScore, quality) }
            }
            start += 0.5
        }
        // Человек говорит всё видео — спокойного кусочка нет; берём хотя бы лучший по картинке.
        if calm == nil, talk == nil {
            var best: (start: Double, quality: Double)?
            var t = 0.0
            while t + length <= duration + 0.01 {
                let q = quality(looks.filter { $0.time >= t && $0.time < t + length })
                if q > (best?.quality ?? 0.2) { best = (t, q) }
                t += 0.5
            }
            if let best { calm = (best.start, best.quality, best.quality) }
        }

        var clips: [PersonClip] = []
        for (kind, window) in [(PersonClip.Kind.calm, calm), (.talk, talk)] {
            guard let window else { continue }
            progress(kind == .calm ? "вырезаю спокойный кусочек" : "вырезаю кусочек, где человек говорит")
            let clipID = "\(id)-\(kind.rawValue)"
            let count = try cutClip(asset, from: window.start, length: length, id: clipID)
            if count >= 6 {
                clips.append(PersonClip(id: clipID, video: url.lastPathComponent, kind: kind,
                                        frameCount: count, fps: fps, quality: window.quality))
            }
        }
        if clips.isEmpty, speechSeconds < 1 { throw AgentError(message: "не нашла человека в кадре") }
        return Result(clips: clips, speech: speechSeconds)
    }

    // MARK: Фото

    /// Поза с фото: человек без фона, вписан в общий кадр, глаза и рот найдены.
    /// Качество — лицо найдено, крупное и фото достаточно большое.
    static func processPhoto(_ url: URL, id: String) throws -> PersonClip {
        guard let image = NSImage(contentsOf: url) else { throw AgentError(message: "фото не читается") }
        var rect = NSRect(origin: .zero, size: image.size)
        guard let source = image.cgImage(forProposedRect: &rect, context: nil, hints: nil),
              let cut = PetAssets.liftSubject(source), let box = PetAssets.opaqueBox(cut) else {
            throw AgentError(message: "не нашла человека на фото")
        }
        let width = CGFloat(cut.width), height = CGFloat(cut.height)
        let crop = CGRect(x: box.minX * width, y: box.minY * height, width: box.width * width, height: box.height * height).integral
        guard let cropped = cut.cropping(to: crop), let fitted = fit(cropped) else {
            throw AgentError(message: "не нашла человека на фото")
        }
        // Лицо ищем на вырезанной фигуре в общем кадре — координаты сразу те, что нужны для показа.
        let marked = CustomOutfit.withDetectedFace(CustomOutfit(key: id, title: "", file: ""), source: fitted)
        guard let left = marked.leftEye, let right = marked.rightEye, let mouth = marked.mouth else {
            throw AgentError(message: "на фото не видно лица")
        }
        let faceWidth = Double(right.x - left.x) * 2.2
        let size = min(1, faceWidth * 4)
        let resolution = min(1, Double(cropped.height) / 480)
        let quality = 0.5 * size + 0.3 * resolution + 0.2

        let folder = PersonProfile.clipsFolder.appendingPathComponent(id, isDirectory: true)
        try? FileManager.default.removeItem(at: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard let data = NSBitmapImageRep(cgImage: fitted).representation(using: .png, properties: [:]) else {
            throw AgentError(message: "не удалось сохранить позу")
        }
        try data.write(to: folder.appendingPathComponent("f000.png"))
        return PersonClip(id: id, video: url.lastPathComponent, kind: .photo, frameCount: 1, fps: 1, quality: quality,
                          leftEye: left, rightEye: right, mouth: mouth, eyeSize: marked.eyeSize, mouthSize: marked.mouthSize)
    }

    static func isPhoto(_ url: URL) -> Bool {
        if let type = try? url.resourceValues(forKeys: [.contentTypeKey]).contentType { return type.conforms(to: .image) }
        return ["jpg", "jpeg", "png", "heic", "heif", "webp", "tiff"].contains(url.pathExtension.lowercased())
    }

    // MARK: Звук

    /// Моно 16 кГц, числа −1…1. Голос сначала отделяется от музыки и шума
    /// системной «Изоляцией голоса» (AUSoundIsolation, macOS 13+): в видео часто играет музыка.
    static func readAudio(_ asset: AVAsset, seconds: Double) -> [Float] {
        guard let track = asset.tracks(withMediaType: .audio).first,
              let reader = try? AVAssetReader(asset: asset) else { return [] }
        reader.timeRange = CMTimeRange(start: .zero, duration: CMTime(seconds: seconds, preferredTimescale: 600))
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: 48000,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: false,
            AVLinearPCMIsBigEndianKey: false,
        ])
        guard reader.canAdd(output) else { return [] }
        reader.add(output)
        guard reader.startReading() else { return [] }
        var samples: [Float] = []
        while let buffer = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            let length = CMBlockBufferGetDataLength(block)
            guard let count = MediaInput.sampleCount(bytes: length) else { continue }
            var chunk = [Float](repeating: 0, count: count)
            let copied = chunk.withUnsafeMutableBytes { raw -> Bool in
                guard let destination = raw.baseAddress, raw.count == length else { return false }
                return CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: destination) == noErr
            }
            if copied { samples += chunk }
        }
        guard !samples.isEmpty else { return [] }
        return resample(isolateVoice(samples) ?? samples, from: 48000, to: 16000)
    }

    /// «Изоляция голоса» macOS в офлайн-режиме: оставляет речь, убирает музыку и шум.
    static func isolateVoice(_ samples: [Float]) -> [Float]? {
        var description = AudioComponentDescription(componentType: kAudioUnitType_Effect, componentSubType: 0x766f6973, // 'vois'
                                                    componentManufacturer: kAudioUnitManufacturer_Apple,
                                                    componentFlags: 0, componentFlagsMask: 0)
        guard !samples.isEmpty, let count = AVAudioFrameCount(exactly: samples.count),
              AudioComponentFindNext(nil, &description) != nil,
              let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1),
              let source = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count) else { return nil }
        guard let channel = source.floatChannelData?[0] else { return nil }
        source.frameLength = count
        channel.update(from: samples, count: samples.count)

        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        let effect = AVAudioUnitEffect(audioComponentDescription: description)
        engine.attach(player)
        engine.attach(effect)
        engine.connect(player, to: effect, format: format)
        engine.connect(effect, to: engine.mainMixerNode, format: format)
        do {
            try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4096)
            try engine.start()
        } catch { return nil }
        defer { engine.stop() }
        player.scheduleBuffer(source, completionHandler: nil)
        player.play()
        guard let chunk = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: 4096) else { return nil }
        var result: [Float] = []
        result.reserveCapacity(samples.count)
        while engine.manualRenderingSampleTime < AVAudioFramePosition(samples.count) {
            let left = AVAudioFramePosition(samples.count) - engine.manualRenderingSampleTime
            guard (try? engine.renderOffline(AVAudioFrameCount(min(4096, left)), to: chunk)) == .success,
                  let data = chunk.floatChannelData else { return nil }
            result += UnsafeBufferPointer(start: data[0], count: Int(chunk.frameLength))
        }
        return result
    }

    static func resample(_ samples: [Float], from: Double, to: Double) -> [Float] {
        guard let count = AVAudioFrameCount(exactly: samples.count),
              let capacity = MediaInput.resampledCapacity(count: count, from: from, to: to),
              let input = AVAudioFormat(standardFormatWithSampleRate: from, channels: 1),
              let output = AVAudioFormat(standardFormatWithSampleRate: to, channels: 1),
              let converter = AVAudioConverter(from: input, to: output),
              let source = AVAudioPCMBuffer(pcmFormat: input, frameCapacity: count),
              let target = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: capacity)
        else { return [] }
        guard let channel = source.floatChannelData?[0] else { return [] }
        source.frameLength = count
        channel.update(from: samples, count: samples.count)
        var fed = false
        _ = converter.convert(to: target, error: nil) { _, status in
            if fed { status.pointee = .endOfStream; return nil }
            fed = true
            status.pointee = .haveData
            return source
        }
        guard let outputChannel = target.floatChannelData?[0] else { return [] }
        return Array(UnsafeBufferPointer(start: outputChannel, count: Int(target.frameLength)))
    }

    /// Речь по кадрам 20 мс: громче фонового шума в три раза, с «хвостом» 200 мс,
    /// кусочки короче 0,4 с — не речь (стук, щелчок).
    static func speechMask(_ audio: [Float]) -> [Bool] {
        let frame = 320
        let count = audio.count / frame
        guard count > 10 else { return [] }
        var levels = [Float](repeating: 0, count: count)
        for index in 0..<count {
            var sum: Float = 0
            for sample in audio[(index * frame)..<((index + 1) * frame)] { sum += sample * sample }
            levels[index] = (sum / Float(frame)).squareRoot()
        }
        let sorted = levels.sorted()
        let floor = sorted[count * 15 / 100]
        let loud = sorted[min(count - 1, count * 95 / 100)]
        let threshold = max(0.006, floor * 3, loud * 0.12)
        var mask = levels.map { $0 > threshold }
        // Хвост: паузы между словами — тоже речь.
        var hang = 0
        for index in mask.indices {
            if mask[index] { hang = 10 } else if hang > 0 { mask[index] = true; hang -= 1 }
        }
        // Убираем короткие всплески.
        var index = 0
        while index < count {
            guard mask[index] else { index += 1; continue }
            var end = index
            while end < count, mask[end] { end += 1 }
            if end - index < 20 { for i in index..<end { mask[i] = false } }
            index = end
        }
        return mask
    }

    private static func speechShare(_ mask: [Bool], from start: Double, length: Double) -> Double {
        guard !mask.isEmpty else { return 0 }
        let first = Int(start * 50), last = min(mask.count, Int((start + length) * 50))
        guard last > first else { return 0 }
        return Double(mask[first..<last].filter { $0 }.count) / Double(last - first)
    }

    /// Речь — в WAV 16 кГц для голоса. Возвращает секунды речи.
    private static func saveSpeech(_ audio: [Float], mask: [Bool], to url: URL) -> Double {
        var speech: [Float] = []
        for (index, isSpeech) in mask.enumerated() where isSpeech {
            speech += audio[(index * 320)..<((index + 1) * 320)]
            if Double(speech.count) / 16000 >= maxSpeech { break }
        }
        let seconds = Double(speech.count) / 16000
        guard seconds >= 1 else { return 0 }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        writeWAV(speech, to: url)
        return seconds
    }

    static func writeWAV(_ samples: [Float], to url: URL, rate: Int = 16000) {
        var data = Data()
        func append<T>(_ value: T) { withUnsafeBytes(of: value) { data.append(contentsOf: $0) } }
        let bytes = samples.count * 2
        data.append(contentsOf: Array("RIFF".utf8)); append(UInt32(36 + bytes).littleEndian)
        data.append(contentsOf: Array("WAVEfmt ".utf8)); append(UInt32(16).littleEndian)
        append(UInt16(1).littleEndian); append(UInt16(1).littleEndian)
        append(UInt32(rate).littleEndian); append(UInt32(rate * 2).littleEndian)
        append(UInt16(2).littleEndian); append(UInt16(16).littleEndian)
        data.append(contentsOf: Array("data".utf8)); append(UInt32(bytes).littleEndian)
        for sample in samples { append(Int16(max(-1, min(1, sample)) * 32767).littleEndian) }
        try? data.write(to: url)
    }

    // MARK: Картинка

    struct Look {
        let time: Double
        /// Рамка лица, доли кадра.
        let face: CGRect?
    }

    private static func analyse(_ asset: AVAsset, seconds: Double) -> [Look] {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 0, height: 360)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.1, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.1, preferredTimescale: 600)
        var looks: [Look] = []
        var time = 0.0
        while time < seconds {
            if let frame = try? generator.copyCGImage(at: CMTime(seconds: time, preferredTimescale: 600), actualTime: nil) {
                let request = VNDetectFaceRectanglesRequest()
                try? VNImageRequestHandler(cgImage: frame, options: [:]).perform([request])
                let face = request.results?.max { $0.boundingBox.width < $1.boundingBox.width }?.boundingBox
                looks.append(Look(time: time, face: face))
            }
            time += 1 / analysisFPS
        }
        return looks
    }

    /// Качество окна: доля кадров с лицом × неподвижность × размер лица.
    static func quality(_ window: [Look]) -> Double {
        guard !window.isEmpty else { return 0 }
        let faces = window.compactMap(\.face)
        guard faces.count >= 2 else { return 0 }
        let present = Double(faces.count) / Double(window.count)
        let xs = faces.map(\.midX), ys = faces.map(\.midY)
        let meanX = xs.reduce(0, +) / CGFloat(xs.count), meanY = ys.reduce(0, +) / CGFloat(ys.count)
        let wobble = zip(xs, ys).map { hypot($0 - meanX, $1 - meanY) }.reduce(0, +) / CGFloat(faces.count)
        let steady = max(0, 1 - Double(wobble) * 8)
        let size = min(1, Double(faces.map(\.width).reduce(0, +) / CGFloat(faces.count)) * 5)
        return present * (0.6 * steady + 0.4) * (0.5 + 0.5 * size)
    }

    /// Кадры окна: человек без фона, все по общей рамке, вписаны в общий кадр (низ — по низу).
    private static func cutClip(_ asset: AVAsset, from start: Double, length: Double, id: String) throws -> Int {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        generator.maximumSize = CGSize(width: 0, height: 720)
        var cuts: [CGImage] = []
        var union: CGRect?
        for index in 0..<Int(length * fps) {
            let time = CMTime(seconds: start + Double(index) / fps, preferredTimescale: 600)
            guard let frame = try? generator.copyCGImage(at: time, actualTime: nil),
                  let cut = PetAssets.liftSubject(frame), let box = PetAssets.opaqueBox(cut) else { continue }
            cuts.append(cut)
            union = union.map { $0.union(box) } ?? box
        }
        guard let box = union, let first = cuts.first else { return 0 }
        let width = CGFloat(first.width), height = CGFloat(first.height)
        let crop = CGRect(x: box.minX * width, y: box.minY * height, width: box.width * width, height: box.height * height).integral
        let folder = PersonProfile.clipsFolder.appendingPathComponent(id, isDirectory: true)
        try? FileManager.default.removeItem(at: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var written = 0
        for cut in cuts {
            guard let cropped = cut.cropping(to: crop), let fitted = fit(cropped),
                  let data = NSBitmapImageRep(cgImage: fitted).representation(using: .png, properties: [:]) else { continue }
            try data.write(to: folder.appendingPathComponent(String(format: "f%03d.png", written)))
            written += 1
        }
        return written
    }

    /// Вписать в общий кадр: по центру, низ фигуры — по низу кадра.
    static func fit(_ image: CGImage) -> CGImage? {
        let canvas = PersonProfile.canvas
        guard let context = CGContext(data: nil, width: Int(canvas.width), height: Int(canvas.height), bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        let scale = min(canvas.width / CGFloat(image.width), canvas.height / CGFloat(image.height))
        let size = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
        context.draw(image, in: CGRect(x: (canvas.width - size.width) / 2, y: 0, width: size.width, height: size.height))
        return context.makeImage()
    }
}

// MARK: - Наблюдение за папкой

/// Следит за папкой «Нора — видео»: новое видео (докопировалось — размер не меняется)
/// обрабатывается в фоне, по одному. Обработанные запоминаются по имени, размеру и дате.
final class PersonFolderWatcher {

    static let shared = PersonFolderWatcher()

    private let queue = DispatchQueue(label: "nora.person-videos", qos: .utility)
    private var source: DispatchSourceFileSystemObject?
    private var timer: Timer?
    private var busy = false
    private var pendingScan = false
    private var lastSizes: [String: Int] = [:]
    private(set) var status = ""

    func start() {
        let fm = FileManager.default
        try? fm.createDirectory(at: PersonProfile.inbox, withIntermediateDirectories: true)
        let readme = PersonProfile.inbox.appendingPathComponent("Как это работает.txt")
        if !fm.fileExists(atPath: readme.path) {
            try? """
            Кидайте сюда видео (.mov, .mp4) и фото (.jpg, .heic, .png) с человеком — Нора сама их обработает.

            • Аватар: из каждого видео берутся лучшие кусочки — спокойный и тот, где человек говорит.
              Чем больше видео, тем лучше: слабые кусочки заменяются лучшими.
            • Фото: из каждого получается поза — фигура без фона, моргает и говорит губами.
              Позы сменяют друг друга вместе со спокойными кусочками видео. Хранятся шесть лучших.
            • Голос: речь человека из видео собирается в образец голоса. Чем больше речи, тем похожее.
              Включить: «Голос Норы…» → «Голос из видео».
            • Лучше всего: человек хорошо виден, камера неподвижна, рядом нет других голосов и музыки.
            • Видео никуда не отправляются. После обработки их можно удалить — аватар и голос останутся.

            Используйте только свои видео или видео людей, которые согласны на это.
            """.write(to: readme, atomically: true, encoding: .utf8)
        }
        let fd = open(PersonProfile.inbox.path, O_EVTONLY)
        if fd >= 0 {
            let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename], queue: queue)
            source.setEventHandler { [weak self] in self?.scheduleScan(after: 3) }
            source.setCancelHandler { close(fd) }
            source.resume()
            self.source = source
        }
        // Запасной обход раз в полминуты: копирование большого файла не всегда даёт событие в конце.
        let timer = Timer(timeInterval: 30, repeats: true) { [weak self] _ in self?.scheduleScan(after: 0) }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        scheduleScan(after: 2)
    }

    /// Открыть папку в Finder.
    static func reveal() {
        try? FileManager.default.createDirectory(at: PersonProfile.inbox, withIntermediateDirectories: true)
        NSWorkspace.shared.open(PersonProfile.inbox)
    }

    private func scheduleScan(after delay: Double) {
        queue.asyncAfter(deadline: .now() + delay) { [weak self] in self?.scan() }
    }

    /// Видео в папке, которые ещё не обработаны и уже докопировались.
    private func scan() {
        guard !busy else { pendingScan = true; return }
        let profile = PersonProfile.load()
        let files = (try? FileManager.default.contentsOfDirectory(
            at: PersonProfile.inbox, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles])) ?? []
        var ready: [(URL, Int, Double)] = []
        var unsettled = false
        for url in files where VideoAvatarProgress.isVideo(url) || PersonVideoProcessor.isPhoto(url) {
            let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            let size = values?.fileSize ?? 0
            let modified = values?.contentModificationDate?.timeIntervalSince1970 ?? 0
            if profile.videos.contains(where: { $0.name == url.lastPathComponent && $0.size == size && $0.modified == modified }) {
                continue
            }
            // Файл ещё копируется — размер меняется. Ждём следующего обхода.
            if lastSizes[url.path] != size || size == 0 {
                lastSizes[url.path] = size
                unsettled = true
                continue
            }
            ready.append((url, size, modified))
        }
        if unsettled { scheduleScan(after: 3) }
        guard !ready.isEmpty else { return }
        busy = true
        for (url, size, modified) in ready { handle(url, size: size, modified: modified) }
        busy = false
        if pendingScan { pendingScan = false; scheduleScan(after: 1) }
    }

    private func handle(_ url: URL, size: Int, modified: Double) {
        if !VideoAvatarProgress.isVideo(url) {
            handlePhoto(url, size: size, modified: modified)
            return
        }
        let name = url.deletingPathExtension().lastPathComponent
        announce("Смотрю новое видео «\(name)»…", pet: "Ой, новое видео! Сейчас посмотрю ♥")
        let id = "v" + String(UUID().uuidString.prefix(8)).lowercased()
        var profile = PersonProfile.load()
        let hadVoice = profile.voiceSeconds >= PersonVoice.minimumSeconds
        let result: PersonVideoProcessor.Result
        do {
            result = try PersonVideoProcessor.process(url, id: id) { [weak self] step in
                self?.status = "«\(name)»: \(step)…"
            }
        } catch {
            // Отмечаем как обработанное, чтобы не разбирать его снова и снова.
            profile.videos.append(PersonVideo(name: url.lastPathComponent, size: size, modified: modified,
                                              added: Date(), speech: 0, clips: 0))
            profile.save()
            status = ""
            announce("Видео «\(name)»: \(error.localizedDescription)", pet: nil)
            return
        }

        profile.videos.append(PersonVideo(name: url.lastPathComponent, size: size, modified: modified,
                                          added: Date(), speech: result.speech, clips: result.clips.count))
        profile.clips += result.clips
        Self.keepBest(&profile)
        profile.save()
        profile.publishOutfit()
        status = ""

        let calm = profile.clips(.calm).count, talk = profile.clips(.talk).count
        let voice = Int(profile.voiceSeconds.rounded())
        DispatchQueue.main.async {
            // Первое видео — сразу показываем живого человека; дальше — просто обновляем.
            if !result.clips.isEmpty, profile.videos.filter({ $0.clips > 0 }).count == 1 {
                PetAccessory.select(PersonProfile.outfitKey)
            }
            PetWindowController.reloadOutfit()
            Monitor.shared.toast("Аватар обновлён: \(profile.videos.count) видео, кусочков \(calm + talk), голос \(voice) с")
            PetWindowController.live?.say(result.clips.isEmpty ? "Голос записала, а в кадре тебя не нашла."
                                                               : "Смотри, я стала живее! ♥")
            // Голоса впервые хватает — спрашиваем, говорить ли им.
            if !hadVoice, profile.voiceSeconds >= PersonVoice.minimumSeconds {
                PersonVoice.offer()
            }
        }
    }

    /// Отбор: каждого вида остаются лучшие, остальные удаляются с диска.
    private static func keepBest(_ profile: inout PersonProfile) {
        var kept: [PersonClip] = []
        for kind in [PersonClip.Kind.calm, .talk, .photo] {
            let limit = kind == .photo ? PersonProfile.keepPhotos : PersonProfile.keepPerKind
            let ranked = profile.clips(kind)
            kept += ranked.prefix(limit)
            for dropped in ranked.dropFirst(limit) {
                try? FileManager.default.removeItem(at: PersonProfile.folder(of: dropped))
            }
        }
        profile.clips = kept
    }

    /// Фото: поза для аватара. Слабая поза вытесняется, когда лучших уже шесть.
    private func handlePhoto(_ url: URL, size: Int, modified: Double) {
        let name = url.deletingPathExtension().lastPathComponent
        let id = "p" + String(UUID().uuidString.prefix(8)).lowercased()
        var profile = PersonProfile.load()
        var clip: PersonClip?
        var problem: String?
        do { clip = try PersonVideoProcessor.processPhoto(url, id: id) } catch { problem = error.localizedDescription }
        profile.videos.append(PersonVideo(name: url.lastPathComponent, size: size, modified: modified,
                                          added: Date(), speech: 0, clips: clip == nil ? 0 : 1))
        if let clip { profile.clips.append(clip) }
        Self.keepBest(&profile)
        profile.save()
        guard let clip else {
            announce("Фото «\(name)»: \(problem ?? "не подошло")", pet: nil)
            return
        }
        profile.publishOutfit()
        let kept = profile.clips.contains { $0.id == clip.id }
        let photos = profile.clips(.photo).count
        DispatchQueue.main.async {
            if profile.clips.count == 1 { PetAccessory.select(PersonProfile.outfitKey) }
            PetWindowController.reloadOutfit()
            Monitor.shared.toast(kept ? "Новая поза с фото «\(name)», всего поз: \(photos)"
                                      : "Фото «\(name)» слабее уже собранных поз, я оставила лучшие")
            if kept { PetWindowController.live?.say("Новая поза! Как тебе? ♥") }
        }
    }

    private func announce(_ text: String, pet: String?) {
        DispatchQueue.main.async {
            Monitor.shared.toast(text)
            if let pet { PetWindowController.live?.say(pet) }
        }
    }
}

// MARK: - Голос человека

enum PersonVoice {
    static let choice = "person:voice"
    /// Меньше — голос получается неузнаваемым.
    static let minimumSeconds = 8.0

    private static var home: String { FileManager.default.homeDirectoryForCurrentUser.path }

    /// Движок переноса голоса скачан.
    static var engineAvailable: Bool {
        let fm = FileManager.default
        return fm.fileExists(atPath: home + "/.nora/knn-vc/wavlm/WavLM.py")
            && fm.fileExists(atPath: home + "/.nora/voices/knnvc/WavLM-Large.pt")
            && fm.fileExists(atPath: home + "/.nora/voices/knnvc/prematch_g_02500000.pt")
    }

    static var collected: Double { PersonProfile.load().voiceSeconds }

    static var ready: Bool { engineAvailable && SileroSpeaker.available && collected >= minimumSeconds }

    /// Согласие: человек подтвердил, что голос его или с согласия того, кто на видео.
    static var consent: Bool {
        get { UserDefaults.standard.bool(forKey: "nora_person_voice_consent") }
        set { UserDefaults.standard.set(newValue, forKey: "nora_person_voice_consent") }
    }

    /// Спросить согласие (один раз). true — можно говорить этим голосом.
    static func confirmConsent() -> Bool {
        if consent { return true }
        let alert = NSAlert()
        alert.messageText = "Говорить голосом человека из видео?"
        alert.informativeText = "Нора будет отвечать голосом, собранным из видео в папке «Нора — видео». "
            + "Используйте только свой голос или голос человека, который на это согласен. "
            + "Голос хранится и создаётся только на этом Mac."
        alert.addButton(withTitle: "Это мой голос или есть согласие")
        alert.addButton(withTitle: "Отмена")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return false }
        consent = true
        return true
    }

    /// Голоса впервые набралось достаточно — предложить включить.
    static func offer() {
        guard ready, Monitor.shared.voiceChoice != choice, confirmConsent() else { return }
        Monitor.shared.voiceChoice = choice
        Monitor.shared.previewVoice(choice)
    }
}

// MARK: - Проигрывание живого человека

/// Смена кусочков: в тишине — спокойные (по очереди, раз в 20–30 секунд),
/// пока Нора говорит — кусочек, где человек говорит. Кадры читаются в фоне.
final class PersonAvatarDirector {

    private weak var view: LivingAvatarView?
    private var profile = PersonProfile()
    private var current: String?
    private var speaking = false
    private var rotateTimer: Timer?
    private var cache: [String: [CGImage]] = [:]
    private var cacheOrder: [String] = []
    private var calmTurn = 0
    private var talkTurn = 0
    private var loading: String?

    var isActive: Bool { view != nil }
    /// Кусочек начал играть — окно подгоняется под кадр.
    var onPlay: (() -> Void)?

    func start(on view: LivingAvatarView) {
        self.view = view
        profile = PersonProfile.load()
        rotateTimer?.invalidate()
        current = nil
        let calms = profile.clips(.calm), talks = profile.clips(.talk), photos = profile.clips(.photo)
        // Только фото — позы с нарисованными губами (губы рисуются только у фото).
        guard !(calms.isEmpty && talks.isEmpty) else {
            playCalm(next: false)
            let timer = Timer(timeInterval: 24, repeats: true) { [weak self] _ in
                guard let self, !self.speaking else { return }
                self.playCalm(next: true)
            }
            RunLoop.main.add(timer, forMode: .common)
            rotateTimer = timer
            _ = photos
            return
        }
        // Есть видео — живой аватар из кадров: позы из спокойных кусков, речь из говорящих.
        let signature = profile.clips.map(\.id).joined(separator: ",")
        if let cached = libraryCache, cached.0 == signature {
            view.setFrameLibrary(cached.1)
            onPlay?()
            return
        }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            func library(_ clip: PersonClip, rest: Int) -> FrameLibrary {
                let frames = PersonProfile.frames(of: clip)
                return FrameLibrary.make(frames: frames,
                                         metrics: FrameMetrics.load(folder: PersonProfile.folder(of: clip), frames: frames),
                                         restCount: rest)
            }
            let restParts = calms.prefix(4).map { library($0, rest: 2) }
            let talkParts = talks.prefix(1).map { library($0, rest: 1) }
            let merged = FrameLibrary.merge(rest: restParts, talk: talkParts)
            DispatchQueue.main.async {
                guard let self, self.view === view, !merged.isEmpty else { return }
                self.libraryCache = (signature, merged)
                view.setFrameLibrary(merged)
                self.onPlay?()
            }
        }
    }

    private var libraryCache: (String, FrameLibrary)?

    func stop() {
        rotateTimer?.invalidate()
        rotateTimer = nil
        view = nil
        current = nil
    }

    /// Этап разговора. С кадрами видео речь ведёт сам аватар (по громкости голоса);
    /// у фото — поза с нарисованными губами.
    func conversation(_ state: Monitor.Conversation) {
        guard let view, !view.usesFrames else { return }
        speaking = state == .speaking
    }

    private func playCalm(next: Bool) {
        let pool = profile.clips(.photo)
        guard !pool.isEmpty else { return }
        if next { calmTurn += 1 }
        let clip = pool[calmTurn % pool.count]
        guard clip.id != current || !next else { return }
        play(clip)
    }

    private func play(_ clip: PersonClip) {
        guard clip.id != current else { return }
        if let frames = cache[clip.id] {
            current = clip.id
            show(clip, frames)
            return
        }
        loading = clip.id
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let frames = PersonProfile.frames(of: clip)
            DispatchQueue.main.async {
                guard let self, self.loading == clip.id, !frames.isEmpty else { return }
                self.remember(clip.id, frames)
                self.current = clip.id
                self.show(clip, frames)
            }
        }
    }

    private func show(_ clip: PersonClip, _ frames: [CGImage]) {
        if let still = frames.first { view?.showStill(still, face: clip.face) }
        onPlay?()
    }

    /// Держим в памяти не больше трёх кусочков (≈ 30 МБ каждый).
    private func remember(_ id: String, _ frames: [CGImage]) {
        cache[id] = frames
        cacheOrder.removeAll { $0 == id }
        cacheOrder.append(id)
        while cacheOrder.count > 3 { cache[cacheOrder.removeFirst()] = nil }
    }
}
