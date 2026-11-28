import CoreImage

/// Filter recipes and film grain. Like `ToneKernel`, the color math is sign-preserving
/// so that wide-gamut colors are not clipped.
enum LookKernels {
    private static let source = """
    #include <CoreImage/CoreImage.h>
    using namespace metal;

    static float3 encodeGamma(float3 c) {
        float3 a = abs(c);
        return sign(c) * select(1.055 * pow(a, float3(1.0 / 2.4)) - 0.055, a * 12.92, a <= 0.0031308);
    }

    static float3 decodeGamma(float3 c) {
        float3 a = abs(c);
        return sign(c) * select(pow((a + 0.055) / 1.055, float3(2.4)), a / 12.92, a <= 0.04045);
    }

    static float luminance(float3 v) { return dot(v, float3(0.2126, 0.7152, 0.0722)); }

    [[ stitchable ]] float4 look(coreimage::sample_t s, float saturation, float contrast, float lift,
                                 float3 shadowTint, float3 highlightTint) {
        float alpha = s.a;
        float3 v = encodeGamma(alpha > 0.0 ? s.rgb / alpha : s.rgb);
        float luma = luminance(v);
        v = luma + (v - luma) * saturation;
        v = (v - 0.5) * contrast + 0.5;
        v = lift + v * (1.0 - lift);
        v += mix(shadowTint, highlightTint, clamp(luminance(v), 0.0, 1.0));
        return float4(decodeGamma(v) * alpha, alpha);
    }

    static float hash(int2 p) {
        uint h = uint(p.x) * 374761393u + uint(p.y) * 668265263u;
        h = (h ^ (h >> 13)) * 1274126177u;
        h ^= h >> 16;
        return float(h & 0xffffffu) / float(0xffffff);
    }

    // Smoothly interpolated random values from -0.5 to 0.5.
    static float noise(float2 p) {
        int2 cell = int2(floor(p));
        float2 f = fract(p);
        f = f * f * (3.0 - 2.0 * f);
        float top = mix(hash(cell), hash(cell + int2(1, 0)), f.x);
        float bottom = mix(hash(cell + int2(0, 1)), hash(cell + int2(1, 1)), f.x);
        return mix(top, bottom, f.y) - 0.5;
    }

    [[ stitchable ]] float4 grain(coreimage::sample_t s, float amount, float size,
                                  coreimage::destination dest) {
        float alpha = s.a;
        if (alpha <= 0.0) { return s; }
        float3 v = encodeGamma(s.rgb / alpha);
        // Grain shows most in mid tones.
        float weight = 1.0 - 0.6 * abs(2.0 * clamp(luminance(v), 0.0, 1.0) - 1.0);
        v += noise(dest.coord() / size) * amount * weight;
        return float4(decodeGamma(v) * alpha, alpha);
    }
    """

    private static let kernels: [String: CIColorKernel] = {
        let compiled = (try? CIKernel.kernels(withMetalString: source)) ?? []
        return Dictionary(uniqueKeysWithValues: compiled.compactMap { kernel in
            (kernel as? CIColorKernel).map { (kernel.name, $0) }
        })
    }()

    static var isAvailable: Bool { kernels["look"] != nil && kernels["grain"] != nil }

    static func apply(_ filter: PhotoFilter, to image: CIImage) -> CIImage {
        guard let recipe = filter.recipe, let kernel = kernels["look"] else { return image }
        func vector(_ v: SIMD3<Float>) -> CIVector {
            CIVector(x: CGFloat(v.x), y: CGFloat(v.y), z: CGFloat(v.z))
        }
        let arguments: [Any] = [image, recipe.saturation, recipe.contrast, recipe.lift,
                                vector(recipe.shadowTint), vector(recipe.highlightTint)]
        return kernel.apply(extent: image.extent, arguments: arguments) ?? image
    }

    /// - Parameters:
    ///   - intensity: 0...100.
    ///   - sourceLongSide: long side of the image being edited. Grain size follows it, so the
    ///     preview copy and the full-size export get the same pattern.
    static func grain(_ image: CIImage, intensity: Int, sourceLongSide: CGFloat) -> CIImage {
        guard intensity > 0, let kernel = kernels["grain"] else { return image }
        let size = max(1, sourceLongSide / 2000)
        let arguments: [Any] = [image, Float(intensity) / 100 * 0.35, Float(size)]
        return kernel.apply(extent: image.extent, arguments: arguments) ?? image
    }
}
