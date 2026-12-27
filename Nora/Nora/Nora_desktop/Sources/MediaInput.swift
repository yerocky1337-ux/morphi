import Foundation

/// Size checks shared by audio decoding and video edge sampling.
enum MediaInput {
    static func sampleCount(bytes: Int) -> Int? {
        guard bytes > 0, bytes.isMultiple(of: MemoryLayout<Float>.stride) else { return nil }
        return bytes / MemoryLayout<Float>.stride
    }

    static func resampledCapacity(count: UInt32, from: Double, to: Double) -> UInt32? {
        guard count > 0, from.isFinite, from > 0, to.isFinite, to > 0 else { return nil }
        let frames = Double(count) * to / from
        guard frames > 0, frames <= Double(UInt32.max - 1024) else { return nil }
        return UInt32(frames) + 1024
    }

    static func edgeBand(width: Int, height: Int) -> Int { max(0, min(2, width, height)) }
}
