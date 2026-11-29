import SwiftUI

struct ContentView: View {
    let model: EditorModel
    let openPanel: () -> Void
    let open: (URL) -> Void
    let export: () -> Void
    let overwrite: () -> Void
    let toggleBackground: () -> Void

    static let minimumSize = CGSize(width: 940, height: 660)

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    canvas
                    Divider()
                    FilterBar(model: model)
                }
                Divider()
                VStack(spacing: 0) {
                    InspectorView(model: model, toggleBackground: toggleBackground)
                    Spacer(minLength: 0)
                }
            }
        }
        .frame(minWidth: Self.minimumSize.width, minHeight: Self.minimumSize.height)
    }

    private var toolbar: some View {
        HStack(spacing: 8) {
            Button("Open", systemImage: "folder") { openPanel() }
                .disabled(model.isBusy)
            Spacer().frame(width: 16)
            Button("Undo", systemImage: "arrow.uturn.backward") { model.undo() }
                .disabled(!model.canUndo || model.isBusy)
            Button("Redo", systemImage: "arrow.uturn.forward") { model.redo() }
                .disabled(!model.canRedo || model.isBusy)
            Spacer()
            Group {
                Button("Zoom Out", systemImage: "minus.magnifyingglass") { model.zoomBy(0.8) }
                    .labelStyle(.iconOnly)
                Button("Zoom In", systemImage: "plus.magnifyingglass") { model.zoomBy(1.25) }
                    .labelStyle(.iconOnly)
                Button("Fit") { model.fit() }
            }
            .disabled(model.image == nil || model.isCropping)
            Spacer()
            if model.isBusy {
                ProgressView().controlSize(.small)
            }
            Group {
                Button("Overwrite Original", systemImage: "square.and.arrow.down") { overwrite() }
                Button("Export", systemImage: "square.and.arrow.up") { export() }
            }
            .disabled(model.image == nil || model.isBusy || model.isCropping || model.isRemovingBackground)
        }
        .padding(10)
    }

    private var canvas: some View {
        ZStack {
            CanvasView(model: model, open: open)
            if model.image == nil {
                Text("Drop an image here or click Open")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .allowsHitTesting(false)
            } else if model.isCropping {
                CropOverlay(model: model)
            }
        }
        .overlay(alignment: .bottom) {
            if let toast = model.toast {
                Text(toast)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.regularMaterial, in: Capsule())
                    .padding(16)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: model.toast)
        .clipped()
    }
}
