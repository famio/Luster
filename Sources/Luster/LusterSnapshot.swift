import CoreGraphics
import Foundation
import Metal
import RealityKit

/// Renders a badge to a still image, without a view.
///
/// For thumbnails in a list, where a live view of each badge would cost far
/// more than the picture is worth, and for checking by eye what the engine
/// builds.
@MainActor
public enum LusterSnapshot {

    /// A square still of the badge at `pose` (tilt, spin; radians), over
    /// `background`, or with nothing behind it when that is nil: the image's
    /// alpha is then the badge's coverage.
    public static func image(
        _ source: LusterSource,
        options: LusterOptions = .init(),
        appearance: LusterAppearance = .init(),
        pose: SIMD2<Float> = LusterScene.restingPose,
        pixelSize: Int = 768,
        background: LusterColor? = nil
    ) async throws -> CGImage {
        LusterEngine.prewarm()
        let badge = try await LusterEngine.mint(source, options: options)
        return try await image(
            badge, appearance: appearance, pose: pose, pixelSize: pixelSize,
            background: background)
    }

    public static func image(
        _ badge: LusterBadge,
        appearance: LusterAppearance = .init(),
        pose: SIMD2<Float> = LusterScene.restingPose,
        pixelSize: Int = 768,
        background: LusterColor? = nil
    ) async throws -> CGImage {
        let scene = try await LusterScene.make(badge, appearance: appearance)
        scene.pose = pose
        return try await image(scene, pixelSize: pixelSize, background: background)
    }

    /// Renders a scene that is already set up, lit as it is in a view: a
    /// still is the picture the view shows, as grey as the scene's appearance
    /// says. The background keeps its colour.
    public static func image(
        _ scene: LusterScene, pixelSize: Int = 768,
        background: LusterColor? = nil
    ) async throws -> CGImage {
        let grayscale = scene.appearance.shownGrayscale
        guard grayscale > 0 else {
            return try image(try await render(scene, pixelSize, over: background), pixelSize)
        }
        // The badge is greyed alone, then laid over the background, which is
        // drawn by the renderer too: it tone maps it as it does behind a
        // badge in colour.
        let badge = try await render(scene, pixelSize, over: nil)
        let behind: [UInt8]? =
            if let background { try await render(nil, 1, over: background) } else { nil }
        return try image(await gray(badge, by: grayscale, over: behind), pixelSize)
    }

    /// The scene's pixels, RGBA, their colour premultiplied by the alpha; the
    /// background's alone without a scene.
    private static func render(
        _ scene: LusterScene?, _ pixelSize: Int, over background: LusterColor?
    ) async throws -> [UInt8] {
        let renderer = try RealityRenderer()
        if let scene {
            renderer.entities.append(scene.root)
            renderer.activeCamera = scene.camera
        } else {
            // Without a camera nothing is drawn, the background either.
            let camera = PerspectiveCamera()
            renderer.entities.append(camera)
            renderer.activeCamera = camera
        }
        renderer.cameraSettings.colorBackground = .color(
            background?.cgColor ?? CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0))
        // Tone mapping stays on: a live RealityView tone maps too, and a
        // still should look like what the view shows.

