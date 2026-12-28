import Foundation
internal import LusterCore
import RealityKit

#if canImport(UIKit)
import UIKit
typealias PlatformColor = UIColor
#else
import AppKit
typealias PlatformColor = NSColor
#endif

/// Times the stages of building a scene and writes them to standard error,
/// when `LUSTER_TIME` is set. A way to see where a slow badge spends itself
/// without attaching Instruments.
struct Stopwatch {
    private let on = ProcessInfo.processInfo.environment["LUSTER_TIME"] != nil
    private let start = ContinuousClock.now
    private let last = Mark()

    private final class Mark: @unchecked Sendable {
        var at = ContinuousClock.now
    }

    func lap(_ stage: String) {
        guard on else { return }
        let now = ContinuousClock.now
        let since = { (then: ContinuousClock.Instant) in
            let d = now - then
            return Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15
        }
        let line = String(
            format: "  %@%@%6.0f ms (%6.0f)\n", stage,
            String(repeating: " ", count: max(1, 16 - stage.count)),
            since(last.at), since(start))
        FileHandle.standardError.write(Data(line.utf8))
        last.at = now
    }
}

/// A badge set up in the studio for RealityKit: the model, its lights, the
/// image-based light and a camera. Add `root` to a `RealityView`'s content.
///
/// Building the mesh happens off the main actor; only entity assembly runs on
/// it. Appearance changes re-light and re-plate without rebuilding.
@MainActor
public final class LusterScene {
    public let root = Entity()
    /// Holds everything but the panorama, turned against the lighting's
    /// rotation.
    private let stage = Entity()
    /// Turns the badge; the lights and camera stay put.
    let pivot = Entity()
    public let model: ModelEntity
    public let camera: PerspectiveCamera
    private let imageBasedLight = Entity()
    /// The lamps, each with what it was built from.
    private var lamps: [(entity: Entity, lamp: LusterCore.StudioLamp)] = []
    /// What the lighting shown is made of.
    private var studio: LusterCore.StudioLighting
    /// The panorama it reflects, held while it is shown, and since when.
    private var environment: Environments.Claim?
    private var shownAt = ContinuousClock.now
    /// Brings the scene up to the appearance last asked for, one lighting
    /// at a time.
    private var dressing: Task<Void, Never>?
    private let materials: [LusterCore.Material]
    public let badge: LusterBadge
    public private(set) var appearance: LusterAppearance
    /// What the badge measures across its face, wide by tall.
    private var size = SIMD2<Float>(1, 1)

    /// Slightly off-axis, so the edge shows depth: the pose a still is taken
    /// at, and the one a view opens on.
    nonisolated public static let restingPose: SIMD2<Float> = {
        let handling = LusterCore.handling()
        return SIMD2(handling.restingTilt, handling.restingSpin)
    }()

    /// How long a view's entrance takes unless it is told otherwise, seconds:
    /// `LusterView.entranceDuration`.
    nonisolated package static let entranceDuration = TimeInterval(
        LusterCore.handling().entranceDuration)

    /// How fast a view turns the badge on its own unless told otherwise,
    /// radians a second: `LusterView.autoRotationSpeed`.
    nonisolated package static let autoRotationSpeed = LusterCore.handling().autoRotationSpeed

    /// Tilt (about x) and spin (about y), radians.
    public var pose = LusterScene.restingPose {
        didSet { pivot.orientation = Self.orientation(pose, flip: flip) }
    }

    /// A turn about the badge's own x, radians, made after the pose: what is
    /// left of a flip entrance, so the badge turns over about its own axis
    /// however it is spun.
    package var flip: Float = 0 {
        didSet { pivot.orientation = Self.orientation(pose, flip: flip) }
    }

    /// Width over height of the view showing the scene. The field of view is
    /// vertical; a view too narrow to hold the badge at that framing is
    /// widened until it fits, so a portrait phone shows the whole badge.
    public var aspectRatio: Float = 1 {
        didSet { frame() }
    }

