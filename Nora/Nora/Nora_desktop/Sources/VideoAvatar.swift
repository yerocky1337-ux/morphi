import AppKit
import AVFoundation
import UniformTypeIdentifiers
import Vision

// MARK: - Аватар из видео

/// Делает живой аватар из видео с человеком. Сначала просматривает всё видео (до 40 секунд,
/// 10 кадров в секунду) и оценивает каждый кадр: есть ли лицо, резкое ли оно, открыты ли глаза,
/// насколько открыт рот, не сдвинулась ли камера. Потом берёт только лучшие кадры — спокойные позы,
/// кадры речи равномерно по раскрытию рта и моргание — и уже их вырезает в высоком разрешении.
/// Обработка идёт на Mac. По выбору пользователя уменьшенные кадры отправляются в Gemini.
enum VideoAvatarMaker {

    static let fps = 12.0
    /// Сколько видео просматриваем и как часто.
    static let scanSeconds = 40.0
    static let scanFPS = 10.0
    /// Сколько лучших кадров оставляем: речь, покой, моргание.
    static let keepTalk = 40
    static let keepRest = 8
    static let keepBlink = 3
    /// Высота кадров при вырезке: видео не уменьшаем ниже своего качества (раньше 900 — аватар выходил мыльным).
    static let maxHeight: CGFloat = 1800
    /// Готовый кадр не ниже этого: на большом аватаре на Retina его не растягивают при показе.
    static let minFrameHeight: CGFloat = 1200

    struct Progress {
        let done: Int
        let total: Int
        var note = "Вырезаю человека из кадров…"
    }

    /// Кадр-кандидат после просмотра: когда, что на лице и насколько он резкий.
    struct Candidate {
        let time: Double
        let metrics: FrameMetrics
        let sharpness: Double
        /// Насколько кадр отличается от предыдущего просмотренного (0 — ничего не двигалось): руки, тело, голова.
        var motion: Double = 0
    }

    /// Маленькая серая копия кадра — чтобы сравнивать соседние кадры по движению.
    static func thumbnailGray(_ cg: CGImage) -> [UInt8] {
        let w = 32, h = 48
        var pixels = [UInt8](repeating: 0, count: w * h)
        pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
            else { return }
            context.interpolationQuality = .medium
            context.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        return pixels
    }

