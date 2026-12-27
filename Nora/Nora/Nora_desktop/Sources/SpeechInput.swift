import AVFoundation
import Foundation

/// A separate input stage per microphone tap. The recognizers receive the same
/// filtered audio, and the meter keeps the original input level.
final class SpeechInput {
    struct Sample {
        let level: Double
        let hasVoice: Bool
    }

    static let minimumPause: TimeInterval = 1.15

    private let rate: Double
    private let highPass: Float
    private var previousInput: Float = 0
    private var previousOutput: Float = 0
    private var noiseFloor: Float?
    private var elapsed: TimeInterval = 0
    private var gain: Float = 1
    private var steadyLevel: Float = 0
    private var steadyDuration: TimeInterval = 0

    init(sampleRate: Double) {
        rate = max(1, sampleRate)
        highPass = Float(exp(-2 * Double.pi * 80 / rate))
    }

    func process(_ buffer: AVAudioPCMBuffer) -> Sample? {
        guard let channel = buffer.floatChannelData?[0] else { return nil }
        return process(channel, count: Int(buffer.frameLength), stride: buffer.stride,
                       filter: buffer.format.channelCount == 1)
    }

    func process(_ samples: UnsafeMutablePointer<Float>, count: Int, stride: Int = 1,
                 filter: Bool = true) -> Sample {
        guard count > 0 else { return Sample(level: 0, hasVoice: false) }
        var inputEnergy: Float = 0
        var energy: Float = 0
        for index in 0..<count {
            let offset = index * stride
            let raw = samples[offset]
            inputEnergy += raw * raw
            let value: Float
            if filter {
                value = highPass * (previousOutput + raw - previousInput)
                previousInput = raw
                previousOutput = value
                samples[offset] = value
            } else {
                value = raw
            }
            energy += value * value
        }

        let duration = Double(count) / rate
        let rms = sqrt(energy / Float(count))
        let level = min(1, Double(sqrt(inputEnergy / Float(count))) * 9)
        let floor = noiseFloor ?? min(rms, 0.025)
        let threshold = max(0.001, floor * 1.35 + 0.0002)
        let calibrating = elapsed < 0.25
        let tolerance = max(0.00025, steadyLevel * 0.12)
        if abs(rms - steadyLevel) > tolerance {
            steadyLevel = rms
            steadyDuration = 0
        }
        steadyDuration += duration
        let steadyNoise = steadyDuration >= 0.7 && rms <= 0.025
        let hasVoice = !steadyNoise && rms > threshold
        if calibrating {
            noiseFloor = min(floor, rms)
        } else if steadyNoise {
            noiseFloor = rms
        } else if rms <= threshold {
            let weight: Float = rms < floor ? 0.25 : 0.04
            noiseFloor = floor + (rms - floor) * weight
        }
        elapsed += duration

        if filter {
            let target: Float = calibrating || hasVoice ? 1 : 0.55
            let rampCount = min(count, Int(rate * 0.01) + 1)
            let step = (target - gain) / Float(rampCount)
            for index in 0..<rampCount {
                gain += step
                samples[index * stride] *= gain
            }
            gain = target
            for index in rampCount..<count { samples[index * stride] *= gain }
        }
        return Sample(level: level, hasVoice: hasVoice)
    }
}