    /// How much closer the view has brought the badge, and where it looks.
    package var look = LusterLook.atRest {
        didSet { if look != oldValue { frame() } }
    }

    private func frame() {
        let fits = LusterCore.fieldOfView(
            width: size.x, height: size.y,
            aspect: aspectRatio)
        let half = tan(fits * .pi / 360)
        camera.camera.fieldOfViewOrientation = .vertical
        camera.camera.fieldOfViewInDegrees = atan(half / look.zoom) * 360 / .pi
        // A point off the middle is looked at by turning the camera where it
        // stands, where the other platforms shift their lens: what each point
        // of the badge reflects depends on where the camera is, so the light
        // and its reflections stay as they are. Off the middle the picture
        // leans by a percent or two at most, as a turned camera's does.
        let across = 2 * look.x * half * aspectRatio
        let up = -2 * look.y * half
        let turn =
            simd_quatf(angle: -atan(across), axis: [0, 1, 0])
            * simd_quatf(angle: atan2(up, (1 + across * across).squareRoot()), axis: [1, 0, 0])
        camera.orientation = turn
        ride()
    }

    /// Lamps that follow the camera ride on it, and keep pointing, and
    /// standing, where they were placed as it turns.
    private func ride() {
        let turn = camera.orientation
        for (entity, lamp) in lamps where lamp.followsCamera {
            entity.orientation = turn.inverse * Self.orientation(SIMD2(lamp.pitch, lamp.yaw))
            if lamp.kind != .directional {
                entity.position = turn.inverse.act(placed(lamp) - camera.position)
            }
        }
    }

    /// Where a point or a spot stands about the badge, for its size.
    private func placed(_ lamp: LusterCore.StudioLamp) -> SIMD3<Float> {
        SIMD3(lamp.position.x, lamp.position.y, lamp.position.z) * longerSide
    }

    /// The badge's longer side, which the lamps are placed by.
    private var longerSide: Float { max(size.x, size.y, 1e-3) }

    public static func make(_ badge: LusterBadge, appearance: LusterAppearance) async throws
        -> LusterScene
    {
        let clock = Stopwatch()
        let studio = try Self.studio(appearance.lighting)
        // None of these waits on another: the mesh is built off the main
        // actor while the materials are made on it, and the studio's shared
        // resources are ready at once unless this is the first badge.
        async let mesh = Self.mesh(for: badge)
        async let environment = Environments.claim(studio)
        async let grit = StudioResources.sandblast()
        let materials = badge.core.materials()
        // The faces the document paints, and the reverse's sandblast.
        let images = await Self.images(for: badge)
        clock.lap("images \(images.count)")
        let textures = try await StudioResources.textures(images)
        clock.lap("textures")
        let sandblast = try await grit
        clock.lap("grit")
        try Task.checkCancellation()
        let built = await Self.materials(
            materials, metal: appearance.metal, finishes: Self.finishes(studio),
            textures: textures, grit: sandblast)
        clock.lap("materials \(materials.count)")
        let made = try await mesh
        clock.lap("mesh")
        let lit = await environment
        clock.lap("environment")
        return LusterScene(
            badge: badge, mesh: made, materials: materials, built: built,
            studio: studio, environment: lit, appearance: appearance,
            textures: textures, grit: sandblast)
    }

    /// The badge's mesh, built off the main actor.
    @concurrent
    nonisolated static func mesh(for badge: LusterBadge) async throws -> MeshResource {
        try await MeshResource(from: descriptors(for: badge))
    }

    /// The badge's textures as images, made off the main actor.
    @concurrent
    nonisolated static func images(for badge: LusterBadge) async -> [CGImage] {
        badge.core.textures().compactMap(CGImage.srgb)
    }

