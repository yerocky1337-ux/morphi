import AVFoundation
import Foundation

struct Fixture: Decodable {
    let file: String
    let voice_end_seconds: TimeInterval?
    let above_existing_threshold: Bool
}

let directory = URL(fileURLWithPath: "Tests/SpeechInput/Fixtures", isDirectory: true)
let cases = try JSONDecoder().decode([Fixture].self, from: Data(contentsOf: directory.appendingPathComponent("cases.json")))
precondition(cases.count == 10)
for fixture in cases {
    let audio = try AVAudioFile(forReading: directory.appendingPathComponent(fixture.file))
    let buffer = AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: 4096)!
    let input = SpeechInput(sampleRate: audio.processingFormat.sampleRate)
    let rate = audio.processingFormat.sampleRate
    var position: TimeInterval = 0
    var lastVoice: TimeInterval?
    var firstPause: TimeInterval?
    var originalTail: Double = 0
    var filteredTail: Float = 0
    while audio.framePosition < audio.length {
        let remaining = audio.length - audio.framePosition
        try audio.read(into: buffer, frameCount: AVAudioFrameCount(min(remaining, 4096)))
        let count = Int(buffer.frameLength)
        if count == 0 { break }
        let data = buffer.floatChannelData![0]
        let sample = input.process(data, count: count)
        position += Double(count) / rate
        if sample.hasVoice { lastVoice = position }
        if let lastVoice, position - lastVoice >= SpeechInput.minimumPause, firstPause == nil {
            firstPause = position
        }
        if let end = fixture.voice_end_seconds, position > end + 0.9 {
            originalTail = max(originalTail, sample.level)
            filteredTail = max(filteredTail, (0..<count).map { abs(data[$0]) }.reduce(0, +) / Float(count))
        }
    }
    if let end = fixture.voice_end_seconds {
        print(fixture.file, "end", end, "pause", firstPause as Any)
        precondition(firstPause != nil && firstPause! >= end + 0.95 && firstPause! < end + 1.65, fixture.file)
        if fixture.above_existing_threshold {
            precondition(originalTail >= 0.018 && Double(filteredTail) * 9 < originalTail * 0.65, fixture.file)
        }
    } else {
        precondition(lastVoice == nil, fixture.file)
    }
}
print("PASS: ten microphone fixtures, speech boundaries and background attenuation")
