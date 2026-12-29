import AppKit
import AVFoundation
import Speech

/// Распознавание речи на новом движке Apple (SpeechAnalyzer, macOS 26+).
///
/// Старый `SFSpeechRecognizer` на таких системах часто возвращает пустой
/// результат или обрывается ошибкой: Нора отвечала «не расслышала», хотя
/// микрофон и разрешения в порядке. Здесь тот же звук идёт в `SpeechAnalyzer`
/// с русским `SpeechTranscriber` — он работает на устройстве и не зависит
/// от серверного распознавания.
@available(macOS 26, *)
final class ModernSpeechListener {

    private let transcriber: SpeechTranscriber
    private var analyzer: SpeechAnalyzer?
    private let engine = AVAudioEngine()
    private let whisperRecorder: WhisperSpeech.Recorder?

    private var streamContinuation: AsyncStream<AnalyzerInput>.Continuation?
    private var resultsTask: Task<Void, Never>?
    private var converter: AVAudioConverter?
    private var tapInstalled = false
    private(set) var isRunning = false

    var onText: ((String) -> Void)?
    var onLevel: ((SpeechInput.Sample) -> Void)?
    var onError: ((String) -> Void)?

    private var levelCounter = 0
    private var pendingVoice = false
    /// Уже подтверждённые куски фразы. Промежуточный результат их не затирает.
    private var committed = ""
    /// Текущая догадка движка — заменяется, пока кусок не станет окончательным.
    private var volatileText = ""
    private var latestText = ""

    init?(locale: Locale = SpeechLanguageStore.shared.appleLocale, recorder: WhisperSpeech.Recorder? = nil) {
        guard SpeechTranscriber.isAvailable else { return nil }
        whisperRecorder = recorder
        transcriber = SpeechTranscriber(locale: locale,
                                        transcriptionOptions: [],
                                        reportingOptions: [.volatileResults, .fastResults],
                                        attributeOptions: [])
    }

