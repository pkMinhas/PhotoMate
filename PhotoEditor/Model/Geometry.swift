import CoreGraphics
import Foundation

enum Geometry {
    /// Size after quarter turns and the slider angle, trimmed so that no empty corners show.
    /// The trimmed rectangle keeps the aspect ratio of the turned image.
    static func frameSize(source: CGSize, quarterTurns: Int, angleDegrees: Int) -> CGSize {
        let turned = quarterTurns % 2 == 0 ? source : CGSize(width: source.height, height: source.width)
        guard angleDegrees != 0, turned.width > 0, turned.height > 0 else { return turned }
        let radians = abs(Double(angleDegrees)) * .pi / 180
        let c = cos(radians), s = sin(radians)
        let w = turned.width, h = turned.height
        let scale = min(w / (w * c + h * s), h / (w * s + h * c))
        return CGSize(width: max(1, floor(w * scale)), height: max(1, floor(h * scale)))
    }

    /// Rotates a normalized top-left-origin rectangle along with its image by 90 degrees.
    static func rotated(_ r: CGRect, clockwise: Bool) -> CGRect {
        clockwise
            ? CGRect(x: 1 - r.maxY, y: r.minX, width: r.height, height: r.width)
            : CGRect(x: r.minY, y: 1 - r.maxX, width: r.height, height: r.width)
    }

    /// Whole-pixel crop rectangle, top-left origin, always at least one pixel and inside the frame.
    static func pixelRect(crop: CGRect, in frame: CGSize) -> CGRect {
        let x = min(max((crop.minX * frame.width).rounded(), 0), frame.width - 1)
        let y = min(max((crop.minY * frame.height).rounded(), 0), frame.height - 1)
        let maxX = min(max((crop.maxX * frame.width).rounded(), x + 1), frame.width)
        let maxY = min(max((crop.maxY * frame.height).rounded(), y + 1), frame.height)
        return CGRect(x: x, y: y, width: maxX - x, height: maxY - y)
    }
}