    private init(
        badge: LusterBadge, mesh: MeshResource, materials: [LusterCore.Material],
        built: [PhysicallyBasedMaterial], studio: LusterCore.StudioLighting,
        environment: Environments.Claim?,
        appearance: LusterAppearance, textures: [TextureResource] = [],
        grit: TextureResource? = nil
    ) {
        self.studio = studio
        self.environment = environment
        shownMetal = appearance.metal
        self.textures = textures
        self.grit = grit
        self.badge = badge
        self.appearance = appearance
        self.materials = materials
        model = ModelEntity(mesh: mesh, materials: built)
        camera = PerspectiveCamera()

        root.addChild(stage)
        stage.addChild(pivot)
        pivot.addChild(model)

        let setup = LusterCore.studioCamera()
        let bounds = model.visualBounds(relativeTo: nil).extents
        size = SIMD2(bounds.x, bounds.y)
        camera.camera.near = 0.1
        camera.position = [0, 0, setup.distance]
        stage.addChild(camera)
        frame()

        placeLamps()

        root.addChild(imageBasedLight)
        if let environment {
            imageBasedLight.components.set(
                ImageBasedLightComponent(source: .single(environment.entry.resource)))
        }
        model.components.set(ImageBasedLightReceiverComponent(imageBasedLight: imageBasedLight))

        pivot.orientation = Self.orientation(pose, flip: flip)
        relight()
    }

    /// What the engine makes of a lighting.
    static func studio(_ lighting: LusterLighting) throws -> LusterCore.StudioLighting {
        do {
            return try LusterCore.studioLighting(
                lighting: lighting.engine, exposure: 0, rotation: 0)
        } catch let error as LusterCore.LusterError {
            throw LusterError(error)
        }
    }

    private static func finishes(
        _ studio: LusterCore.StudioLighting
    ) -> [LusterCore.MaterialRole: LusterCore.Finish] {
        Dictionary(studio.finishes.map { ($0.role, $0.finish) }, uniquingKeysWith: { a, _ in a })
    }

    /// Builds the lamps the studio has, or reuses the ones there when they
    /// are of the same kinds.
    private func placeLamps() {
        let wanted = studio.lamps.filter { $0.intensity > 0 }
        let fits =
            lamps.count == wanted.count
            && zip(lamps, wanted).allSatisfy {
                $0.lamp.kind == $1.kind && $0.lamp.followsCamera == $1.followsCamera
            }
        if !fits {
            for (entity, _) in lamps { entity.removeFromParent() }
            lamps = wanted.map { lamp in
                let entity: Entity =
                    switch lamp.kind {
                    case .directional: DirectionalLight()
                    case .point: PointLight()
                    case .spot: SpotLight()
                    }
                (lamp.followsCamera ? camera : stage).addChild(entity)
                return (entity, lamp)
            }
        }
        for i in lamps.indices {
            let (entity, lamp) = (lamps[i].entity, wanted[i])
            lamps[i].lamp = lamp
            let color = PlatformColor(linear: lamp.color)
            switch entity {
            case let light as DirectionalLight:
                light.light.color = color
            case let light as PointLight:
                light.light.color = color
                light.light.attenuationRadius = Self.reach(lamp, longerSide)
            case let light as SpotLight:
                light.light.color = color
                light.light.attenuationRadius = Self.reach(lamp, longerSide)
                light.light.outerAngleInDegrees = lamp.outer * Self.spotAngle
                // A spot whose inner cone is its outer gives no light at all.
                light.light.innerAngleInDegrees =
                    min(lamp.inner, lamp.outer * 0.99) * Self.spotAngle
            default: break
            }
            if !lamp.followsCamera {
                entity.orientation = Self.orientation(SIMD2(lamp.pitch, lamp.yaw))
                if lamp.kind != .directional { entity.position = placed(lamp) }
            }
        }
        ride()
    }

    /// How far a point's or a spot's light carries: far enough past the
    /// badge that the fall to nothing at its end leaves the badge alone.
    private static func reach(_ lamp: LusterCore.StudioLamp, _ size: Float) -> Float {
        let p = lamp.position
        return 20 * max((p.x * p.x + p.y * p.y + p.z * p.z).squareRoot(), 1) * size
    }

