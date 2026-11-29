import AppKit
import CoreImage
import SwiftUI
import Testing
@testable import PhotoMate

/// Renders the README screenshots from an offscreen window. Skipped unless asked for. Needs a
/// landscape photo and a photo with a person, for background removal:
///
///     cp landscape.jpg ~/Library/Containers/local.photomate/Data/tmp/screenshot-source.jpg
///     cp person.jpg ~/Library/Containers/local.photomate/Data/tmp/screenshot-person.jpg
///     TEST_RUNNER_SCREENSHOTS=1 xcodebuild test -project PhotoMate.xcodeproj -scheme PhotoMate \
///         -destination 'platform=macOS' -only-testing:PhotoMateTests/ScreenshotTests
///
/// The images are written to ~/Library/Containers/local.photomate/Data/tmp/screenshots.
/// The app is sandboxed, so these files stay inside its container.
@MainActor
@Suite(.enabled(if: ProcessInfo.processInfo.environment["SCREENSHOTS"] != nil))
struct ScreenshotTests {
    static let size = CGSize(width: 1180, height: 760)
    static let tmp = FileManager.default.temporaryDirectory
    static let output = tmp.appendingPathComponent("screenshots")

    @Test func captureReadmeScreenshots() async throws {
        let image = try Self.load("screenshot-source.jpg")
        let person = try Self.load("screenshot-person.jpg")
        try FileManager.default.createDirectory(at: Self.output, withIntermediateDirectories: true)

        try await capture("main", image) { _ in }

        try await capture("crop", image) { model in
            model.beginCrop()
            model.cropDraft = CGRect(x: 0.1, y: 0.25, width: 0.62, height: 0.62)
        }

        try await capture("filters", image) { model in
            model.setFilter(.warmFilm)
            model.edit("Grain") { $0.grain = 35 }
            model.edit("Color") {
                $0.color.contrast = 12
                $0.color.shadows = 20
            }
        }

        try await capture("background-removed", person) { model in
            let message = await model.toggleBackground()
            #expect(message == nil, "\(message ?? "")")
        }
    }

    private static func load(_ name: String) throws -> LoadedImage {
        let url = tmp.appendingPathComponent(name)
        return try ImageLoader.load(data: Data(contentsOf: url), url: url)
    }

    private func capture(_ name: String, _ image: LoadedImage,
                         configure: (EditorModel) async throws -> Void) async throws {
        let model = EditorModel()
        model.load(image)
        let root = ContentView(model: model, openPanel: {}, open: { _ in }, export: {}, overwrite: {},
                               toggleBackground: {})
        let view = NSHostingView(rootView: root)
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: Self.size), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = view
        await settle()

        let canvas = try #require(Self.find(CanvasNSView.self, in: view))
        model.viewSize = canvas.bounds.size
        try await configure(model)
        await settle()

        // The Metal canvas does not draw into a cached bitmap, so it is hidden and its
        // image is rendered by the same pipeline underneath the rest of the window.
        canvas.isHidden = true
        let ui = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: ui)
        canvas.isHidden = false

        let scale = CGFloat(ui.pixelsWide) / view.bounds.width
        let out = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: ui.pixelsWide,
                                                pixelsHigh: ui.pixelsHigh, bitsPerSample: 8,
                                                samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        out.size = view.bounds.size
        let context = try #require(NSGraphicsContext(bitmapImageRep: out))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            NSColor.windowBackgroundColor.setFill()
            view.bounds.fill()
        }

        var frame = canvas.convert(canvas.bounds, to: view)
        if view.isFlipped { frame.origin.y = view.bounds.height - frame.maxY }
        let canvasImage = try renderCanvas(model, size: canvas.bounds.size, scale: scale)
        context.cgContext.draw(canvasImage, in: frame)
        ui.draw(in: view.bounds, from: .zero, operation: .sourceOver, fraction: 1,
                respectFlipped: false, hints: nil)
        NSGraphicsContext.restoreGraphicsState()

        let png = try #require(out.representation(using: .png, properties: [:]))
        try png.write(to: Self.output.appendingPathComponent(name + ".png"))
    }

    /// Mirrors CanvasNSView.draw.
    private func renderCanvas(_ model: EditorModel, size: CGSize, scale: CGFloat) throws -> CGImage {
        let image = try #require(model.image)
        let pixels = CGSize(width: size.width * scale, height: size.height * scale)
        let rect = CanvasLayout.imageRect(image: model.displaySize, view: size, zoom: model.zoom, pan: model.pan)
            .applying(CGAffineTransform(scaleX: scale, y: scale))
        let shown = RenderPipeline.render(image.full, state: model.state, mask: model.mask,
                                          applyCrop: !model.isCropping)
        let queue = try #require(MTLCreateSystemDefaultDevice()?.makeCommandQueue())
        let renderer = CanvasRenderer(commandQueue: queue)
        let composed = renderer.compose(shown, in: rect, size: pixels,
                                        background: CIColor(red: 0.12, green: 0.12, blue: 0.12),
                                        checkerSize: 8 * scale)
        let space = CGColorSpace(name: CGColorSpace.displayP3)!
        return try #require(renderer.context.createCGImage(composed, from: CGRect(origin: .zero, size: pixels),
                                                           format: .RGBA8, colorSpace: space))
    }

    private func settle() async {
        for _ in 0..<5 {
            try? await Task.sleep(for: .milliseconds(100))
        }
        (NSApp.windows.first?.contentView ?? NSView()).layoutSubtreeIfNeeded()
    }

    private static func find<T: NSView>(_ type: T.Type, in view: NSView) -> T? {
        if let match = view as? T { return match }
        for child in view.subviews {
            if let match = find(type, in: child) { return match }
        }
        return nil
    }
}
