import AppKit
import MetalKit
import SwiftUI

struct CanvasView: NSViewRepresentable {
    let model: EditorModel
    let open: (URL) -> Void

    func makeNSView(context: Context) -> CanvasNSView {
        CanvasNSView(model: model, open: open)
    }

    func updateNSView(_ view: CanvasNSView, context: Context) {
        // Reading these here makes SwiftUI redraw the canvas when any of them change.
        _ = (model.image?.url, model.state, model.isCropping, model.zoom, model.pan)
        view.needsDisplay = true
    }
}

final class CanvasNSView: MTKView {
    private let model: EditorModel
    private let open: (URL) -> Void
    private let commandQueue: MTLCommandQueue?
    private let renderer: CanvasRenderer?
    private let displaySpace = CGColorSpace(name: CGColorSpace.displayP3)!

    init(model: EditorModel, open: @escaping (URL) -> Void) {
        self.model = model
        self.open = open
        let device = MTLCreateSystemDefaultDevice()
        commandQueue = device?.makeCommandQueue()
        renderer = commandQueue.map { CanvasRenderer(commandQueue: $0) }
        super.init(frame: .zero, device: device)
        isPaused = true
        enableSetNeedsDisplay = true
        framebufferOnly = false
        colorPixelFormat = .bgra8Unorm
        (layer as? CAMetalLayer)?.colorspace = displaySpace
        registerForDraggedTypes([.fileURL])
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("Image canvas")
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        // Deferred so the model is not mutated during a SwiftUI layout pass.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            model.viewSize = bounds.size
        }
        needsDisplay = true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let renderer, let drawable = currentDrawable,
              let commandBuffer = commandQueue?.makeCommandBuffer(),
              bounds.width > 0, bounds.height > 0
        else { return }

        let size = drawableSize
        let backing = size.width / bounds.width
        var shown: CIImage?
        var rect = CGRect.zero

        if let image = model.image {
            let layout = CanvasLayout.imageRect(image: model.displaySize, view: bounds.size,
                                                zoom: model.zoom, pan: model.pan)
            rect = layout.applying(CGAffineTransform(scaleX: backing, y: backing))
            // The preview copy is enough until the screen needs more detail than it holds.
            let needed = rect.width / max(model.displaySize.width, 1)
            let available = image.preview.extent.width / image.full.extent.width
            let source = needed <= available ? image.preview : image.full
            shown = RenderPipeline.render(source, state: model.state, mask: model.mask,
                                          applyCrop: !model.isCropping)
        }

        let composed = renderer.compose(shown, in: rect, size: size, background: backgroundColor(),
                                        checkerSize: 8 * backing)
        do {
            try renderer.render(composed, to: drawable.texture, commandBuffer: commandBuffer,
                                colorSpace: displaySpace)
        } catch {
            NSLog("Canvas render failed: %@", error.localizedDescription)
        }
        commandBuffer.present(drawable)
        commandBuffer.commit()
    }

    private func backgroundColor() -> CIColor {
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let level: CGFloat = dark ? 0.12 : 0.88
        return CIColor(red: level, green: level, blue: level)
    }

    // MARK: - Zoom and pan

    override func magnify(with event: NSEvent) {
        model.zoomBy(1 + event.magnification)
    }

    override func scrollWheel(with event: NSEvent) {
        model.panBy(x: event.scrollingDeltaX, y: event.scrollingDeltaY)
    }

    override func mouseDragged(with event: NSEvent) {
        model.panBy(x: event.deltaX, y: event.deltaY)
    }

    // MARK: - Drag and drop

    /// Only files that already exist on disk; file promises would require writing a copy.
    private func droppedURL(_ info: NSDraggingInfo) -> URL? {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL]
        return urls?.count == 1 ? urls?.first : nil
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        droppedURL(sender) != nil && !model.isBusy ? .copy : []
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let url = droppedURL(sender), !model.isBusy else { return false }
        // Finish the drag before any dialog appears.
        DispatchQueue.main.async { [open] in open(url) }
        return true
    }
}
