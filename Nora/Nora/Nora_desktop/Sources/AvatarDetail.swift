import AppKit
import CoreImage

/// Normalized image coordinates, origin at top left. Eye keys follow screen order.
struct AvatarDetail: Codable {
    var contours: [String: [CGPoint]]?
    var expression, speech, rotation, brightness, contrast, feather: Double?
    func points(_ key: String) -> [CGPoint] {
        guard let p = contours?[key], p.count <= 128,
              p.allSatisfy({ (0...1).contains($0.x) && (0...1).contains($0.y) }) else { return [] }
        return p
    }

    func corrected(_ source: CGImage) -> CGImage {
        guard brightness != nil || contrast != nil || feather != nil else { return source }
        var image = CIImage(cgImage: source)
        let bounds = image.extent
        if let radius = feather, radius > 0 {
            let alpha = image.clampedToExtent().applyingGaussianBlur(sigma: min(3, radius))
            image = image.applyingFilter("CIBlendWithAlphaMask", parameters: [
                kCIInputBackgroundImageKey: CIImage.empty(), kCIInputMaskImageKey: alpha])
        }
        image = image.applyingFilter("CIColorControls", parameters: [
            kCIInputBrightnessKey: brightness ?? 0, kCIInputContrastKey: contrast ?? 1])
        return CIContext().createCGImage(image, from: bounds) ?? source
    }
}