    /// RealityKit's spot angles are the whole cone's, in degrees, where the
    /// engine's are half-angles in radians (measured: a cone's pool of light
    /// on the badge is as wide as the whole angle says).
    private static let spotAngle = 360 / Float.pi

    /// What a point's or a spot's intensity (its light one unit away) is
    /// worth to RealityKit, which takes lumens: for a point, 4π of them for
    /// each lux one metre away, spread every way; for a spot, π, whatever its
    /// cone (measured against a directional lamp, at two distances and two
    /// cones).
    private static let pointLumens = 4 * Float.pi
    private static let spotLumens = Float.pi

    /// The textures this badge's materials refer to, made once.
    private var textures: [TextureResource] = []
    private var grit: TextureResource?

    /// Re-plates and re-lights the badge; the mesh stays. A lighting whose
    /// panorama is still to be painted waits for it, the badge staying lit
    /// as it was; asked for several meanwhile, only the last is painted.
    /// Returns once the scene shows the appearance last asked for. A new
    /// `grayscale` changes nothing in the scene: it is only kept, for whoever
    /// draws it.
    public func apply(_ appearance: LusterAppearance) async {
        let dressed = appearance.inColor == self.appearance.inColor
        self.appearance = appearance
        if let dressing {
            await dressing.value
            return
        }
        guard !dressed else { return }
        let task = Task {
            while true {
                let wanted = self.appearance
                await dress(wanted)
                // Caught up, it lets go in the same turn it looked: a call
                // after this starts afresh.
                if wanted.inColor == self.appearance.inColor {
                    dressing = nil
                    return
                }
            }
        }
        dressing = task
        await task.value
    }

    /// Shows `appearance`, once what it needs is ready.
    private func dress(_ appearance: LusterAppearance) async {
        guard let studio = try? Self.studio(appearance.lighting) else { return }
        var claim = environment
        if Environments.key(studio) != environment?.entry.key {
            claim = await Environments.claim(studio) ?? environment
        }
        var built: [PhysicallyBasedMaterial]?
        if studio.finishes != self.studio.finishes || appearance.metal != shownMetal {
            built = await Self.materials(
                materials, metal: appearance.metal, finishes: Self.finishes(studio),
                textures: textures, grit: grit)
        }
        // All at once, so the badge is never half in one lighting.
        if let claim, claim !== environment {
            let now = ContinuousClock.now
            environment?.leave(shown: now - shownAt)
            environment = claim
            shownAt = now
            imageBasedLight.components.set(
                ImageBasedLightComponent(source: .single(claim.entry.resource)))
        }
        if let built {
            model.model?.materials = built
            shownMetal = appearance.metal
        }
        self.studio = studio
        placeLamps()
        relight()
    }

    /// The metal the materials are plated in.
    private var shownMetal: LusterColor

    /// The key of the panorama shown, and the lamps lighting it: for tests.
    var shownEnvironment: String? { environment?.entry.key }
    var shownLamps: [Entity] { lamps.map(\.entity) }

    private func relight() {
        let range = environment?.entry.range ?? Environments.showcaseRange
        guard let preset = try? LusterCore.studioPreset(lighting: studio.json, range: range)
        else { return }

        // The studio's own numbers, in the units this renderer works in.
        // The two overrides are for calibrating against another renderer.
        let environment = ProcessInfo.processInfo.environment
        let lux = environment["LUSTER_LUX"].flatMap(Float.init) ?? preset.lux
        let boost = environment["LUSTER_IBL"].flatMap(Float.init) ?? 0
        // A point's and a spot's intensity is what they give one unit away:
        // placed for a badge one unit across, they are as bright at its centre
        // at any size.
        let area = longerSide * longerSide
        for (entity, lamp) in lamps {
            switch entity {
            case let light as DirectionalLight:
                light.light.intensity = lamp.intensity * lux
            case let light as PointLight:
                light.light.intensity = lamp.intensity * lux * area * Self.pointLumens
            case let light as SpotLight:
                light.light.intensity = lamp.intensity * lux * area * Self.spotLumens
            default: break
            }
        }

        if var ibl = imageBasedLight.components[ImageBasedLightComponent.self] {
            // The environment's intensity is a multiplier; RealityKit takes EV.
            ibl.intensityExponent = preset.iblExponent + boost
            imageBasedLight.components.set(ibl)
        }
        // RealityKit turns no panorama: the badge, the camera and the lamps,
        // which came turned, are turned the other way about it instead.
        stage.orientation = simd_quatf(angle: -studio.rotation, axis: [0, 1, 0])
    }

