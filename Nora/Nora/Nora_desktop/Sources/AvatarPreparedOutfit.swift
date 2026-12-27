import Foundation
import ImageIO
import UniformTypeIdentifiers

struct AvatarPreparedOutfit {
    let scene: AvatarCode.Scene
    let folder: URL

    var poster: URL { folder.appendingPathComponent("avatar.png") }
    var idle: URL { folder.appendingPathComponent("idle", isDirectory: true) }

    func frame(_ index: Int) -> URL {
        folder.appendingPathComponent(String(format: "f%03d.png", index))
    }

    func discard() {
        try? FileManager.default.removeItem(at: folder)
    }

    func moveAnimation(to destination: URL) throws {
        guard let frames = scene.frames else { return }
        let files = FileManager.default
        try files.createDirectory(at: destination, withIntermediateDirectories: true)
        try files.moveItem(at: idle, to: destination.appendingPathComponent("idle", isDirectory: true))
        for index in frames.indices {
            let source = frame(index)
            try files.moveItem(at: source, to: destination.appendingPathComponent(source.lastPathComponent))
        }
    }

    static func prepare(_ input: String) throws -> AvatarPreparedOutfit {
        try Task.checkCancellation()
        let scene = try AvatarCode.parse(input)
        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let result = AvatarPreparedOutfit(scene: scene, folder: folder)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        do {
            if scene.frames != nil {
                try files.createDirectory(at: result.idle, withIntermediateDirectories: true)
            }
            for (index, shapes) in (scene.frames ?? [scene.firstFrame]).enumerated() {
                try Task.checkCancellation()
                let destination = scene.frames == nil ? result.poster : result.frame(index)
                guard let image = AvatarCode.render(scene, shapes: shapes),
                      let writer = CGImageDestinationCreateWithURL(destination as CFURL, UTType.png.identifier as CFString, 1, nil) else {
                    throw AvatarCode.Failure.invalid("Не удалось нарисовать кадр \(index + 1).")
                }
                CGImageDestinationAddImage(writer, image, nil)
                guard CGImageDestinationFinalize(writer) else {
                    throw AvatarCode.Failure.invalid("Не удалось сохранить PNG кадра \(index + 1).")
                }
                if scene.frames != nil {
                    try files.copyItem(at: destination, to: result.idle.appendingPathComponent(destination.lastPathComponent))
                }
            }
            if scene.frames != nil { try files.copyItem(at: result.frame(0), to: result.poster) }
            try Task.checkCancellation()
            return result
        } catch {
            result.discard()
            throw error
        }
    }
}
