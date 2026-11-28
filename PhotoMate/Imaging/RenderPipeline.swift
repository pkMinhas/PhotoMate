import CoreImage
import CoreImage.CIFilterBuiltins

/// Turns a source image and edit settings into the image to show or export.
/// Input and output extents start at the origin.
enum RenderPipeline {
    /// - Parameter mask: the background removal mask, at any resolution. Used only when
    ///   the state asks for removal.
    static func render(_ source: CIImage, state: EditState, mask: CIImage? = nil,
                       applyCrop: Bool = true) -> CIImage {
        var image = source
        if state.backgroundRemoved, let mask {
            image = removeBackground(image, mask: mask)
        }
        image = adjustColor(image, state.color)
        image = LookKernels.apply(state.filter, to: image)
        image = rotate(image, quarterTurns: state.quarterTurns, angleDegrees: state.angleDegrees)
        if applyCrop, state.cropRect != EditState.fullCrop {
            image = crop(image, to: state.cropRect)
        }
        // Last, so that grain is never resampled by rotation.
        return LookKernels.grain(image, intensity: state.grain,
                                 sourceLongSide: max(source.extent.width, source.extent.height))
    }

    /// Makes everything the mask leaves black transparent.
    static func removeBackground(_ source: CIImage, mask: CIImage) -> CIImage {
        let filter = CIFilter.blendWithRedMask()
        filter.inputImage = source
        filter.backgroundImage = CIImage.empty()
        filter.maskImage = mask.transformed(by: CGAffineTransform(
            scaleX: source.extent.width / mask.extent.width,
            y: source.extent.height / mask.extent.height))
        return filter.outputImage?.cropped(to: source.extent) ?? source
    }

    static func adjustColor(_ source: CIImage, _ color: ColorAdjustments) -> CIImage {
        var image = source

        if color.exposure != 0 {
            let filter = CIFilter.exposureAdjust()
            filter.inputImage = image
            filter.ev = Float(color.exposure) / 50
            image = filter.outputImage ?? image
        }

        if color.highlights != 0 || color.shadows != 0 || color.contrast != 0 || color.saturation != 0 {
            image = ToneKernel.apply(to: image, color: color)
        }

        if color.temperature != 0 || color.tint != 0 {
            let filter = CIFilter.temperatureAndTint()
            filter.inputImage = image
            filter.neutral = CIVector(x: 6500 + CGFloat(color.temperature) * 30, y: CGFloat(color.tint))
            filter.targetNeutral = CIVector(x: 6500, y: 0)
            image = filter.outputImage ?? image
        }

        return image.cropped(to: source.extent)
    }

    static func rotate(_ source: CIImage, quarterTurns: Int, angleDegrees: Int) -> CIImage {
        let orientations: [CGImagePropertyOrientation] = [.up, .right, .down, .left]
        var image = source
        if quarterTurns % 4 != 0 {
            image = atOrigin(image.oriented(orientations[quarterTurns % 4]))
        }
        guard angleDegrees != 0 else { return image }

        let size = image.extent.size
        let frame = Geometry.frameSize(source: size, quarterTurns: 0, angleDegrees: angleDegrees)
        // Core Image has y pointing up, so a clockwise turn is a negative angle.
        let transform = CGAffineTransform(translationX: frame.width / 2, y: frame.height / 2)
            .rotated(by: -CGFloat(angleDegrees) * .pi / 180)
            .translatedBy(x: -size.width / 2, y: -size.height / 2)
        return image.clampedToExtent()
            .transformed(by: transform)
            .cropped(to: CGRect(origin: .zero, size: frame))
    }

    static func crop(_ image: CIImage, to normalized: CGRect) -> CIImage {
        let frame = image.extent.size
        let rect = Geometry.pixelRect(crop: normalized, in: frame)
        let flipped = CGRect(x: rect.minX, y: frame.height - rect.maxY, width: rect.width, height: rect.height)
        return atOrigin(image.cropped(to: flipped))
    }

    static func atOrigin(_ image: CIImage) -> CIImage {
        image.transformed(by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY))
    }
}
