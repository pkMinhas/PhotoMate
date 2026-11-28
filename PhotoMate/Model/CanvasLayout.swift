import CoreGraphics

/// Where the image sits on the canvas. View coordinates, top-left origin.
enum CanvasLayout {
    static let padding: CGFloat = 24
    static let zoomRange: ClosedRange<CGFloat> = 1...16

    /// View points per image pixel when the whole image fits.
    static func fitScale(image: CGSize, view: CGSize) -> CGFloat {
        guard image.width > 0, image.height > 0 else { return 1 }
        let width = max(view.width - 2 * padding, 1)
        let height = max(view.height - 2 * padding, 1)
        return min(width / image.width, height / image.height)
    }

    static func clampedPan(_ pan: CGSize, image: CGSize, view: CGSize, zoom: CGFloat) -> CGSize {
        let scale = fitScale(image: image, view: view) * zoom
        let x = max(0, (image.width * scale - view.width) / 2 + padding)
        let y = max(0, (image.height * scale - view.height) / 2 + padding)
        guard zoom > 1 else { return .zero }
        return CGSize(width: min(max(pan.width, -x), x), height: min(max(pan.height, -y), y))
    }

    static func imageRect(image: CGSize, view: CGSize, zoom: CGFloat, pan: CGSize) -> CGRect {
        let scale = fitScale(image: image, view: view) * zoom
        let size = CGSize(width: image.width * scale, height: image.height * scale)
        let pan = clampedPan(pan, image: image, view: view, zoom: zoom)
        return CGRect(x: (view.width - size.width) / 2 + pan.width,
                      y: (view.height - size.height) / 2 + pan.height,
                      width: size.width, height: size.height)
    }
}
