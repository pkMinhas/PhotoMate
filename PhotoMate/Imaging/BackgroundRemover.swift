import CoreImage
import CoreImage.CIFilterBuiltins
import Vision

/// One byte per pixel, rows from the top.
struct ByteMap: Sendable {
    let width: Int
    let height: Int
    let pixels: [UInt8]
}

/// Builds a mask that keeps people, and what they hold, and drops everything else.
///
/// Person segmentation alone tends to lose held objects, so it is combined with the
/// foreground subjects that overlap a person. Runs on device; the mask stays in memory.
enum BackgroundRemover {
    /// Below this share of the image, the person mask is treated as noise.
    static let minimumPersonShare = 0.001
    /// A foreground subject is kept when at least this share of it is a person.
    static let minimumOverlap = 0.1

    /// White keeps, black removes, same size as `image`. Nil when no person is found.
    static func mask(for image: CIImage) throws -> CIImage? {
        let handler = VNImageRequestHandler(ciImage: image, options: [:])

        let people = VNGeneratePersonSegmentationRequest()
        people.qualityLevel = .accurate
        people.outputPixelFormat = kCVPixelFormatType_OneComponent8
        try handler.perform([people])
        guard let personBuffer = people.results?.first?.pixelBuffer else { return nil }
        let person = byteMap(personBuffer)
        guard hasPerson(person) else { return nil }

        var keep = upsample(personBuffer, guide: image)

        let foreground = VNGenerateForegroundInstanceMaskRequest()
        try handler.perform([foreground])
        if let observation = foreground.results?.first {
            let selected = instancesOverlappingPeople(labels: byteMap(observation.instanceMask), person: person)
            if !selected.isEmpty {
                let buffer = try observation.generateScaledMaskForImage(forInstances: selected, from: handler)
                keep = combine(keep, scaled(maskImage(buffer), to: image.extent.size))
            }
        }
        return try materialize(keep, size: image.extent.size)
    }

    static func hasPerson(_ person: ByteMap) -> Bool {
        let count = person.pixels.reduce(into: 0) { if $1 > 127 { $0 += 1 } }
        return Double(count) > Double(person.pixels.count) * minimumPersonShare
    }

    /// `labels` holds 0 for background and an instance number elsewhere. The two maps may
    /// differ in size; both cover the whole image.
    static func instancesOverlappingPeople(labels: ByteMap, person: ByteMap) -> IndexSet {
        var area = [Int](repeating: 0, count: 256)
        var overlap = [Int](repeating: 0, count: 256)
        for y in 0..<labels.height {
            let personRow = (y * person.height / labels.height) * person.width
            for x in 0..<labels.width {
                let label = Int(labels.pixels[y * labels.width + x])
                guard label != 0 else { continue }
                area[label] += 1
                if person.pixels[personRow + x * person.width / labels.width] > 127 {
                    overlap[label] += 1
                }
            }
        }
        return IndexSet((1..<256).filter {
            area[$0] > 0 && Double(overlap[$0]) >= Double(area[$0]) * minimumOverlap
        })
    }

    /// Keeps whatever either mask keeps.
    static func combine(_ first: CIImage, _ second: CIImage) -> CIImage {
        let filter = CIFilter.maximumCompositing()
        filter.inputImage = first
        filter.backgroundImage = second
        return filter.outputImage?.cropped(to: first.extent) ?? first
    }

    /// Enlarges the person mask, following the edges in the photo.
    static func upsample(_ buffer: CVPixelBuffer, guide: CIImage) -> CIImage {
        let small = maskImage(buffer)
        let filter = CIFilter.edgePreserveUpsample()
        filter.inputImage = guide
        filter.smallImage = small
        return filter.outputImage?.cropped(to: guide.extent) ?? scaled(small, to: guide.extent.size)
    }

    /// Mask values are coverage, not color, so no color matching is applied.
    static func maskImage(_ buffer: CVPixelBuffer) -> CIImage {
        let gray = CIVector(x: 1, y: 0, z: 0, w: 0)
        let raw = CIImage(cvPixelBuffer: buffer, options: [.colorSpace: NSNull()])
        return raw
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": gray, "inputGVector": gray, "inputBVector": gray,
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 1),
            ])
            // The alpha bias would otherwise make the image infinitely large.
            .cropped(to: raw.extent)
    }

    private static func scaled(_ image: CIImage, to size: CGSize) -> CIImage {
        image.clampedToExtent()
            .transformed(by: CGAffineTransform(scaleX: size.width / image.extent.width,
                                               y: size.height / image.extent.height))
            .cropped(to: CGRect(origin: .zero, size: size))
    }

    /// Computes the mask once, so that later redraws do not repeat the work.
    static func materialize(_ mask: CIImage, size: CGSize) throws -> CIImage {
        let width = Int(size.width), height = Int(size.height)
        var data = Data(count: width * height)
        let context = CIContext(options: [.workingColorSpace: NSNull(), .cacheIntermediates: false])
        let destination = CIRenderDestination(bitmapData: data.withUnsafeMutableBytes { $0.baseAddress! },
                                              width: width, height: height, bytesPerRow: width, format: .R8)
        destination.colorSpace = nil
        // Bitmap rows run top to bottom.
        destination.isFlipped = true
        _ = try context.startTask(toRender: mask, to: destination).waitUntilCompleted()
        return CIImage(bitmapData: data, bytesPerRow: width, size: size, format: .L8, colorSpace: nil)
    }

    private static func byteMap(_ buffer: CVPixelBuffer) -> ByteMap {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
        let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
        var pixels = [UInt8]()
        pixels.reserveCapacity(width * height)
        if let base = CVPixelBufferGetBaseAddress(buffer)?.assumingMemoryBound(to: UInt8.self) {
            for y in 0..<height {
                pixels.append(contentsOf: UnsafeBufferPointer(start: base + y * rowBytes, count: width))
            }
        }
        return ByteMap(width: width, height: height, pixels: pixels)
    }
}