    static func difference(_ a: [UInt8], _ b: [UInt8]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return 1 }
        var sum = 0
        for index in a.indices { sum += abs(Int(a[index]) - Int(b[index])) }
        return Double(sum) / Double(a.count * 255)
    }

    /// Блокирует — вызывать в фоне. progress — в любом потоке. cancel — проверка «отменили ли».
    static func make(from video: URL, title: String, progress: @escaping (Progress) -> Void,
                     cancelled: @escaping () -> Bool, gemini: AIProvider? = nil, geminiKey: String? = nil) throws -> CustomOutfit {
        let asset = AVURLAsset(url: video)
        let duration = CMTimeGetSeconds(asset.duration)
        guard duration.isFinite, duration > 0.3 else { throw AgentError(message: "Видео слишком короткое или не читается") }

        // 1. Просмотр: каждый кадр — в малом размере, только оценка.
        let scanner = AVAssetImageGenerator(asset: asset)
        scanner.appliesPreferredTrackTransform = true
        scanner.maximumSize = CGSize(width: 0, height: 480)
        scanner.requestedTimeToleranceBefore = CMTime(seconds: 0.04, preferredTimescale: 600)
        scanner.requestedTimeToleranceAfter = CMTime(seconds: 0.04, preferredTimescale: 600)
        let span = min(duration, scanSeconds)
        let scanTotal = max(6, Int(span * scanFPS))
        let planned = keepTalk + keepRest + keepBlink
        var candidates: [Candidate] = []
        var previous: [UInt8]?
        for index in 0..<scanTotal {
            if cancelled() { throw AgentError(message: "Отменено") }
            let time = min(span - 0.01, Double(index) / scanFPS)
            if let frame = try? scanner.copyCGImage(at: CMTime(seconds: time, preferredTimescale: 600), actualTime: nil) {
                let gray = thumbnailGray(frame)
                let motion = previous.map { difference($0, gray) } ?? 0
                previous = gray
                if let metrics = FrameMetrics.measure(frame), metrics.face.width > 0 {
                    candidates.append(Candidate(time: time, metrics: metrics, sharpness: sharpness(frame, face: metrics.face),
                                                motion: motion))
                }
            }
            progress(Progress(done: index + 1, total: scanTotal + planned, note: "Смотрю видео, ищу лучшие кадры…"))
        }
        // Лицо видно хотя бы на 6 кадрах — берём лучшие. Иначе (человек отвернулся, лицо мелкое, видео
        // короткое) — кадры через равные промежутки: аватар соберётся по фигуре, только без речи губами.
        var best = pickBest(candidates)
        var exposure = 0.0
        var aiSelectedReference = false
        if let gemini, let geminiKey, best.count >= 6 {
            progress(Progress(done: scanTotal, total: scanTotal + planned, note: "ИИ выбирает кадр и освещение…"))
            if let chosen = chooseReference(best, scanner: scanner, provider: gemini, key: geminiKey),
               let index = best.firstIndex(where: { $0.time == chosen.frame.time }) {
                let reference = best.remove(at: index)
                best.insert(reference, at: 0)
                exposure = chosen.exposure
                aiSelectedReference = true
            } else {
                progress(Progress(done: scanTotal, total: scanTotal + planned, note: "ИИ не ответил — выбираю кадры на Mac…"))
            }
            if cancelled() { throw AgentError(message: "Отменено") }
        }
        let times: [Double]
        if best.count >= 6 {
            times = best.map(\.time)
        } else {
            let count = min(24, max(8, Int(span * 6)))
            times = (0..<count).map { min(span - 0.01, span * Double($0) / Double(count)) }
        }

        // Живой покой: самый спокойный кусок видео подряд — человек просто стоит и дышит.
        let idleTimes = Self.calmWindow(candidates, span: span).map { start in
            (0..<Int(idleSeconds * fps)).map { min(span - 0.01, start + Double($0) / fps) }
        } ?? []

        // 2. Только лучшие кадры — в высоком разрешении, человек вырезан из фона.
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        generator.maximumSize = CGSize(width: 0, height: maxHeight)
        var cuts: [CGImage] = []
        var mouths: [CGRect?] = []
        var savedReferenceIndex: Int?
        var union: CGRect?
        for (index, time) in times.enumerated() {
            if cancelled() { throw AgentError(message: "Отменено") }
            progress(Progress(done: scanTotal + index + 1, total: scanTotal + times.count, note: "Вырезаю лучшие кадры…"))
            guard let source = try? generator.copyCGImage(at: CMTime(seconds: time, preferredTimescale: 600), actualTime: nil),
                  let frame = Self.enhance(source, exposure: exposure),
                  let lifted = PetAssets.liftSubject(frame), let person = Self.keepPerson(lifted, frame: frame),
                  // У каждого кадра свои края: видео бывает приближено, и рука обрезана посреди общей рамки.
                  let cut = Self.fadeEdges(person, Self.touchedEdges(person)),
                  let box = PetAssets.opaqueBox(cut) else { continue }
            if aiSelectedReference && index == 0 { savedReferenceIndex = cuts.count }
            cuts.append(cut)
            mouths.append(mouthBox(in: frame))
            union = union.map { $0.union(box) } ?? box
        }
        // Кадры спокойного куска — тем же способом; их рамка тоже входит в общую.
        var idleCuts: [CGImage] = []
        var idleRun: [CGImage] = []
        for (index, time) in idleTimes.enumerated() {
            if cancelled() { throw AgentError(message: "Отменено") }
            progress(Progress(done: index + 1, total: idleTimes.count, note: "Собираю живое движение…"))
            guard let source = try? generator.copyCGImage(at: CMTime(seconds: time, preferredTimescale: 600), actualTime: nil),
                  let frame = Self.enhance(source, exposure: exposure), let lifted = PetAssets.liftSubject(frame),
                  let person = Self.keepPerson(lifted, frame: frame),
                  let cut = Self.fadeEdges(person, Self.touchedEdges(person)), let box = PetAssets.opaqueBox(cut) else {
                idleRun = []
                continue
            }
            idleRun.append(cut)
            if idleRun.count > idleCuts.count { idleCuts = idleRun }
            union = union.map { $0.union(box) } ?? box
        }
        guard cuts.count >= 6, let frameBox = union else {
            throw AgentError(message: "Не нашла человека в кадре. Нужно видео, где человек хорошо виден целиком")
        }

        // 3. Все кадры — по общей рамке, чтобы фигура не прыгала.
        let key = "video-" + UUID().uuidString.prefix(8).lowercased()
        let folder = CustomOutfit.folder.appendingPathComponent(key, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var completed = false
        defer { if !completed { try? FileManager.default.removeItem(at: folder) } }
        let width = CGFloat(cuts[0].width), height = CGFloat(cuts[0].height)
        let crop = CGRect(x: frameBox.minX * width, y: frameBox.minY * height,
                          width: frameBox.width * width, height: frameBox.height * height).integral
        for (index, cut) in cuts.enumerated() {
            if cancelled() { throw AgentError(message: "Отменено") }
            guard let small = cut.cropping(to: crop), let cropped = Self.upscaled(small),
                  let data = NSBitmapImageRep(cgImage: cropped).representation(using: .png, properties: [:]) else {
                throw AgentError(message: "Не удалось сохранить кадр аватара")
            }
            try data.write(to: folder.appendingPathComponent(String(format: "f%03d.png", index)))
        }

        // Спокойный кусок — в свою папку, по той же рамке.
        var idleSaved = 0
        if idleCuts.count >= 12 {
            let idleFolder = folder.appendingPathComponent("idle", isDirectory: true)
            try FileManager.default.createDirectory(at: idleFolder, withIntermediateDirectories: true)
            for cut in idleCuts {
                if cancelled() { throw AgentError(message: "Отменено") }
                guard let small = cut.cropping(to: crop), let cropped = Self.upscaled(small),
                      let data = NSBitmapImageRep(cgImage: cropped).representation(using: .png, properties: [:]) else {
                    throw AgentError(message: "Не удалось сохранить кадр аватара")
                }
                try data.write(to: idleFolder.appendingPathComponent(String(format: "f%03d.png", idleSaved)))
                idleSaved += 1
            }
        }

        // Раскрытие рта и глаз на каждом кадре — для живой речи и моргания из настоящих кадров.
        let written = (0..<cuts.count).compactMap { index -> CGImage? in
            let url = folder.appendingPathComponent(String(format: "f%03d.png", index))
            guard let image = NSImage(contentsOf: url) else { return nil }
            var rect = NSRect(origin: .zero, size: image.size)
            return image.cgImage(forProposedRect: &rect, context: nil, hints: nil)
        }
        _ = FrameMetrics.load(folder: folder, frames: written)

        // 4. Рот на каждом кадре — в долях обрезанного кадра; пропуски берём у соседей.
        var track: [CGPoint?] = mouths.map { box in
            box.map { CGPoint(x: ($0.midX - frameBox.minX) / frameBox.width, y: ($0.midY - frameBox.minY) / frameBox.height) }
        }
        let widths = mouths.compactMap { $0?.width }
        for index in track.indices where track[index] == nil {
            track[index] = track[..<index].last(where: { $0 != nil }) ?? track[index...].first(where: { $0 != nil }) ?? nil
        }
        let known = track.compactMap { $0 }

        var outfit = CustomOutfit(key: key, title: title, file: key + "/f000.png")
        outfit.cutout = key + "/f000.png"
        outfit.faceChecked = true
        if let reference = written.first {
            outfit.detail = CustomOutfit.withDetectedFace(outfit, source: reference).detail
        }
        outfit.frameCount = cuts.count
        outfit.preferredReferenceIndex = savedReferenceIndex
        outfit.fps = fps
        outfit.idleCount = idleSaved >= 12 ? idleSaved : nil
        if known.count == track.count, let first = known.first {
            outfit.mouthTrack = known
            outfit.mouth = first
            let average = widths.reduce(0, +) / CGFloat(max(1, widths.count))
            outfit.mouthSize = average / frameBox.width
        }
        if cancelled() { throw AgentError(message: "Отменено") }
        CustomOutfit.update(outfit)
        completed = true
        return outfit
    }

    /// Короткий видеолооп с исходными пропорциями и прозрачностью, если она есть у файла.
    /// Декодируем только первые секунды, чтобы набор кадров не занимал сотни мегабайт памяти.
    static func makeLoop(from video: URL, title: String, progress: (Progress) -> Void,
                         cancelled: () -> Bool) throws -> CustomOutfit {
        let asset = AVURLAsset(url: video)
        let duration = CMTimeGetSeconds(asset.duration)
        guard duration.isFinite, duration > 0 else { throw AgentError(message: "Видео не читается") }
        let span = min(duration, 6)
        let count = max(2, Int(ceil(span * 12)))
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 480, height: 480)
        let tolerance = CMTime(seconds: min(0.06, span / Double(count)), preferredTimescale: 600)
        generator.requestedTimeToleranceBefore = tolerance
        generator.requestedTimeToleranceAfter = tolerance

        let key = "video-" + UUID().uuidString.lowercased()
        let folder = CustomOutfit.folder.appendingPathComponent(key, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var saved = 0
        var completed = false
        defer { if !completed { try? FileManager.default.removeItem(at: folder) } }
        for index in 0..<count {
            if cancelled() { throw AgentError(message: "Отменено") }
            let time = span * (Double(index) + 0.25) / Double(count)
            if let image = try? generator.copyCGImage(at: CMTime(seconds: time, preferredTimescale: 600), actualTime: nil),
               let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) {
                try png.write(to: folder.appendingPathComponent(String(format: "f%03d.png", saved)), options: .atomic)
                saved += 1
            }
            progress(Progress(done: index + 1, total: count, note: "Готовлю видеокадры…"))
        }
        if cancelled() { throw AgentError(message: "Отменено") }
        guard saved > 0 else { throw AgentError(message: "Не удалось прочитать кадры видео") }
        var outfit = CustomOutfit(key: key, title: title, file: key + "/f000.png")
        outfit.faceChecked = true
        outfit.frameCount = saved
        outfit.generatedSceneFrames = true
        outfit.fps = min(24, Double(saved) / span)
        CustomOutfit.update(outfit)
        completed = true
        return outfit
    }

    // MARK: Чистая вырезка

    /// Края кадра, у которых фигура обрезана видео.
    struct Fades { let top, bottom, left, right: Bool }

    /// Оставить только человека: вырезка «всё, что на переднем плане» захватывала куски фона и вещи рядом.
    /// Маска человека чуть расширена и смягчена — волосы и пальцы не обрезаются, а края становятся гладкими.
    static func keepPerson(_ cut: CGImage, frame: CGImage) -> CGImage? {
        let request = VNGeneratePersonSegmentationRequest()
        request.qualityLevel = .accurate
        let handler = VNImageRequestHandler(cgImage: frame, options: [:])
        guard (try? handler.perform([request])) != nil, let buffer = request.results?.first?.pixelBuffer else { return cut }
        let image = CIImage(cgImage: cut)
        var mask = CIImage(cvPixelBuffer: buffer)
        mask = mask.transformed(by: CGAffineTransform(scaleX: image.extent.width / mask.extent.width,
                                                      y: image.extent.height / mask.extent.height))
        let radius = max(0.6, image.extent.height / 1600)
        mask = mask.clampedToExtent()
            .applyingFilter("CIMorphologyMinimum", parameters: [kCIInputRadiusKey: radius])
            .applyingGaussianBlur(sigma: Double(radius) / 2)
            .cropped(to: image.extent)
        let output = image.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: CIImage.empty(), kCIInputMaskImageKey: mask,
        ])
        return ciContext.createCGImage(output, from: image.extent)
    }

    /// Края кадра, в которые упирается фигура (непрозрачных точек у края больше 1% его длины).
    static func touchedEdges(_ cg: CGImage) -> Fades {
        let width = cg.width, height = cg.height
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = context.data else { return Fades(top: false, bottom: true, left: false, right: false) }
        context.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
        let pixels = data.bindMemory(to: UInt8.self, capacity: width * height * 4)
        func alpha(_ x: Int, _ y: Int) -> UInt8 { pixels[(y * width + x) * 4 + 3] }
        // Строка 0 в памяти — верх картинки.
        let band = MediaInput.edgeBand(width: width, height: height)
        func rowHits(_ y0: Int) -> Bool {
            var hits = 0
            for y in y0..<min(height, y0 + band) { for x in 0..<width where alpha(x, y) > 60 { hits += 1 } }
            return hits > width * band / 100
        }
        func columnHits(_ x0: Int) -> Bool {
            var hits = 0
            for x in x0..<min(width, x0 + band) { for y in 0..<height where alpha(x, y) > 60 { hits += 1 } }
            return hits > height * band / 100
        }
        return Fades(top: rowHits(0), bottom: rowHits(height - band), left: columnHits(0), right: columnHits(width - band))
    }

    /// Мягко растворить фигуру у краёв, где её обрезало видео (обычно снизу): 10% высоты или 6% ширины.
    static func fadeEdges(_ cg: CGImage, _ fades: Fades) -> CGImage? {
        guard fades.top || fades.bottom || fades.left || fades.right else { return cg }
        let image = CIImage(cgImage: cg)
        let r = image.extent
        func ramp(from start: CGPoint, to end: CGPoint) -> CIImage {
            CIFilter(name: "CILinearGradient", parameters: [
                "inputPoint0": CIVector(cgPoint: start), "inputPoint1": CIVector(cgPoint: end),
                "inputColor0": CIColor(red: 0, green: 0, blue: 0), "inputColor1": CIColor(red: 1, green: 1, blue: 1),
            ])?.outputImage?.cropped(to: r) ?? CIImage(color: CIColor.white).cropped(to: r)
        }
        var mask = CIImage(color: CIColor(red: 1, green: 1, blue: 1)).cropped(to: r)
        let dy = r.height * 0.10, dx = r.width * 0.06
        var ramps: [CIImage] = []
        if fades.bottom { ramps.append(ramp(from: CGPoint(x: 0, y: r.minY), to: CGPoint(x: 0, y: r.minY + dy))) }
        if fades.top { ramps.append(ramp(from: CGPoint(x: 0, y: r.maxY), to: CGPoint(x: 0, y: r.maxY - dy))) }
        if fades.left { ramps.append(ramp(from: CGPoint(x: r.minX, y: 0), to: CGPoint(x: r.minX + dx, y: 0))) }
        if fades.right { ramps.append(ramp(from: CGPoint(x: r.maxX, y: 0), to: CGPoint(x: r.maxX - dx, y: 0))) }
        for item in ramps { mask = item.applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: mask]) }
        let output = image.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: CIImage.empty(), kCIInputMaskImageKey: mask,
        ])
        return ciContext.createCGImage(output, from: r)
    }

    private static let ciContext = CIContext()

    /// Улучшить кадр видео: убрать шум сжатия, чуть добавить резкости, контраста и сочности.
    /// Мягко — чтобы человек выглядел лучше, но не «нарисованным».
    static func enhance(_ cg: CGImage, exposure: Double = 0) -> CGImage? {
        let image = CIImage(cgImage: cg)
        let output = image
            .applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: exposure])
            .applyingFilter("CINoiseReduction", parameters: ["inputNoiseLevel": 0.015, "inputSharpness": 0.5])
            .applyingFilter("CIColorControls", parameters: [kCIInputContrastKey: 1.04, kCIInputSaturationKey: 1.0,
                                                            kCIInputBrightnessKey: 0.0])
            .applyingFilter("CIVibrance", parameters: ["inputAmount": 0.18])
            .applyingFilter("CIUnsharpMask", parameters: [kCIInputRadiusKey: 1.6, kCIInputIntensityKey: 0.45])
            .cropped(to: image.extent)
        return ciContext.createCGImage(output, from: image.extent) ?? cg
    }

    /// Маленький кадр — увеличить заранее (Ланцош) и чуть подчеркнуть детали: при показе крупно
    /// система растягивала его сама — выходило мыло.
    static func upscaled(_ cg: CGImage) -> CGImage? {
        let height = CGFloat(cg.height)
        guard height < minFrameHeight else { return cg }
        let scale = minFrameHeight / height
        let image = CIImage(cgImage: cg)
        let output = image
            .applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: scale, kCIInputAspectRatioKey: 1.0])
            .applyingFilter("CIUnsharpMask", parameters: [kCIInputRadiusKey: 2.0 * scale, kCIInputIntensityKey: 0.35])
        let extent = CGRect(x: 0, y: 0, width: (CGFloat(cg.width) * scale).rounded(), height: minFrameHeight)
        return ciContext.createCGImage(output.cropped(to: extent), from: extent) ?? cg
    }

    /// The selected model chooses from frames that passed local quality checks.
    private static func chooseReference(_ candidates: [Candidate], scanner: AVAssetImageGenerator,
                                        provider: AIProvider, key: String) -> (frame: Candidate, exposure: Double)? {
        let google = provider.id == "gemini" && provider.baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/")) == "https://generativelanguage.googleapis.com/v1beta/openai"
        guard google || AvatarVisionProtocol.supportsKimi(model: provider.model, baseURL: provider.baseURL) else { return nil }
        let pool = Array(candidates.prefix(keepRest))
        var sent: [Candidate] = []
        var content: [[String: Any]] = [["type": "text", "text": "Choose the best reference portrait for an animated avatar. Prefer sharp, front-facing, neutral pose, open eyes, closed mouth. Images are numbered from 1. Recommend a subtle exposure correction in EV from -0.3 to 0.3, or 0 for normal light. Return only JSON: {\"frame\":1,\"exposure\":0.0}."]]
        for candidate in pool {
            guard let image = try? scanner.copyCGImage(at: CMTime(seconds: candidate.time, preferredTimescale: 600), actualTime: nil),
                  let data = NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.7]) else { continue }
            sent.append(candidate)
            content.append(["type": "text", "text": "Image \(sent.count)"])
            content.append(["type": "image_url", "image_url": ["url": "data:image/jpeg;base64," + data.base64EncodedString()]])
        }
        guard sent.count >= 2 else { return nil }
        guard let request = try? AvatarVisionProtocol.request(baseURL: provider.baseURL, model: provider.model, key: key, content: content) else { return nil }
        let gate = DispatchSemaphore(value: 0)
        let delegate = NoAvatarRedirect()
        let session = URLSession(configuration: .ephemeral, delegate: delegate, delegateQueue: nil)
        var answer: String?
        let task = session.dataTask(with: request) { data, response, _ in
            defer { gate.signal() }
            guard let response = response as? HTTPURLResponse, (200..<300).contains(response.statusCode),
                  let data, let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let choices = json["choices"] as? [[String: Any]],
                  let message = choices.first?["message"] as? [String: Any] else { return }
            answer = message["content"] as? String
        }
        task.resume()
        if gate.wait(timeout: .now() + 46) == .timedOut { task.cancel(); session.invalidateAndCancel(); return nil }
        session.finishTasksAndInvalidate()
        guard let answer, let result = AvatarVisionProtocol.recommendation(answer, count: sent.count) else { return nil }
        return (sent[result.index], result.exposure)
    }

    /// Лучшие кадры из просмотренных. Первым — лучшая спокойная поза (она же миниатюра образа),
    /// дальше — другие спокойные позы, кадры речи по раскрытию рта и моргание.
    static func pickBest(_ all: [Candidate]) -> [Candidate] {
        guard all.count >= 6 else { return all }
        func median(_ values: [Double]) -> Double { values.sorted()[values.count / 2] }
        // Поза: лицо того же размера и на том же месте, что у большинства кадров, — камера не прыгает.
        let width = median(all.map { Double($0.metrics.face.width) })
        let centerX = median(all.map { Double($0.metrics.face.midX) })
        let centerY = median(all.map { Double($0.metrics.face.midY) })
        let roll = median(all.map(\.metrics.roll))
        var pool = all.filter {
            abs($0.metrics.roll - roll) < 0.26
                && abs(Double($0.metrics.face.width) / width - 1) < 0.18
                && hypot(Double($0.metrics.face.midX) - centerX, Double($0.metrics.face.midY) - centerY) < 0.12
        }
        if pool.count < 12 { pool = all }
        // Резкость: смазанные кадры (движение, расфокус) — прочь; оставляем лучшие 70%.
        let sharpCut = pool.map(\.sharpness).sorted()[Int(Double(pool.count) * 0.3)]
        pool = pool.filter { $0.sharpness >= sharpCut }

        /// Набирает кадры по порядку, не ближе gap секунд друг к другу и к уже взятым.
        var taken: [Candidate] = []
        func take(_ list: [Candidate], count: Int, gap: Double) {
            var added = 0
            for item in list where added < count {
                guard !taken.contains(where: { abs($0.time - item.time) < gap }) else { continue }
                taken.append(item)
                added += 1
            }
        }
        let eyes = median(pool.map(\.metrics.eyes))
        let open = pool.filter { $0.metrics.eyes > eyes * 0.75 }
        // Покой: рот сомкнут, глаза открыты; из таких — самые резкие, разнесённые по времени.
        let calm = open.sorted { $0.metrics.mouth < $1.metrics.mouth }.prefix(max(keepRest * 4, 8))
            .sorted { $0.sharpness > $1.sharpness }
        take(Array(calm), count: keepRest, gap: 0.6)
        // Речь: весь размах рта делим на равные доли и из каждой берём самый резкий кадр —
        // тогда при любой громкости голоса найдётся близкий кадр, и губы движутся плавно.
        let talking = open.sorted { $0.metrics.mouth < $1.metrics.mouth }
        if !talking.isEmpty {
            let buckets = min(keepTalk, talking.count)
            for bucket in 0..<buckets {
                let from = bucket * talking.count / buckets, to = max(from + 1, (bucket + 1) * talking.count / buckets)
                let best = talking[from..<min(to, talking.count)].sorted { $0.sharpness > $1.sharpness }
                take(Array(best), count: 1, gap: 0.05)
            }
        }
        // Моргание: глаза закрыты сильнее всего.
        let blinks = pool.filter { $0.metrics.eyes < eyes * 0.55 }.sorted { $0.metrics.eyes < $1.metrics.eyes }
        take(blinks, count: keepBlink, gap: 0.3)
        return taken
    }

    /// Резкость лица: разброс лапласиана по области лица (больше — чётче, меньше — смазано).
    static func sharpness(_ image: CGImage, face: CGRect) -> Double {
        let w = CGFloat(image.width), h = CGFloat(image.height)
        // У Vision начало внизу, у кадра — вверху.
        let box = CGRect(x: face.minX * w, y: (1 - face.maxY) * h, width: face.width * w, height: face.height * h)
            .insetBy(dx: -face.width * w * 0.25, dy: -face.height * h * 0.25)
            .intersection(CGRect(x: 0, y: 0, width: w, height: h)).integral
        guard box.width > 8, box.height > 8, let crop = image.cropping(to: box) else { return 0 }
        let side = 128
        var pixels = [UInt8](repeating: 0, count: side * side)
        let drawn: Bool = pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8,
                                          bytesPerRow: side, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(crop, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return 0 }
        var sum = 0.0, squares = 0.0, count = 0.0
        for y in 1..<(side - 1) {
            for x in 1..<(side - 1) {
                let center = Double(pixels[y * side + x]) * 4
                let around = Double(pixels[(y - 1) * side + x]) + Double(pixels[(y + 1) * side + x])
                    + Double(pixels[y * side + x - 1]) + Double(pixels[y * side + x + 1])
                let value = center - around
                sum += value
                squares += value * value
                count += 1
            }
        }
        let mean = sum / count
        return squares / count - mean * mean
    }

    /// Рамка губ на кадре — доли кадра, сверху вниз.
    private static func mouthBox(in frame: CGImage) -> CGRect? {
        let request = VNDetectFaceLandmarksRequest()
        let handler = VNImageRequestHandler(cgImage: frame, options: [:])
        guard (try? handler.perform([request])) != nil,
              let face = request.results?.max(by: { $0.boundingBox.width < $1.boundingBox.width }),
              let lips = face.landmarks?.outerLips else { return nil }
        let size = CGSize(width: frame.width, height: frame.height)
        let points = lips.pointsInImage(imageSize: size).map { CGPoint(x: $0.x / size.width, y: 1 - $0.y / size.height) }
        let xs = points.map(\.x), ys = points.map(\.y)
        guard let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max() else { return nil }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// Кадры образа из видео — для проигрывания.
    /// Кадры живого покоя (подряд, из спокойного куска видео).
    static func idleFrames(of outfit: CustomOutfit) -> [CGImage] {
        guard let count = outfit.idleCount else { return [] }
        let folder = CustomOutfit.folder.appendingPathComponent(outfit.key, isDirectory: true).appendingPathComponent("idle")
        return (0..<count).compactMap { index in
            let url = folder.appendingPathComponent(String(format: "f%03d.png", index))
            guard let image = NSImage(contentsOf: url) else { return nil }
            var rect = NSRect(origin: .zero, size: image.size)
            return image.cgImage(forProposedRect: &rect, context: nil, hints: nil)
        }
    }

    /// Длина спокойного куска, секунды.
    static let idleSeconds = 2.5

    /// Начало самого спокойного куска: лицо видно всё время, рот сомкнут, голова почти не двигается.
    /// nil — такого куска нет (лицо пропадает, человек всё время говорит или ходит).
    static func calmWindow(_ candidates: [Candidate], span: Double) -> Double? {
        guard span > idleSeconds + 0.2 else { return nil }
        var best: (start: Double, score: Double)?
        for first in candidates {
            let window = candidates.filter { $0.time >= first.time && $0.time <= first.time + idleSeconds }
            guard first.time + idleSeconds <= span, Double(window.count) >= idleSeconds * scanFPS * 0.8 else { continue }
            let width = window.map { Double($0.metrics.face.width) }.reduce(0, +) / Double(window.count)
            let xs = window.map { Double($0.metrics.face.midX) }, ys = window.map { Double($0.metrics.face.midY) }
            func spread(_ values: [Double]) -> Double {
                let mean = values.reduce(0, +) / Double(values.count)
                return sqrt(values.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(values.count))
            }
            let motion = (spread(xs) + spread(ys)) / max(0.01, width)
            let mouth = window.map(\.metrics.mouth).reduce(0, +) / Double(window.count)
            // Движение всего кадра (руки, тело) — главное: взмах рукой в «покое» выглядит странно.
            let body = window.dropFirst().map(\.motion).reduce(0, +) / Double(max(1, window.count - 1))
            let peak = window.dropFirst().map(\.motion).max() ?? 0
            let score = motion * 2 + mouth / max(0.01, width) * 3 + body * 40 + peak * 15
            if score < (best?.score ?? .infinity) { best = (first.time, score) }
        }
        return best?.start
    }

    static func frames(of outfit: CustomOutfit) -> [CGImage] {
        guard let count = outfit.frameCount else { return [] }
        let folder = CustomOutfit.folder.appendingPathComponent(outfit.key, isDirectory: true)
        return (0..<count).compactMap { index in
            let url = folder.appendingPathComponent(String(format: "f%03d.png", index))
            guard let image = NSImage(contentsOf: url) else { return nil }
            var rect = NSRect(origin: .zero, size: image.size)
            return image.cgImage(forProposedRect: &rect, context: nil, hints: nil)
        }
    }
}