    /// RealityKit materials for the badge's.
    ///
    /// They must be made on the main thread: `PhysicallyBasedMaterial` loads
    /// engine resources that assert the main queue, although its API is not
    /// marked `@MainActor`. A copy costs nothing, but every change to a
    /// colour or a number in one costs about 2 ms, so each finish, and each
    /// colour of it, is set once and copied after; what is left is split
    /// into slices with a frame between them rather than done in one hitch.
    static func materials(
        _ materials: [LusterCore.Material],
        metal: LusterColor,
        finishes: [LusterCore.MaterialRole: LusterCore.Finish],
        textures: [TextureResource] = [],
        grit: TextureResource? = nil
    ) async -> [PhysicallyBasedMaterial] {
        var built: [PhysicallyBasedMaterial] = []
        var slice = ContinuousClock.now
        for m in materials {
            if ContinuousClock.now - slice > sliceBudget {
                try? await Task.sleep(for: .milliseconds(4))
                slice = ContinuousClock.now
            }
            // The engine says how each material is finished; only the
            // metal's colour is this side's.
            // A lighting finishes every role; the showcase's stands in for one it might not.
            let finish = finishes[m.role] ?? Self.showcaseFinishes[m.role]!
            var pbr: PhysicallyBasedMaterial
            if let index = m.texture, Int(index) < textures.count {
                // What the document paints on this face, where its colour is
                // not flat. Its tint is the prototype's own white: no change.
                pbr = finished(finish)
                pbr.baseColor = .init(tint: .white, texture: .init(textures[Int(index)]))
            } else {
                pbr = tinted(finish, finish.plated ? metal.core : m.color)
            }
            if m.role == .goldBack, let grit {
                pbr.normal = .init(texture: .init(grit, sampler: StudioResources.repeating))
            }
            built.append(pbr)
        }
        return built
    }

    /// Main-thread work allowed between frames.
    private static let sliceBudget = Duration.milliseconds(6)

    /// The first `PhysicallyBasedMaterial` costs about 20 ms; copies of it are
    /// cheap. `prewarm()` makes it before any badge needs it.
    private static let prototype = PhysicallyBasedMaterial()

    /// Each finish, set on a copy of the prototype.
    private static var finishes: [LusterCore.Finish: PhysicallyBasedMaterial] = [:]

    /// How the showcase finishes each role.
    private static let showcaseFinishes = finishes(
        try! LusterCore.studioLighting(lighting: "showcase", exposure: 0, rotation: 0))
    /// Each finish in each colour it has been asked for lately.
    private static var tints: [Tint: PhysicallyBasedMaterial] = [:]

    private struct Tint: Hashable {
        let finish: LusterCore.Finish
        let color: LusterCore.Rgba
    }

    private static func finished(_ finish: LusterCore.Finish) -> PhysicallyBasedMaterial {
        if let made = finishes[finish] { return made }
        var pbr = prototype
        pbr.metallic = .init(floatLiteral: finish.metallic)
        pbr.roughness = .init(floatLiteral: finish.roughness)
        // RealityKit's specular is half of glass's reflectance at 0.5, its
        // default; the engine's is a part of glass's.
        pbr.specular = .init(floatLiteral: 0.5 * finish.specular)
        finishes[finish] = pbr
        return pbr
    }

