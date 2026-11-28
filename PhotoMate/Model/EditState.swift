import CoreGraphics

/// Color slider values in UI units, all -100...100 with 0 meaning unchanged.
struct ColorAdjustments: Equatable, Sendable {
    var exposure = 0
    var contrast = 0
    var highlights = 0
    var shadows = 0
    var saturation = 0
    var temperature = 0
    var tint = 0

    static let range = -100...100
}

/// Every edit made to an image. Holds settings only, never pixels.
struct EditState: Equatable, Sendable {
    /// Clockwise quarter turns, 0...3.
    var quarterTurns = 0
    /// Clockwise angle from the slider.
    var angleDegrees = 0
    /// Normalized, top-left origin, relative to the rotated and trimmed image.
    var cropRect = EditState.fullCrop
    var color = ColorAdjustments()
    var backgroundRemoved = false
    var filter = PhotoFilter.original
    /// Film grain intensity.
    var grain = 0

    static let angleRange = -45...45
    static let grainRange = 0...100
    static let fullCrop = CGRect(x: 0, y: 0, width: 1, height: 1)

    mutating func rotate(clockwise: Bool) {
        quarterTurns = (quarterTurns + (clockwise ? 1 : 3)) % 4
        cropRect = Geometry.rotated(cropRect, clockwise: clockwise)
    }
}
