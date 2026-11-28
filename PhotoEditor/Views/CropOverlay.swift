import SwiftUI

/// Crop rectangle with draggable handles, drawn over the canvas.
struct CropOverlay: View {
    @Bindable var model: EditorModel
    @State private var dragStart: CGRect?

    var body: some View {
        GeometryReader { proxy in
            let image = CanvasLayout.imageRect(image: model.displaySize, view: proxy.size, zoom: 1, pan: .zero)
            let crop = CGRect(x: image.minX + model.cropDraft.minX * image.width,
                              y: image.minY + model.cropDraft.minY * image.height,
                              width: model.cropDraft.width * image.width,
                              height: model.cropDraft.height * image.height)
            ZStack(alignment: .topLeading) {
                Path { path in
                    path.addRect(image)
                    path.addRect(crop)
                }
                .fill(.black.opacity(0.55), style: FillStyle(eoFill: true))
                .allowsHitTesting(false)

                Rectangle()
                    .fill(.clear)
                    .contentShape(Rectangle())
                    .overlay(Rectangle().stroke(.white, lineWidth: 1))
                    .frame(width: crop.width, height: crop.height)
                    .position(x: crop.midX, y: crop.midY)
                    .gesture(drag(.move, image: image))

                ForEach(CropHandle.resizing, id: \.self) { handle in
                    RoundedRectangle(cornerRadius: 2)
                        .fill(.white)
                        .shadow(radius: 1)
                        .frame(width: 10, height: 10)
                        .padding(6)
                        .contentShape(Rectangle())
                        .position(x: crop.midX + CGFloat(handle.x) * crop.width / 2,
                                  y: crop.midY + CGFloat(handle.y) * crop.height / 2)
                        .gesture(drag(handle, image: image))
                }
            }
        }
    }

    private func drag(_ handle: CropHandle, image: CGRect) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .global)
            .onChanged { value in
                let start = dragStart ?? model.cropDraft
                dragStart = start
                let delta = CGSize(width: value.translation.width / max(image.width, 1),
                                   height: value.translation.height / max(image.height, 1))
                model.cropDraft = CropMath.drag(start, handle: handle, by: delta,
                                                ratio: model.cropAspect.normalizedRatio(frame: model.frameSize))
            }
            .onEnded { _ in dragStart = nil }
    }
}
