import Observation
import SwiftUI

@MainActor
@Observable
final class ExportOptions {
    var format = ExportFormat.png {
        didSet { formatChanged(format) }
    }
    var quality = 90.0
    var keepMetadata = false
    @ObservationIgnored var formatChanged: (ExportFormat) -> Void = { _ in }
}

/// Extra controls shown inside the save dialog.
struct ExportOptionsView: View {
    @Bindable var options: ExportOptions
    let hasTransparency: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("Format", selection: $options.format) {
                ForEach(ExportFormat.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            HStack {
                Slider(value: $options.quality, in: 10...100, step: 1) { Text("Quality") }
                Text("\(Int(options.quality))").monospacedDigit().frame(width: 30, alignment: .trailing)
            }
            .disabled(options.format != .jpeg)
            Toggle("Keep EXIF metadata", isOn: $options.keepMetadata)
            Text("Camera, lens and capture date details. Location is always removed.")
                .font(.caption)
                .foregroundStyle(.secondary)
            if hasTransparency {
                Text("JPG has no transparency. Transparent areas are filled with white.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .opacity(options.format == .jpeg ? 1 : 0)
            }
        }
        .padding(12)
        .frame(width: 400)
    }
}