private final class NoAvatarRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

// MARK: - Окно обработки

/// Небольшое окно с ходом работы: «Вырезаю человека из кадров… 23 из 72».
final class VideoAvatarProgress: NSWindowController {

    private static var current: VideoAvatarProgress?
    private let label = makeLabel("Готовлю кадры…", font: Theme.text(13, .medium))
    private let bar = NSProgressIndicator()
    private let cancellationLock = NSLock()
    private var cancelled = false

    enum Mode: Equatable { case portrait, loop }

    private var didCancel: Bool {
        cancellationLock.lock()
        defer { cancellationLock.unlock() }
        return cancelled
    }

    private static func bringActiveForward() -> Bool {
        guard let current else { return false }
        current.window?.makeKeyAndOrderFront(nil)
        return true
    }

    /// Видео, из которых можно сделать аватар: .mov с iPhone, .mp4, .m4v и прочее,
    /// что читает macOS. Расширения — на случай, если у файла не определился тип.
    static let videoTypes: [UTType] = [.movie, .video, .mpeg4Movie, .quickTimeMovie, .appleProtectedMPEG4Video]
        + ["mov", "qt", "mp4", "m4v", "3gp", "avi", "mkv", "webm"].compactMap { UTType(filenameExtension: $0) }

    static func isVideo(_ url: URL) -> Bool {
        if let type = try? url.resourceValues(forKeys: [.contentTypeKey]).contentType,
           type.conforms(to: .movie) || type.conforms(to: .video) { return true }
        return ["mov", "qt", "mp4", "m4v", "3gp", "avi", "mkv", "webm"].contains(url.pathExtension.lowercased())
    }

