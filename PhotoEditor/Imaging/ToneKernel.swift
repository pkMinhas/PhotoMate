import CoreImage

/// Highlights, shadows, contrast and saturation in one pass.
///
/// The math runs on gamma-encoded values and is sign-preserving, so colors outside sRGB
/// (such as Display P3 photos) are not clipped, which `CIToneCurve` would do.
enum ToneKernel {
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

    // Bumps peaking at 0.25 (shadows) and 0.75 (highlights); black, mid gray and white stay put.
    static float curve(float v, float shadows, float highlights) {
        if (v <= 0.0 || v >= 1.0) { return v; }
        float bump = sin(2.0 * M_PI_F * v);
        return v + (v < 0.5 ? shadows : highlights) * bump * bump;
    }

    [[ stitchable ]] float4 tone(coreimage::sample_t s, float shadows, float highlights,
                                 float contrast, float saturation) {
        float alpha = s.a;
        float3 v = encodeGamma(alpha > 0.0 ? s.rgb / alpha : s.rgb);
        v = float3(curve(v.r, shadows, highlights), curve(v.g, shadows, highlights),
                   curve(v.b, shadows, highlights));
        v = (v - 0.5) * contrast + 0.5;
        float luma = dot(v, float3(0.2126, 0.7152, 0.0722));
        v = luma + (v - luma) * saturation;
        return float4(decodeGamma(v) * alpha, alpha);
    }
    """

    private static let kernel: CIColorKernel? = {
        let kernels = try? CIKernel.kernels(withMetalString: source)
        return kernels?.first as? CIColorKernel
    }()

    static var isAvailable: Bool { kernel != nil }

    static func apply(to image: CIImage, color: ColorAdjustments) -> CIImage {
        let arguments: [Any] = [
            image,
            Float(color.shadows) / 100 * 0.15,
            Float(color.highlights) / 100 * 0.15,
            1 + Float(color.contrast) / 200,
            1 + Float(color.saturation) / 100,
        ]
        return kernel?.apply(extent: image.extent, arguments: arguments) ?? image
    }
}
