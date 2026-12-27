import AppKit
import Accelerate

/// Декларативная сцена, не исполняемый код. Координаты заданы в пикселях сверху вниз.
enum AvatarCode {
    static let maximumShapes = 500
    static let maximumNameLength = 24

    struct Scene: Decodable {
        private enum CodingKeys: String, CodingKey {
            case rawName = "name"
            case width, height, shapes, frames, fps
        }

        private let rawName: String
        let width: Int
        let height: Int
        let shapes: [Shape]?
        let frames: [[Shape]]?
        let fps: Double?
        var name: String {
            String(rawName.trimmingCharacters(in: .whitespacesAndNewlines).prefix(AvatarCode.maximumNameLength))
        }
        var nameWarning: String? {
            guard rawName.trimmingCharacters(in: .whitespacesAndNewlines).count > AvatarCode.maximumNameLength else { return nil }
            return "Имя сокращено до \(AvatarCode.maximumNameLength) символов: «\(name)»."
        }
        var firstFrame: [Shape] { frames?.first ?? shapes ?? [] }
    }
    struct Shape: Decodable {
        private enum CodingKeys: String, CodingKey {
            case type, x, y, width, height, color, d, gradient, opacity, stroke, strokeWidth, rotation, blur
        }

        let path: CGPath
        let color: CGColor?
        let gradient: Gradient?
        let opacity: CGFloat
        let stroke: CGColor?
        let strokeWidth: CGFloat
        let rotation: CGFloat
        let blur: CGFloat

        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            let type = try fields.decode(String.self, forKey: .type)
            switch type {
            case "ellipse", "rect":
                func coordinate(_ key: CodingKeys, positive: Bool = false) throws -> Double {
                    let value = try fields.decode(Double.self, forKey: key)
                    guard value.isFinite, abs(value) <=  2048, !positive || value > 0 else {
                        let expected = positive ? "число больше 0 и не больше 2048" : "число от −2048 до 2048"
                        throw DecodingError.dataCorruptedError(forKey: key, in: fields, debugDescription: "Укажите \(expected).")
                    }
                    return value
                }
                let rect = try CGRect(x: coordinate(.x), y: coordinate(.y),
                                      width: coordinate(.width, positive: true), height: coordinate(.height, positive: true))
                path = type == "ellipse" ? CGPath(ellipseIn: rect, transform: nil) : CGPath(rect: rect, transform: nil)
            case "path":
                let data = try fields.decode(String.self, forKey: .d)
                do { path = try parsePath(data) }
                catch {
                    throw DecodingError.dataCorruptedError(forKey: .d, in: fields, debugDescription: error.localizedDescription)
                }
            default:
                throw DecodingError.dataCorruptedError(forKey: .type, in: fields, debugDescription: "Укажите ellipse, rect или path.")
            }

            func effect(_ key: CodingKeys, default fallback: CGFloat, range: ClosedRange<CGFloat>? = nil) throws -> CGFloat {
                let value = try fields.decodeIfPresent(CGFloat.self, forKey: key) ?? fallback
                guard value.isFinite, range?.contains(value) != false else {
                    let expected = range.map { "число от \(Int($0.lowerBound)) до \(Int($0.upperBound))" } ?? "конечное число"
                    throw DecodingError.dataCorruptedError(forKey: key, in: fields, debugDescription: "Укажите \(expected).")
                }
                return value
            }

            opacity = try effect(.opacity, default: 1, range: 0...1)
            rotation = try effect(.rotation, default: 0)
            blur = try effect(.blur, default: 0, range: 0...128)
            strokeWidth = try effect(.strokeWidth, default: 1, range: 0...2048)
            if let hex = try fields.decodeIfPresent(String.self, forKey: .stroke) {
                guard let color = AvatarCode.color(hex) else {
                    throw DecodingError.dataCorruptedError(forKey: .stroke, in: fields, debugDescription: "Укажите цвет #RRGGBB или #RRGGBBAA.")
                }
                stroke = color
            } else {
                stroke = nil
            }

