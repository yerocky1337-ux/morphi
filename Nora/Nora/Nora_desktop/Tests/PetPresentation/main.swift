import Foundation
import CoreGraphics

let domain = "ru.nora.presentation.test." + UUID().uuidString
let defaults = UserDefaults(suiteName: domain)!
defer { defaults.removePersistentDomain(forName: domain) }
precondition(PetScale.read(from: defaults) == 0.35)
for (index, scale) in [0.30, 0.35, 0.45].enumerated() {
    defaults.set(index, forKey: "nora_pet_size_v2")
    precondition(PetScale.read(from: defaults) == scale)
}
for (input, expected) in [(0.01, 0.05), (0.08, 0.08), (0.2, 0.2), (0.35, 0.35), (0.54, 0.54), (0.89, 0.89), (2, 1.2)] {
    defaults.set(input, forKey: PetScale.key)
    precondition(PetScale.read(from: defaults) == expected)
}
for percent in PetScale.presets {
    let s = Double(percent) / 100
    let model = PetScale.cardSize(scale: s, model3D: true, room: true, aspect: 1)
    let room = PetScale.cardSize(scale: s, model3D: false, room: true, aspect: 1)
    let portrait = PetScale.cardSize(scale: s, model3D: false, room: false, aspect: 0.5)
    precondition(abs(model.height - 400*s) < 0.0001 && abs(model.width / model.height - 0.82) < 0.0001)
    precondition(room.height == 330*s && portrait.height == model.height && portrait.width > 0)
}
precondition(PetScale.minimumPercent == 5 && PetScale.maximumPercent == 120)
precondition(PetScale.clamped(.nan) == 0.35)
for percent in 5...120 {
    let scale = Double(percent) / 100
    for (model, room) in [(true, false), (false, true), (false, false)] {
        let size = PetScale.cardSize(scale: scale, model3D: model, room: room, aspect: 0.4)
        let rect = CGRect(origin: .zero, size: size)
        let grab = PetScale.grabRect(in: rect)
        precondition(grab.width >= 43.999 && grab.height >= 43.999)
        precondition(abs(rect.midX - grab.midX) < 0.0001 && abs(rect.midY - grab.midY) < 0.0001)
    }
}
var drag = PetDragSample()
drag.begin(at: .zero, time: 0)
precondition(drag.sample(at: CGPoint(x: 2, y: 1), time: 0.01, height: 100) == nil)
let speed = drag.sample(at: CGPoint(x: 900, y: -1200), time: 0.02, height: 20)!
precondition(abs(hypot(speed.x, speed.y) - 6) < 0.0001 && speed.x > 0 && speed.y < 0)
precondition(drag.sample(at: .zero, time: 0.9, height: 20) == nil)
let selected = ["allowed.id": "Allowed"]
for mode in PetDisplayMode.allCases {
    func allows(_ id: String?, _ desktop: Bool = false) -> Bool {
        mode.allows(isNora: false, bundleID: id, selected: selected, isFinderDesktop: desktop)
    }
    precondition(mode.allows(isNora: true, bundleID: nil, selected: [:], isFinderDesktop: false))
    precondition(allows("com.apple.finder", true))
    precondition(allows("com.apple.finder") == (mode == .allApps))
    precondition(allows(nil) == (mode == .allApps))
    precondition(allows("other.id", true) == (mode == .allApps))
    precondition(allows("allowed.id") == (mode != .desktopAndNora))
}
var visibility = PetVisibility()
func shown(_ enabled: Bool = true, _ focus: Bool = false, _ mini: Bool = false, _ allowed: Bool = true) -> Bool {
    visibility.allowsWindow(enabled: enabled, focused: focus, miniChat: mini, frontAllowed: allowed)
}
precondition(shown() && !shown(false) && !shown(true, true) && !shown(true, false, true) && !shown(true, false, false, false))
visibility.sessionLocked = true
visibility.displayAsleep = true
visibility.displayAsleep = false
precondition(!shown())
visibility.sessionLocked = false
precondition(shown())
visibility.displayAsleep = true
visibility.sessionLocked = true
visibility.sessionLocked = false
precondition(!shown())
print("PASS: pet size 5–120%, centred 44pt grab area, bounded drag speed, legacy preferences, selected apps, lock, screen sleep, focus, mini-chat")
