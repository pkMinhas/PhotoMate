import AppKit
import SwiftUI

/// Whole-step slider. A drag is one interaction, and a double-click resets to zero.
/// Wraps NSSlider to see the mouse press and release that bracket a drag.
struct AdjustSlider: NSViewRepresentable {
    let label: String
    let value: Int
    let range: ClosedRange<Int>
    let isEnabled: Bool
    let onChange: (Int) -> Void
    let onBegin: () -> Void
    let onEnd: () -> Void

    func makeNSView(context: Context) -> TrackingSlider {
        let slider = TrackingSlider(value: Double(value), minValue: Double(range.lowerBound),
                                    maxValue: Double(range.upperBound), target: nil, action: nil)
        slider.target = slider
        slider.action = #selector(TrackingSlider.valueChanged)
        slider.isContinuous = true
        slider.controlSize = .small
        slider.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return slider
    }

    func updateNSView(_ slider: TrackingSlider, context: Context) {
        slider.onChange = onChange
        slider.onBegin = onBegin
        slider.onEnd = onEnd
        slider.isEnabled = isEnabled
        slider.setAccessibilityLabel(label)
        if Int(slider.doubleValue.rounded()) != value {
            slider.doubleValue = Double(value)
        }
    }
}

final class TrackingSlider: NSSlider {
    var onChange: (Int) -> Void = { _ in }
    var onBegin: () -> Void = {}
    var onEnd: () -> Void = {}

    @objc func valueChanged() {
        let rounded = doubleValue.rounded()
        doubleValue = rounded
        onChange(Int(rounded))
        if NSApp.currentEvent?.type == .leftMouseUp { finish() }
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        if event.clickCount == 2 {
            doubleValue = 0
            onChange(0)
            return
        }
        onBegin()
        // On macOS 26 this returns at once and the drag arrives as later events.
        super.mouseDown(with: event)
        if NSApp.currentEvent?.type == .leftMouseUp { finish() }
    }

    override func mouseUp(with event: NSEvent) {
        super.mouseUp(with: event)
        finish()
    }

    /// Deferred so that a final value change is still part of the drag. Safe to call twice.
    private func finish() {
        DispatchQueue.main.async { [weak self] in self?.onEnd() }
    }
}
