import AVFoundation
import CoreAudio

/// Микрофон, с которого слушаем.
///
/// Системный вход может оказаться виртуальным устройством (запись экрана,
/// стрим, агрегат из Audio MIDI Setup): звука в нём нет, и Нора честно
/// «ничего не расслышит». Здесь видно, какой вход выбран, и можно перевести
/// движок на встроенный микрофон, если выбранный молчит.
enum AudioInput {

    static var defaultDevice: AudioDeviceID {
        AudioDeviceID(nora_audio_default_input())
    }

    static var builtInDevice: AudioDeviceID? {
        let device = AudioDeviceID(nora_audio_builtin_input())
        return device == 0 ? nil : device
    }

    static var currentName: String {
        name(of: defaultDevice) ?? "микрофон по умолчанию"
    }

    static func name(of device: AudioDeviceID) -> String? {
        guard device != 0, let raw = nora_audio_device_name(UInt32(device)) else { return nil }
        defer { free(raw) }
        return String(cString: raw)
    }

    /// Переключает вход движка на выбранное устройство. Вызывать до старта
    /// записи: смена устройства на работающем движке рвёт поток.
    @discardableResult
    static func use(_ device: AudioDeviceID, in engine: AVAudioEngine) -> Bool {
        guard device != 0, let unit = engine.inputNode.audioUnit else { return false }
        var target = device
        let status = AudioUnitSetProperty(unit,
                                          kAudioOutputUnitProperty_CurrentDevice,
                                          kAudioUnitScope_Global,
                                          0,
                                          &target,
                                          UInt32(MemoryLayout<AudioDeviceID>.size))
        return status == noErr
    }
}