        guard let device = MTLCreateSystemDefaultDevice() else { throw Failure.noRenderer }
        // The renderer writes light, which a view encodes as sRGB on its way
        // to the screen; so does an sRGB texture. Into a plain one it would
        // go unencoded, and a still would come out darker, harder and more
        // saturated than the view.
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: pixelFormat, width: pixelSize, height: pixelSize, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: descriptor) else {
            throw Failure.noRenderer
        }

        let output = try RealityRenderer.CameraOutput(.singleProjection(colorTexture: texture))
        // Wait for the render to finish, not merely to be scheduled: the
        // texture is read back on the CPU. The main actor is free meanwhile.
        let done = Once()
        // The renderer has to outlive the render it is waiting on.
        defer { withExtendedLifetime(renderer) {} }
        try await withCheckedThrowingContinuation {
            (finished: CheckedContinuation<Void, any Error>) in
            do {
                try renderer.updateAndRender(
                    deltaTime: 0, cameraOutput: output,
                    onComplete: { _ in
                        if done.claim() { finished.resume() }
                    })
            } catch {
                if done.claim() { finished.resume(throwing: error) }
                return
            }
            Task {
                try? await Task.sleep(for: .seconds(10))
                if done.claim() { finished.resume(throwing: Failure.noRenderer) }
            }
        }
        return read(texture)
    }

    /// Lets exactly one of several racing callers through.
    private final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var claimed = false

        func claim() -> Bool {
            lock.withLock {
                defer { claimed = true }
                return !claimed
            }
        }
    }

    public enum Failure: Error {
        /// No Metal device, or the renderer could not be set up.
        case noRenderer
    }

    /// What a still is rendered into: 8-bit sRGB, as a view is shown.
    static let pixelFormat = MTLPixelFormat.rgba8Unorm_srgb

    /// The badge's pixels with `amount` of their colour taken out, over
    /// `background`, one pixel of it, if there is one.
    ///
    /// The grey is worked out on the encoded values, as a view's filter works
    /// it out on the finished picture. Each channel is only weighed, so a
    /// premultiplied colour comes out right too. The background shows through
    /// the badge's edge in linear light, as the renderer blends it.
    @concurrent
    private nonisolated static func gray(
        _ badge: [UInt8], by amount: Float, over background: [UInt8]?
    ) async -> [UInt8] {
        let light = (0...255).map { decoded(Float($0) / 255) }
        var out = badge
        out.withUnsafeMutableBufferPointer { out in
            for i in stride(from: 0, to: out.count, by: 4) {
                let alpha = out[i + 3]
                if alpha > 0 {
                    let color = SIMD3(Float(out[i]), Float(out[i + 1]), Float(out[i + 2]))
                    let luma = (color * SIMD3(0.2126, 0.7152, 0.0722)).sum()
                    // Not color + (luma - color) * amount, which can leave the
                    // channels a rounding apart at 1.
                    let mixed = color * (1 - amount) + luma * amount
                    for c in 0..<3 { out[i + c] = UInt8(min(mixed[c].rounded(), 255)) }
                }
                guard let background, alpha < 255 else { continue }
                let through = 1 - Float(alpha) / 255
                for c in 0..<3 {
                    let sum = light[Int(out[i + c])] + light[Int(background[c])] * through
                    out[i + c] = UInt8((encoded(min(sum, 1)) * 255).rounded())
                }
                out[i + 3] = 255
            }
        }
        return out
    }

    private nonisolated static func decoded(_ value: Float) -> Float {
        value <= 0.04045 ? value / 12.92 : powf((value + 0.055) / 1.055, 2.4)
    }

    private nonisolated static func encoded(_ light: Float) -> Float {
        light <= 0.0031308 ? light * 12.92 : 1.055 * powf(light, 1 / 2.4) - 0.055
    }

    /// The texture's pixels.
    private static func read(_ texture: any MTLTexture) -> [UInt8] {
        let width = texture.width
        let height = texture.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        bytes.withUnsafeMutableBytes { raw in
            texture.getBytes(
                raw.baseAddress!, bytesPerRow: width * 4,
                from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        }
        return bytes
    }

    /// The pixels of a square as an image.
    private static func image(_ pixels: [UInt8], _ size: Int) throws -> CGImage {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
            let provider = CGDataProvider(data: Data(pixels) as CFData),
            let image = CGImage(
                width: size, height: size, bitsPerComponent: 8,
                bitsPerPixel: 32, bytesPerRow: size * 4, space: space,
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                provider: provider, decode: nil, shouldInterpolate: true,
                intent: .defaultIntent)
        else { throw Failure.noRenderer }
        return image
    }
}

extension LusterColor {
    /// The colour as CoreGraphics sees it.
    public var cgColor: CGColor {
        CGColor(
            colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
            components: [CGFloat(red), CGFloat(green), CGFloat(blue), 1])
            ?? CGColor(gray: 0, alpha: 1)
    }
}