    private static func tinted(
        _ finish: LusterCore.Finish,
        _ color: LusterCore.Rgba
    ) -> PhysicallyBasedMaterial {
        let key = Tint(finish: finish, color: color)
        if let made = tints[key] { return made }
        var pbr = finished(finish)
        pbr.baseColor = .init(tint: PlatformColor(color))
        // Enough for the badges on screen at once; a long run of them starts
        // afresh rather than keep every colour it has shown.
        if tints.count >= 64 { tints.removeAll() }
        tints[key] = pbr
        return pbr
    }

    /// Makes the shared RealityKit resources ahead of the first badge.
    static func prewarm() async {
        _ = prototype
        async let environment = Environments.showcase()
        async let grit = StudioResources.sandblast()
        async let mesh: Void = StudioResources.warmUp()
        _ = try? await (environment, grit, mesh)
    }

    /// Tilt about x, then spin about the badge's own vertical axis: the order
    /// the light rig is written in.
    static func orientation(_ angles: SIMD2<Float>, flip: Float = 0) -> simd_quatf {
        simd_quatf(angle: angles.x, axis: [1, 0, 0]) * simd_quatf(angle: angles.y, axis: [0, 1, 0])
            * simd_quatf(angle: flip, axis: [1, 0, 0])
    }

    /// Unpacks the engine's interleaved vertices. Runs off the main actor.
    @concurrent
    nonisolated static func descriptors(for badge: LusterBadge) async -> [MeshDescriptor] {
        let layout = LusterCore.vertexLayout()
        let stride = Int(layout.stride)
        let (position, normal, uv) = (Int(layout.position), Int(layout.normal), Int(layout.uv))
        return badge.core.submeshes().map { submesh in
            let count = Int(submesh.vertexCount)
            var positions = [SIMD3<Float>]()
            var normals = [SIMD3<Float>]()
            var uvs = [SIMD2<Float>]()
            positions.reserveCapacity(count)
            normals.reserveCapacity(count)
            uvs.reserveCapacity(count)
            submesh.vertices.withUnsafeBytes { raw in
                func f(_ offset: Int) -> Float {
                    raw.loadUnaligned(fromByteOffset: offset, as: Float.self)
                }
                for i in 0..<count {
                    let o = i * stride
                    positions.append([f(o + position), f(o + position + 4), f(o + position + 8)])
                    normals.append([f(o + normal), f(o + normal + 4), f(o + normal + 8)])
                    // The engine's v runs down the image; RealityKit's runs up.
                    uvs.append([f(o + uv), 1 - f(o + uv + 4)])
                }
            }
            let indices = submesh.indices.withUnsafeBytes { raw in
                (0..<Int(submesh.indexCount)).map {
                    UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: $0 * 4, as: UInt32.self))
                }
            }
            var descriptor = MeshDescriptor(name: submesh.name)
            descriptor.positions = MeshBuffers.Positions(positions)
            descriptor.normals = MeshBuffers.Normals(normals)
            descriptor.textureCoordinates = MeshBuffers.TextureCoordinates(uvs)
            descriptor.primitives = .triangles(indices)
            descriptor.materials = .allFaces(submesh.material)
            return descriptor
        }
    }
}

/// The studio's shared resources, made once.
@MainActor
enum StudioResources {
    /// How many texels across each face of the cube the panorama is
    /// reflected from. The showcase's strips are crossed by glossy enamel,
    /// whose sheen has an edge only as sharp as this; at 256 it goes soft.
    static let faceSize = 512

    /// The badge's own textures, uploaded once per badge.
    static func textures(_ images: [CGImage]) async throws -> [TextureResource] {
        var made: [TextureResource] = []
        for image in images {
            made.append(try await TextureResource(image: image, options: .init(semantic: .color)))
        }
        return made
    }

