import AppKit
import CoreImage
import SwiftUI
import Testing
@testable import PhotoMate

@MainActor
struct EditorModelTests {
    private func loaded() throws -> EditorModel {
        let model = EditorModel()
        model.load(try Fixture.load(Fixture.quadrants()))
        return model
    }

    @Test func eachEditUndoesAndRedoesSeparately() throws {
        let model = try loaded()
        #expect(!model.canUndo && !model.canRedo)
        model.rotate(clockwise: true)
        model.edit("Exposure") { $0.color.exposure = 10 }
        model.undo()
        #expect(model.state.color.exposure == 0 && model.state.quarterTurns == 1)
        model.undo()
        #expect(model.state == EditState() && !model.canUndo && model.canRedo)
        model.redo()
        model.redo()
        #expect(model.state.color.exposure == 10 && model.state.quarterTurns == 1 && !model.canRedo)
        model.undo()
        model.undo()
        model.redo()
        #expect(model.state.quarterTurns == 1 && model.state.color.exposure == 0)
    }

    @Test func aSliderDragIsOneStep() throws {
        let model = try loaded()
        model.beginInteraction("Rotate")
        for value in 1...20 { model.edit("Angle") { $0.angleDegrees = value } }
        model.endInteraction()
        model.undo()
        #expect(model.state.angleDegrees == 0 && !model.canUndo)
        model.redo()
        #expect(model.state.angleDegrees == 20)
    }

    @Test func clickWithoutChangeAddsNoStep() throws {
        let model = try loaded()
        model.beginInteraction("Rotate")
        model.endInteraction()
        model.edit("Exposure") { $0.color.exposure = 0 }
        #expect(!model.canUndo)
    }

    @Test func undoDuringAnUnfinishedDragStillWorks() throws {
        let model = try loaded()
        model.beginInteraction("Exposure")
        model.edit("Exposure") { $0.color.exposure = 30 }
        model.undo() // no release was reported
        #expect(model.state.color.exposure == 0 && model.canRedo)
        model.edit("Tint") { $0.color.tint = 5 }
        #expect(model.canUndo)
    }

