import AppKit
import AVFoundation
import CryptoKit

/// Локальная запись микрофона и финальная расшифровка whisper.cpp.
enum WhisperSpeech {
    static let modelName = "ggml-large-v3-turbo.bin"
    static let modelSHA1 = "4af2b29d7ec73d781377bfd1758ca957a807e941"
    static var modelURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Nora/SpeechModels", isDirectory: true)
            .appendingPathComponent(modelName)
    }
    static var isReady: Bool {
        guard FileManager.default.fileExists(atPath: modelURL.path),
              let size = try? modelURL.resourceValues(forKeys: [.fileSizeKey]).fileSize else { return false }
        return size > 1_000_000_000
    }
    static var executableURL: URL? {
        Bundle.main.url(forResource: "whisper-cli", withExtension: nil)
            ?? Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/whisper-cli")
    }
    static var isDownloading: Bool { ModelInstaller.shared.isDownloading }
    static var downloadProgress: Double { ModelInstaller.shared.progress }

    static func downloadModel(progress: @escaping (Double) -> Void,
                              completion: @escaping (Result<Void, Error>) -> Void) {
        ModelInstaller.shared.start(progress: progress, completion: completion)
    }

    static func cancelDownload() {
        ModelInstaller.shared.cancel()
    }

    private final class ModelInstaller: NSObject, URLSessionDownloadDelegate {
        static let shared = ModelInstaller()
        private var session: URLSession?
        private var task: URLSessionDownloadTask?
        private var completion: ((Result<Void, Error>) -> Void)?
        private var progressHandler: ((Double) -> Void)?
        private(set) var progress = 0.0
        var isDownloading: Bool { task != nil }

        func start(progress: @escaping (Double) -> Void,
                   completion: @escaping (Result<Void, Error>) -> Void) {
            guard task == nil else { return }
            do {
                try FileManager.default.createDirectory(at: modelURL.deletingLastPathComponent(),
                                                       withIntermediateDirectories: true)
                self.progressHandler = progress
                self.completion = completion
                self.progress = 0
                let configuration = URLSessionConfiguration.default
                configuration.timeoutIntervalForResource = 60 * 60 * 4
                session = URLSession(configuration: configuration, delegate: self,
                                     delegateQueue: OperationQueue.main)
                let url = URL(string: "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/\(modelName)")!
                task = session?.downloadTask(with: url)
                task?.resume()
            } catch { completion(.failure(error)) }
        }

        func cancel() {
            task?.cancel()
            task = nil
            session?.invalidateAndCancel()
            session = nil
            progress = 0
        }

        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                        didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                        totalBytesExpectedToWrite: Int64) {
            guard totalBytesExpectedToWrite > 0 else { return }
            progress = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
            progressHandler?(progress)
        }

        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                        didFinishDownloadingTo location: URL) {
            let staging = modelURL.appendingPathExtension("download")
            do {
                try? FileManager.default.removeItem(at: staging)
                try FileManager.default.moveItem(at: location, to: staging)
            } catch { finish(.failure(error)); return }

            DispatchQueue.global(qos: .utility).async {
                let result: Result<Void, Error>
                do {
                    let size = try staging.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                    guard size > 1_000_000_000 else {
                        throw NSError(domain: "Nora.Whisper", code: 1,
                                      userInfo: [NSLocalizedDescriptionKey: "Скачан неполный файл модели"])
                    }
                    let data = try Data(contentsOf: staging, options: .mappedIfSafe)
                    let hash = Insecure.SHA1.hash(data: data).map { String(format: "%02x", $0) }.joined()
                    guard hash == WhisperSpeech.modelSHA1 else {
                        throw NSError(domain: "Nora.Whisper", code: 2,
                                      userInfo: [NSLocalizedDescriptionKey: "Контрольная сумма модели не совпала"])
                    }
                    try? FileManager.default.removeItem(at: WhisperSpeech.modelURL)
                    try FileManager.default.moveItem(at: staging, to: WhisperSpeech.modelURL)
                    result = .success(())
                } catch {
                    try? FileManager.default.removeItem(at: staging)
                    result = .failure(error)
                }
                DispatchQueue.main.async { self.finish(result) }
            }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            if let error { finish(.failure(error)) }
        }

        private func finish(_ result: Result<Void, Error>) {
            let handler = completion
            completion = nil
            progressHandler = nil
            task = nil
            if case .success = result { progress = 1 } else { progress = 0 }
            session?.invalidateAndCancel()
            session = nil
            handler?(result)
        }
    }

    /// Запускает только локальный Whisper. false означает, что сейчас надо взять локальный fallback.
    @discardableResult
    static func transcribe(file: URL, prompt: String? = nil, completion: @escaping (String?) -> Void) -> Bool {
        guard isReady, let cli = executableURL else { return false }
        DispatchQueue.global(qos: .userInitiated).async {
            completion(transcribe(file: file, using: cli, model: modelURL, prompt: prompt))
        }
        return true
    }

    static func transcribe(file: URL, using cli: URL, model: URL, prompt: String? = nil) -> String? {
        // Если запуск на Metal завершился аварийно, повторяем на CPU.
        for backendOptions in [[], ["--no-gpu"]] {
            let output = FileManager.default.temporaryDirectory
                .appendingPathComponent("nora-whisper-\(UUID().uuidString)")
            let transcript = output.appendingPathExtension("txt")
            defer { try? FileManager.default.removeItem(at: transcript) }

            let process = Process()
            process.executableURL = cli
            let languageArg = SpeechLanguageStore.shared.mode.whisperLanguageArgument
            var arguments = ["--model", model.path, "--file", file.path, "--language", languageArg,
                             "--threads", "4", "--no-prints", "--no-timestamps", "--output-txt",
                             "--output-file", output.path]
            if let prompt, !prompt.isEmpty { arguments += ["--prompt", prompt] }
            process.arguments = arguments + backendOptions
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            do { try process.run() } catch { return nil }
            process.waitUntilExit()
            guard process.terminationReason == .exit, process.terminationStatus == 0 else { continue }

            let text = (try? String(contentsOf: transcript, encoding: .utf8))?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return text?.isEmpty == false ? text : nil
        }
        return nil
    }

    final class Recorder {
        private let lock = NSLock()
        private var file: AVAudioFile?
        private var sourceURL: URL?
        private var sealed = false
        private var measuredAudio = false
        private var detectedVoice = false

        func append(_ buffer: AVAudioPCMBuffer, voiceDetected: Bool?) {
            lock.lock(); defer { lock.unlock() }
            guard !sealed else { return }
            if let voiceDetected {
                measuredAudio = true
                detectedVoice = detectedVoice || voiceDetected
            }
            do {
                if file == nil {
                    let url = FileManager.default.temporaryDirectory
                        .appendingPathComponent("nora-speech-\(UUID().uuidString).caf")
                    sourceURL = url
                    file = try AVAudioFile(forWriting: url, settings: buffer.format.settings)
                }
                try file?.write(from: buffer)
            } catch { NSLog("Nora speech capture: %@", error.localizedDescription) }
        }

        private func takeSource() -> (url: URL?, hasOnlyNoise: Bool) {
            lock.lock()
            defer { lock.unlock() }
            sealed = true
            file = nil
            let source = sourceURL
            sourceURL = nil
            return (source, measuredAudio && !detectedVoice)
        }

        func discard() {
            if let source = takeSource().url { try? FileManager.default.removeItem(at: source) }
        }

        func finish(prompt: String? = nil, requireVoice: Bool = false, completion: @escaping (String?) -> Void) {
            let recording = takeSource()
            guard let source = recording.url else { completion(nil); return }
            guard !(requireVoice && recording.hasOnlyNoise),
                  NoraSTT.isConfigured || WhisperSpeech.isReady else {
                try? FileManager.default.removeItem(at: source)
                completion(nil)
                return
            }
            let wav = source.deletingPathExtension().appendingPathExtension("wav")
            let convert = Process()
            convert.executableURL = URL(fileURLWithPath: "/usr/bin/afconvert")
            convert.arguments = ["-f", "WAVE", "-d", "LEI16@16000", "-c", "1", source.path, wav.path]
            do { try convert.run() } catch {
                try? FileManager.default.removeItem(at: source); completion(nil); return
            }
            DispatchQueue.global(qos: .userInitiated).async {
                convert.waitUntilExit()
                try? FileManager.default.removeItem(at: source)
                guard convert.terminationStatus == 0 else { completion(nil); return }
                self.recognize(wav: wav, prompt: prompt, completion: completion)
            }
        }

        /// Сначала GigaAM (если настроен), потом Whisper, иначе остаётся текст Apple.
        private func recognize(wav: URL, prompt: String?, completion: @escaping (String?) -> Void) {
            guard NoraSTT.isConfigured else {
                whisper(wav: wav, prompt: prompt, completion: completion)
                return
            }
            var finished = false
            let done: (String?) -> Void = { text in
                guard !finished else { return }
                finished = true
                let cleaned = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if cleaned.isEmpty {
                    self.whisper(wav: wav, prompt: prompt, completion: completion)
                } else {
                    try? FileManager.default.removeItem(at: wav)
                    completion(cleaned)
                }
            }
            /* Движок может думать долго: Нора не должна молчать. Не успел —
               пробуем Whisper, а если и его нет, остаётся текст Apple. */
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) { done(nil) }
            NoraSTT.transcribe(file: wav) { result in
                switch result {
                case .success(let answer): done(answer.text)
                case .failure: done(nil)
                }
            }
        }

        private func whisper(wav: URL, prompt: String?, completion: @escaping (String?) -> Void) {
            guard WhisperSpeech.isReady else {
                try? FileManager.default.removeItem(at: wav)
                completion(nil)
                return
            }
            if WhisperSpeech.transcribe(file: wav, prompt: prompt, completion: { text in
                try? FileManager.default.removeItem(at: wav)
                completion(text)
            }) == false {
                try? FileManager.default.removeItem(at: wav)
                completion(nil)
            }
        }
    }
}