            gradient = try fields.decodeIfPresent(Gradient.self, forKey: .gradient)
            if let hex = try fields.decodeIfPresent(String.self, forKey: .color) {
                guard let fill = AvatarCode.color(hex) else {
                    throw DecodingError.dataCorruptedError(forKey: .color, in: fields, debugDescription: "Укажите цвет #RRGGBB или #RRGGBBAA.")
                }
                color = fill
            } else if gradient != nil || stroke != nil {
                color = nil
            } else {
                throw DecodingError.dataCorruptedError(forKey: .color, in: fields, debugDescription: "Добавьте цвет #RRGGBB или #RRGGBBAA либо поле gradient или stroke.")
            }
        }
    }

    struct Gradient: Decodable {
        private enum CodingKeys: String, CodingKey {
            case type, start, end, center, radius, stops, angle
        }

        private struct Point: Decodable {
            private enum CodingKeys: String, CodingKey { case x, y }

            let value: CGPoint

            init(from decoder: Decoder) throws {
                let fields = try decoder.container(keyedBy: CodingKeys.self)
                func coordinate(_ key: CodingKeys) throws -> Double {
                    let value = try fields.decode(Double.self, forKey: key)
                    guard value.isFinite, abs(value) <= 2048 else {
                        throw DecodingError.dataCorruptedError(forKey: key, in: fields, debugDescription: "Укажите число от −2048 до 2048.")
                    }
                    return value
                }
                value = try CGPoint(x: coordinate(.x), y: coordinate(.y))
            }
        }

        private struct Stop: Decodable {
            private enum CodingKeys: String, CodingKey { case offset, color }
            let offset: CGFloat
            let color: CGColor

            init(from decoder: Decoder) throws {
                let hex: String
                if var pair = try? decoder.unkeyedContainer() {
                    hex = try pair.decode(String.self)
                    offset = try pair.decode(CGFloat.self)
                    guard pair.isAtEnd else {
                        throw DecodingError.dataCorruptedError(in: pair, debugDescription: "Остановка должна содержать только цвет и смещение.")
                    }
                } else {
                    let fields = try decoder.container(keyedBy: CodingKeys.self)
                    offset = try fields.decode(CGFloat.self, forKey: .offset)
                    hex = try fields.decode(String.self, forKey: .color)
                }
                guard offset.isFinite, (0...1).contains(offset) else {
                    throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath + [CodingKeys.offset], debugDescription: "Укажите число от 0 до 1."))
                }
                guard let fill = AvatarCode.color(hex) else {
                    throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath + [CodingKeys.color], debugDescription: "Укажите цвет #RRGGBB или #RRGGBBAA."))
                }
                color = fill
            }
        }

        enum Axis {
            case linear(start: CGPoint, end: CGPoint)
            case radial(center: CGPoint, radius: CGFloat)
            case angle(CGFloat)
            case radialBounds
        }

        let axis: Axis
        let fill: CGGradient
        let stops: [(offset: CGFloat, color: CGColor)]

        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            switch try fields.decode(String.self, forKey: .type) {
            case "linear" where !fields.contains(.start) && !fields.contains(.end):
                let angle = try fields.decodeIfPresent(CGFloat.self, forKey: .angle) ?? 90
                guard angle.isFinite else {
                    throw DecodingError.dataCorruptedError(forKey: .angle, in: fields, debugDescription: "Укажите конечный угол в градусах.")
                }
                axis = .angle(angle)
            case "linear":
                let start = try fields.decode(Point.self, forKey: .start).value
                let end = try fields.decode(Point.self, forKey: .end).value
                guard start != end else {
                    throw DecodingError.dataCorruptedError(forKey: .end, in: fields, debugDescription: "Конечная точка должна отличаться от start.")
                }
                axis = .linear(start: start, end: end)
            case "radial" where !fields.contains(.center) && !fields.contains(.radius):
                axis = .radialBounds
            case "radial":
                let center = try fields.decode(Point.self, forKey: .center).value
                let radius = try fields.decode(CGFloat.self, forKey: .radius)
                guard radius.isFinite, radius > 0, radius <= 4096 else {
                    throw DecodingError.dataCorruptedError(forKey: .radius, in: fields, debugDescription: "Укажите число больше 0 и не больше 4096.")
                }
                axis = .radial(center: center, radius: radius)
            default:
                throw DecodingError.dataCorruptedError(forKey: .type, in: fields, debugDescription: "Укажите linear или radial.")
            }

            let decodedStops = try fields.decode([Stop].self, forKey: .stops)
            guard (2...4).contains(decodedStops.count), zip(decodedStops, decodedStops.dropFirst()).allSatisfy({ $0.offset < $1.offset }),
                  let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                            colors: decodedStops.map(\.color) as CFArray, locations: decodedStops.map(\.offset)) else {
                throw DecodingError.dataCorruptedError(forKey: .stops, in: fields, debugDescription: "Задайте от 2 до 4 остановок со строго возрастающими offset.")
            }
            stops = decodedStops.map { ($0.offset, $0.color) }
            fill = gradient
        }
    }

    private static func parsePath(_ data: String) throws -> CGPath {
        let scanner = Scanner(string: data)
        scanner.locale = Locale(identifier: "en_US_POSIX")
        scanner.charactersToBeSkipped = nil
        let path = CGMutablePath()
        var command: Character?
        var segments = 0

        func invalid(_ message: String) -> Failure {
            let position = data.distance(from: data.startIndex, to: scanner.currentIndex) + 1
            return .invalid("Позиция \(position). \(message)")
        }

        func coordinate(allowComma: Bool) throws -> Double {
            _ = scanner.scanCharacters(from: .whitespacesAndNewlines)
            if allowComma, scanner.scanString(",") != nil {
                _ = scanner.scanCharacters(from: .whitespacesAndNewlines)
            }
            guard let number = scanner.scanDouble(representation: .decimal), number.isFinite, abs(number) <= 2048 else {
                throw invalid("Ожидается координата от −2048 до 2048.")
            }
            return number
        }

        func point(allowComma: Bool = true) throws -> CGPoint {
            try CGPoint(x: coordinate(allowComma: allowComma), y: coordinate(allowComma: true))
        }

        while true {
            _ = scanner.scanCharacters(from: .whitespacesAndNewlines)
            if scanner.isAtEnd { break }
            let next = data[scanner.currentIndex]
            let hasCommand = next.isLetter
            if hasCommand {
                guard "MLCQZ".contains(next) else { throw invalid("Допустимы абсолютные команды M, L, C, Q и Z.") }
                command = scanner.scanCharacter()
            }
            guard let active = command, segments > 0 || active == "M" else {
                throw invalid(segments == 0 ? "Начните контур с M x y." : "Укажите команду после Z.")
            }
            segments += 1
            guard segments <= 2048 else { throw invalid("Сократите контур до 2048 сегментов.") }
            switch active {
            case "M":
                path.move(to: try point(allowComma: !hasCommand))
                // Additional pairs after M are line segments.
                command = "L"
            case "L":
                path.addLine(to: try point(allowComma: !hasCommand))
            case "C":
                let first = try point(allowComma: !hasCommand)
                let second = try point()
                path.addCurve(to: try point(), control1: first, control2: second)
            case "Q":
                let control = try point(allowComma: !hasCommand)
                path.addQuadCurve(to: try point(), control: control)
            case "Z":
                path.closeSubpath()
                command = nil
            default:
                throw invalid("Допустимы абсолютные команды M, L, C, Q и Z.")
            }
        }
        guard segments > 0 else { throw invalid("Начните контур с M x y.") }
        return path
    }
    enum Failure: LocalizedError {
        case invalid(String)
        var errorDescription: String? { if case let .invalid(message) = self { return message }; return nil }
    }
    static func parse(_ text: String) throws -> Scene {
        let scene: Scene
        do { scene = try JSONDecoder().decode(Scene.self, from: Data(text.utf8)) }
        catch let error as DecodingError { throw Failure.invalid(decodingMessage(error)) }
        guard !scene.name.isEmpty else { throw Failure.invalid("name: укажите непустое название.") }
        guard (64...1024).contains(scene.width), (64...1024).contains(scene.height) else { throw Failure.invalid("width и height: от 64 до 1024 пикселей.") }
        guard (scene.shapes == nil) != (scene.frames == nil) else { throw Failure.invalid("Укажите shapes или frames, но не оба поля.") }
        if let frames = scene.frames {
            guard (1...24).contains(frames.count), let fps = scene.fps, fps.isFinite, (1...24).contains(fps) else { throw Failure.invalid("frames: от 1 до 24 кадров; fps: от 1 до 24.") }
        } else if scene.fps != nil { throw Failure.invalid("fps используется только вместе с frames.") }
        for (index, shapes) in (scene.frames ?? [scene.firstFrame]).enumerated() {
            let field = scene.frames == nil ? "shapes" : "frames[\(index)]"
            guard (1...maximumShapes).contains(shapes.count) else { throw Failure.invalid("\(field): нужно от 1 до \(maximumShapes) фигур.") }
        }
        return scene
    }

    private static func decodingMessage(_ error: DecodingError) -> String {
        let path: [CodingKey]
        let message: String
        switch error {
        case let .keyNotFound(key, context):
            path = context.codingPath + [key]
            message = "Добавьте обязательное поле."
        case let .typeMismatch(type, context):
            path = context.codingPath
            switch type {
            case is String.Type: message = "Укажите строку в кавычках."
            case is Int.Type, is Double.Type, is CGFloat.Type: message = "Укажите число без кавычек."
            default: message = "Проверьте тип значения по формату сцены."
            }
        case let .valueNotFound(_, context):
            path = context.codingPath
            message = "Укажите значение вместо null."
        case let .dataCorrupted(context):
            path = context.codingPath
            message = path.isEmpty
                ? "Проверьте, что JSON вставлен полностью и все кавычки и скобки закрыты."
                : context.debugDescription
        @unknown default:
            return "Проверьте формат JSON сцены."
        }
        let location = path.reduce(into: "") { text, key in
            if let index = key.intValue { text += "[\(index)]" }
            else { text += (text.isEmpty ? "" : ".") + key.stringValue }
        }
        return location.isEmpty ? message : "\(location): \(message)"
    }

    static func color(_ value: String) -> CGColor? {
        guard value.first == "#", value.count == 7 || value.count == 9 else { return nil }
        let digits = String(value.dropFirst())
        guard digits.utf8.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) }), let n = UInt64(digits, radix: 16) else { return nil }
        let rgba = value.count == 7 ? (n << 8) | 255 : n
        return CGColor(red: CGFloat((rgba >> 24) & 255)/255, green: CGFloat((rgba >> 16) & 255)/255, blue: CGFloat((rgba >> 8) & 255)/255, alpha: CGFloat(rgba & 255)/255)
    }
    static func render(_ scene: Scene, shapes: [Shape]? = nil) -> CGImage? {
        guard let ctx = CGContext(data: nil, width: scene.width, height: scene.height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let canvas = CGRect(x: 0, y: 0, width: scene.width, height: scene.height)
        ctx.clear(canvas)
        for shape in shapes ?? scene.firstFrame where shape.opacity > 0 {
            if shape.blur == 0 {
                draw(shape, in: ctx, height: canvas.height)
            } else {
                let padding = Int(ceil(shape.blur * 3))
                let width = scene.width + 2 * padding
                let height = scene.height + 2 * padding
                let info = CGImageAlphaInfo.premultipliedLast.rawValue
                let space = CGColorSpaceCreateDeviceRGB()
                guard let layer = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                            bytesPerRow: 0, space: space, bitmapInfo: info),
                      let scratch = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                              bytesPerRow: 0, space: space, bitmapInfo: info) else { return nil }
                layer.translateBy(x: CGFloat(padding), y: CGFloat(padding))
                draw(shape, in: layer, height: canvas.height)
                var source = vImage_Buffer(data: layer.data, height: vImagePixelCount(height),
                                           width: vImagePixelCount(width), rowBytes: layer.bytesPerRow)
                var destination = vImage_Buffer(data: scratch.data, height: source.height, width: source.width,
                                                rowBytes: scratch.bytesPerRow)
                let sigma = Double(shape.blur)
                let ideal = sqrt(4 * sigma * sigma + 1)
                let lower = Int(ideal) | 1
                let narrow = Double(lower) > ideal ? lower - 2 : lower
                let wide = narrow + 2
                let narrowPasses = Int(((3 * Double(wide * wide - 1) - 12 * sigma * sigma)
                                        / Double(wide * wide - narrow * narrow)).rounded())
                // Three box passes approximate a Gaussian. All four premultiplied channels use the same kernel.
                for pass in 0..<3 {
                    let size = UInt32(pass < narrowPasses ? narrow : wide)
                    let error = vImageBoxConvolve_ARGB8888(&source, &destination, nil, 0, 0,
                                                           size, size, nil, vImage_Flags(kvImageEdgeExtend))
                    guard error == kvImageNoError else { return nil }
                    swap(&source, &destination)
                }
                let crop = canvas.offsetBy(dx: CGFloat(padding), dy: CGFloat(padding))
                guard let image = scratch.makeImage()?.cropping(to: crop) else { return nil }
                ctx.draw(image, in: canvas)
            }
        }
        return ctx.makeImage()
    }

    private static func draw(_ shape: Shape, in ctx: CGContext, height: CGFloat) {
        ctx.saveGState()
        ctx.translateBy(x: 0, y: height)
        ctx.scaleBy(x: 1, y: -1)
        let bounds = shape.path.boundingBoxOfPath
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        guard !bounds.isNull else { ctx.restoreGState(); return }
        if shape.rotation != 0 {
            ctx.translateBy(x: center.x, y: center.y)
            ctx.rotate(by: shape.rotation.truncatingRemainder(dividingBy: 360) * .pi / 180)
            ctx.translateBy(x: -center.x, y: -center.y)
        }
        if shape.opacity < 1 {
            ctx.setAlpha(shape.opacity)
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        }
        if let gradient = shape.gradient {
            ctx.saveGState()
            ctx.addPath(shape.path)
            ctx.clip()
            let options: CGGradientDrawingOptions = [.drawsBeforeStartLocation, .drawsAfterEndLocation]
            switch gradient.axis {
            case let .linear(start, end):
                ctx.drawLinearGradient(gradient.fill, start: start, end: end, options: options)
            case let .angle(angle):
                let radians = angle.truncatingRemainder(dividingBy: 360) * .pi / 180
                let dx = cos(radians), dy = sin(radians)
                let reach = (abs(dx) * bounds.width + abs(dy) * bounds.height) / 2
                if reach > 0 {
                    let start = CGPoint(x: center.x - dx * reach, y: center.y - dy * reach)
                    let end = CGPoint(x: center.x + dx * reach, y: center.y + dy * reach)
                    ctx.drawLinearGradient(gradient.fill, start: start, end: end, options: options)
                }
            case let .radial(origin, radius):
                ctx.drawRadialGradient(gradient.fill, startCenter: origin, startRadius: 0, endCenter: origin, endRadius: radius, options: options)
            case .radialBounds:
                let radius = max(bounds.width, bounds.height) / 2
                if radius > 0 {
                    ctx.drawRadialGradient(gradient.fill, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius, options: options)
                }
            }
            ctx.restoreGState()
        } else if let color = shape.color {
            ctx.setFillColor(color)
            ctx.addPath(shape.path)
            ctx.fillPath()
        }
        if let stroke = shape.stroke, shape.strokeWidth > 0 {
            ctx.setStrokeColor(stroke)
            ctx.setLineWidth(shape.strokeWidth)
            ctx.setLineJoin(.round)
            ctx.addPath(shape.path)
            ctx.strokePath()
        }
        if shape.opacity < 1 { ctx.endTransparencyLayer() }
        ctx.restoreGState()
    }

    /// Векторная копия кадра: те же пути, заливки и обводки, что и в PNG.
    static func svg(_ scene: Scene, shapes: [Shape]? = nil) -> String {
        var defs: [String] = []
        var body: [String] = []
        for (index, shape) in (shapes ?? scene.firstFrame).enumerated() where shape.opacity > 0 {
            let bounds = shape.path.boundingBoxOfPath
            guard !bounds.isNull else { continue }
            let center = CGPoint(x: bounds.midX, y: bounds.midY)
            var attributes: [String] = []
            if shape.rotation != 0 {
                let angle = shape.rotation.truncatingRemainder(dividingBy: 360)
                attributes.append("transform=\"rotate(\(svgNumber(angle)) \(svgNumber(center.x)) \(svgNumber(center.y)))\"")
            }
            if shape.opacity < 1 { attributes.append("opacity=\"\(svgNumber(shape.opacity))\"") }
            if shape.blur > 0 {
                let id = "blur\(index)"
                defs.append("<filter id=\"\(id)\" x=\"-50%\" y=\"-50%\" width=\"200%\" height=\"200%\">"
                            + "<feGaussianBlur stdDeviation=\"\(svgNumber(shape.blur))\"/></filter>")
                attributes.append("filter=\"url(#\(id))\"")
            }
            var paint: [String] = []
            if let gradient = shape.gradient {
                let id = "grad\(index)"
                defs.append(gradientSVG(gradient, id: id, bounds: bounds, center: center))
                paint.append("fill=\"url(#\(id))\"")
            } else if let color = shape.color {
                let (hex, alpha) = svgColor(color)
                paint.append("fill=\"\(hex)\"")
                if alpha < 1 { paint.append("fill-opacity=\"\(svgNumber(alpha))\"") }
            } else {
                paint.append("fill=\"none\"")
            }
            if let stroke = shape.stroke, shape.strokeWidth > 0 {
                let (hex, alpha) = svgColor(stroke)
                paint.append("stroke=\"\(hex)\"")
                paint.append("stroke-width=\"\(svgNumber(shape.strokeWidth))\"")
                paint.append("stroke-linejoin=\"round\"")
                if alpha < 1 { paint.append("stroke-opacity=\"\(svgNumber(alpha))\"") }
            }
            let attrs = (attributes + paint).joined(separator: " ")
            body.append("<path d=\"\(svgPath(shape.path))\" \(attrs)/>")
        }
        var output = "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"\(scene.width)\" height=\"\(scene.height)\" "
            + "viewBox=\"0 0 \(scene.width) \(scene.height)\">\n"
        if !defs.isEmpty {
            output += "<defs>\n" + defs.joined(separator: "\n") + "\n</defs>\n"
        }
        output += body.joined(separator: "\n") + "\n</svg>\n"
        return output
    }

    private static func gradientSVG(_ gradient: Gradient, id: String, bounds: CGRect, center: CGPoint) -> String {
        let stops = gradient.stops.map { stop -> String in
            let (hex, alpha) = svgColor(stop.color)
            return "<stop offset=\"\(svgNumber(stop.offset))\" stop-color=\"\(hex)\" stop-opacity=\"\(svgNumber(alpha))\"/>"
        }.joined()
        func linear(_ start: CGPoint, _ end: CGPoint) -> String {
            "<linearGradient id=\"\(id)\" gradientUnits=\"userSpaceOnUse\" x1=\"\(svgNumber(start.x))\" "
                + "y1=\"\(svgNumber(start.y))\" x2=\"\(svgNumber(end.x))\" y2=\"\(svgNumber(end.y))\">\(stops)</linearGradient>"
        }
        func radial(_ origin: CGPoint, _ radius: CGFloat) -> String {
            "<radialGradient id=\"\(id)\" gradientUnits=\"userSpaceOnUse\" cx=\"\(svgNumber(origin.x))\" "
                + "cy=\"\(svgNumber(origin.y))\" r=\"\(svgNumber(radius))\">\(stops)</radialGradient>"
        }
        switch gradient.axis {
        case let .linear(start, end):
            return linear(start, end)
        case let .angle(angle):
            let radians = angle.truncatingRemainder(dividingBy: 360) * .pi / 180
            let dx = cos(radians), dy = sin(radians)
            let reach = (abs(dx) * bounds.width + abs(dy) * bounds.height) / 2
            let start = CGPoint(x: center.x - dx * reach, y: center.y - dy * reach)
            let end = CGPoint(x: center.x + dx * reach, y: center.y + dy * reach)
            return linear(start, end)
        case let .radial(origin, radius):
            return radial(origin, radius)
        case .radialBounds:
            return radial(center, max(bounds.width, bounds.height) / 2)
        }
    }

    private static func svgPath(_ path: CGPath) -> String {
        var parts: [String] = []
        func point(_ raw: CGPoint) -> String { "\(svgNumber(raw.x)) \(svgNumber(raw.y))" }
        path.applyWithBlock { element in
            let value = element.pointee
            switch value.type {
            case .moveToPoint:
                parts.append("M \(point(value.points[0]))")
            case .addLineToPoint:
                parts.append("L \(point(value.points[0]))")
            case .addQuadCurveToPoint:
                parts.append("Q \(point(value.points[0])) \(point(value.points[1]))")
            case .addCurveToPoint:
                parts.append("C \(point(value.points[0])) \(point(value.points[1])) \(point(value.points[2]))")
            case .closeSubpath:
                parts.append("Z")
            @unknown default:
                break
            }
        }
        return parts.joined(separator: " ")
    }

    private static func svgColor(_ color: CGColor) -> (hex: String, alpha: CGFloat) {
        // Цвета сцены уже заданы в RGB из #RRGGBB(AA); пересчёт в другое
        // пространство сдвигал бы оттенок (красный становился оранжевым).
        let components = color.components ?? [0, 0, 0, 1]
        let red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat
        switch components.count {
        case 4...:
            red = components[0]; green = components[1]; blue = components[2]; alpha = components[3]
        case 2:
            red = components[0]; green = components[0]; blue = components[0]; alpha = components[1]
        case 3:
            red = components[0]; green = components[1]; blue = components[2]; alpha = 1
        default:
            red = 0; green = 0; blue = 0; alpha = 1
        }
        let hex = String(format: "#%02X%02X%02X",
                         Int((red * 255).rounded()), Int((green * 255).rounded()), Int((blue * 255).rounded()))
        return (hex, alpha)
    }

    private static func svgNumber(_ value: CGFloat) -> String {
        String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), value)
    }

    static let starter = """
    {
      "name":"Искра", "width":128, "height":160,
      "shapes":[
        {"type":"ellipse","x":34,"y":117,"width":60,"height":37,"color":"#256E68"},
        {"type":"ellipse","x":11,"y":22,"width":106,"height":105,"color":"#62DED0"},
        {"type":"ellipse","x":22,"y":32,"width":84,"height":78,"color":"#15313A"},
        {"type":"rect","x":60,"y":8,"width":8,"height":24,"color":"#62DED0"},
        {"type":"ellipse","x":56,"y":3,"width":16,"height":16,"color":"#FFC179"},
        {"type":"ellipse","x":41,"y":44,"width":12,"height":15,"color":"#BDFBF0"},
        {"type":"ellipse","x":75,"y":44,"width":12,"height":15,"color":"#BDFBF0"},
        {"type":"ellipse","x":54,"y":76,"width":20,"height":5,"color":"#FFC179"},
        {"type":"ellipse","x":0,"y":91,"width":27,"height":20,"color":"#3AA79D"},
        {"type":"ellipse","x":101,"y":91,"width":27,"height":20,"color":"#3AA79D"}
      ]
    }
    """

    static let example = """
    {
      "name": "Нора", "width": 320, "height": 420,
      "shapes": [
        {"type":"path", "d":"M 79 406 L 85 275 Q 95 211 160 209 Q 224 211 235 275 L 241 406 Z", "gradient":{"type":"linear", "stops":[["#FA6B7F",0],["#842037",1]], "angle":90}},
        {"type":"ellipse", "x":90, "y":35, "width":140, "height":168, "color":"#302A33"},
        {"type":"ellipse", "x":105, "y":50, "width":110, "height":140, "color":"#F4C5A4"},
        {"type":"ellipse", "x":128, "y":106, "width":13, "height":18, "color":"#2A2028"},
        {"type":"ellipse", "x":179, "y":106, "width":13, "height":18, "color":"#2A2028"},
        {"type":"ellipse", "x":145, "y":152, "width":30, "height":8, "color":"#A64B56"},
        {"type":"ellipse", "x":45, "y":230, "width":48, "height":155, "color":"#F4C5A4"},
        {"type":"ellipse", "x":227, "y":230, "width":48, "height":155, "color":"#F4C5A4"}
      ]
    }
    """
}