    private static func analyzerOptions() -> SpeechAnalyzer.Options {
        // ignoresResourceLimits есть только в SDK macOS 27 (Xcode 27+). Чтобы
        // проект собирался и на пуше-раннере со старым SDK (Xcode 26.6),
        // ветку компилируем только с новым инструментарием.
        #if swift(>=6.4)
        if #available(macOS 27, *) {
            return SpeechAnalyzer.Options(priority: .userInitiated,
                                          modelRetention: .processLifetime,
                                          ignoresResourceLimits: true)
        }
        #endif
        return SpeechAnalyzer.Options(priority: .userInitiated, modelRetention: .processLifetime)
    }

    /// Готовит движок: при первом запуске скачивает языковую модель.
    /// Может занять время — вызывающий показывает статус.
    func prepare() async throws {
        let locale = SpeechLanguageStore.shared.appleLocale
        guard await SpeechTranscriber.supportedLocale(equivalentTo: locale) != nil else {
            throw speechError("движок не поддерживает выбранный язык (\(locale.identifier))")
        }
        // Модель уже установлена? Тогда запроса не будет.
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await request.downloadAndInstall()
        }
    }

    /// Запускает микрофон и распознавание. Возвращает управление после
    /// подготовки движка и старта потока.
    func start() async throws {
        let targetFormat = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber])

        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream()
        streamContinuation = continuation

        resultsTask = Task { [weak self] in
            guard let self else { return }
            do {
                for try await result in self.transcriber.results {
                    let text = String(result.text.characters)
                    let final = result.isFinal
                    await MainActor.run { self.accept(text, isFinal: final) }
                }
            } catch {
                await MainActor.run {
                    self.onError?("распознавание прервалось: " + error.localizedDescription)
                }
            }
        }

        let context = AnalysisContext()
        context.contextualStrings = [.general: SpeechLexicon.phrases]
        let analyzer = SpeechAnalyzer(inputSequence: stream, modules: [transcriber],
                                      options: Self.analyzerOptions(), analysisContext: context)
        self.analyzer = analyzer

        let input = engine.inputNode
        let inputFormat = input.outputFormat(forBus: 0)
        guard inputFormat.channelCount > 0, inputFormat.sampleRate > 0 else {
            throw speechError("микрофон не найден")
        }
        let feedFormat = targetFormat ?? inputFormat
        if feedFormat.sampleRate != inputFormat.sampleRate
            || feedFormat.channelCount != inputFormat.channelCount {
            converter = AVAudioConverter(from: inputFormat, to: feedFormat)
        }

        let speechInput = SpeechInput(sampleRate: inputFormat.sampleRate)
        input.installTap(onBus: 0, bufferSize: 4096, format: inputFormat) { [weak self] buffer, _ in
            self?.feed(buffer, format: feedFormat, speechInput: speechInput)
        }
        tapInstalled = true
        engine.prepare()
        do {
            try engine.start()
        } catch {
            stop()
            throw speechError("микрофон не запустился: " + error.localizedDescription)
        }
        isRunning = true
    }

    /// Останавливает микрофон. Финальный текст забирает `finish()`.
    func stop() {
        stopInput()
        streamContinuation?.finish()
        streamContinuation = nil
        let analyzer = self.analyzer
        Task { try? await analyzer?.finalizeAndFinishThroughEndOfInput() }
    }

    /// Выключает микрофон и ждёт окончательный текст. Без этого ожидания
    /// Нора отвечала по первому обрывку и «не слышала» с первого раза.
    func finish() async -> String {
        stopInput()
        streamContinuation?.finish()
        streamContinuation = nil
        let analyzer = self.analyzer
        let results = resultsTask
        let work = Task {
            try? await analyzer?.finalizeAndFinishThroughEndOfInput()
            await results?.value
        }
        if !(await waitForSpeechFinish(work, timeoutNanoseconds: 1_800_000_000)) {
            work.cancel()
            results?.cancel()
        }
        return await MainActor.run { self.latestText }
    }

    private func stopInput() {
        if tapInstalled {
            engine.inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }
        engine.stop()
        isRunning = false
    }

    /// Склеивает фразу: окончательные куски копятся, промежуточный заменяет только хвост.
    private func accept(_ raw: String, isFinal: Bool) {
        let piece = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if isFinal {
            committed = SpeechLexicon.join(committed, piece)
            volatileText = ""
        } else {
            volatileText = piece
        }
        latestText = SpeechLexicon.join(committed, volatileText)
        onText?(latestText)
    }

    // MARK: - Звук

    private func feed(_ buffer: AVAudioPCMBuffer, format: AVAudioFormat, speechInput: SpeechInput) {
        let sample = speechInput.process(buffer)
        if let sample {
            pendingVoice = pendingVoice || sample.hasVoice
            levelCounter += 1
            if levelCounter % 3 == 0 {
                let measured = SpeechInput.Sample(level: sample.level, hasVoice: pendingVoice)
                pendingVoice = false
                DispatchQueue.main.async { [weak self] in self?.onLevel?(measured) }
            }
        }
        whisperRecorder?.append(buffer, voiceDetected: sample?.hasVoice)
        guard let continuation = streamContinuation else { return }
        guard let converter else {
            continuation.yield(AnalyzerInput(buffer: buffer))
            return
        }
        let ratio = format.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 64
        guard let converted = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return }
        var provided = false
        var conversionError: NSError?
        converter.convert(to: converted, error: &conversionError) { _, status in
            if provided {
                status.pointee = .noDataNow
                return nil
            }
            provided = true
            status.pointee = .haveData
            return buffer
        }
        guard conversionError == nil, converted.frameLength > 0 else { return }
        continuation.yield(AnalyzerInput(buffer: converted))
    }

    private func speechError(_ text: String) -> NSError {
        NSError(domain: "Nora.Speech", code: 1,
                userInfo: [NSLocalizedDescriptionKey: text])
    }
}

