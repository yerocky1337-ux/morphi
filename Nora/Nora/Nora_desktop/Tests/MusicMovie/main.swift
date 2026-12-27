import Foundation
import AVFoundation
import ImageIO

func checkMovie() throws {
    let fm = FileManager.default
    let dir = fm.temporaryDirectory.appendingPathComponent("nora-movie-\(UUID().uuidString)")
    try fm.createDirectory(at:dir,withIntermediateDirectories:true)
    defer { try? fm.removeItem(at:dir) }
    let track = dir.appendingPathComponent("wave.wav")
    let target = dir.appendingPathComponent("excerpt.mov")
    let rate = 44100
    do {
        let format = AVAudioFormat(standardFormatWithSampleRate:Double(rate),channels:2)!
        var settings = format.settings
        settings[AVLinearPCMIsNonInterleaved] = false
        let sound = try AVAudioFile(forWriting:track,settings:settings)
        let pcm = AVAudioPCMBuffer(pcmFormat:format,frameCapacity:AVAudioFrameCount(rate*8))!
        pcm.frameLength = pcm.frameCapacity
        for i in 0..<Int(pcm.frameLength) {
            let time = Double(i)/Double(rate)
            let note = [220.0,329.63,440.0,493.88][Int(time*2)%4]
            let x = time.truncatingRemainder(dividingBy:0.5)
            let tone = Float(sin(2 * .pi * note * x)*sin(2 * .pi * x)*0.14)
            pcm.floatChannelData![0][i] = tone
            pcm.floatChannelData![1][i] = -tone
        }
        try sound.write(from:pcm)
    }
    let lyrics = TimedLyrics("""
        [00:01.00]<00:01.00>Ночь <00:01.65>зажигает <00:02.30>фонари<00:03.00>
        [00:03.50]<00:03.50>Ветер <00:04.25>носит <00:04.90>письма
        [00:05.50]<00:05.50>Небо <00:05.90>за <00:06.20>окном
        [00:07.00]
        """,duration:8)
    let movie = MusicMovie(lyrics,offset:0.25,title:"Между огнями",artist:"Нора",duration:8,audio:track)!
    precondition(movie.precise)
    precondition(movie.cards[movie.index(at:0.748)].display.isEmpty)
    precondition(movie.cards[movie.index(at:0.75)].display == "Ночь")
    precondition(movie.cards[movie.index(at:1.41)].display == "Ночь зажигает")
    precondition(movie.cards[movie.index(at:2.76)].display.isEmpty)
    precondition(!movie.hasWords(in: .init(from:7,to:8,duration:8)))
    precondition(movie.preset(15,at:1.8).start == 0)
    precondition(movie.preset(3,at:7).start == 5)
    let part = movie.preset(5.5,at:1.125)
    precondition(part.moved(to:-8,duration:8).start == 0)
    precondition(part.moved(to:7,duration:8).end == 8)
    precondition(MusicMovie(TimedLyrics("без разметки"),offset:0,title:"",artist:"",duration:8,audio:nil) == nil)
    precondition(MusicMovie(lyrics,offset:0,title:"",artist:"",duration:.nan,audio:nil) == nil)
    let twice = MusicMovie(TimedLyrics("[00:02][00:13]Луна 🌕\n[00:06][00:17]Свет\n[00:09]Снова"),
                           offset:0,title:"",artist:"",duration:21,audio:nil)!
    precondition(twice.chorus?.start == 2 && twice.chorus?.end == 9 && !twice.precise)
    precondition(twice.cards[twice.index(at:4)].display == "Луна 🌕")
    let existing = Data("previous file".utf8)
    try existing.write(to:target)
    var cancel = false
    do {
        try MusicMovieWriter.write(movie,part:part,withSound:true,to:target,cancelled:{ cancel },progress:{ _ in cancel = true })
        preconditionFailure("Cancellation ignored")
    } catch is CancellationError {}
    let after = try Data(contentsOf:target)
    precondition(after == existing)
    do {
        try MusicMovieWriter.write(twice,part:part,withSound:true,to:target,cancelled:{false},progress:{_ in})
        preconditionFailure("Expected error when the audio is missing")
    } catch MusicMovieWriter.Failure.sound {}
    var last = 0.0
    try MusicMovieWriter.write(movie,part:part,withSound:true,to:target,cancelled:{false},progress:{
        precondition($0 >= last && $0 <= 1); last = $0
    })
    precondition(last == 1)
    let asset = AVURLAsset(url:target)
    let video = asset.tracks(withMediaType:.video).first!
    let audio = asset.tracks(withMediaType:.audio).first!
    precondition(video.naturalSize == CGSize(width:720,height:1280))
    precondition(abs(asset.duration.seconds-part.length) < 0.002)
    precondition(abs(audio.timeRange.duration.seconds-part.length) < 0.002)
    precondition(abs(video.timeRange.duration.seconds-part.length) < 0.002)
    let frames = try AVAssetReader(asset:asset)
    let images = AVAssetReaderTrackOutput(track:video,outputSettings:nil)
    frames.add(images)
    precondition(frames.startReading())
    var end = 0.0, count = 0
    while let sample = images.copyNextSampleBuffer() {
        if CMSampleBufferGetNumSamples(sample) == 0 { continue }
        precondition(abs(CMSampleBufferGetPresentationTimeStamp(sample).seconds-end) < 0.002)
        end += CMSampleBufferGetDuration(sample).seconds
        let data = CMSampleBufferGetDataBuffer(sample)!
        var bytes = Data(count:CMBlockBufferGetDataLength(data))
        let status = bytes.withUnsafeMutableBytes {
            CMBlockBufferCopyDataBytes(data,atOffset:0,dataLength:$0.count,destination:$0.baseAddress!)
        }
        precondition(status == noErr)
        let src = CGImageSourceCreateWithData(bytes as CFData,nil)!
        let image = CGImageSourceCreateImageAtIndex(src,0,[kCGImageSourceShouldCacheImmediately:true] as CFDictionary)!
        precondition(image.width == 720 && image.height == 1280)
        count += 1
    }
    precondition(frames.status == .completed && count == 10 && abs(end-part.length) < 0.002)
    let reader = try AVAssetReader(asset:asset)
    let samples = AVAssetReaderTrackOutput(track:audio,outputSettings:nil)
    reader.add(samples)
    precondition(reader.startReading())
    var read = 0
    while let sample = samples.copyNextSampleBuffer() {
        if CMSampleBufferGetNumSamples(sample) == 0 { continue }
        if read == 0 {
            var bytes = [Int16](repeating:0,count:32)
            let err = bytes.withUnsafeMutableBytes {
                CMBlockBufferCopyDataBytes(CMSampleBufferGetDataBuffer(sample)!,atOffset:0,dataLength:$0.count,destination:$0.baseAddress!)
            }
            precondition(err == noErr)
            let t = Double(Int((part.start * Double(rate)).rounded()))/Double(rate) - 1
            let expected = Int(sin(2 * .pi * 440 * t)*sin(2 * .pi * t)*0.14*32768)
            precondition(abs(Int(bytes[0])-expected) <= 2 && abs(Int(bytes[1])+expected) <= 2)
        }
        read += CMSampleBufferGetNumSamples(sample)
    }
    precondition(reader.status == .completed && read == Int(part.length*Double(rate)))
    if let copy = ProcessInfo.processInfo.environment["NORA_MOVIE_SAMPLE"] {
        try fm.copyItem(at:target,to:URL(fileURLWithPath:copy))
    }
    let silent = dir.appendingPathComponent("silent.mov")
    try MusicMovieWriter.write(twice,part:twice.preset(20,at:0.5),withSound:false,to:silent,cancelled:{false},progress:{_ in})
    let test = AVURLAsset(url:silent)
    precondition(test.tracks(withMediaType:.audio).isEmpty)
    precondition(abs(test.duration.seconds-20) < 0.002)
    let files = try fm.contentsOfDirectory(atPath:dir.path)
    precondition(files.sorted() == ["excerpt.mov","silent.mov","wave.wav"])
    print("PASS: movie timeline, chorus, offset, cancellation, 720×1280 MOV, \(read) stereo samples, silent clip")
}
do { try checkMovie() } catch { print("FAIL: \(error)"); exit(1) }
