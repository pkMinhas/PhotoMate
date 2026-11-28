import CoreImage
import ImageIO
import UniformTypeIdentifiers
@testable import PhotoEditor

/// Synthetic images only; no real photos are used.
enum Fixture {
    static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

    struct Pixel: Equatable {
        let r, g, b, a: Int
        func near(_ r: Int, _ g: Int, _ b: Int, _ a: Int = 255, tolerance: Int = 3) -> Bool {
            abs(self.r - r) <= tolerance && abs(self.g - g) <= tolerance
                && abs(self.b - b) <= tolerance && abs(self.a - a) <= tolerance
        }
    }

    /// Draws with a top-left origin: quadrants are red, green (top) and blue, white (bottom).
    static func quadrants(width: Int = 80, height: Int = 40) -> CGImage {
        let context = bitmap(width, height)
        let w = CGFloat(width) / 2, h = CGFloat(height) / 2
        let fills: [(CGRect, [CGFloat])] = [
            (CGRect(x: 0, y: h, width: w, height: h), [1, 0, 0, 1]),
            (CGRect(x: w, y: h, width: w, height: h), [0, 1, 0, 1]),
            (CGRect(x: 0, y: 0, width: w, height: h), [0, 0, 1, 1]),
            (CGRect(x: w, y: 0, width: w, height: h), [1, 1, 1, 1]),
        ]
        for (rect, color) in fills {
            context.setFillColor(CGColor(colorSpace: sRGB, components: color)!)
            context.fill(rect)
        }
        return context.makeImage()!
    }

    static func solid(_ level: CGFloat, alpha: CGFloat = 1, width: Int = 32, height: Int = 32) -> CGImage {
        let context = bitmap(width, height)
        context.setFillColor(CGColor(colorSpace: sRGB, components: [level, level, level, alpha])!)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()!
    }

    static func bitmap(_ width: Int, _ height: Int) -> CGContext {
        CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                  space: sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    }

    static func data(_ image: CGImage, type: UTType = .png, properties: [CFString: Any] = [:]) -> Data {
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        precondition(CGImageDestinationFinalize(destination))
        return data as Data
    }

    static func load(_ image: CGImage, type: UTType = .png, properties: [CFString: Any] = [:]) throws -> LoadedImage {
        try ImageLoader.load(data: data(image, type: type, properties: properties),
                             url: URL(fileURLWithPath: "/nonexistent/source.png"))
    }

    /// Pixel at a top-left-origin position.
    static func pixel(_ image: CGImage, _ x: Int, _ y: Int) -> Pixel {
        let context = bitmap(image.width, image.height)
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let bytes = context.data!.assumingMemoryBound(to: UInt8.self)
        let offset = y * context.bytesPerRow + x * 4
        return Pixel(r: Int(bytes[offset]), g: Int(bytes[offset + 1]), b: Int(bytes[offset + 2]),
                     a: Int(bytes[offset + 3]))
    }

    static func cgImage(_ image: CIImage) -> CGImage {
        CIContext().createCGImage(image, from: image.extent, format: .RGBA8, colorSpace: sRGB)!
    }

    static func decode(_ data: Data) -> (CGImage, [CFString: Any], String) {
        let source = CGImageSourceCreateWithData(data as CFData, nil)!
        return (CGImageSourceCreateImageAtIndex(source, 0, nil)!,
                CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as! [CFString: Any],
                CGImageSourceGetType(source)! as String)
    }
}
