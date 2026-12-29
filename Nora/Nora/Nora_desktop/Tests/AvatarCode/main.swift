import AppKit
func check(_ condition: @autoclosure () -> Bool, _ message: String) { if !condition() { fatalError(message) } }
let scene = try AvatarCode.parse(AvatarCode.example)
check(scene.firstFrame.count == 8, "example figures")
check(AvatarCode.render(scene)?.width == 320, "render size")
for input in ["{}", AvatarCode.example.replacingOccurrences(of: "#302A33", with: "#xyzxyz"), AvatarCode.example.replacingOccurrences(of: "320", with: "9999"), AvatarCode.example.replacingOccurrences(of: "ellipse", with: "script")] {
    do { _ = try AvatarCode.parse(input); fatalError("invalid accepted") } catch { }
}

let animated = """
{"name":"Тест","width":64,"height":64,"fps":2,"frames":[[{"type":"rect","x":0,"y":0,"width":10,"height":10,"color":"#ff0000"}],[{"type":"ellipse","x":3,"y":2,"width":10,"height":10,"color":"#0000ff"}]]}
"""
let motion = try AvatarCode.parse(animated)
check(motion.frames?.count == 2 && motion.fps == 2, "animation frames")
check(AvatarCode.render(motion, shapes: motion.frames![1]) != nil, "second frame render")
for text in [animated.replacingOccurrences(of: "\"fps\":2", with: "\"fps\":25"), animated.replacingOccurrences(of: "\"fps\":2,", with: ""), animated.replacingOccurrences(of: "\"frames\":", with: "\"shapes\":[],\"frames\":")] {
    do { _ = try AvatarCode.parse(text); fatalError("invalid animation accepted") } catch { }
}

let longName = String(repeating: "👩🏽‍🎨", count: 30)
let longInput = String(repeating: " ", count: 210_000)
    + AvatarCode.example.replacingOccurrences(of: "\"Нора\"", with: "\"\(longName)\"")
let largeScene = try AvatarCode.parse(longInput)
check(largeScene.name == String(longName.prefix(24)), "name shortened at a grapheme boundary")
check(largeScene.nameWarning != nil && scene.nameWarning == nil, "warn only on a shortened name")
check(largeScene.firstFrame.count == scene.firstFrame.count, "large JSON parsed without truncation")

let gradientScene = """
{
  "name": "Контуры", "width": 64, "height": 64,
  "shapes": [
    {"type":"path", "d":"M 8,8 56,8 L 56 22 Q 56 24 54 24 C 38 24 22 24 8 24 Z",
     "gradient":{"type":"linear","start":{"x":8,"y":8},"end":{"x":56,"y":8},
       "stops":[{"offset":0,"color":"#FF0000"},{"offset":1,"color":"#0000FF"}]}},
    {"type":"ellipse","x":20,"y":32,"width":24,"height":24,
     "gradient":{"type":"radial","center":{"x":32,"y":44},"radius":12,
       "stops":[{"offset":0,"color":"#FFFFFFFF"},{"offset":1,"color":"#FFFFFF00"}]}}
  ]
}
"""
let contours = try AvatarCode.parse(gradientScene)
let result = NSBitmapImageRep(cgImage: AvatarCode.render(contours)!)
check(result.colorAt(x: 0, y: 0)!.alphaComponent == 0, "untouched canvas stays transparent")
check(result.colorAt(x: 12, y: 16)!.redComponent > 0.8, "linear gradient starts red")
check(result.colorAt(x: 52, y: 16)!.blueComponent > 0.8, "linear gradient ends blue")
check(result.colorAt(x: 32, y: 44)!.alphaComponent > 0.8, "radial gradient center is opaque")
check(result.colorAt(x: 42, y: 44)!.alphaComponent < 0.3, "radial gradient fades to transparency")
check(result.colorAt(x: 54, y: 44)!.alphaComponent == 0, "gradient clipped to shape")

let svg = AvatarCode.svg(contours, shapes: contours.firstFrame)
check(svg.hasPrefix("<svg"), "svg root")
check(svg.contains("width=\"64\"") && svg.contains("viewBox=\"0 0 64 64\""), "svg size")
check(svg.components(separatedBy: "<path").count - 1 == contours.firstFrame.count, "one path per shape")
check(svg.contains("<linearGradient") && svg.contains("<radialGradient"), "svg gradients")
check(svg.contains("stop-color=\"#FF0000\"") && svg.contains("stop-opacity=\"0.00\""), "svg stops and alpha")
check(!svg.lowercased().contains("nan"), "svg numbers are finite")

let effects = """
{"name":"Эффекты","width":64,"height":64,"shapes":[{"type":"rect","x":4,"y":4,"width":20,"height":20,"color":"#00FF00","rotation":15,"opacity":0.5,"blur":2,"stroke":"#000000","strokeWidth":2}]}
"""
let fx = try AvatarCode.parse(effects)
let fxSVG = AvatarCode.svg(fx)
check(fxSVG.contains("transform=\"rotate(15"), "svg rotation")
check(fxSVG.contains("filter=\"url(#blur0)\"") && fxSVG.contains("stdDeviation=\"2.00\""), "svg blur")
check(fxSVG.contains("stroke=\"#000000\"") && fxSVG.contains("stroke-width=\"2.00\""), "svg stroke")
check(fxSVG.contains("opacity=\"0.50\""), "svg opacity")

