import CoreImage
import ImageIO
import UniformTypeIdentifiers

/// EXIF data that an export may carry over. Location is never collected: the GPS and IPTC
/// blocks are not read, and neither are maker notes or free-text fields that could hold a place.
struct ImageMetadata: @unchecked Sendable {
    let properties: [CFString: Any]

    init(sourceProperties: [CFString: Any]) {
        var result: [CFString: Any] = [:]

        if let exif = sourceProperties[kCGImagePropertyExifDictionary] as? [CFString: Any] {
            // Left out: private or free-form data, and values that editing makes wrong.
            let excluded: Set<CFString> = [
                kCGImagePropertyExifMakerNote, kCGImagePropertyExifUserComment,
                kCGImagePropertyExifPixelXDimension, kCGImagePropertyExifPixelYDimension,
                kCGImagePropertyExifSubjectArea, kCGImagePropertyExifSubjectLocation,
                kCGImagePropertyExifColorSpace, kCGImagePropertyExifComponentsConfiguration,
                kCGImagePropertyExifCompressedBitsPerPixel,
            ]
            let kept = exif.filter { !excluded.contains($0.key) }
            if !kept.isEmpty { result[kCGImagePropertyExifDictionary] = kept }
        }

        if let tiff = sourceProperties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
            let wanted: Set<CFString> = [
                kCGImagePropertyTIFFMake, kCGImagePropertyTIFFModel, kCGImagePropertyTIFFSoftware,
                kCGImagePropertyTIFFDateTime, kCGImagePropertyTIFFArtist, kCGImagePropertyTIFFCopyright,
            ]
            let kept = tiff.filter { wanted.contains($0.key) }
            if !kept.isEmpty { result[kCGImagePropertyTIFFDictionary] = kept }
        }

        properties = result
    }
}

struct LoadedImage: Sendable {
    let url: URL
    /// Full resolution, upright.
    let full: CIImage
    /// Downscaled copy, held in memory, for responsive editing.
    let preview: CIImage
    let colorSpace: CGColorSpace
    let hasAlpha: Bool
    let metadata: ImageMetadata

    var size: CGSize { full.extent.size }
}

enum ImageLoadError: LocalizedError, Equatable {
    case raw, unsupported, damaged

    var errorDescription: String? {
        switch self {
        case .raw: "RAW images are not supported."
        case .unsupported: "This file type is not supported. Open a JPEG, PNG, HEIC or TIFF image."
        case .damaged: "The image could not be read. The file may be damaged."
        }
    }
}

enum ImageLoader {
    static let supportedTypes: [UTType] = [.jpeg, .png, .heic, .heif, .tiff]
    static let previewLongSide: CGFloat = 2560

    static func load(_ url: URL) throws -> LoadedImage {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }

        if let type = UTType(filenameExtension: url.pathExtension), type.conforms(to: .rawImage) {
            throw ImageLoadError.raw
        }
        // Read straight into memory; no copy of the file is made.
        let data = try Data(contentsOf: url)
        return try load(data: data, url: url)
    }

    static func load(data: Data, url: URL) throws -> LoadedImage {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, options),
              let identifier = CGImageSourceGetType(source),
              let type = UTType(identifier as String)
        else { throw ImageLoadError.unsupported }
        if type.conforms(to: .rawImage) { throw ImageLoadError.raw }
        guard supportedTypes.contains(where: { type.conforms(to: $0) }) else { throw ImageLoadError.unsupported }

        guard CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete,
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, options)
        else { throw ImageLoadError.damaged }

        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
        let orientationValue = properties[kCGImagePropertyOrientation] as? UInt32 ?? 1
        let orientation = CGImagePropertyOrientation(rawValue: orientationValue) ?? .up
        let full = RenderPipeline.atOrigin(CIImage(cgImage: cgImage).oriented(orientation))

        // Exports are RGB, so gray and CMYK sources fall back to sRGB.
        let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
        let sourceSpace = cgImage.colorSpace
        let colorSpace = sourceSpace.flatMap { $0.model == .rgb && $0.supportsOutput ? $0 : nil } ?? sRGB
        let hasAlpha = ![.none, .noneSkipFirst, .noneSkipLast].contains(cgImage.alphaInfo)

        return LoadedImage(url: url,
                           full: full,
                           preview: try makePreview(full, colorSpace: colorSpace),
                           colorSpace: colorSpace,
                           hasAlpha: hasAlpha,
                           metadata: ImageMetadata(sourceProperties: properties))
    }

    private static func makePreview(_ full: CIImage, colorSpace: CGColorSpace) throws -> CIImage {
        let longSide = max(full.extent.width, full.extent.height)
        let scale = min(1, previewLongSide / longSide)
        let size = CGSize(width: max(1, floor(full.extent.width * scale)),
                          height: max(1, floor(full.extent.height * scale)))
        let scaled = full.clampedToExtent()
            .transformed(by: CGAffineTransform(scaleX: size.width / full.extent.width,
                                               y: size.height / full.extent.height),
                         highQualityDownsample: true)
            .cropped(to: CGRect(origin: .zero, size: size))
        let context = CIContext(options: [.cacheIntermediates: false])
        guard let rendered = context.createCGImage(scaled, from: scaled.extent, format: .RGBA8,
                                                   colorSpace: colorSpace, deferred: false)
        else { throw ImageLoadError.damaged }
        return CIImage(cgImage: rendered)
    }
}
