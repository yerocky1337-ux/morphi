import AppKit

let fixture = """
{"name":"Тест","width":64,"height":64,"fps":2,"frames":[
[{"type":"rect","x":2,"y":2,"width":10,"height":10,"color":"#ff0000"}],
[{"type":"ellipse","x":3,"y":2,"width":10,"height":10,"color":"#0000ff"}]]}
"""
let prepared = try AvatarPreparedOutfit.prepare(fixture)
defer { prepared.discard() }
precondition(prepared.scene.frames?.count == 2)
let poster = try Data(contentsOf: prepared.poster)
let first = try Data(contentsOf: prepared.frame(0))
precondition(first == poster)
for index in 0..<2 {
    let frame = prepared.frame(index)
    let idle = prepared.idle.appendingPathComponent(frame.lastPathComponent)
    let frameBytes = try Data(contentsOf: frame)
    let idleBytes = try Data(contentsOf: idle)
    precondition(frameBytes == idleBytes)
    guard let image = NSBitmapImageRep(data: frameBytes) else { preconditionFailure("Invalid PNG") }
    precondition(image.pixelsWide == 64 && image.pixelsHigh == 64)
    precondition(image.colorAt(x: 0, y: 0)?.alphaComponent == 0)
}
let installed = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
defer { try? FileManager.default.removeItem(at: installed) }
try prepared.moveAnimation(to: installed)
for name in ["f000.png", "f001.png", "idle/f000.png", "idle/f001.png"] {
    precondition(FileManager.default.fileExists(atPath: installed.appendingPathComponent(name).path))
}
print("PASS: prepared animated PNGs retain transparent pixels and their frame order")
