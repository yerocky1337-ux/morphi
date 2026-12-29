import Foundation

enum ImportLimits {
    static let theme = 1 << 20
    static let text = 4 << 20
    static let document = 32 << 20
    static let media = 512 << 20

    static func accepts(_ url: URL, maxBytes: Int) -> Bool {
        guard url.isFileURL, let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              attrs[.type] as? FileAttributeType == .typeRegular,
              let size = attrs[.size] as? NSNumber else { return false }
        return size.uint64Value <= UInt64(maxBytes)
    }

    static func read(_ url: URL, maxBytes: Int) -> Data? {
        guard accepts(url, maxBytes: maxBytes), let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        guard let data = try? file.read(upToCount: maxBytes + 1), data.count <= maxBytes else { return nil }
        return data
    }
}
