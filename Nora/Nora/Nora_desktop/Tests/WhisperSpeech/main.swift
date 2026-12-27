import AVFoundation
import Foundation

let files = FileManager.default
let directory = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
try files.createDirectory(at: directory, withIntermediateDirectories: false)
defer { try? files.removeItem(at: directory) }

let cli = directory.appendingPathComponent("whisper-fixture")
let input = directory.appendingPathComponent("audio.wav")
let attemptLog = input.appendingPathExtension("attempts")
let model = directory.appendingPathComponent("model")

let fixture = #"""
#!/bin/sh
backend=metal
prompt=
while [ "$#" -gt 0 ]; do
    case "$1" in
        --no-gpu) backend=cpu ;;
        --model) shift; model="$1" ;;
        --file) shift; input="$1" ;;
        --prompt) shift; prompt="$1" ;;
        --output-file) shift; output="$1" ;;
    esac
    shift
done
printf '%s|%s|%s\n' "$backend" "$output" "$prompt" >> "$input.attempts"
mode=$(cat "$model")
if [ "$mode" = all-fail ] || { [ "$mode" = fallback ] && [ "$backend" = metal ]; }; then
    printf 'неполный текст' > "$output.txt"
    exit 134
fi
if [ "$mode" = silent ]; then
    printf ' \n' > "$output.txt"
else
    printf '  Который час?\n' > "$output.txt"
fi
"""#
try fixture.write(to: cli, atomically: true, encoding: .utf8)
try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: cli.path)

for (mode, expected, backends) in [
    ("success", "Который час?", ["metal"]),
    ("fallback", "Который час?", ["metal", "cpu"]),
    ("silent", nil, ["metal"]),
    ("all-fail", nil, ["metal", "cpu"]),
] {
    try mode.write(to: model, atomically: true, encoding: .utf8)
    try Data().write(to: attemptLog)
    precondition(WhisperSpeech.transcribe(file: input, using: cli, model: model) == expected, mode)
    let attempts = try String(contentsOf: attemptLog, encoding: .utf8)
        .split(separator: "\n").map { $0.split(separator: "|") }
    precondition(attempts.map { String($0[0]) } == backends, mode)
    precondition(attempts.allSatisfy { !files.fileExists(atPath: $0[1] + ".txt") }, mode)
}
let words = "Каллипсо, Эвтерпа."
try "fallback".write(to: model, atomically: true, encoding: .utf8)
try Data().write(to: attemptLog)
precondition(WhisperSpeech.transcribe(file: input, using: cli, model: model, prompt: words) == "Который час?")
let prompts = try String(contentsOf: attemptLog, encoding: .utf8)
    .split(separator: "\n").map { $0.split(separator: "|").last }
precondition(prompts.count == 2 && prompts.allSatisfy { $0 == Substring(words) })
print("PASS: Whisper passes dictionary to both backends, retries on CPU and cleans up transcripts")

let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!
let noise = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4096)!
noise.frameLength = 4096
for index in 0..<Int(noise.frameLength) {
    noise.floatChannelData![0][index] = index.isMultiple(of: 2) ? 0.005 : -0.005
}
let recorder = WhisperSpeech.Recorder()
recorder.append(noise, voiceDetected: false)
var deliveredNoiseResult = false
recorder.finish(requireVoice: true) { result in
    precondition(result == nil)
    deliveredNoiseResult = true
}
precondition(deliveredNoiseResult, "Noise-only audio must be discarded before launching Whisper")
print("PASS: noise-only recordings are discarded before Whisper")
