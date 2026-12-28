#if canImport(UIKit)
import Metal
import RealityKit

/// Takes the colour out of an `ARView`'s finished picture, by the weights
/// `LusterSnapshot` uses for a still.
final class GrayscaleFilter: Sendable {
    /// Built once, when a badge is first shown grey. Nil where there is no
    /// Metal device to draw with.
    static let shared = GrayscaleFilter()

    private let pipeline: any MTLComputePipelineState

    private init?() {
        guard let device = MTLCreateSystemDefaultDevice(),
            let library = try? device.makeLibrary(source: Self.source, options: nil),
            let kernel = library.makeFunction(name: "grayscale"),
            let pipeline = try? device.makeComputePipelineState(function: kernel)
        else { return nil }
        self.pipeline = pipeline
    }

    /// Draws `source` into `target` with `amount` of its colour taken out.
    func draw(
        _ source: any MTLTexture, into target: any MTLTexture, amount: Float,
        with commands: any MTLCommandBuffer
    ) {
        guard let encoder = commands.makeComputeCommandEncoder() else { return }
        var amount = amount
        encoder.setComputePipelineState(pipeline)
        encoder.setTexture(source, index: 0)
        encoder.setTexture(target, index: 1)
        encoder.setBytes(&amount, length: MemoryLayout<Float>.size, index: 0)
        // Whole groups, the last ones past the picture's edge: a grid cut to
        // the picture takes a GPU of the A11's family or later, and iOS 18
        // runs on an A10.
        let width = pipeline.threadExecutionWidth
        let height = pipeline.maxTotalThreadsPerThreadgroup / width
        encoder.dispatchThreadgroups(
            MTLSize(
                width: (target.width + width - 1) / width,
                height: (target.height + height - 1) / height, depth: 1),
            threadsPerThreadgroup: MTLSize(width: width, height: height, depth: 1))
        encoder.endEncoding()
    }

    /// Compiled as it runs, so that the package has no resources for an app
    /// to carry. RealityKit's textures are sRGB ones: read and written as
    /// linear light, where the grey is worked out on the encoded values.
    private static let source = """
        #include <metal_stdlib>
        using namespace metal;

        static float3 encoded(float3 c) {
            return select(1.055 * pow(c, 1 / 2.4) - 0.055, c * 12.92, c <= 0.0031308);
        }
        static float3 decoded(float3 c) {
            return select(pow((c + 0.055) / 1.055, 2.4), c / 12.92, c <= 0.04045);
        }

        kernel void grayscale(
            texture2d<float, access::read> source [[texture(0)]],
            texture2d<float, access::write> target [[texture(1)]],
            constant float &amount [[buffer(0)]],
            uint2 at [[thread_position_in_grid]])
        {
            if (at.x >= target.get_width() || at.y >= target.get_height()) return;
            float4 pixel = source.read(at);
            float3 color = encoded(saturate(pixel.rgb));
            float luma = dot(color, float3(0.2126, 0.7152, 0.0722));
            target.write(float4(decoded(color * (1 - amount) + luma * amount), pixel.a), at);
        }
        """
}
#endif