    /// Выбрать видео и сделать из него образ.
    static func start(mode: Mode = .portrait) {
        guard !bringActiveForward() else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = videoTypes
        panel.allowsMultipleSelection = false
        panel.message = mode == .loop
            ? "Первые 6 секунд видео будут воспроизводиться по кругу без звука."
            : "Выберите видео с человеком. Нора выделит фигуру и соберёт кадры позы и речи."
        panel.prompt = "Добавить видео"
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        start(with: url, mode: mode)
    }

    /// Сделать образ из уже выбранного видео.
    static func start(with url: URL, removeAfterProcessing: Bool = false, mode: Mode = .portrait) {
        if bringActiveForward() {
            if removeAfterProcessing { try? FileManager.default.removeItem(at: url) }
            return
        }
        let provider = AIProviders.current
        var selectedGemini: AIProvider?
        var geminiKey: String?
        let google = provider.id == "gemini" && provider.baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/")) == "https://generativelanguage.googleapis.com/v1beta/openai"
        let kimi = AvatarVisionProtocol.supportsKimi(model: provider.model, baseURL: provider.baseURL)
        if mode == .portrait, !removeAfterProcessing, (google || kimi),
           let key = AIProviders.key(of: provider), !key.isEmpty {
            let alert = NSAlert()
            alert.messageText = "Улучшить аватар с выбранной моделью?"
            alert.informativeText = "Нора отправит до восьми уменьшенных кадров в \(provider.title) по адресу \(provider.baseURL). Запрос может быть платным. Модель выберет опорный кадр и небольшую поправку освещения. Аватар и его движение создаются на этом Mac из исходного видео; новое видео модель не генерирует. Если модель не ответит, Нора использует локальные настройки."
            alert.addButton(withTitle: "Отправить кадры")
            alert.addButton(withTitle: "Только на Mac")
            if alert.runModal() == .alertFirstButtonReturn {
                selectedGemini = provider
                geminiKey = key
            }
        }
        let controller = VideoAvatarProgress()
        current = controller
        controller.showWindow(nil)
        controller.window?.center()
        let title = String(url.deletingPathExtension().lastPathComponent.prefix(24))
        let selection = PetAccessory.shared.selectedKey
        DispatchQueue.global(qos: .userInitiated).async {
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            let progress: (VideoAvatarMaker.Progress) -> Void = { step in
                DispatchQueue.main.async { if !controller.didCancel { controller.update(step) } }
            }
            let cancellation = { controller.didCancel }
            let result = Result {
                switch mode {
                case .loop:
                    return try VideoAvatarMaker.makeLoop(from: url, title: title, progress: progress, cancelled: cancellation)
                case .portrait:
                    return try VideoAvatarMaker.make(from: url, title: title, progress: progress,
                                                     cancelled: cancellation, gemini: selectedGemini, geminiKey: geminiKey)
                }
            }
            if removeAfterProcessing { try? FileManager.default.removeItem(at: url) }
            DispatchQueue.main.async {
                controller.close()
                current = nil
                switch result {
                case .success(let outfit):
                    if PetAccessory.shared.selectedKey == selection {
                        PetAccessory.select(outfit.key)
                        PetWindowController.reloadOutfit()
                    }
                    if outfit.frameCount == 1 {
                        Monitor.shared.toast("Видео содержит один доступный кадр. Он добавлен как аватар.")
                    } else {
                        let referenceNote = outfit.preferredReferenceIndex == nil ? "" : " · кадр ИИ выбран"
                        Monitor.shared.toast("Аватар из видео готов\(referenceNote)")
                    }
                case .failure(let error):
                    // Объясняем окном, а не плашкой: плашка исчезала, и казалось, что ничего не произошло.
                    guard error.localizedDescription != "Отменено" else { return }
                    let alert = NSAlert()
                    alert.messageText = "Не получилось сделать аватар из видео"
                    alert.informativeText = error.localizedDescription
                    if mode == .portrait {
                        alert.informativeText += "\n\nДля живого портрета выберите видео, где человек виден целиком."
                    }
                    if !removeAfterProcessing && !FileManager.default.isReadableFile(atPath: url.path) {
                        alert.informativeText = "macOS не даёт Норе прочитать это видео. Разрешите доступ: Системные настройки → "
                            + "Конфиденциальность и безопасность → Файлы и папки и попробуйте снова."
                    }
                    alert.addButton(withTitle: "Выбрать другое видео")
                    alert.addButton(withTitle: "Закрыть")
                    if alert.runModal() == .alertFirstButtonReturn { start(mode: mode) }
                }
            }
        }
    }

