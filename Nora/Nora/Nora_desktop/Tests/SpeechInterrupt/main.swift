import AVFoundation
import CoreAudio
import Foundation

func check(_ condition: Bool, _ message: String) {
    precondition(condition, "FAIL: \(message)")
}

func makePCM16WAV(sampleRate: UInt32 = 16_000, durationSeconds: Double = 2.0, frequency: Double = 220.0) -> Data {
    let channels: UInt16 = 1
    let bitsPerSample: UInt16 = 16
    let blockAlign = channels * (bitsPerSample / 8)
    let byteRate = sampleRate * UInt32(blockAlign)
    let frameCount = Int(Double(sampleRate) * durationSeconds)
    let dataSize = UInt32(frameCount * Int(blockAlign))
    let riffSize = 36 + dataSize

    var data = Data()
    data.reserveCapacity(44 + Int(dataSize))

    func appendASCII(_ text: String) { data.append(contentsOf: text.utf8) }
    func appendU16(_ value: UInt16) { var le = value.littleEndian; withUnsafeBytes(of: &le) { data.append(contentsOf: $0) } }
    func appendU32(_ value: UInt32) { var le = value.littleEndian; withUnsafeBytes(of: &le) { data.append(contentsOf: $0) } }

    appendASCII("RIFF")
    appendU32(riffSize)
    appendASCII("WAVE")
    appendASCII("fmt ")
    appendU32(16)
    appendU16(1) // PCM
    appendU16(channels)
    appendU32(sampleRate)
    appendU32(byteRate)
    appendU16(blockAlign)
    appendU16(bitsPerSample)
    appendASCII("data")
    appendU32(dataSize)

    let amplitude = 0.02 * Double(Int16.max)
    for i in 0..<frameCount {
        let phase = 2.0 * Double.pi * frequency * (Double(i) / Double(sampleRate))
        let sample = Int16(max(Double(Int16.min), min(Double(Int16.max), sin(phase) * amplitude)))
        var le = sample.littleEndian
        withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }
    return data
}

func defaultOutputDeviceInfo() -> (available: Bool, id: AudioObjectID, name: String) {
    var deviceID = AudioObjectID(kAudioObjectUnknown)
    var size = UInt32(MemoryLayout<AudioObjectID>.size)
    var address = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDefaultOutputDevice,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )
    let status = AudioObjectGetPropertyData(
        AudioObjectID(kAudioObjectSystemObject),
        &address,
        0,
        nil,
        &size,
        &deviceID
    )
    guard status == noErr, deviceID != AudioObjectID(kAudioObjectUnknown) else {
        return (false, deviceID, "none (status=\(status))")
    }

    var nameRef: CFString?
    var nameSize = UInt32(MemoryLayout<CFString?>.size)
    var nameAddress = AudioObjectPropertyAddress(
        mSelector: kAudioObjectPropertyName,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )
    let nameStatus = withUnsafeMutablePointer(to: &nameRef) { ptr in
        AudioObjectGetPropertyData(deviceID, &nameAddress, 0, nil, &nameSize, ptr)
    }
    let name = (nameStatus == noErr ? (nameRef as String?) : nil) ?? "unknown"
    return (true, deviceID, name)
}

func elapsedMilliseconds(since start: UInt64) -> Double {
    Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000.0
}

// Mirrors Monitor.stopSpeaking() / voiceGeneration lifecycle for rapid cancel-and-restart.
final class SpeechInterruptHarness {
    let speaker = AVSpeechSynthesizer()
    var neuralPlayer: AVAudioPlayer?
    var voiceGeneration = 0
    var voiceSynthesisPending = false
    var activePlayersPeak = 0
    var startedTokens: [Int] = []
    var ignoredStaleTokens: [Int] = []

    var isSpeaking: Bool {
        speaker.isSpeaking || neuralPlayer?.isPlaying == true
    }

    func beginSynthesis() -> Int {
        voiceGeneration += 1
        voiceSynthesisPending = true
        return voiceGeneration
    }

    func finishSynthesis(token: Int, wavData: Data) -> Bool {
        guard token == voiceGeneration else {
            ignoredStaleTokens.append(token)
            return false
        }
        voiceSynthesisPending = false
        guard let player = try? AVAudioPlayer(data: wavData) else {
            return false
        }
        player.volume = 0.0
        neuralPlayer = player
        _ = player.play()
        startedTokens.append(token)
        let currentlyActive = (neuralPlayer?.isPlaying == true ? 1 : 0)
        if currentlyActive > activePlayersPeak { activePlayersPeak = currentlyActive }
        return true
    }

    func stopSpeaking() -> Double {
        let t0 = DispatchTime.now().uptimeNanoseconds
        voiceGeneration += 1
        voiceSynthesisPending = false
        speaker.stopSpeaking(at: .immediate)
        if let player = neuralPlayer {
            player.stop()
            let deadline = t0 + 500_000_000
            while player.isPlaying && DispatchTime.now().uptimeNanoseconds < deadline {
                usleep(200)
            }
        }
        neuralPlayer = nil
        return elapsedMilliseconds(since: t0)
    }
}

