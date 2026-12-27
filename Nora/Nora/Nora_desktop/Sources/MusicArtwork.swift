import AppKit
import ImageIO

/// Все плитки одного альбома разделяют чтение, сетевой запрос и декодирование.
/// На главном потоке остаются учёт подписчиков и установка готового изображения.
@MainActor
final class MusicArtwork {
    static let shared = MusicArtwork()
    typealias Completion = (CGImage?) -> Void

    private let images = NSCache<NSString, CGImage>()
    private let worker = OperationQueue()
    private var waiting: [String: [Completion]] = [:]
    private let folder: URL
    private let session: URLSession
    private var network: [(String, URL, URL)] = []
    private var active = 0

    init(folder: URL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Caches/Nora/yandex-covers", isDirectory: true),
         session: URLSession = .shared) {
        self.folder = folder
        self.session = session
        images.countLimit = 160
        images.totalCostLimit = 32 * 1024 * 1024
        worker.name = "ru.nora.music.artwork"
        worker.qualityOfService = .utility
        worker.maxConcurrentOperationCount = 2
    }

    func local(_ name: String, directory: URL, completion: @escaping Completion) {
        guard !name.isEmpty, name != ".", name != "..", name == (name as NSString).lastPathComponent else {
            completion(nil)
            return
        }
        let url = directory.appendingPathComponent(name)
        request(key: url.absoluteString, file: url, remote: nil, completion: completion)
    }

    func remote(_ link: String, completion: @escaping Completion) {
        guard let url = URL(string: link), ["https", "http"].contains(url.scheme?.lowercased() ?? ""),
              url.host != nil else { completion(nil); return }
        // Сохраняем имена существующего дискового кэша Яндекс Музыки.
        var hash: UInt64 = 1469598103934665603
        for byte in link.utf8 { hash = (hash ^ UInt64(byte)) &* 1099511628211 }
        let file = folder.appendingPathComponent(String(hash, radix: 16) + ".jpg")
        request(key: link, file: file, remote: url, completion: completion)
    }

    private func request(key: String, file: URL, remote: URL?, completion: @escaping Completion) {
        if let hit = images.object(forKey: key as NSString) { completion(hit); return }
        if waiting[key] != nil { waiting[key]?.append(completion); return }
        waiting[key] = [completion]
        worker.addOperation { [weak self] in
            let image = CGImageSourceCreateWithURL(file as CFURL, nil).flatMap {
                Self.thumbnail($0, limit: remote == nil ? 256 : 1024)
            }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if image == nil, let remote {
                    self.network.append((key, file, remote))
                    self.startDownloads()
                } else {
                    self.finish(key, image: image)
                }
            }
        }
    }

    nonisolated private static func thumbnail(_ source: CGImageSource, limit: Int) -> CGImage? {
        CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: limit
        ] as CFDictionary)
    }

    private func startDownloads() {
        while active < 4, !network.isEmpty {
            let (key, file, url) = network.removeFirst()
            active += 1
            let queue = worker
            session.dataTask(with: url) { [weak self] data, response, error in
                queue.addOperation { [weak self] in
                    let image: CGImage?
                    if error == nil, let response = response as? HTTPURLResponse,
                       (200..<300).contains(response.statusCode), let data,
                       let source = CGImageSourceCreateWithData(data as CFData, nil),
                       let decoded = Self.thumbnail(source, limit: 1024) {
                        image = decoded
                        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                        try? data.write(to: file, options: .atomic)
                    } else { image = nil }
                    DispatchQueue.main.async { [weak self] in
                        guard let self else { return }
                        self.active -= 1
                        self.finish(key, image: image)
                        self.startDownloads()
                    }
                }
            }.resume()
        }
    }

    private func finish(_ key: String, image: CGImage?) {
        if let image { images.setObject(image, forKey: key as NSString, cost: image.bytesPerRow * image.height) }
        let callbacks = waiting.removeValue(forKey: key) ?? []
        for callback in callbacks { callback(image) }
    }
}
