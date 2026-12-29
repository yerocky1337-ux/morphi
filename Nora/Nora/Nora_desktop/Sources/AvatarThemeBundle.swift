import Foundation
import ImageIO

struct AvatarThemeBundle: Equatable {
    struct Manifest: Codable, Equatable {
        let version: Int
        let name: String
        let author: String
    }

    struct Avatar: Codable, Equatable {
        let name: String
        let portrait: String
        let assets: [String: Data]
    }

    enum Failure: Error { case invalid, tooLarge }
    private struct Document: Codable {
        let manifest: Manifest
        let avatar: Avatar
        let phrases: [String]
        let tokens: [String: String]
    }

    let manifest: Manifest
    let avatar: Avatar
    let phrases: [String]
    let tokens: [String: String]
    static let maxBytes = 8 * 1024 * 1024

    private func validate() throws {
        func text(_ s: String, limit: Int) -> Bool {
            !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && s.utf8.count <= limit
                && s.rangeOfCharacter(from: .controlCharacters) == nil
        }
        guard manifest.version == 1, text(manifest.name, limit: 128),
              text(manifest.author, limit: 128), text(avatar.name, limit: 128),
              (1...16).contains(avatar.assets.count), avatar.assets[avatar.portrait] != nil,
              (1...128).contains(phrases.count), phrases.allSatisfy({ text($0, limit: 512) }),
              !tokens.isEmpty, Set(tokens.keys).isSubset(of: ["background", "foreground", "accent"]),
              tokens.values.allSatisfy({ color in
                  color.hasPrefix("#") && [7, 9].contains(color.utf8.count)
                      && color.dropFirst().allSatisfy { $0.isASCII && $0.isHexDigit }
              }) else { throw Failure.invalid }

        var bytes = 0
        var pixels = 0
        for (path, data) in avatar.assets {
            let parts = path.split(separator: "/", omittingEmptySubsequences: false)
            guard path.utf8.count <= 160, path.hasSuffix(".png"), !path.contains(".."),
                  parts.allSatisfy({ !$0.isEmpty && !$0.hasPrefix(".") }),
                  path.utf8.allSatisfy({ (97...122).contains($0) || (48...57).contains($0)
                      || [45, 46, 47, 95].contains($0) }) else { throw Failure.invalid }
            guard data.count <= 2 * 1024 * 1024 else { throw Failure.tooLarge }
            bytes += data.count
            guard bytes <= 5 * 1024 * 1024 else { throw Failure.tooLarge }
            guard data.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]),
                  let source = CGImageSourceCreateWithData(data as CFData, nil),
                  CGImageSourceGetCount(source) == 1,
                  CGImageSourceGetStatus(source) == .statusComplete,
                  let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
                  let width = info[kCGImagePropertyPixelWidth as String] as? Int,
                  let height = info[kCGImagePropertyPixelHeight as String] as? Int,
                  (1...2048).contains(width), (1...2048).contains(height)
            else { throw Failure.invalid }
            pixels += width * height
            guard pixels <= 8_388_608 else { throw Failure.tooLarge }
            guard CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) != nil
            else { throw Failure.invalid }
        }
    }

    func exportData() throws -> Data {
        try validate()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(Document(manifest: manifest, avatar: avatar, phrases: phrases, tokens: tokens))
        guard data.count <= Self.maxBytes else { throw Failure.tooLarge }
        return data
    }

    static func importData(_ data: Data) throws -> Self {
        guard data.count <= maxBytes else { throw Failure.tooLarge }
        let doc = try JSONDecoder().decode(Document.self, from: data)
        let result = Self(manifest: doc.manifest, avatar: doc.avatar, phrases: doc.phrases, tokens: doc.tokens)
        // v1 requires canonical JSON. This also rejects unknown and duplicate fields at any depth.
        guard try result.exportData() == data else { throw Failure.invalid }
        return result
    }

    func write(to url: URL) throws {
        guard url.isFileURL, url.pathExtension == "norabundle" else { throw Failure.invalid }
        try exportData().write(to: url, options: .atomic)
    }

    static func read(from url: URL) throws -> Self {
        guard url.isFileURL, url.pathExtension == "norabundle",
              try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true
        else { throw Failure.invalid }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        return try importData(handle.read(upToCount: maxBytes + 1) ?? Data())
    }

    static func apply(_ data: Data, using install: (Self) throws -> Void) throws {
        try install(importData(data))
    }
}