// MARK: - Проверка движка без микрофона

@available(macOS 26, *)
private actor SpeechTextBox {
    private(set) var parts: [String] = []
    func append(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { parts.append(trimmed) }
    }
    var text: String { parts.joined(separator: " | ") }
}

/// Служебная проверка: распознать готовый звуковой файл тем же движком,
/// что и микрофон. Так видно, где обрыв — в движке/модели или в записи с микрофона.
@available(macOS 26, *)
func transcribeAudioFile(_ url: URL) async throws -> String {
    func fail(_ text: String) -> NSError {
        NSError(domain: "Nora.Speech", code: 3, userInfo: [NSLocalizedDescriptionKey: text])
    }
    guard SpeechTranscriber.isAvailable else { throw fail("SpeechTranscriber недоступен") }

    let locale = Locale(identifier: "ru-RU")
    guard await SpeechTranscriber.supportedLocale(equivalentTo: locale) != nil else {
        throw fail("движок не поддерживает русский (ru-RU)")
    }

    let transcriber = SpeechTranscriber(locale: locale,
                                        transcriptionOptions: [],
                                        reportingOptions: [.volatileResults, .fastResults],
                                        attributeOptions: [])
    if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
        try await request.downloadAndInstall()
    }

    let analyzer = SpeechAnalyzer(modules: [transcriber])
    let box = SpeechTextBox()
    let collector = Task {
        for try await result in transcriber.results {
            await box.append(String(result.text.characters))
        }
    }

    let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream()
    let starter = Task { try await analyzer.start(inputSequence: stream) }

    let file = try AVAudioFile(forReading: url)
    let source = file.processingFormat
    let target = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber])
    let converter = target.flatMap { AVAudioConverter(from: source, to: $0) }

    while true {
        guard let buffer = AVAudioPCMBuffer(pcmFormat: source, frameCapacity: 4096) else { break }
        try file.read(into: buffer, frameCount: 4096)
        if buffer.frameLength == 0 { break }

        guard let target, let converter else {
            continuation.yield(AnalyzerInput(buffer: buffer))
            continue
        }
        let capacity = AVAudioFrameCount(
            Double(buffer.frameLength) * target.sampleRate / source.sampleRate) + 64
        guard let converted = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { break }
        var provided = false
        var error: NSError?
        converter.convert(to: converted, error: &error) { _, status in
            if provided { status.pointee = .noDataNow; return nil }
            provided = true
            status.pointee = .haveData
            return buffer
        }
        if error == nil, converted.frameLength > 0 {
            continuation.yield(AnalyzerInput(buffer: converted))
        }
    }

    continuation.finish()
    try await starter.value
    try await analyzer.finalizeAndFinishThroughEndOfInput()
    _ = try? await collector.value
    return await box.text
}

// MARK: - Старый движок по файлу

/// Служебно (T10 — изолированный fallback для старых macOS 12–14): распознать файл старым `SFSpeechRecognizer`.
/// `onDevice` — считать на устройстве (нужна включённая диктовка)
/// или через сервер Apple (при условии согласия `VoicePrivacyPolicy`).
@available(macOS, introduced: 12.0, deprecated: 26.0, message: "Legacy SFSpeechRecognizer fallback; prefer SpeechAnalyzer on macOS 26+ or local Whisper.")
func legacyTranscribeFile(_ url: URL, onDevice: Bool, timeout: TimeInterval = 25) async -> String {
    await Task { @MainActor in
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "ru-RU")) else {
            return "нет распознавателя ru-RU"
        }
        let request = SFSpeechURLRecognitionRequest(url: url)
        request.shouldReportPartialResults = false
        request.requiresOnDeviceRecognition = onDevice
        return await withCheckedContinuation { (continuation: CheckedContinuation<String, Never>) in
            let completion = LegacySpeechCompletion(continuation)
            let task = recognizer.recognitionTask(with: request) { result, error in
                let text: String
                if let result, result.isFinal {
                    text = result.bestTranscription.formattedString
                } else if let error {
                    text = "ошибка: " + error.localizedDescription
                } else {
                    return
                }
                Task { @MainActor in completion.finish(text) }
            }
            completion.arm(timeout: timeout) { task.cancel() }
        }
    }.value
}

