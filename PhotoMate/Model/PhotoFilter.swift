/// Built-in looks. Each is a recipe applied after the color sliders.
enum PhotoFilter: String, CaseIterable, Identifiable, Sendable {
    case original = "Original"
    case blackAndWhite = "B&W"
    case noir = "Noir"
    case sepia = "Sepia"
    case warmFilm = "Warm Film"
    case coolFilm = "Cool Film"
    case faded = "Faded"
    case vivid = "Vivid"

    var id: String { rawValue }

    /// Values act on gamma-encoded color.
    struct Recipe: Sendable {
        var saturation: Float = 1
        var contrast: Float = 1
        /// Raises black, for a washed film look.
        var lift: Float = 0
        /// Color added to dark and to light tones, as red, green, blue.
        var shadowTint = SIMD3<Float>(0, 0, 0)
        var highlightTint = SIMD3<Float>(0, 0, 0)
    }

    var recipe: Recipe? {
        switch self {
        case .original: nil
        case .blackAndWhite: Recipe(saturation: 0)
        case .noir: Recipe(saturation: 0, contrast: 1.4)
        case .sepia: Recipe(saturation: 0, contrast: 0.95, lift: 0.03,
                            shadowTint: [0.07, 0.025, -0.04], highlightTint: [0.09, 0.04, -0.07])
        case .warmFilm: Recipe(saturation: 0.95, contrast: 1.06, lift: 0.03,
                               shadowTint: [0.0, 0.01, -0.025], highlightTint: [0.05, 0.02, -0.045])
        case .coolFilm: Recipe(saturation: 0.9, contrast: 1.06, lift: 0.025,
                               shadowTint: [-0.035, 0.01, 0.045], highlightTint: [-0.025, 0.005, 0.025])
        case .faded: Recipe(saturation: 0.75, contrast: 0.82, lift: 0.07)
        case .vivid: Recipe(saturation: 1.3, contrast: 1.12)
        }
    }
}