    /// The reverse repeats its grit across the badge, and sees it small
    /// enough to want the mipmaps.
    static let repeating: MaterialParameters.Texture.Sampler = {
        let descriptor = MTLSamplerDescriptor()
        descriptor.sAddressMode = .repeat
        descriptor.tAddressMode = .repeat
        descriptor.minFilter = .linear
        descriptor.magFilter = .linear
        descriptor.mipFilter = .linear
        return .init(descriptor)
    }()

    /// The sandblast on a badge's reverse.
    private static let grit = Kept(makeSandblast)
    /// RealityKit's first mesh, which takes it ten times as long as any after.
    private static let firstMesh = Kept(makeFirstMesh)

    /// None where the engine's pixels would not make an image; asked
    /// again, it tries again.
    static func sandblast() async throws -> TextureResource? {
        do {
            return try await grit.value()
        } catch is Unmade {
            return nil
        }
    }

    /// The engine's pixels would not make an image.
    struct Unmade: Error {}

    /// Builds a single triangle, which takes on the first mesh's cost.
    static func warmUp() async throws {
        _ = try await firstMesh.value()
    }

    /// A panorama as RealityKit lights with it.
    static func environment(_ image: CGImage) async throws -> EnvironmentResource {
        // The async initializers keep the cube conversion and prefiltering
        // from blocking the main actor.
        let cube = try await TextureResource(
            cubeFromEquirectangular: image, named: nil,
            quality: .normal, faceSize: faceSize,
            options: .init(semantic: .color))
        return try await EnvironmentResource(cube: cube, options: .init(samplingQuality: .normal))
    }

    private static func makeSandblast() async throws -> TextureResource {
        guard let image = await Studio.shared.gritImage() else { throw Unmade() }
        // A normal map is data, not colour: it must not be read as sRGB.
        return try await TextureResource(image: image, options: .init(semantic: .normal))
    }

    @concurrent
    private nonisolated static func makeFirstMesh() async throws -> Bool {
        var triangle = MeshDescriptor(name: "warm-up")
        triangle.positions = MeshBuffers.Positions([[0, 0, 0], [1, 0, 0], [0, 1, 0]])
        triangle.normals = MeshBuffers.Normals([[0, 0, 1], [0, 0, 1], [0, 0, 1]])
        triangle.textureCoordinates = MeshBuffers.TextureCoordinates([[0, 0], [1, 0], [0, 1]])
        triangle.primitives = .triangles([0, 1, 2])
        _ = try await MeshResource(from: [triangle])
        return true
    }
}

/// Something made once for the process. Whoever asks while it is being made
/// waits for it rather than making another; a failure is tried again by the
/// next to ask.
@MainActor
final class Kept<Value: Sendable> {
    private let make: @MainActor () async throws -> Value
    private var making: Task<Value, any Error>?

    init(_ make: @escaping @MainActor () async throws -> Value) {
        self.make = make
    }

    func value() async throws -> Value {
        let task = making ?? Task { try await make() }
        making = task
        do {
            return try await task.value
        } catch {
            if making == task { making = nil }
            throw error
        }
    }
}

extension PlatformColor {
    /// A colour from linear RGB, as a lighting writes a lamp's: encoded to
    /// the sRGB the colour is made from.
    convenience init(linear c: LusterCore.Rgba) {
        func encode(_ v: Float) -> Float {
            let v = min(max(v, 0), 1)
            return v <= 0.0031308 ? v * 12.92 : 1.055 * pow(v, 1 / 2.4) - 0.055
        }
        self.init(LusterCore.Rgba(r: encode(c.r), g: encode(c.g), b: encode(c.b), a: c.a))
    }

    convenience init(_ c: LusterCore.Rgba) {
        #if canImport(UIKit)
        self.init(
            red: CGFloat(c.r), green: CGFloat(c.g), blue: CGFloat(c.b), alpha: CGFloat(c.a))
        #else
        self.init(
            srgbRed: CGFloat(c.r), green: CGFloat(c.g), blue: CGFloat(c.b), alpha: CGFloat(c.a))
        #endif
    }
}