// MARK: - Проверка живого микрофона

/// Служебно: послушать микрофон старым движком (как в приложении) и напечатать,
/// доходит ли звук и появляется ли текст. Проверяет и системный вход,
/// и встроенный микрофон — видно, какой из них действительно слышит.
func micCaptureCheck(seconds: Double = 10) -> String {
    var report: [String] = []
    report.append("вход по умолчанию: " + (AudioInput.name(of: AudioInput.defaultDevice) ?? "нет"))
    if let builtIn = AudioInput.builtInDevice {
        report.append("встроенный: " + (AudioInput.name(of: builtIn) ?? "есть"))
    } else {
        report.append("встроенный: не найден")
    }
    report.append("")
    report.append(passReport(title: "системный вход", device: nil, seconds: seconds))
    if let builtIn = AudioInput.builtInDevice, builtIn != AudioInput.defaultDevice {
        report.append("")
        report.append(passReport(title: "встроенный микрофон", device: builtIn, seconds: seconds))
    }
    return report.joined(separator: "\n")
}

private func passReport(title: String, device: AudioDeviceID?, seconds: Double) -> String {
    var report: [String] = ["— \(title) —"]
    guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "ru-RU")) else {
        return report.joined(separator: "\n") + "\nнет распознавателя ru-RU"
    }
    let engine = AVAudioEngine()
    if let device { _ = AudioInput.use(device, in: engine) }

    let request = SFSpeechAudioBufferRecognitionRequest()
    request.shouldReportPartialResults = true
    request.requiresOnDeviceRecognition = false
    request.taskHint = .dictation

    let input = engine.inputNode
    let format = input.outputFormat(forBus: 0)
    report.append("формат: \(Int(format.sampleRate)) Гц, каналов \(format.channelCount)")
    guard format.channelCount > 0, format.sampleRate > 0 else {
        return report.joined(separator: "\n") + "\nмикрофон не найден"
    }

    let state = LevelState()
    input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
        request.append(buffer)
        state.frames += 1
        var rms: Float = 0
        if let channel = buffer.floatChannelData?[0] {
            let count = Int(buffer.frameLength)
            for index in 0..<count { rms += channel[index] * channel[index] }
            rms = count > 0 ? sqrt(rms / Float(count)) : 0
        }
        state.maxRMS = max(state.maxRMS, Double(rms))
    }
    engine.prepare()
    do {
        try engine.start()
    } catch {
        return report.joined(separator: "\n") + "\nмикрофон не запустился: \(error.localizedDescription)"
    }

    let say = Process()
    say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
    say.arguments = ["-v", "Milena", "Нора, который час?"]
    try? say.run()

    let task = recognizer.recognitionTask(with: request) { result, error in
        if let result {
            state.partial = result.bestTranscription.formattedString
            if result.isFinal { state.final = state.partial }
        }
        if let error { state.error = error.localizedDescription }
    }

    let until = Date().addingTimeInterval(seconds)
    while Date() < until { RunLoop.current.run(until: Date().addingTimeInterval(0.1)) }

    task.cancel()
    request.endAudio()
    engine.stop()
    input.removeTap(onBus: 0)

    report.append("кадров: \(state.frames)")
    report.append(String(format: "пиковый уровень: %.4f", state.maxRMS))
    report.append("текст: " + (state.partial.isEmpty ? "(нет)" : state.partial))
    report.append("ошибка: " + (state.error ?? "(нет)"))
    return report.joined(separator: "\n")
}


/// Накопитель для служебных проверок микрофона: уровень и текст.
final class LevelState {
    var frames = 0
    var maxRMS: Double = 0
    var partial = ""
    var final = ""
    var error: String?
}
