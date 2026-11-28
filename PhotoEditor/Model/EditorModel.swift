import CoreGraphics
import Foundation
import Observation

/// Current image, edits and undo history. Everything here lives in memory only.
@MainActor
@Observable
final class EditorModel {
    private(set) var image: LoadedImage?
    private(set) var state = EditState()
    private(set) var exportedState = EditState()

    private(set) var isCropping = false
    var cropDraft = EditState.fullCrop
    private(set) var cropAspect = CropAspect.free

    private(set) var zoom: CGFloat = 1
    private(set) var pan = CGSize.zero
    var viewSize = CGSize.zero

    var isBusy = false

    @ObservationIgnored let undoManager = UndoManager()
    /// Bumped whenever the history changes, so views re-read canUndo and canRedo.
    private var historyVersion = 0
    @ObservationIgnored private var interaction: (start: EditState, name: String)?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    init() {
        undoManager.groupsByEvent = false
        let names: [Notification.Name] = [.NSUndoManagerDidUndoChange, .NSUndoManagerDidRedoChange,
                                          .NSUndoManagerDidCloseUndoGroup]
        observers = names.map { name in
            NotificationCenter.default.addObserver(forName: name, object: undoManager, queue: nil) { [weak self] _ in
                MainActor.assumeIsolated { self?.historyVersion += 1 }
            }
        }
    }

    var canUndo: Bool { _ = historyVersion; return undoManager.canUndo }
    var canRedo: Bool { _ = historyVersion; return undoManager.canRedo }

    var hasUnexportedEdits: Bool {
        image != nil && state != exportedState && state != EditState()
    }

    /// Pixel size of the rotated image before cropping.
    var frameSize: CGSize {
        guard let image else { return .zero }
        return Geometry.frameSize(source: image.size, quarterTurns: state.quarterTurns,
                                  angleDegrees: state.angleDegrees)
    }

    /// Pixel size of what the canvas shows. While cropping that is the whole frame.
    var displaySize: CGSize {
        isCropping ? frameSize : Geometry.pixelRect(crop: state.cropRect, in: frameSize).size
    }

    func load(_ newImage: LoadedImage) {
        image = newImage
        state = EditState()
        exportedState = EditState()
        interaction = nil
        isCropping = false
        cropAspect = .free
        undoManager.removeAllActions()
        historyVersion += 1
        fit()
    }

    func markExported(_ exported: EditState) {
        exportedState = exported
    }

    // MARK: - Editing

    /// Applies an edit. Outside an interaction each change is its own undo step.
    func edit(_ name: String, _ change: (inout EditState) -> Void) {
        guard image != nil else { return }
        var next = state
        change(&next)
        guard next != state else { return }
        let previous = state
        state = next
        if interaction == nil { register(previous, name: name) }
    }

    /// Starts a continuous change, such as a slider drag, that undoes as one step.
    func beginInteraction(_ name: String) {
        guard image != nil else { return }
        endInteraction() // in case a release was never reported
        interaction = (state, name)
    }

    /// Safe to call when no interaction is open.
    func endInteraction() {
        guard let (start, name) = interaction else { return }
        interaction = nil
        if start != state { register(start, name: name) }
    }

    func rotate(clockwise: Bool) {
        endInteraction()
        let before = state
        edit("Rotate") { $0.rotate(clockwise: clockwise) }
        if isCropping, state != before {
            cropDraft = Geometry.rotated(cropDraft, clockwise: clockwise)
            // The preset follows the image orientation, so the turned rectangle still matches it.
        }
        fit()
    }

    func resetColor() {
        endInteraction()
        edit("Reset Color") { $0.color = ColorAdjustments() }
    }

    func undo() {
        endInteraction()
        if undoManager.canUndo { undoManager.undo() }
    }

    func redo() {
        endInteraction()
        if undoManager.canRedo { undoManager.redo() }
    }

    private func register(_ previous: EditState, name: String) {
        undoManager.beginUndoGrouping()
        undoManager.registerUndo(withTarget: self) { model in
            MainActor.assumeIsolated { model.restore(previous, name: name) }
        }
        undoManager.setActionName(name)
        undoManager.endUndoGrouping()
    }

    private func restore(_ previous: EditState, name: String) {
        let current = state
        interaction = nil
        isCropping = false
        state = previous
        register(current, name: name)
        fit()
    }

    // MARK: - Crop

    func beginCrop() {
        guard image != nil, !isCropping else { return }
        cropDraft = state.cropRect
        cropAspect = .free
        isCropping = true
        fit()
    }

    func setCropAspect(_ aspect: CropAspect) {
        beginCrop()
        cropAspect = aspect
        if let ratio = aspect.normalizedRatio(frame: frameSize) {
            cropDraft = CropMath.largestRect(ratio: ratio, center: CGPoint(x: cropDraft.midX, y: cropDraft.midY))
        }
    }

    func applyCrop() {
        guard isCropping else { return }
        endInteraction()
        isCropping = false
        let draft = cropDraft
        edit("Crop") { $0.cropRect = draft }
        fit()
    }

    func cancelCrop() {
        guard isCropping else { return }
        isCropping = false
        fit()
    }

    // MARK: - Zoom and pan

    func fit() {
        zoom = 1
        pan = .zero
    }

    func zoomBy(_ factor: CGFloat) {
        guard image != nil, !isCropping else { return }
        let next = min(max(zoom * factor, CanvasLayout.zoomRange.lowerBound), CanvasLayout.zoomRange.upperBound)
        let applied = next / zoom
        zoom = next
        panTo(CGSize(width: pan.width * applied, height: pan.height * applied))
    }

    func panBy(x: CGFloat, y: CGFloat) {
        guard image != nil, !isCropping else { return }
        panTo(CGSize(width: pan.width + x, height: pan.height + y))
    }

    private func panTo(_ target: CGSize) {
        pan = CanvasLayout.clampedPan(target, image: displaySize, view: viewSize, zoom: zoom)
    }
}
