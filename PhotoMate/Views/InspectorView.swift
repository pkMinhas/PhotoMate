import SwiftUI

/// All editing tools, always visible.
struct InspectorView: View {
    let model: EditorModel
    var toggleBackground: () -> Void = {}

    private static let colorSliders: [(String, WritableKeyPath<ColorAdjustments, Int>)] = [
        ("Exposure", \.exposure), ("Contrast", \.contrast), ("Highlights", \.highlights),
        ("Shadows", \.shadows), ("Saturation", \.saturation), ("Temperature", \.temperature),
        ("Tint", \.tint),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            section("Crop") {
                Picker("Aspect", selection: Binding(get: { model.cropAspect },
                                                    set: { model.setCropAspect($0) })) {
                    ForEach(CropAspect.allCases) { Text($0.rawValue).tag($0) }
                }
                HStack {
                    if model.isCropping {
                        Button("Apply") { model.applyCrop() }
                            .keyboardShortcut(.defaultAction)
                        Button("Cancel") { model.cancelCrop() }
                            .keyboardShortcut(.cancelAction)
                    } else {
                        Button("Crop", systemImage: "crop") { model.beginCrop() }
                            .keyboardShortcut("c", modifiers: [])
                    }
                }
            }
            Divider()
            section("Rotate") {
                HStack {
                    Button("90° Left", systemImage: "rotate.left") { model.rotate(clockwise: false) }
                    Button("90° Right", systemImage: "rotate.right") { model.rotate(clockwise: true) }
                }
                sliderRow("Angle", value: model.state.angleDegrees, range: EditState.angleRange,
                          suffix: "°", undoName: "Rotate") { state, value in state.angleDegrees = value }
            }
            Divider()
            section("Color") {
                ForEach(Self.colorSliders, id: \.0) { name, keyPath in
                    sliderRow(name, value: model.state.color[keyPath: keyPath], range: ColorAdjustments.range,
                              suffix: "", undoName: name) { state, value in state.color[keyPath: keyPath] = value }
                }
                Button("Reset Color") { model.resetColor() }
                    .disabled(model.state.color == ColorAdjustments())
            }
            Divider()
            section("Background") {
                HStack {
                    Button(model.state.backgroundRemoved ? "Restore" : "Remove",
                           systemImage: model.state.backgroundRemoved ? "arrow.counterclockwise" : "person.crop.rectangle") {
                        toggleBackground()
                    }
                    .disabled(model.isRemovingBackground)
                    if model.isRemovingBackground {
                        ProgressView().controlSize(.small)
                        Text("Removing…").foregroundStyle(.secondary)
                    }
                }
            }
        }
        .padding(16)
        .frame(width: InspectorView.width, alignment: .leading)
        .disabled(model.image == nil || model.isBusy)
    }

    static let width: CGFloat = 280

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            content()
        }
    }

    private func sliderRow(_ label: String, value: Int, range: ClosedRange<Int>, suffix: String,
                           undoName: String, set: @escaping (inout EditState, Int) -> Void) -> some View {
        HStack(spacing: 8) {
            Text(label).frame(width: 80, alignment: .leading)
            AdjustSlider(label: label, value: value, range: range,
                         isEnabled: model.image != nil && !model.isBusy,
                         onChange: { new in
                             model.edit(undoName) { set(&$0, new) }
                         },
                         onBegin: { model.beginInteraction(undoName) },
                         onEnd: { model.endInteraction() })
            Text("\(value)\(suffix)")
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 36, alignment: .trailing)
        }
        .help("Double-click the slider to reset")
    }
}
