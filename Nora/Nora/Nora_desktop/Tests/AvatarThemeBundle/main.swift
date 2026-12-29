import Foundation

func rejects(_ body: () throws -> Void) {
    do { try body(); fatalError("accepted") } catch {}
}
func sample(_ path: String, color: String = "#abcdef", asset: Data? = nil) -> AvatarThemeBundle {
    let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=")!
    return .init(manifest: .init(version: 1, name: "Луна", author: "Nora"),
                 avatar: .init(name: "Moon", portrait: path, assets: [path: asset ?? png]),
                 phrases: ["Привет!"], tokens: ["accent": color])
}

let original = sample("images/moon.png")
let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".norabundle")
defer { try? FileManager.default.removeItem(at: url) }
try original.write(to: url)
let restored = try AvatarThemeBundle.read(from: url)
precondition(restored == original)
let data = try restored.exportData()
var calls = 0
try AvatarThemeBundle.apply(data) { bundle in
    precondition(bundle == original)
    calls += 1
}
let json = String(decoding: data, as: UTF8.self)
for path in ["../a.png", "a/../a.png", "/a.png", "C:/a.png", "a//b.png", "%2e%2e/a.png"] {
    let malformed = json.replacingOccurrences(of: "images/moon.png", with: path)
    rejects { try AvatarThemeBundle.apply(Data(malformed.utf8)) { _ in calls += 1 } }
}
for prefix in [#"{"unknown":1,"#, #"{"phrases":[],"#] {
    rejects { try AvatarThemeBundle.apply(Data((prefix + json.dropFirst()).utf8)) { _ in calls += 1 } }
}
precondition(calls == 1)
rejects { _ = try sample("x.png", color: "red").exportData() }
rejects { _ = try sample("x.png", asset: Data([1])).exportData() }
rejects { _ = try sample("x.png", asset: Data(count: 2_097_153)).exportData() }
rejects { _ = try AvatarThemeBundle.importData(Data(count: AvatarThemeBundle.maxBytes + 1)) }
print("AvatarThemeBundle OK")