    init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 380, height: 130),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.title = "Аватар из видео"
        window.isReleasedWhenClosed = false
        super.init(window: window)
        let column = NSStackView.vertical(spacing: 12, alignment: .leading)
        column.edgeInsets = NSEdgeInsets(top: 18, left: 20, bottom: 16, right: 20)
        column.translatesAutoresizingMaskIntoConstraints = false
        window.contentView = column
        column.addArrangedSubview(label)
        bar.isIndeterminate = false
        bar.minValue = 0
        bar.maxValue = 1
        bar.translatesAutoresizingMaskIntoConstraints = false
        column.addArrangedSubview(bar)
        bar.widthAnchor.constraint(equalToConstant: 340).isActive = true
        let row = NSStackView.horizontal(spacing: 8)
        row.addArrangedSubview(makeLabel("Видео обрабатывается на этом Mac", font: Theme.text(11), color: Theme.textMuted))
        row.addArrangedSubview(NSView())
        row.addArrangedSubview(makePillButton("Отмена", height: 26, target: self, action: #selector(cancel)))
        column.addArrangedSubview(row)
        row.widthAnchor.constraint(equalToConstant: 340).isActive = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    func update(_ step: VideoAvatarMaker.Progress) {
        bar.doubleValue = Double(step.done) / Double(max(1, step.total))
        label.stringValue = "\(step.note) \(step.done) из \(step.total)"
    }

    @objc private func cancel() {
        cancellationLock.lock()
        cancelled = true
        cancellationLock.unlock()
        label.stringValue = "Останавливаю…"
    }
}

// MARK: - Живой аватар из кадров видео

/// Насколько открыт рот и глаза на кадре — по точкам лица (Vision).
/// mouth: высота внутреннего контура губ к высоте лица (0 — сомкнуты),
/// eyes: высота глаза к его ширине (мало — моргает).
struct FrameMetrics: Codable {
    var mouth: Double
    var eyes: Double
    /// Где лицо (доли кадра, начало внизу слева, как у Vision) и средняя яркость кадра.
    var face: CGRect = .zero
    var light: Double = 0.5
    /// Наклон головы вбок, радианы: кадр с запрокинутой набок головой в речь не годится.
    var roll: Double = 0

    static func measure(_ image: CGImage) -> FrameMetrics? {
        let request = VNDetectFaceLandmarksRequest()
        guard (try? VNImageRequestHandler(cgImage: image, options: [:]).perform([request])) != nil,
              let face = request.results?.max(by: { $0.boundingBox.width < $1.boundingBox.width }),
              let marks = face.landmarks else { return nil }
        func height(_ region: VNFaceLandmarkRegion2D?) -> (Double, Double)? {
            guard let points = region?.normalizedPoints, points.count > 2 else { return nil }
            let xs = points.map { Double($0.x) }, ys = points.map { Double($0.y) }
            return ((ys.max()! - ys.min()!), (xs.max()! - xs.min()!))
        }
        let lips = height(marks.innerLips) ?? height(marks.outerLips).map { ($0.0 * 0.5, $0.1) } ?? (0, 1)
        let eyeL = height(marks.leftEye), eyeR = height(marks.rightEye)
        let eyes = [eyeL, eyeR].compactMap { $0 }.map { $0.0 / max(0.001, $0.1) }
        return FrameMetrics(mouth: lips.0, eyes: eyes.isEmpty ? 0.3 : eyes.reduce(0, +) / Double(eyes.count),
                            face: face.boundingBox, light: brightness(image), roll: face.roll?.doubleValue ?? 0)
    }

    /// Средняя яркость непрозрачной части кадра (по уменьшенной копии 16×16).
    static func brightness(_ image: CGImage) -> Double {
        let side = 16
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        guard let context = CGContext(data: &pixels, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return 0.5 }
        context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        var sum = 0.0, weight = 0.0
        for i in stride(from: 0, to: pixels.count, by: 4) where pixels[i + 3] > 128 {
            sum += (0.3 * Double(pixels[i]) + 0.59 * Double(pixels[i + 1]) + 0.11 * Double(pixels[i + 2])) / 255
            weight += 1
        }
        return weight > 0 ? sum / weight : 0.5
    }

    /// Метрики кадров папки (f000.png…): из meta.json, а если его нет — считаем и сохраняем.
    static func load(folder: URL, frames: [CGImage]) -> [FrameMetrics?] {
        let file = folder.appendingPathComponent("meta2.json")
        if let data = try? Data(contentsOf: file),
           let stored = try? JSONDecoder().decode([FrameMetrics?].self, from: data), stored.count == frames.count {
            return stored
        }
        let measured = frames.map(measure)
        if let data = try? JSONEncoder().encode(measured) { try? data.write(to: file) }
        return measured
    }
}

/// Кадры, из которых собирается живой аватар: спокойные позы, кадры речи по раскрытию рта
/// и кадр с закрытыми глазами для моргания. Видео целиком не крутится.
struct FrameLibrary {
    var rest: [CGImage]
    var talk: [(image: CGImage, open: Double)]
    var blink: CGImage?
    /// Живой покой: кадры спокойного куска подряд — играют туда-обратно, пока Нора молчит.
    var idle: [CGImage] = []
    /// Для готовых сцен и видеолупов: точная скорость последовательного воспроизведения.
    var sceneFPS: Double? = nil

    var isEmpty: Bool { rest.isEmpty }

    /// Из кадров одного куска видео. Все кадры выравниваются по лицу опорной позы:
    /// лицо стоит на месте, а движение даёт плавное покачивание — речь не прыгает.
    static func make(frames: [CGImage], metrics: [FrameMetrics?], restCount: Int = 6, idle: [CGImage] = [],
                     preferredReferenceIndex: Int? = nil) -> FrameLibrary {
        let known = zip(frames, metrics).compactMap { frame, metric in
            metric.flatMap { $0.face.width > 0 ? (frame, $0) : nil }
        }
        guard !known.isEmpty else { return FrameLibrary(rest: Array(frames.prefix(1)), talk: [], blink: nil) }
        let eyesMedian = known.map(\.1.eyes).sorted()[known.count / 2]
        let openEyes = known.filter { $0.1.eyes > eyesMedian * 0.75 }
        // Опора: спокойный кадр (рот сомкнут, глаза открыты) с самой обычной позой — силуэт, который
        // чаще всего встречается в видео. Раньше брали просто самый сомкнутый рот — и опорой могла стать
        // случайная поза с рукой у головы.
        let pool = openEyes.isEmpty ? known : openEyes
        let calmFirst = pool.sorted { $0.1.mouth - $0.1.face.width * 0.2 < $1.1.mouth - $1.1.face.width * 0.2 }
        let calmCandidates = Array(calmFirst.prefix(max(3, calmFirst.count * 2 / 5)))
        let shapes = known.map { silhouette($0.0) }
        func typicality(_ image: CGImage) -> Double {
            let own = silhouette(image)
            return shapes.reduce(0) { $0 + overlap(own, $1) } / Double(max(1, shapes.count))
        }
        let preferred: (CGImage, FrameMetrics)? = preferredReferenceIndex.flatMap { index in
            guard frames.indices.contains(index), metrics.indices.contains(index), let metric = metrics[index],
                  metric.face.width.isFinite, metric.face.height.isFinite,
                  metric.face.midX.isFinite, metric.face.midY.isFinite,
                  metric.face.width > 0, metric.face.height > 0,
                  metric.mouth.isFinite, metric.mouth >= 0, metric.eyes.isFinite,
                  metric.light.isFinite, metric.light > 0, metric.roll.isFinite,
                  metric.eyes > eyesMedian * 0.75,
                  let calmLimit = calmCandidates.map({ $0.1.mouth }).max(), metric.mouth <= calmLimit else { return nil }
            return (frames[index], metric)
        }
        guard let reference = preferred ?? calmCandidates.max(by: { typicality($0.0) < typicality($1.0) }) else {
            return FrameLibrary(rest: [known[0].0], talk: [], blink: nil)
        }
        let ref = reference.1
        /// Кадр, сдвинутый и масштабированный так, что лицо совпадает с опорным. nil — слишком другой.
        func aligned(_ item: (CGImage, FrameMetrics)) -> CGImage? {
            let (image, metric) = item
            let scale = ref.face.width / metric.face.width
            // Свет подгоняем под опорный кадр (ниже), поэтому отсеиваем только совсем другой свет.
            let lightRatio = metric.light / max(0.01, ref.light)
            guard (0.82...1.22).contains(scale), (0.5...1.9).contains(lightRatio),
                  abs(metric.roll - ref.roll) < 0.3 else { return nil }
            let w = CGFloat(image.width), h = CGFloat(image.height)
            let dx = (ref.face.midX - metric.face.midX * scale) * w
            let dy = (ref.face.midY - metric.face.midY * scale) * h
            guard abs(dx) < w * 0.22, abs(dy) < h * 0.18,
                  let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                          bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: dx, y: dy, width: w * scale, height: h * scale))
            guard let shifted = context.makeImage() else { return nil }
            return abs(lightRatio - 1) < 0.04 ? shifted : FrameLibrary.matchBrightness(shifted, factor: 1 / lightRatio)
        }
        var usable = openEyes.compactMap { item in aligned(item).map { ($0, item.1) } }
        // Силуэт как у опорной позы: руки и плечи на тех же местах. Иначе при смене кадров
        // рука «раздваивается» в растворении и будто обрезана. Если таких мало — берём самые похожие.
        let shape = silhouette(reference.0)
        let similar = usable.map { ($0, overlap(silhouette($0.0), shape)) }.sorted { $0.1 > $1.1 }
        // Только кадры с той же позой. Раньше, если похожих было мало, добирали до десяти любых —
        // и во время речи аватар скакал между позами (рука вверх, рука вниз, смазанная рука).
        let close = similar.filter { $0.1 >= 0.86 }.map(\.0)
        usable = close.count >= 4 ? close : similar.filter { $0.1 >= 0.8 }.map(\.0)
        if ProcessInfo.processInfo.environment["NORA_VIDEO_AVATAR_CHECK"] != nil
            || ProcessInfo.processInfo.environment["NORA_LIBRARY_CHECK"] != nil {
            for item in openEyes where aligned(item) == nil {
                let m = item.1
                print(String(format: "библиотека: отсеян — масштаб %.2f, свет %.2f, сдвиг %.3f/%.3f",
                             ref.face.width / m.face.width, m.light / max(0.01, ref.light),
                             ref.face.midX - m.face.midX, ref.face.midY - m.face.midY))
            }
            print("библиотека: всего \(frames.count), с лицом \(known.count), глаза открыты \(openEyes.count), годны \(usable.count), "
                  + "похожих силуэтов \(similar.filter { $0.1 >= 0.86 }.count), похожесть: "
                  + similar.map { String(format: "%.2f", $0.1) }.joined(separator: " "))
        }
        let calm = usable.sorted { $0.1.mouth < $1.1.mouth }.prefix(max(restCount * 3, 6))
        var rest: [CGImage] = [reference.0]
        let step = max(1, calm.count / restCount)
        for (index, item) in calm.enumerated() where index % step == 0 && rest.count < restCount && index > 0 {
            rest.append(item.0)
        }
        let sortedSpeech = usable.map { (image: $0.0, open: $0.1.mouth) }.sorted { $0.open < $1.open }
        let closed = known.filter { $0.1.eyes < eyesMedian * 0.55 }.min { $0.1.eyes < $1.1.eyes }
        // Живой покой ставим к опорной позе по лицу: внутри куска остаётся настоящее движение тела
        // (дыхание, плечи, руки), а переход к речи не прыгает.
        var living: [CGImage] = []
        if let first = idle.first, let metric = FrameMetrics.measure(first), metric.face.width > 0 {
            // Каждый кадр — по своему лицу: видео с рук «плывёт», и без этого фигура медленно уезжала.
            let each = idle.map { image in FrameMetrics.measure(image).flatMap { $0.face.width > 0 ? aligned((image, $0)) : nil } }
            // Самый длинный непрерывный отрезок выровненных кадров: пропуск посреди куска дал бы рывок.
            var run: [CGImage] = [], current: [CGImage] = []
            for frame in each {
                if let frame { current.append(frame) } else { current = [] }
                if current.count > run.count { run = current }
            }
            living = run
            let debug = ProcessInfo.processInfo.environment["NORA_VIDEO_AVATAR_CHECK"] != nil
            if debug { print("покой: выровнено \(each.compactMap { $0 }.count) из \(idle.count), подряд \(run.count)") }
            // Кусок обрезаем там, где поза ушла от начальной (взмах рукой, шаг): дальше — уже не покой.
            if let start = living.first {
                let shape = silhouette(start)
                if debug { print("покой: похожесть " + living.map { String(format: "%.2f", overlap(silhouette($0), shape)) }.joined(separator: " ")) }
                if let drift = living.firstIndex(where: { overlap(silhouette($0), shape) < 0.85 }) {
                    living = Array(living.prefix(drift))
                }
                if living.count < 12 { living = [] }
                else { living += living.dropFirst().dropLast().reversed() }
            }
        }
        // Preserve both extremes while dropping nearly identical speech poses.
        var talk = Array(sortedSpeech.prefix(1))
        for frame in sortedSpeech.dropFirst() where frame.open - (talk.last?.open ?? 0) >= 0.012 {
            talk.append(frame)
        }
        if let last = sortedSpeech.last, talk.last?.open != last.open { talk.append(last) }
        return FrameLibrary(rest: rest, talk: talk, blink: closed.flatMap(aligned), idle: living)
    }

    /// Силуэт кадра — непрозрачная часть на сетке 24×40.
    static func silhouette(_ image: CGImage) -> [Bool] {
        let w = 24, h = 40
        var alpha = [UInt8](repeating: 0, count: w * h)
        alpha.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue)
            else { return }
            context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        return alpha.map { $0 > 128 }
    }

    /// Насколько совпадают силуэты: пересечение к объединению, 1 — одинаковые.
    static func overlap(_ a: [Bool], _ b: [Bool]) -> Double {
        var both = 0, either = 0
        for (x, y) in zip(a, b) {
            if x && y { both += 1 }
            if x || y { either += 1 }
        }
        return either == 0 ? 0 : Double(both) / Double(either)
    }

    /// Яркость кадра под опорный: цвета умножаются на factor (прозрачность не трогаем).
    /// Кадры из мест с другим светом тогда не мигают при смене.
    private static let colorContext = CIContext(options: [.cacheIntermediates: false])

    static func matchBrightness(_ image: CGImage, factor: Double) -> CGImage {
        let k = CGFloat(max(0.5, min(2, factor)))
        let source = CIImage(cgImage: image).unpremultiplyingAlpha()
        let scaled = source.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: k, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: k, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: k, w: 0),
        ]).premultiplyingAlpha()
        return colorContext.createCGImage(scaled, from: source.extent) ?? image
    }

    /// Несколько кусков вместе: покой — из всех, речь — из кусков с речью (или из всех).
    static func merge(rest: [FrameLibrary], talk: [FrameLibrary]) -> FrameLibrary {
        let talking = (talk.isEmpty ? rest : talk).flatMap(\.talk).sorted { $0.open < $1.open }
        return FrameLibrary(rest: rest.flatMap(\.rest) + (rest.isEmpty ? talk.flatMap(\.rest) : []),
                            talk: talking, blink: (rest + talk).compactMap(\.blink).first)
    }
}
