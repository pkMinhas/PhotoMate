import SwiftUI

/// Filters and grain, below the image.
struct FilterBar: View {
    let model: EditorModel

    var body: some View {
        VStack(spacing: 8) {
            Picker("Filter", selection: Binding(get: { model.state.filter },
                                                set: { model.setFilter($0) })) {
                ForEach(PhotoFilter.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.small)

            HStack(spacing: 8) {
                Text("Grain")
                AdjustSlider(label: "Grain", value: model.state.grain, range: EditState.grainRange,
                             isEnabled: model.image != nil && !model.isBusy,
                             onChange: { value in model.edit("Grain") { $0.grain = value } },
                             onBegin: { model.beginInteraction("Grain") },
                             onEnd: { model.endInteraction() })
                    .frame(maxWidth: 260)
                Text("\(model.state.grain)")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(width: 30, alignment: .trailing)
            }
            .help("Double-click the slider to reset")
        }
        .padding(10)
        .disabled(model.image == nil || model.isBusy)
    }
}
