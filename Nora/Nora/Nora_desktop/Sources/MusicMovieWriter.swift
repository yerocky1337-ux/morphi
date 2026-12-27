import Foundation
import AVFoundation
import ImageIO

/// QuickTime supports variable-duration JPEG samples and uncompressed PCM.
/// Each change of text costs one frame. Static text needs no frame loop or GPU.
enum MusicMovieWriter {
    enum Failure: LocalizedError {
        case noWords, sound, render, write, timeout, tooLarge, sameFile
        var errorDescription: String? {
            switch self {
            case .noWords: return "На этом отрезке нет слов. Измените границы."
            case .sound: return "Не удалось прочитать звук. Выберите другой отрезок или отключите звук в видео."
            case .render: return "Не удалось подготовить кадр."
            case .write: return "Не удалось сохранить видео. Проверьте папку и свободное место."
            case .timeout: return "Запись видео остановилась. Попробуйте выбрать более короткий отрезок."
            case .tooLarge: return "Файл получается больше 1 ГБ. Выберите более короткий отрезок."
            case .sameFile: return "Для видео нужен отдельный файл. Выберите другое имя."
            }
        }
    }

    private final class Sound {
        let file: AVAudioFile
        let buffer: AVAudioPCMBuffer
        let input: AVAssetWriterInput
        let format: CMFormatDescription
        let rate: Int32
        let count: Int64
        var written: Int64 = 0
        var next: Double { Double(written)/Double(rate) }

        init(_ url: URL, _ part: MusicMovie.Segment) throws {
            guard url.isFileURL, let data = try? url.resourceValues(forKeys: [.isRegularFileKey,.volumeIsLocalKey]),
                  data.isRegularFile == true, data.volumeIsLocal != false,
                  let sound = try? AVAudioFile(forReading: url,commonFormat:.pcmFormatInt16,interleaved:true)
            else { throw Failure.sound }
            let pcm = sound.processingFormat
            guard (1...2).contains(pcm.channelCount), (8000...192000).contains(pcm.sampleRate),
                  pcm.sampleRate.rounded() == pcm.sampleRate,
                  let buf = AVAudioPCMBuffer(pcmFormat:pcm,frameCapacity:8192) else { throw Failure.sound }
            let start = Int64((part.start * pcm.sampleRate).rounded())
            let wanted = Int64((part.length * pcm.sampleRate).rounded())
            guard start < sound.length, wanted > 0, start + wanted <= sound.length+Int64(0.08*pcm.sampleRate) else { throw Failure.sound }
            sound.framePosition = start
            file = sound
            rate = Int32(pcm.sampleRate)
            count = min(wanted,sound.length-start)
            buffer = buf
            format = pcm.formatDescription
            input = AVAssetWriterInput(mediaType:.audio,outputSettings:nil,sourceFormatHint:format)
        }

        func write() throws -> Int {
            do {
                try file.read(into:buffer,frameCount:min(buffer.frameCapacity,AVAudioFrameCount(count-written)))
            } catch { throw Failure.sound }
            let n = Int(buffer.frameLength)
            let bytes = Int(buffer.format.channelCount)*2
            guard n > 0, let data = buffer.audioBufferList.pointee.mBuffers.mData else { throw Failure.sound }
            let timing = CMSampleTimingInfo(duration: CMTime(value:1,timescale:rate),
                presentationTimeStamp:CMTime(value:written,timescale:rate),decodeTimeStamp:.invalid)
            try MusicMovieWriter.append(to:input,format:format,bytes:data,size:bytes,n:n,timing:timing)
            written += Int64(n)
            if written >= count { input.markAsFinished() }
            return n * bytes
        }
    }

    private static func append(to input: AVAssetWriterInput, format: CMFormatDescription,
                               bytes: UnsafeRawPointer, size: Int, n: Int, timing: CMSampleTimingInfo) throws {
        var block: CMBlockBuffer?
        var sample: CMSampleBuffer?
        var sampleSize = size, when = timing
        let total = size*n
        guard CMBlockBufferCreateWithMemoryBlock(allocator:nil,memoryBlock:nil,blockLength:total,
            blockAllocator:kCFAllocatorDefault,customBlockSource:nil,offsetToData:0,dataLength:total,
            flags:0,blockBufferOut:&block) == noErr, let block,
            CMBlockBufferReplaceDataBytes(with:bytes,blockBuffer:block,offsetIntoDestination:0,dataLength:total) == noErr,
            CMSampleBufferCreateReady(allocator:nil,dataBuffer:block,formatDescription:format,sampleCount:n,
                sampleTimingEntryCount:1,sampleTimingArray:&when,sampleSizeEntryCount:1,sampleSizeArray:&sampleSize,
                sampleBufferOut:&sample) == noErr, let sample, input.append(sample) else { throw Failure.write }
    }
    private static func jpeg(_ movie: MusicMovie, _ card: MusicMovie.Card, _ context: CGContext) throws -> NSData {
        context.saveGState()
        MusicMoviePage.paint(movie,card:card,in:context)
        context.restoreGState()
        let out = NSMutableData()
        guard let image = context.makeImage(),
              let dest = CGImageDestinationCreateWithData(out,"public.jpeg" as CFString,1,nil) else { throw Failure.render }
        CGImageDestinationAddImage(dest,image,[kCGImageDestinationLossyCompressionQuality:0.91] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw Failure.render }
        return out
    }