func checkInvalid(_ json: String, at field: String) {
    do {
        _ = try AvatarCode.parse(json)
        fatalError("expected an error at \(field)")
    } catch {
        check(error.localizedDescription.contains(field), error.localizedDescription)
    }
}

checkInvalid(gradientScene.replacingOccurrences(of: "M 8,8", with: "l 8,8"), at: "shapes[0].d")
checkInvalid(gradientScene.replacingOccurrences(of: "L 56 22", with: "L 56"), at: "shapes[0].d")
checkInvalid(gradientScene.replacingOccurrences(of: "8 24 Z", with: "8 24 Z 1"), at: "shapes[0].d")
checkInvalid(gradientScene.replacingOccurrences(of: "\"offset\":1", with: "\"offset\":2"), at: "shapes[0].gradient.stops[1].offset")
checkInvalid(gradientScene.replacingOccurrences(of: "\"offset\":1", with: "\"offset\":0"), at: "shapes[0].gradient.stops")
checkInvalid(gradientScene.replacingOccurrences(of: "\"radius\":12", with: "\"radius\":0"), at: "shapes[1].gradient.radius")
checkInvalid(animated.replacingOccurrences(of: "\"x\":3", with: "\"x\":\"три\""), at: "frames[1][0].x")
let unboundedInput = try AvatarCode.parse(String(repeating: " ", count: 1_100_000) + AvatarCode.example)
check(unboundedInput.firstFrame.count == scene.firstFrame.count, "JSON above old cap")
let styleScene = """
{"name":"Стили","width":64,"height":64,"shapes":[
  {"type":"path","d":"M 4 4 L 28 4 L 28 20 L 4 20 Z",
   "gradient":{"type":"linear","stops":[["#FF0000",0],["#0000FF",1]],"angle":90}},
  {"type":"rect","x":40,"y":8,"width":16,"height":4,"color":"#FFFFFF",
   "stroke":"#FFFFFF","strokeWidth":2,"rotation":90,"opacity":0.5},
  {"type":"path","d":"M 15 39 L 25 39","stroke":"#0000FF","strokeWidth":4,"blur":2}
]}
"""
let styled = NSBitmapImageRep(cgImage: AvatarCode.render(try AvatarCode.parse(styleScene))!)
check(styled.colorAt(x: 16, y: 5)!.redComponent > 0.8, "90° gradient starts at top")
check(styled.colorAt(x: 16, y: 18)!.blueComponent > 0.8, "90° gradient ends at bottom")
check(abs(styled.colorAt(x: 48, y: 14)!.alphaComponent - 0.5) < 0.03, "rotation and group opacity")
check(abs(styled.colorAt(x: 49, y: 10)!.alphaComponent - 0.5) < 0.03, "stroke and fill do not compound opacity")
check(styled.colorAt(x: 42, y: 10)!.alphaComponent == 0, "rotation clears original bounds")
check(styled.colorAt(x: 20, y: 42)!.alphaComponent > 0.05, "stroke-only blur extends outside the shape")
check(styled.colorAt(x: 20, y: 50)!.alphaComponent == 0, "blur leaves distant pixels transparent")
checkInvalid(styleScene.replacingOccurrences(of: "0.5", with: "1.5"), at: "shapes[1].opacity")
checkInvalid(styleScene.replacingOccurrences(of: "[\"#FF0000\",0]", with: "[\"#FF0000\",2]"), at: "shapes[0].gradient.stops[0].offset")

let shape = "{\"type\":\"rect\",\"x\":0,\"y\":0,\"width\":10,\"height\":10,\"color\":\"#ffffff\"}"
func manyShapes(_ count: Int) -> String {
    let list = Array(repeating: shape, count: count).joined(separator: ",")
    return "{\"name\":\"Много фигур\",\"width\":64,\"height\":64,\"shapes\":[\(list)]}"
}
let maximumScene = try AvatarCode.parse(manyShapes(500))
check(maximumScene.firstFrame.count == 500, "500 shapes accepted")
checkInvalid(manyShapes(501), at: "shapes")
print("AvatarCode tests passed")

let legacyDetail = try JSONDecoder().decode(AvatarDetail.self, from: Data("{}".utf8))
check(legacyDetail.points("eye0").isEmpty, "legacy fallback")
let detail = try JSONDecoder().decode(AvatarDetail.self, from: Data(#"{"contours":{"eye0":[[0.1,0.2]],"nose":[[-1,0]]},"speech":1.2}"#.utf8))
let copyDetail = try JSONDecoder().decode(AvatarDetail.self, from: JSONEncoder().encode(detail))
check(copyDetail.points("eye0") == [CGPoint(x: 0.1,y: 0.2)] && copyDetail.speech == 1.2, "landmark round trip")
check(copyDetail.points("nose").isEmpty, "invalid contour fallback")