    /// Press, several value changes, release: as AppKit delivers them, and one undo step.
    @Test func sliderPressToReleaseIsOneUndoStep() async throws {
        let model = try loaded()
        let slider = TrackingSlider(value: 0, minValue: -100, maxValue: 100, target: nil, action: nil)
        slider.onBegin = { model.beginInteraction("Exposure") }
        slider.onEnd = { model.endInteraction() }
        slider.onChange = { value in model.edit("Exposure") { $0.color.exposure = value } }
        func event(_ type: NSEvent.EventType) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(with: type, location: .zero, modifierFlags: [], timestamp: 0,
                                            windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1,
                                            pressure: 1))
        }
        slider.mouseDown(with: try event(.leftMouseDown))
        for value in [10.0, 20, 30] {
            slider.doubleValue = value
            slider.valueChanged()
        }
        slider.mouseUp(with: try event(.leftMouseUp))
        try await Task.sleep(for: .milliseconds(100))
        #expect(model.state.color.exposure == 30)
        model.undo()
        #expect(model.state.color.exposure == 0 && !model.canUndo)
    }

    @Test func editMenuUndoesAndRedoes() throws {
        let delegate = try #require(NSApp.delegate as? AppDelegate)
        delegate.model.load(try Fixture.load(Fixture.quadrants()))
        delegate.model.rotate(clockwise: true)
        let menu = try #require(NSApp.mainMenu?.items.compactMap(\.submenu).first { $0.title == "Edit" })
        func choose(_ title: String) {
            menu.update()
            menu.performActionForItem(at: menu.indexOfItem(withTitle: title))
        }
        choose("Undo")
        #expect(delegate.model.state.quarterTurns == 0)
        choose("Redo")
        #expect(delegate.model.state.quarterTurns == 1)
        delegate.model.markExported(delegate.model.state) // so quitting the test host does not prompt
    }

    @Test func commandSIsExport() throws {
        let items = NSApp.mainMenu?.items.compactMap(\.submenu).flatMap(\.items) ?? []
        let item = try #require(items.first { $0.keyEquivalent == "s" && $0.keyEquivalentModifierMask == .command })
        #expect(item.action == #selector(AppDelegate.exportImage(_:)))
    }

    @Test func commandShiftSIsOverwriteOriginal() throws {
        let items = NSApp.mainMenu?.items.compactMap(\.submenu).flatMap(\.items) ?? []
        let item = try #require(items.first { $0.action == #selector(AppDelegate.overwriteOriginal(_:)) })
        #expect(item.keyEquivalent == "S" && item.keyEquivalentModifierMask == [.command, .shift])
    }

    private func modelWithMask(_ find: @escaping @Sendable (CIImage) throws -> CIImage?) throws -> EditorModel {
        let model = EditorModel(findMask: find)
        model.load(try Fixture.load(Fixture.quadrants()))
        return model
    }

    @Test func backgroundRemovalAndRestoreAreSeparateUndoSteps() async throws {
        let model = try modelWithMask { CIImage(color: .white).cropped(to: $0.extent) }
        #expect(await model.toggleBackground() == nil)
        #expect(model.state.backgroundRemoved && model.mask != nil && model.hasUnexportedEdits)
        #expect(await model.toggleBackground() == nil)
        #expect(!model.state.backgroundRemoved)
        model.undo()
        #expect(model.state.backgroundRemoved)
        model.undo()
        #expect(!model.state.backgroundRemoved && !model.canUndo)
        model.redo()
        #expect(model.state.backgroundRemoved)
    }

    @Test func noPersonOrFailureLeavesTheImageUnchanged() async throws {
        let none = try modelWithMask { _ in nil }
        #expect(await none.toggleBackground()?.contains("No person") == true)
        let failing = try modelWithMask { _ in throw ExportError.renderFailed }
        #expect(await failing.toggleBackground() != nil)
        for model in [none, failing] {
            #expect(model.state == EditState() && !model.canUndo && !model.isRemovingBackground)
        }
    }

    @Test func resultForAPreviousImageIsDiscarded() async throws {
        let release = DispatchSemaphore(value: 0)
        let model = try modelWithMask {
            release.wait()
            return CIImage(color: .white).cropped(to: $0.extent)
        }
        let pending = Task { await model.toggleBackground() }
        while !model.isRemovingBackground { await Task.yield() }
        model.load(try Fixture.load(Fixture.quadrants()))
        release.signal()
        #expect(await pending.value == nil)
        #expect(model.mask == nil && model.state == EditState() && !model.isRemovingBackground)
    }

    @Test func metadataIsNotKeptUnlessAsked() {
        #expect(!ExportOptions().keepMetadata)
    }

    @Test func filterAndGrainUndoSeparately() throws {
        let model = try loaded()
        model.setFilter(.sepia)
        model.beginInteraction("Grain")
        for value in 1...40 { model.edit("Grain") { $0.grain = value } }
        model.endInteraction()
        model.resetColor()
        #expect(model.state.filter == .sepia && model.state.grain == 40)
        model.undo()
        #expect(model.state.grain == 0 && model.state.filter == .sepia)
        model.undo()
        #expect(model.state == EditState() && !model.canUndo)
    }

    @Test func filterBarFitsBelowTheImageAtTheMinimumWindowSize() throws {
        let view = NSHostingView(rootView: FilterBar(model: try loaded()).fixedSize())
        let available = ContentView.minimumSize.width - InspectorView.width - 1
        #expect(view.fittingSize.width <= available, "\(view.fittingSize)")
    }

    @Test func newEditClearsRedo() throws {
        let model = try loaded()
        model.rotate(clockwise: true)
        model.undo()
        model.edit("Tint") { $0.color.tint = 5 }
        #expect(!model.canRedo)
    }

    @Test func cropIsRecordedOnlyWhenApplied() throws {
        let model = try loaded()
        model.beginCrop()
        model.cropDraft = CGRect(x: 0, y: 0, width: 0.5, height: 1)
        #expect(!model.canUndo)
        model.cancelCrop()
        #expect(model.state == EditState() && !model.canUndo)
        model.beginCrop()
        model.cropDraft = CGRect(x: 0, y: 0, width: 0.5, height: 1)
        model.applyCrop()
        #expect(model.displaySize == CGSize(width: 40, height: 40))
        model.beginCrop()
        #expect(model.displaySize == CGSize(width: 80, height: 40)) // full image again
        model.undo()
        #expect(!model.isCropping && model.state == EditState())
    }

    @Test func rotatingWhileCroppingTurnsTheDraft() throws {
        let model = try loaded()
        model.beginCrop()
        model.cropDraft = CGRect(x: 0, y: 0, width: 0.25, height: 0.5)
        model.rotate(clockwise: true)
        #expect(model.cropDraft == CGRect(x: 0.5, y: 0, width: 0.5, height: 0.25))
    }

    @Test func warnsOnlyAboutUnexportedEdits() throws {
        let model = try loaded()
        #expect(!model.hasUnexportedEdits)
        model.rotate(clockwise: true)
        #expect(model.hasUnexportedEdits)
        model.markExported(model.state)
        #expect(!model.hasUnexportedEdits)
        model.rotate(clockwise: true)
        #expect(model.hasUnexportedEdits)
        model.load(try Fixture.load(Fixture.quadrants()))
        #expect(!model.hasUnexportedEdits && !model.canUndo)
    }

    @Test func allToolsFitAtTheMinimumWindowSize() throws {
        let model = try loaded()
        model.beginCrop()
        let view = NSHostingView(rootView: InspectorView(model: model))
        let toolbarHeight: CGFloat = 50
        #expect(view.fittingSize.height <= ContentView.minimumSize.height - toolbarHeight, "\(view.fittingSize)")
    }
}