    /// Call from a background worker only. Leave an existing destination intact
    /// on cancellation, decoding failure, low storage or an unsuccessful finish.
    static func write(_ movie: MusicMovie, part: MusicMovie.Segment, withSound: Bool, to url: URL,
                      cancelled: () -> Bool, progress: (Double) -> Void) throws {
        guard url.isFileURL, url.pathExtension.lowercased() == "mov",
              movie.audio?.resolvingSymlinksInPath() != url.resolvingSymlinksInPath() else { throw Failure.sameFile }
        guard part.start >= 0, part.end <= movie.duration+1e-6, part.length > 0, movie.hasWords(in:part) else { throw Failure.noWords }
        if cancelled() { throw CancellationError() }
        let sound: Sound?
        if withSound {
            guard let audio = movie.audio else { throw Failure.sound }
            sound = try Sound(audio,part)
        } else { sound = nil }
        let fm = FileManager.default
        let temp = url.deletingLastPathComponent().appendingPathComponent(".nora-\(UUID().uuidString).mov")
        defer { try? fm.removeItem(at:temp) }
        let writer = try AVAssetWriter(outputURL:temp,fileType:.mov)
        defer { if writer.status == .writing { writer.cancelWriting() } }
        let w = MusicMoviePage.width, h = MusicMoviePage.height
        var desc: CMFormatDescription?
        guard CMVideoFormatDescriptionCreate(allocator:nil,codecType:kCMVideoCodecType_JPEG,width:Int32(w),height:Int32(h),
                extensions:nil,formatDescriptionOut:&desc) == noErr, let desc,
              let context = CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:0,
                space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)
        else { throw Failure.render }
        let input = AVAssetWriterInput(mediaType:.video,outputSettings:nil,sourceFormatHint:desc)
        guard writer.canAdd(input) else { throw Failure.write }
        writer.add(input)
        if let sound {
            guard writer.canAdd(sound.input) else { throw Failure.sound }
            writer.add(sound.input)
        }
        let scale: Int32 = 600
        let length = Int64((part.length*Double(scale)).rounded())
        guard writer.startWriting() else { throw Failure.write }
        writer.startSession(atSourceTime:.zero)
        var frame: Int64 = 0, i = movie.index(at:part.start), size = 0, last = -1
        var stall = ProcessInfo.processInfo.systemUptime
        func tick(_ index: Int) -> Int64 {
            guard movie.cards.indices.contains(index) else { return length }
            return min(length,Int64(((movie.cards[index].time-part.start)*Double(scale)).rounded()))
        }
        while frame < length || (sound.map { $0.written < $0.count } ?? false) {
            if cancelled() { throw CancellationError() }
            guard writer.status == .writing else { throw Failure.write }
            let canSendVideo = frame < length && input.isReadyForMoreMediaData
            if let sound, sound.written < sound.count, sound.input.isReadyForMoreMediaData,
               !canSendVideo || sound.next <= Double(frame)/Double(scale) {
                size += try autoreleasepool { try sound.write() }
            } else if canSendVideo {
                while i+1 < movie.cards.count, tick(i+1) <= frame { i += 1 }
                let end = tick(i+1)
                let timing = CMSampleTimingInfo(duration:CMTime(value:end-frame,timescale:scale),
                    presentationTimeStamp:CMTime(value:frame,timescale:scale),decodeTimeStamp:.invalid)
                size += try autoreleasepool {
                    let picture = try jpeg(movie,movie.cards[i],context)
                    try append(to:input,format:desc,bytes:picture.bytes,size:picture.length,n:1,timing:timing)
                    return picture.length
                }
                frame = end
                if frame == length { input.markAsFinished() }
            } else {
                if ProcessInfo.processInfo.systemUptime-stall > 15 { throw Failure.timeout }
                Thread.sleep(forTimeInterval:0.005)
                continue
            }
            guard size < 1_000_000_000 else { throw Failure.tooLarge }
            stall = ProcessInfo.processInfo.systemUptime
            let progressValue = min(Double(frame)/Double(length),sound.map { Double($0.written)/Double($0.count) } ?? 1)
            let percent = Int(progressValue*99)
            if percent != last { progress(Double(percent)/100); last = percent }
        }
        writer.endSession(atSourceTime:CMTime(value:length,timescale:scale))
        let done = DispatchSemaphore(value:0)
        writer.finishWriting { done.signal() }
        guard done.wait(timeout:.now()+30) == .success else { throw Failure.timeout }
        if cancelled() { throw CancellationError() }
        guard writer.status == .completed else { throw Failure.write }
        if fm.fileExists(atPath:url.path) {
            _ = try fm.replaceItemAt(url,withItemAt:temp)
        } else {
            try fm.moveItem(at:temp,to:url)
        }
        progress(1)
    }
}
