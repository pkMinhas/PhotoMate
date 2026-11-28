import CoreImage
import ImageIO
import Metal
import Testing
import UniformTypeIdentifiers
@testable import PhotoEditor

struct ImagingTests {
    private func render(_ image: LoadedImage, _ state: EditState) -> CGImage {
        Fixture.cgImage(RenderPipeline.render(image.full, state: state))
    }

    @Test func untouchedImageIsUnchanged() throws {
        let out = render(try Fixture.load(Fixture.quadrants()), EditState())
        #expect(Fixture.pixel(out, 10, 10).near(255, 0, 0))
        #expect(Fixture.pixel(out, 70, 10).near(0, 255, 0))
        #expect(Fixture.pixel(out, 10, 30).near(0, 0, 255))
    }

    @Test func rotateRightIsClockwise() throws {
        var state = EditState()
        state.rotate(clockwise: true)
        let out = render(try Fixture.load(Fixture.quadrants()), state)
        #expect(out.width == 40 && out.height == 80)
        #expect(Fixture.pixel(out, 10, 10).near(0, 0, 255)) // blue moves from bottom left to top left
        #expect(Fixture.pixel(out, 30, 10).near(255, 0, 0)) // red moves to top right
    }

    @Test func positiveAngleIsClockwiseAndLeavesNoEmptyCorners() throws {
        var state = EditState()
        state.angleDegrees = 20
        let image = try Fixture.load(Fixture.quadrants(width: 200, height: 200))
        let out = render(image, state)
        for (x, y) in [(0, 0), (out.width - 1, 0), (0, out.height - 1), (out.width - 1, out.height - 1)] {
            #expect(Fixture.pixel(out, x, y).a == 255)
        }
        // Clockwise: the top middle now shows what was left of center at the top, which is red.
        #expect(Fixture.pixel(out, out.width / 2, 5).near(255, 0, 0))
        #expect(Fixture.pixel(out, out.width / 2, out.height - 6).near(255, 255, 255))
    }

    @Test func cropUsesTopLeftOrigin() throws {
        var state = EditState()
        state.cropRect = CGRect(x: 0, y: 0.5, width: 0.5, height: 0.5)
        let out = render(try Fixture.load(Fixture.quadrants()), state)
        #expect(out.width == 40 && out.height == 20)
        #expect(Fixture.pixel(out, 5, 5).near(0, 0, 255))
    }

    @Test func exifOrientationIsApplied() throws {
        let image = try Fixture.load(Fixture.quadrants(), type: .jpeg, properties: [kCGImagePropertyOrientation: 6])
        #expect(image.size == CGSize(width: 40, height: 80))
    }

    @Test(arguments: [
        ("exposure", \ColorAdjustments.exposure), ("highlights", \ColorAdjustments.highlights),
        ("shadows", \ColorAdjustments.shadows),
    ])
    func positiveToneSlidersBrighten(name: String, keyPath: WritableKeyPath<ColorAdjustments, Int> & Sendable) throws {
        let level: CGFloat = name == "highlights" ? 0.75 : 0.25
        let image = try Fixture.load(Fixture.solid(level))
        let base = Fixture.pixel(render(image, EditState()), 16, 16).g
        var up = EditState(), down = EditState()
        up.color[keyPath: keyPath] = 100
        down.color[keyPath: keyPath] = -100
        #expect(Fixture.pixel(render(image, up), 16, 16).g > base + 15, "\(name)")
        #expect(Fixture.pixel(render(image, down), 16, 16).g < base - 15, "\(name)")
    }

    @Test func contrastPivotsAroundMidGray() throws {
        var state = EditState()
        state.color.contrast = 100
        let mid = try Fixture.load(Fixture.solid(0.5))
        let dark = try Fixture.load(Fixture.solid(0.25))
        #expect(Fixture.pixel(render(mid, state), 16, 16).near(128, 128, 128, tolerance: 4))
        #expect(Fixture.pixel(render(dark, state), 16, 16).g < 55)
    }

    @Test func saturationRemovesColor() throws {
        var state = EditState()
        state.color.saturation = -100
        let p = Fixture.pixel(render(try Fixture.load(Fixture.quadrants()), state), 10, 10)
        #expect(abs(p.r - p.g) <= 3 && abs(p.g - p.b) <= 3)
    }

    @Test func temperatureWarmsAndTintGoesMagenta() throws {
        let gray = try Fixture.load(Fixture.solid(0.5))
        var warm = EditState()
        warm.color.temperature = 60
        let w = Fixture.pixel(render(gray, warm), 16, 16)
        #expect(w.r > w.b + 10, "\(w)")
        var tint = EditState()
        tint.color.tint = 60
        let t = Fixture.pixel(render(gray, tint), 16, 16)
        #expect(t.g < t.r && t.g < t.b, "\(t)")
    }

    @Test func pngKeepsTransparencyAndJpgFillsWhite() throws {
        let clear = try Fixture.load(Fixture.solid(0, alpha: 0))
        #expect(clear.hasAlpha)
        let png = Fixture.decode(try Exporter.encode(clear, state: EditState(), format: .png, quality: 0.9))
        #expect(png.2 == UTType.png.identifier)
        #expect(Fixture.pixel(png.0, 16, 16).a == 0)
        let jpg = Fixture.decode(try Exporter.encode(clear, state: EditState(), format: .jpeg, quality: 0.9))
        #expect(jpg.2 == UTType.jpeg.identifier)
        #expect(Fixture.pixel(jpg.0, 16, 16).near(255, 255, 255))
    }