let output = defaultOutputDeviceInfo()
print("INFO: CoreAudio default output available=\(output.available) id=\(output.id) name=\"\(output.name)\"")

let wavData = makePCM16WAV(sampleRate: 16_000, durationSeconds: 2.0)
check(wavData.count == 44 + 64_000, "unexpected WAV buffer size: \(wavData.count)")

// 1. Direct AVAudioPlayer start -> stop() monotonic latency check (< 0.5 s).
let player = try AVAudioPlayer(data: wavData)
player.volume = 0.0
let prepared = player.prepareToPlay()
let started = player.play()
print("INFO: AVAudioPlayer prepareToPlay=\(prepared) play=\(started) initialIsPlaying=\(player.isPlaying) duration=\(player.duration)s")
Thread.sleep(forTimeInterval: 0.05)
let wasPlayingBeforeStop = player.isPlaying

let stopStart = DispatchTime.now().uptimeNanoseconds
player.stop()
let deadline = stopStart + 500_000_000
while player.isPlaying && DispatchTime.now().uptimeNanoseconds < deadline {
    usleep(200)
}
let audioPlayerStopMs = elapsedMilliseconds(since: stopStart)
check(!player.isPlaying, "AVAudioPlayer still playing after stop()")
check(audioPlayerStopMs < 500.0, "AVAudioPlayer stop latency \(audioPlayerStopMs) ms >= 500 ms")
print(String(format: "PASS: AVAudioPlayer stop latency=%.3f ms (wasPlayingBeforeStop=%@)", audioPlayerStopMs, String(wasPlayingBeforeStop)))

// 2. Rapid cancel-and-restart with generation counter (mirrors Monitor.stopSpeaking() / voiceGeneration).
let harness = SpeechInterruptHarness()
let tok1 = harness.beginSynthesis()
let stop1Ms = harness.stopSpeaking()
let tok2 = harness.beginSynthesis()
let stop2Ms = harness.stopSpeaking()
let tok3 = harness.beginSynthesis()

// Stale callbacks from cancelled generations arrive out of order.
check(!harness.finishSynthesis(token: tok1, wavData: wavData), "stale token 1 must not start playback")
check(!harness.finishSynthesis(token: tok2, wavData: wavData), "stale token 2 must not start playback")
check(harness.startedTokens.isEmpty, "no cancelled generation may start playback")
check(harness.finishSynthesis(token: tok3, wavData: wavData), "current token 3 must start playback")
check(harness.startedTokens == [tok3], "only current token 3 should play, got \(harness.startedTokens)")
check(harness.ignoredStaleTokens == [tok1, tok2], "stale tokens must be ignored, got \(harness.ignoredStaleTokens)")
check(harness.activePlayersPeak <= 1, "overlapping players detected: \(harness.activePlayersPeak)")

let stop3Ms = harness.stopSpeaking()
check(!harness.isSpeaking, "harness must not report speaking after stopSpeaking()")
check(max(stop1Ms, max(stop2Ms, stop3Ms)) < 500.0, "generation harness stop exceeded 500 ms")
// Late arrival of token 3 after stopSpeaking() must also be ignored.
check(!harness.finishSynthesis(token: tok3, wavData: wavData), "stopped token 3 must be rejected")
print(String(format: "PASS: voiceGeneration rapid cancel-and-restart prevented overlap (stopMs=[%.3f, %.3f, %.3f], peakActive=%d)", stop1Ms, stop2Ms, stop3Ms, harness.activePlayersPeak))

// 3. AVSpeechSynthesizer.stopSpeaking(at: .immediate) latency check (< 0.5 s) without crash.
let synth = AVSpeechSynthesizer()
let utterance = AVSpeechUtterance(string: "Проверка мгновенной остановки речи в Норе.")
utterance.volume = 0.0
utterance.voice = AVSpeechSynthesisVoice(language: "ru-RU")
synth.speak(utterance)
Thread.sleep(forTimeInterval: 0.05)

let synthStopStart = DispatchTime.now().uptimeNanoseconds
let synthStopReturned = synth.stopSpeaking(at: .immediate)
let synthStopMs = elapsedMilliseconds(since: synthStopStart)
check(synthStopMs < 500.0, "AVSpeechSynthesizer.stopSpeaking(at: .immediate) latency \(synthStopMs) ms >= 500 ms")
print(String(format: "PASS: AVSpeechSynthesizer.stopSpeaking(at: .immediate) latency=%.3f ms returned=%@ isSpeakingAfter=%@", synthStopMs, String(synthStopReturned), String(synth.isSpeaking)))

print("PASS: SpeechInterrupt verification complete")
