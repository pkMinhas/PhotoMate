import CoreImage
import ImageIO
import UniformTypeIdentifiers

enum ExportFormat: String, CaseIterable, Identifiable, Sendable {
    case png = "PNG"
    case jpeg = "JPG"

    var id: String { rawValue }
    var type: UTType { self == .png ? .png : .jpeg }
    var fileExtension: String { self == .png ? "png" : "jpg" }
}

enum ExportError: LocalizedError {
    case renderFailed, overwritesSource, targetExists(String)

    var errorDescription: String? {
        switch self {
        case .renderFailed: "The image could not be exported."
        case .overwritesSource: "The original photo cannot be replaced. Choose a different name or folder."
        case .targetExists(let name): "A different file named \(name) already exists in this folder."
        }
    }
}

enum Exporter {
    /// Encodes the edited image in memory.
    static func encode(_ image: LoadedImage, state: EditState, mask: CIImage? = nil, format: ExportFormat,
                       quality: Double, keepMetadata: Bool = false) throws -> Data {
        // Never export the background when the edits say it is removed.
        if state.backgroundRemoved && mask == nil { throw ExportError.renderFailed }
        var output = RenderPipeline.render(image.full, state: state, mask: mask)
        let extent = output.extent
        let transparent = image.hasAlpha || state.backgroundRemoved
        let keepsAlpha = format == .png && transparent
        if format == .jpeg && transparent {
            output = output.composited(over: CIImage(color: .white).cropped(to: extent))
        }

        let context = CIContext(options: [.cacheIntermediates: false])
        guard let rendered = context.createCGImage(output, from: extent,
                                                   format: keepsAlpha ? .RGBA8 : .RGBX8,
                                                   colorSpace: image.colorSpace, deferred: false)
        else { throw ExportError.renderFailed }

        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, format.type.identifier as CFString, 1, nil)
        else { throw ExportError.renderFailed }
        var properties = keepMetadata ? image.metadata.properties : [:]
        if format == .jpeg {
            properties[kCGImageDestinationLossyCompressionQuality] = quality
        }
        CGImageDestinationAddImage(destination, rendered, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw ExportError.renderFailed }
        return data as Data
    }

    /// Writes directly to the chosen file. Not atomic, because that would create a temporary copy first.
    static func write(_ data: Data, to url: URL, source: URL) throws {
        if isSameFile(url, source) { throw ExportError.overwritesSource }
        try data.write(to: url, options: [])
    }

    static func isSameFile(_ a: URL, _ b: URL) -> Bool {
        func path(_ url: URL) -> String { url.resolvingSymlinksInPath().standardizedFileURL.path }
        if path(a) == path(b) { return true }
        // Catches differences in letter case and hard links.
        func identifier(_ url: URL) -> NSObject? {
            var fresh = url
            fresh.removeAllCachedResourceValues()
            return (try? fresh.resourceValues(forKeys: [.fileResourceIdentifierKey]))?
                .fileResourceIdentifier as? NSObject
        }
        guard let first = identifier(a), let second = identifier(b) else { return false }
        return first.isEqual(second)
    }

    // MARK: - Overwrite original

    /// PNG when the edited image has transparency, JPG otherwise.
    static func overwriteFormat(_ image: LoadedImage, state: EditState) -> ExportFormat {
        image.hasAlpha || state.backgroundRemoved ? .png : .jpeg
    }

    /// The original's own path when it already has the right type, otherwise its name with the new extension.
    static func overwriteTarget(for source: URL, format: ExportFormat) -> URL {
        let ext = source.pathExtension.lowercased()
        let matches = format == .png ? ext == "png" : ext == "jpg" || ext == "jpeg"
        return matches ? source : source.deletingPathExtension().appendingPathExtension(format.fileExtension)
    }

    /// Saves the edited image in place of the original. A file with a new name is written
    /// before the original is deleted, so a failure never leaves neither.
    static func replaceOriginal(_ data: Data, source: URL, target: URL) throws {
        if isSameFile(target, source) {
            try data.write(to: source, options: [])
            return
        }
        if FileManager.default.fileExists(atPath: target.path) {
            throw ExportError.targetExists(target.lastPathComponent)
        }
        try data.write(to: target, options: .withoutOverwriting)
        do {
            try FileManager.default.removeItem(at: source)
        } catch {
            try? FileManager.default.removeItem(at: target)
            throw error
        }
    }

    /// The sandbox refused access, which asking for the folder can fix.
    static func isPermissionError(_ error: Error) -> Bool {
        let error = error as NSError
        if error.domain == NSCocoaErrorDomain,
           [CocoaError.fileWriteNoPermission.rawValue, CocoaError.fileReadNoPermission.rawValue].contains(error.code) {
            return true
        }
        if error.domain == NSPOSIXErrorDomain, [EPERM, EACCES].contains(Int32(error.code)) { return true }
        if let underlying = error.userInfo[NSUnderlyingErrorKey] as? Error { return isPermissionError(underlying) }
        return false
    }
}
