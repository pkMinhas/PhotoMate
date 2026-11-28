import CoreGraphics
import Testing
@testable import PhotoEditor

struct GeometryTests {
    @Test func frameSizeSwapsOnQuarterTurns() {
        let source = CGSize(width: 400, height: 300)
        #expect(Geometry.frameSize(source: source, quarterTurns: 0, angleDegrees: 0) == source)
        #expect(Geometry.frameSize(source: source, quarterTurns: 1, angleDegrees: 0) == CGSize(width: 300, height: 400))
    }

    @Test(arguments: [-45, -30, -1, 1, 17, 45])
    func trimmedFrameFitsInsideTheTurnedImage(angle: Int) {
        let source = CGSize(width: 400, height: 300)
        let frame = Geometry.frameSize(source: source, quarterTurns: 0, angleDegrees: angle)
        let radians = Double(angle) * .pi / 180
        for x in [-0.5, 0.5] {
            for y in [-0.5, 0.5] {
                // Turn each corner of the trimmed frame back into source space.
                let px = x * frame.width, py = y * frame.height
                let rx = px * cos(radians) + py * sin(radians)
                let ry = -px * sin(radians) + py * cos(radians)
                #expect(abs(rx) <= 200.001 && abs(ry) <= 150.001)
            }
        }
    }

    @Test func rotatingCropFourTimesReturnsIt() {
        let start = CGRect(x: 0.125, y: 0.25, width: 0.5, height: 0.375)
        var r = start
        for _ in 0..<4 { r = Geometry.rotated(r, clockwise: true) }
        #expect(r == start)
        #expect(Geometry.rotated(Geometry.rotated(start, clockwise: true), clockwise: false) == start)
    }

    @Test func topLeftCropMovesToTopRightWhenTurnedClockwise() {
        let r = Geometry.rotated(CGRect(x: 0, y: 0, width: 0.25, height: 0.5), clockwise: true)
        #expect(r == CGRect(x: 0.5, y: 0, width: 0.5, height: 0.25))
    }

    @Test(arguments: CropHandle.resizing + [.move], [nil, 1.0, 0.5, 16.0 / 9] as [CGFloat?])
    func draggingStaysInBoundsAndKeepsRatio(handle: CropHandle, ratio: CGFloat?) {
        var start = CGRect(x: 0.2, y: 0.3, width: 0.4, height: 0.3)
        if let ratio { start = CropMath.largestRect(ratio: ratio, center: CGPoint(x: 0.5, y: 0.5)).insetBy(dx: 0.1 * min(ratio, 1), dy: 0.1 * min(ratio, 1) / ratio) }
        for delta in [CGSize(width: 2, height: 2), CGSize(width: -2, height: -2),
                      CGSize(width: 2, height: -2), CGSize(width: 0.05, height: 0.02)] {
            let r = CropMath.drag(start, handle: handle, by: delta, ratio: ratio)
            #expect(r.minX >= -1e-9 && r.minY >= -1e-9 && r.maxX <= 1 + 1e-9 && r.maxY <= 1 + 1e-9)
            #expect(r.width > 0 && r.height > 0)
            if let ratio, handle != .move { #expect(abs(r.width / r.height - ratio) < 1e-6) }
        }
    }

    @Test func aspectPresetsFollowImageOrientation() throws {
        let portrait = CGSize(width: 300, height: 400)
        let ratio = try #require(CropAspect.fourThree.normalizedRatio(frame: portrait))
        let rect = CropMath.largestRect(ratio: ratio, center: CGPoint(x: 0.5, y: 0.5))
        let pixels = Geometry.pixelRect(crop: rect, in: portrait)
        #expect(pixels.size == CGSize(width: 300, height: 400))
    }
}
