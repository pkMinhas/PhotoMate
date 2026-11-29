import AppKit
import CoreImage
import ImageIO
import Metal
import Testing
import UniformTypeIdentifiers
@testable import PhotoMate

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

    @Test(arguments: [ExportFormat.png, .jpeg], [true, false])
    func exportKeepsExifOnlyWhenAskedAndNeverLocation(format: ExportFormat, keep: Bool) throws {
        let image = try Fixture.load(Fixture.quadrants(), type: .jpeg, properties: [
            kCGImagePropertyOrientation: 6,
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFModel: "TestCam",
                                             kCGImagePropertyTIFFImageDescription: "At home"],
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: "2026:01:02 03:04:05",
                                             kCGImagePropertyExifExposureBiasValue: 0.5,
                                             kCGImagePropertyExifUserComment: "Near the lake"],
            kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 12.5,
                                            kCGImagePropertyGPSLatitudeRef: "N"],
            kCGImagePropertyIPTCDictionary: [kCGImagePropertyIPTCCity: "Somewhere"],
        ])
        var state = EditState()
        state.cropRect = CGRect(x: 0, y: 0, width: 0.5, height: 0.5)
        let data = try Exporter.encode(image, state: state, format: format, quality: 0.9, keepMetadata: keep)
        let (out, properties, _) = Fixture.decode(data)
        #expect(out.width == 20 && out.height == 40)
        #expect((properties[kCGImagePropertyOrientation] as? Int ?? 1) == 1)

        let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any]
        #expect(tiff?[kCGImagePropertyTIFFModel] as? String == (keep ? "TestCam" : nil))
        #expect(exif?[kCGImagePropertyExifDateTimeOriginal] as? String == (keep ? "2026:01:02 03:04:05" : nil))
        #expect((exif?[kCGImagePropertyExifExposureBiasValue] != nil) == keep)

        // Never, whatever the setting.
        #expect(properties[kCGImagePropertyGPSDictionary] == nil)
        #expect((properties[kCGImagePropertyIPTCDictionary] as? [CFString: Any])?[kCGImagePropertyIPTCCity] == nil)
        #expect(exif?[kCGImagePropertyExifUserComment] == nil)
        #expect(tiff?[kCGImagePropertyTIFFImageDescription] == nil)
        for text in ["Somewhere", "Near the lake", "At home"] {
            #expect(data.range(of: Data(text.utf8)) == nil, "\(text)")
        }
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

    @Test func overwriteOriginalReplacesTheSource() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func files() throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() }

        let jpg = folder.appendingPathComponent("a.JPEG")
        try Data("original".utf8).write(to: jpg)
        #expect(Exporter.overwriteTarget(for: jpg, format: .jpeg) == jpg)
        try Exporter.replaceOriginal(Data("new".utf8), source: jpg, target: jpg)
        #expect(try Data(contentsOf: jpg) == Data("new".utf8))

        let heic = folder.appendingPathComponent("b.heic")
        try Data("original".utf8).write(to: heic)
        let png = Exporter.overwriteTarget(for: heic, format: .png)
        #expect(png.lastPathComponent == "b.png")
        try Exporter.replaceOriginal(Data("new".utf8), source: heic, target: png)
        #expect(try files() == ["a.JPEG", "b.png"])

        // Another file already using the new name is left alone, and so is the original.
        let tiff = folder.appendingPathComponent("c.tiff")
        let taken = folder.appendingPathComponent("c.jpg")
        try Data("original".utf8).write(to: tiff)
        try Data("other".utf8).write(to: taken)
        #expect(Exporter.overwriteTarget(for: tiff, format: .jpeg) == taken)
        #expect(throws: ExportError.self) { try Exporter.replaceOriginal(Data("new".utf8), source: tiff, target: taken) }
        #expect(try files() == ["a.JPEG", "b.png", "c.jpg", "c.tiff"])
        #expect(try Data(contentsOf: taken) == Data("other".utf8))
    }

    /// A mask that keeps only the top left quadrant of an 80 by 40 image.
    private func topLeftMask() throws -> CIImage {
        let white = CIImage(color: .white).cropped(to: CGRect(x: 0, y: 20, width: 40, height: 20))
        let black = CIImage(color: .black).cropped(to: CGRect(x: 0, y: 0, width: 80, height: 40))
        return try BackgroundRemover.materialize(white.composited(over: black), size: CGSize(width: 80, height: 40))
    }

    @Test func removedBackgroundIsTransparentInPngAndWhiteInJpg() throws {
        let image = try Fixture.load(Fixture.quadrants())
        let mask = try topLeftMask()
        var state = EditState()
        state.backgroundRemoved = true
        let png = Fixture.decode(try Exporter.encode(image, state: state, mask: mask, format: .png, quality: 1)).0
        #expect(Fixture.pixel(png, 10, 10).near(255, 0, 0))
        #expect(Fixture.pixel(png, 60, 10).a == 0)
        #expect(Fixture.pixel(png, 10, 30).a == 0)
        let jpg = Fixture.decode(try Exporter.encode(image, state: state, mask: mask, format: .jpeg, quality: 1)).0
        #expect(Fixture.pixel(jpg, 10, 10).near(255, 0, 0, tolerance: 6))
        #expect(Fixture.pixel(jpg, 60, 30).near(255, 255, 255))
    }

    @Test func maskTurnsAndCropsWithTheImageAndIgnoresColorEdits() throws {
        let image = try Fixture.load(Fixture.quadrants())
        var state = EditState()
        state.backgroundRemoved = true
        state.rotate(clockwise: true)
        state.color.exposure = -50
        let out = Fixture.cgImage(RenderPipeline.render(image.full, state: state, mask: try topLeftMask()))
        // Top left turns to top right.
        #expect(Fixture.pixel(out, 30, 10).a == 255)
        #expect(Fixture.pixel(out, 10, 10).a == 0)
        #expect(Fixture.pixel(out, 30, 60).a == 0)
    }

    @Test func exportRefusesToIncludeARemovedBackground() throws {
        var state = EditState()
        state.backgroundRemoved = true
        let image = try Fixture.load(Fixture.quadrants())
        #expect(throws: ExportError.self) {
            try Exporter.encode(image, state: state, format: .png, quality: 1)
        }
    }

    @Test func onlySubjectsOverlappingAPersonAreKept() {
        // 1: a person holding something, 2: a separate object, 3: barely touched by a person.
        var labels = [UInt8](repeating: 0, count: 100 * 10)
        var person = [UInt8](repeating: 0, count: 50 * 5)
        for y in 0..<10 {
            for x in 0..<30 { labels[y * 100 + x] = 1 }
            for x in 40..<60 { labels[y * 100 + x] = 2 }
            for x in 70..<100 { labels[y * 100 + x] = 3 }
        }
        for y in 0..<5 {
            for x in 0..<8 { person[y * 50 + x] = 255 }   // about half of subject 1
            person[y * 50 + 35] = 255                     // a sliver of subject 3
        }
        let kept = BackgroundRemover.instancesOverlappingPeople(
            labels: ByteMap(width: 100, height: 10, pixels: labels),
            person: ByteMap(width: 50, height: 5, pixels: person))
        #expect(kept == IndexSet(integer: 1))
    }

    @Test func nearlyEmptyPersonMaskMeansNoPerson() {
        var pixels = [UInt8](repeating: 0, count: 10_000)
        #expect(!BackgroundRemover.hasPerson(ByteMap(width: 100, height: 100, pixels: pixels)))
        for i in 0..<500 { pixels[i] = 255 }
        #expect(BackgroundRemover.hasPerson(ByteMap(width: 100, height: 100, pixels: pixels)))
    }

    /// The steps after Vision: a small one-channel mask, enlarged, combined and stored.
    @Test func personMaskIsEnlargedUprightAndCombined() throws {
        var created: CVPixelBuffer?
        CVPixelBufferCreate(nil, 40, 30, kCVPixelFormatType_OneComponent8,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &created)
        let buffer = try #require(created)
        CVPixelBufferLockBaseAddress(buffer, [])
        let base = try #require(CVPixelBufferGetBaseAddress(buffer)).assumingMemoryBound(to: UInt8.self)
        let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
        for y in 0..<30 {
            for x in 0..<40 { base[y * rowBytes + x] = x < 20 && y < 15 ? 255 : 0 } // top left
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])

        // The photo has an edge where the mask does.
        let size = CGSize(width: 400, height: 300)
        let guide = CIImage(color: .white).cropped(to: CGRect(x: 0, y: 150, width: 200, height: 150))
            .composited(over: CIImage(color: .black).cropped(to: CGRect(origin: .zero, size: size)))
        let person = BackgroundRemover.upsample(buffer, guide: guide)
        #expect(person.extent == guide.extent)
        let other = CIImage(color: .white).cropped(to: CGRect(x: 300, y: 0, width: 100, height: 60))
            .composited(over: CIImage(color: .black).cropped(to: CGRect(origin: .zero, size: size)))
        let mask = try BackgroundRemover.materialize(BackgroundRemover.combine(person, other), size: size)

        let out = Fixture.cgImage(mask)
        #expect(out.width == 400 && out.height == 300)
        #expect(Fixture.pixel(out, 50, 50).r > 245)    // person, top left
        #expect(Fixture.pixel(out, 350, 270).r > 245)  // other subject, bottom right
        #expect(Fixture.pixel(out, 350, 50).r < 10)
        #expect(Fixture.pixel(out, 50, 250).r < 10)
    }

    /// Runs the real Vision requests on an image with nobody in it.
    @Test func visionFindsNoPersonInPlainShapes() throws {
        let image = try Fixture.load(Fixture.quadrants(width: 640, height: 480))
        #expect(try BackgroundRemover.mask(for: image.full) == nil)
    }

    /// A drawn figure is enough for Vision to report a person, which runs every step
    /// inside the sandboxed app. It says nothing about quality on photos.
    @Test func visionPipelineRunsWithAFigure() throws {
        let context = Fixture.bitmap(2000, 1500)
        context.setFillColor(CGColor(colorSpace: Fixture.sRGB, components: [0.45, 0.65, 0.85, 1])!)
        context.fill(CGRect(x: 0, y: 0, width: 2000, height: 1500))
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        ("🧍" as NSString).draw(at: NSPoint(x: 100, y: 80),
                              withAttributes: [.font: NSFont.systemFont(ofSize: 1100)])
        NSGraphicsContext.current = nil
        let image = CIImage(cgImage: context.makeImage()!)
        if let mask = try BackgroundRemover.mask(for: image) {
            #expect(mask.extent == image.extent)
        }
    }

    private func color(_ image: LoadedImage, filter: PhotoFilter, at x: Int, _ y: Int) -> Fixture.Pixel {
        var state = EditState()
        state.filter = filter
        return Fixture.pixel(render(image, state), x, y)
    }

    @Test func lookKernelsCompile() {
        #expect(LookKernels.isAvailable)
    }

    @Test func everyFilterLooksDifferent() throws {
        let image = try Fixture.load(Fixture.quadrants())
        let gray = try Fixture.load(Fixture.solid(0.3))
        let results = PhotoFilter.allCases.map { filter in
            [color(image, filter: filter, at: 10, 10), color(image, filter: filter, at: 70, 10),
             color(gray, filter: filter, at: 5, 5)]
        }
        for i in results.indices {
            for j in results.indices where i < j {
                #expect(results[i] != results[j], "\(PhotoFilter.allCases[i]) \(PhotoFilter.allCases[j])")
            }
        }
    }

    @Test(arguments: [PhotoFilter.blackAndWhite, .noir])
    func monochromeFiltersLeaveNoColor(filter: PhotoFilter) throws {
        let image = try Fixture.load(Fixture.quadrants())
        for (x, y) in [(10, 10), (70, 10), (10, 30)] {
            let p = color(image, filter: filter, at: x, y)
            #expect(abs(p.r - p.g) <= 2 && abs(p.g - p.b) <= 2, "\(p)")
        }
    }

    @Test func toneFiltersTintAsNamed() throws {
        let gray = try Fixture.load(Fixture.solid(0.6))
        let sepia = color(gray, filter: .sepia, at: 5, 5)
        #expect(sepia.r > sepia.g && sepia.g > sepia.b)
        let warm = color(gray, filter: .warmFilm, at: 5, 5)
        #expect(warm.r > warm.b + 8)
        let cool = color(gray, filter: .coolFilm, at: 5, 5)
        #expect(cool.b > cool.r + 5)
    }

    /// Average and spread of the green channel.
    private func statistics(_ image: CGImage) -> (mean: Double, spread: Double) {
        let values = stride(from: 0, to: image.height, by: 3).flatMap { y in
            stride(from: 0, to: image.width, by: 3).map { x in Double(Fixture.pixel(image, x, y).g) }
        }
        let mean = values.reduce(0, +) / Double(values.count)
        return (mean, (values.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(values.count)).squareRoot())
    }

    @Test func grainGrowsWithIntensityAndKeepsBrightness() throws {
        let image = try Fixture.load(Fixture.solid(0.5, width: 90, height: 90))
        var spreads: [Double] = []
        for intensity in [0, 30, 100] {
            var state = EditState()
            state.grain = intensity
            let result = statistics(render(image, state))
            #expect(abs(result.mean - 128) < 5)
            spreads.append(result.spread)
        }
        #expect(spreads[0] < 0.5)
        #expect(spreads[1] > 3 && spreads[2] > spreads[1] * 2, "\(spreads)")
    }

    @Test func grainIsRepeatableAndLeavesTransparencyAlone() throws {
        var state = EditState()
        state.grain = 100
        let clear = try Fixture.load(Fixture.solid(0, alpha: 0))
        #expect(Fixture.pixel(render(clear, state), 7, 7).a == 0)
        let gray = try Fixture.load(Fixture.solid(0.5))
        let first = render(gray, state), second = render(gray, state)
        for x in 0..<32 { #expect(Fixture.pixel(first, x, 9) == Fixture.pixel(second, x, 9)) }
    }

    /// The preview copy is smaller than the export; grain must scale with it.
    @Test func grainPatternMatchesBetweenSizes() throws {
        let large = CIImage(color: CIColor(red: 0.5, green: 0.5, blue: 0.5))
            .cropped(to: CGRect(x: 0, y: 0, width: 8000, height: 400))
        let small = large.cropped(to: CGRect(x: 0, y: 0, width: 4000, height: 200))
        var state = EditState()
        state.grain = 100
        let full = RenderPipeline.render(large, state: state)
        let half = RenderPipeline.render(small, state: state)
        let shrunk = full.transformed(by: CGAffineTransform(scaleX: 0.5, y: 0.5))
        let region = CGRect(x: 0, y: 0, width: 60, height: 60)
        let a = Fixture.cgImage(half.cropped(to: region)), b = Fixture.cgImage(shrunk.cropped(to: region))
        let difference = (5..<55).map { Double(abs(Fixture.pixel(a, $0, 20).g - Fixture.pixel(b, $0, 20).g)) }
        #expect(difference.reduce(0, +) / 50 < statistics(a).spread / 2)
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
