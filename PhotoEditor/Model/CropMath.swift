import CoreGraphics

enum CropAspect: String, CaseIterable, Identifiable {
    case free = "Free"
    case original = "Original"
    case square = "1:1"
    case fourThree = "4:3"
    case sixteenNine = "16:9"

    var id: String { rawValue }

    /// Width over height in normalized crop units, or nil when unconstrained.
    /// 4:3 and 16:9 follow the orientation of the image.
    func normalizedRatio(frame: CGSize) -> CGFloat? {
        guard frame.width > 0, frame.height > 0 else { return nil }
        let landscape = frame.width >= frame.height
        let pixelRatio: CGFloat
        switch self {
        case .free: return nil
        case .original: return 1
        case .square: pixelRatio = 1
        case .fourThree: pixelRatio = landscape ? 4.0 / 3 : 3.0 / 4
        case .sixteenNine: pixelRatio = landscape ? 16.0 / 9 : 9.0 / 16
        }
        return pixelRatio * frame.height / frame.width
    }
}

/// Which part of the crop rectangle is being dragged. -1, 0 or 1 on each axis; (0, 0) moves it.
struct CropHandle: Hashable {
    let x: Int
    let y: Int

    static let move = CropHandle(x: 0, y: 0)
    static let resizing: [CropHandle] = [-1, 0, 1].flatMap { x in
        [-1, 0, 1].map { CropHandle(x: x, y: $0) }
    }.filter { $0 != .move }
}

/// Crop rectangle editing in normalized, top-left-origin coordinates.
enum CropMath {
    static let minimumSide: CGFloat = 0.02

    /// The largest rectangle of the given ratio, centered as close to `center` as fits.
    static func largestRect(ratio: CGFloat, center: CGPoint) -> CGRect {
        let width = min(1, ratio)
        let height = width / ratio
        let x = min(max(center.x - width / 2, 0), 1 - width)
        let y = min(max(center.y - height / 2, 0), 1 - height)
        return CGRect(x: x, y: y, width: width, height: height)
    }

    /// Result of dragging `handle` of `start` by `delta`.
    static func drag(_ start: CGRect, handle: CropHandle, by delta: CGSize, ratio: CGFloat?) -> CGRect {
        if handle == .move {
            let x = min(max(start.minX + delta.width, 0), 1 - start.width)
            let y = min(max(start.minY + delta.height, 0), 1 - start.height)
            return CGRect(x: x, y: y, width: start.width, height: start.height)
        }

        // The side opposite the handle stays put; an axis without a handle stays centered.
        let anchorX = handle.x > 0 ? start.minX : handle.x < 0 ? start.maxX : start.midX
        let anchorY = handle.y > 0 ? start.minY : handle.y < 0 ? start.maxY : start.midY
        let maxWidth = handle.x > 0 ? 1 - anchorX : handle.x < 0 ? anchorX : 2 * min(anchorX, 1 - anchorX)
        let maxHeight = handle.y > 0 ? 1 - anchorY : handle.y < 0 ? anchorY : 2 * min(anchorY, 1 - anchorY)

        var width = start.width + CGFloat(handle.x) * delta.width
        var height = start.height + CGFloat(handle.y) * delta.height

        if let ratio {
            if handle.x == 0 {
                width = height * ratio
            } else if handle.y != 0 {
                width = max(width, height * ratio)
            }
            let largest = min(maxWidth, maxHeight * ratio)
            let smallest = min(max(minimumSide, minimumSide * ratio), largest)
            width = min(max(width, smallest), largest)
            height = width / ratio
        } else {
            width = min(max(width, min(minimumSide, maxWidth)), maxWidth)
            height = min(max(height, min(minimumSide, maxHeight)), maxHeight)
        }

        let x = handle.x > 0 ? anchorX : handle.x < 0 ? anchorX - width : anchorX - width / 2
        let y = handle.y > 0 ? anchorY : handle.y < 0 ? anchorY - height : anchorY - height / 2
        return CGRect(x: x, y: y, width: width, height: height)
    }
}