    @Test(arguments: [ExportFormat.png, .jpeg])
    func exportAppliesEditsKeepsCameraDataAndDropsLocation(format: ExportFormat) throws {
        let image = try Fixture.load(Fixture.quadrants(), type: .jpeg, properties: [
            kCGImagePropertyOrientation: 6,
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFModel: "TestCam"],
            kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 12.5,
                                            kCGImagePropertyGPSLatitudeRef: "N"],
            kCGImagePropertyIPTCDictionary: [kCGImagePropertyIPTCCity: "Somewhere"],
        ])
        var state = EditState()
        state.cropRect = CGRect(x: 0, y: 0, width: 0.5, height: 0.5)
        let (out, properties, _) = Fixture.decode(try Exporter.encode(image, state: state, format: format, quality: 0.9))
        #expect(out.width == 20 && out.height == 40)
        #expect(properties[kCGImagePropertyGPSDictionary] == nil)
        #expect((properties[kCGImagePropertyIPTCDictionary] as? [CFString: Any])?[kCGImagePropertyIPTCCity] == nil)
        #expect((properties[kCGImagePropertyOrientation] as? Int ?? 1) == 1)
        let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
        #expect(tiff?[kCGImagePropertyTIFFModel] as? String == "TestCam")
    }

    @Test func toneKernelCompiles() {
        #expect(ToneKernel.isAvailable)
    }

    @Test(arguments: [
        ColorAdjustments(), ColorAdjustments(highlights: 40), ColorAdjustments(shadows: 40),
        ColorAdjustments(contrast: 40), ColorAdjustments(saturation: 40),
        ColorAdjustments(temperature: 5), ColorAdjustments(tint: 5),
    ])
    func wideGamutColorsAreNotClipped(color: ColorAdjustments) throws {
        let p3 = CGColorSpace(name: CGColorSpace.displayP3)!
        func context() -> CGContext {
            CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0, space: p3,
                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        }
        let input = context()
        input.setFillColor(CGColor(colorSpace: p3, components: [1, 0, 0, 1])!)
        input.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        var state = EditState()
        state.color = color
        let image = try Fixture.load(input.makeImage()!)
        let out = Fixture.decode(try Exporter.encode(image, state: state, format: .png, quality: 1)).0
        #expect(out.colorSpace?.name == CGColorSpace.displayP3)
        let check = context()
        check.draw(out, in: CGRect(x: 0, y: 0, width: 8, height: 8))
        let bytes = check.data!.assumingMemoryBound(to: UInt8.self)
        // sRGB red would read as 234, 51, 35 here.
        #expect(bytes[0] >= 248 && bytes[1] <= 15 && bytes[2] <= 15, "\(bytes[0]) \(bytes[1]) \(bytes[2])")
    }

    @Test func unsupportedAndDamagedFilesAreRejected() {
        let url = URL(fileURLWithPath: "/nonexistent/x.png")
        #expect(throws: ImageLoadError.self) { try ImageLoader.load(data: Data("hello".utf8), url: url) }
        #expect(throws: ImageLoadError.self) {
            try ImageLoader.load(data: Fixture.data(Fixture.solid(0.5), type: .gif), url: url)
        }
        let header = Fixture.data(Fixture.quadrants()).prefix(16)
        #expect(throws: ImageLoadError.self) { try ImageLoader.load(data: header, url: url) }
        #expect(throws: ImageLoadError.raw) { try ImageLoader.load(URL(fileURLWithPath: "/nonexistent/a.dng")) }
    }

    @Test func sourceFileIsNeverOverwritten() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appendingPathComponent("photo.png")
        try Data("original".utf8).write(to: source)
        let link = folder.appendingPathComponent("link.png")
        try FileManager.default.linkItem(at: source, to: link)

        for target in [source, link] {
            #expect(throws: ExportError.self) { try Exporter.write(Data("new".utf8), to: target, source: source) }
        }
        #expect(try Data(contentsOf: source) == Data("original".utf8))

        let target = folder.appendingPathComponent("out.png")
        try Exporter.write(Data("new".utf8), to: target, source: source)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
                == ["link.png", "out.png", "photo.png"])
    }

    @Test func canvasDrawsTheImageUprightWhereAsked() throws {
        let device = try #require(MTLCreateSystemDefaultDevice())
        let queue = try #require(device.makeCommandQueue())
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 100,
                                                                  height: 100, mipmapped: false)
        descriptor.usage = [.shaderRead, .shaderWrite, .renderTarget]
        descriptor.storageMode = .shared
        let texture = try #require(device.makeTexture(descriptor: descriptor))
        let renderer = CanvasRenderer(commandQueue: queue)
        let image = try Fixture.load(Fixture.quadrants())
        let composed = renderer.compose(image.full, in: CGRect(x: 10, y: 10, width: 80, height: 40),
                                        size: CGSize(width: 100, height: 100),
                                        background: CIColor(red: 0, green: 0, blue: 0), checkerSize: 8)
        let buffer = try #require(queue.makeCommandBuffer())
        try renderer.render(composed, to: texture, commandBuffer: buffer, colorSpace: Fixture.sRGB)
        buffer.commit()
        buffer.waitUntilCompleted()

        func bgra(_ x: Int, _ y: Int) -> [UInt8] {
            var bytes = [UInt8](repeating: 0, count: 4)
            texture.getBytes(&bytes, bytesPerRow: 400, from: MTLRegionMake2D(x, y, 1, 1), mipmapLevel: 0)
            return bytes
        }
        #expect(bgra(20, 20) == [0, 0, 255, 255])  // red, near the top left
        #expect(bgra(20, 40) == [255, 0, 0, 255])  // blue below it
        #expect(bgra(20, 80) == [0, 0, 0, 255])    // background under the image
    }
}
