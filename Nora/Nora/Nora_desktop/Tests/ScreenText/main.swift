import AppKit

let buffer = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1120, pixelsHigh: 180, bitsPerSample: 8,
    samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: buffer)
NSColor.white.setFill()
NSRect(x:0,y:0,width:1120,height:180).fill()
("NORA SCREEN TEST 2026" as NSString).draw(at: CGPoint(x: 45, y: 58),
    withAttributes: [.font: NSFont.systemFont(ofSize: 64,weight:.medium), .foregroundColor: NSColor.black])
NSGraphicsContext.restoreGraphicsState()
let png = buffer.representation(using: .png, properties: [:])!
precondition((try? ScreenText.read(Data("broken".utf8))) == nil)
precondition(!ScreenText.recordable(["org.nspasteboard.ConcealedType"]))
precondition(!ScreenText.recordable(["com.agilebits.onepassword"]))
precondition(ScreenText.recordable(["public.utf8-plain-text"]))
precondition(ScreenText.prepared("   \n") == nil && ScreenText.prepared(" Nora ") == "Nora")
precondition(ScreenText.prepared(String(repeating:"x", count: 32_001)) == nil)
print("PASS: malformed images, restricted clipboard types and empty/oversize input")
if ProcessInfo.processInfo.environment["CI"] != "true" && ProcessInfo.processInfo.environment["NORA_VISION_TEST"] != "1" {
    print("SKIP: live Vision OCR requires a macOS session with CoreVideo. Set NORA_VISION_TEST=1 to run.")
    exit(0)
}
do {
    let result = try ScreenText.read(png)
    precondition(result.contains("NORA") && result.contains("2026"))
    print("PASS: synthetic Vision OCR", result)
} catch {
    print("VISION ERROR", error)
    exit(1)
}
