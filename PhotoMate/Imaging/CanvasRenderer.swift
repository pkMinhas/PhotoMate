import CoreImage
import Metal

/// Draws the edited image and its backdrop into a Metal texture.
struct CanvasRenderer {
    let context: CIContext

    init(commandQueue: MTLCommandQueue) {
        context = CIContext(mtlCommandQueue: commandQueue, options: [.cacheIntermediates: false])
    }

    /// - Parameters:
    ///   - rect: where the image goes, in pixels with a top-left origin.
    ///   - size: drawable size in pixels.
    func compose(_ image: CIImage?, in rect: CGRect, size: CGSize, background: CIColor,
                 checkerSize: CGFloat) -> CIImage {
        let bounds = CGRect(origin: .zero, size: size)
        let backdrop = CIImage(color: background).cropped(to: bounds)
        guard let image, rect.width > 0, rect.height > 0 else { return backdrop }

        let target = CGRect(x: rect.minX, y: size.height - rect.maxY, width: rect.width, height: rect.height)
        let placed = image
            .transformed(by: CGAffineTransform(scaleX: target.width / image.extent.width,
                                               y: target.height / image.extent.height))
            .transformed(by: CGAffineTransform(translationX: target.minX, y: target.minY))

        // Checkerboard shows through any transparent areas.
        let checker = CIFilter(name: "CICheckerboardGenerator", parameters: [
            "inputCenter": CIVector(x: target.minX, y: target.minY),
            "inputColor0": CIColor(red: 0.8, green: 0.8, blue: 0.8),
            "inputColor1": CIColor(red: 0.6, green: 0.6, blue: 0.6),
            "inputWidth": checkerSize,
            "inputSharpness": 1,
        ])?.outputImage?.cropped(to: target) ?? backdrop

        return placed.composited(over: checker.composited(over: backdrop)).cropped(to: bounds)
    }

    func render(_ image: CIImage, to texture: MTLTexture, commandBuffer: MTLCommandBuffer,
                colorSpace: CGColorSpace) throws {
        let destination = CIRenderDestination(mtlTexture: texture, commandBuffer: commandBuffer)
        destination.colorSpace = colorSpace
        // Texture rows run top to bottom while Core Image runs bottom to top.
        destination.isFlipped = true
        _ = try context.startTask(toRender: image, to: destination)
    }
}
