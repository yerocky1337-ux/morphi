import Foundation

// Opaque sRGB tones from DesignSystem.swift (default light/dark) and Theme.textFaint.
struct Tone {
    let name: String
    let light: Int
    let dark: Int

    init(_ name: String, _ light: Int, _ dark: Int) {
        self.name = name
        self.light = light
        self.dark = dark
    }

    func luminance(darkMode: Bool) -> Double {
        let rgb = darkMode ? dark : light
        func linear(_ shift: Int) -> Double {
            let c = Double((rgb >> shift) & 255) / 255
            return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(16) + 0.7152 * linear(8) + 0.0722 * linear(0)
    }
}

let backgrounds = [
    Tone("canvas", 0xF4F3EF, 0x151719), Tone("canvasHighlight", 0xFAF9F6, 0x1C1F22),
    Tone("surface", 0xFFFEFC, 0x202327), Tone("raised", 0xEFEFEB, 0x2B3035)
]
let labels = [
    Tone("ink", 0x222724, 0xF3F4EF), Tone("secondaryInk", 0x484F4C, 0xCFD5D1),
    Tone("muted", 0x525A56, 0xBEC7C1)
]
let statusLabels = [
    Tone("success", 0x245B39, 0x9EDBB5), Tone("warning", 0x734807, 0xF6CA7C),
    Tone("danger", 0x902824, 0xFFB2AC), Tone("info", 0x225788, 0xABCEFA)
]
let accent = Tone("accent", 0x135C66, 0x91D2E0)
let accentInk = Tone("accentInk", 0xFFFFFF, 0x172C32)
let button = Tone("buttonFace", 0x246D76, 0x7CC4CF)
let selection = Tone("selection", 0xDCECEE, 0x253D42)
let faint = Tone("textFaint", 0x70707A, 0x9696A0)
var failures = 0
var checks = 0
for dark in [false, true] {
    func check(_ text: Tone, on background: Tone, minimum: Double = 4.5) -> Int {
        let a = text.luminance(darkMode: dark)
        let b = background.luminance(darkMode: dark)
        let ratio = (max(a, b) + 0.05) / (min(a, b) + 0.05)
        let passed = ratio >= minimum
        print(dark ? "dark" : "light", text.name, "on", background.name,
              String(format: "%.3f:1 (AA %.1f:1)", ratio, minimum), passed ? "PASS" : "FAIL")
        return passed ? 0 : 1
    }
    for background in backgrounds {
        for label in labels + statusLabels {
            failures += check(label, on: background)
            checks += 1
        }
        failures += check(accent, on: background, minimum: 3)
        checks += 1
    }
    for label in labels {
        failures += check(label, on: selection)
        checks += 1
    }
    failures += check(faint, on: backgrounds[2])
    failures += check(accentInk, on: accent)
    failures += check(accentInk, on: button)
    checks += 3
}
print("WCAG AA: \(checks) checks, \(failures) failures")
exit(failures == 0 ? 0 : 1)
