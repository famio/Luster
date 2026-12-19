import CoreGraphics
import Foundation
internal import LusterCore
import RealityKit

/// The studio's generated images, made off the main actor. What RealityKit
/// makes of them is kept, once, by `StudioResources`.
actor Studio {
    static let shared = Studio()

    /// The showcase's panorama, as an sRGB image.
    func environmentImage() -> CGImage? {
        CGImage.srgb(LusterCore.showcaseEnvironment())
    }

    /// A lighting's panorama (its JSON), as an sRGB image, and the radiance
    /// its brightest byte stands for. One is painted at a time.
    func environmentImage(_ lighting: String) -> (image: CGImage, range: Float)? {
        guard let painted = try? LusterCore.studioEnvironment(lighting: lighting),
            let image = CGImage.srgb(painted.panorama)
        else { return nil }
        return (image, painted.range)
    }

    /// The sandblast on a badge's reverse, as an image of its normals.
    func gritImage() -> CGImage? {
        CGImage.srgb(LusterCore.sandblast())
    }
}

extension CGImage {
    /// An image over the engine's RGBA8 sRGB bytes.
    static func srgb(_ texture: LusterCore.Texture) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
            let provider = CGDataProvider(data: texture.rgba as CFData)
        else { return nil }
        return CGImage(
            width: Int(texture.width), height: Int(texture.height),
            bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: Int(texture.width) * 4, space: space,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: true,
            intent: .defaultIntent)
    }
}

/// The panoramas the studio's lightings reflect, as RealityKit lights with
/// them: the showcase's for good, and the others while a scene shows them
/// and, once none does, the last few that were shown for a while. One
/// passed through on a slider is let go at once.
@MainActor
enum Environments {
    /// A panorama, made once.
    @MainActor
    final class Entry: @unchecked Sendable {
        // Made and read on the main actor; passed between its own tasks.
        let key: String
        let resource: EnvironmentResource
        /// The radiance its brightest byte stands for (`studio_preset`).
        let range: Float
        /// Who holds it.
        fileprivate var claims: [Weak] = []
        /// Shown long enough to be worth keeping once let go.
        fileprivate var kept = false

        init(key: String, resource: EnvironmentResource, range: Float) {
            self.key = key
            self.resource = resource
            self.range = range
        }
    }

    /// A scene's hold on a panorama. Let go with `leave`, or by dropping it.
    @MainActor
    final class Claim {
        let entry: Entry

        fileprivate init(_ entry: Entry) {
            self.entry = entry
        }

        /// Lets go, the panorama having been shown for `shown`.
        func leave(shown: Duration) {
            Environments.leave(self, shown: shown)
        }
    }

    fileprivate struct Weak {
        weak var claim: Claim?
    }

    /// How many panoramas no scene shows are kept.
    static let keptIdle = 4
    /// How long one must have been shown to be kept.
    static let keepAfter = Duration.milliseconds(500)

    /// The showcase's: what its brightest byte stands for, and its key.
    nonisolated static let showcaseRange: Float = 14
    private static let showcaseKey =
        (try? LusterCore.studioLighting(lighting: "showcase", exposure: 0, rotation: 0))?
        .environmentKey ?? ""

    /// Those kept, the most lately asked for last; not the showcase's.
    private static var entries: [Entry] = []
    /// Their keys: for tests.
    static var keys: [String] { entries.map(\.key) }
    private static var painting: [String: Task<Entry?, Never>] = [:]
    /// How many callers are waiting to be handed each panorama: one painted
    /// is theirs before they have it in hand, and is not let go meanwhile.
    private static var handing: [String: Int] = [:]
    private static let showcaseEntry = Kept(makeShowcase)

    /// The panorama a studio reflects. One whose panorama is black is lit by
    /// its lamps alone and given the showcase's, at an exponent that leaves
    /// nothing of it, as RealityKit has to have one.
    static func key(_ studio: LusterCore.StudioLighting) -> String {
        studio.environmentKey.isEmpty ? showcaseKey : studio.environmentKey
    }

    /// The showcase's panorama.
    static func showcase() async throws -> EnvironmentResource? {
        do {
            return try await showcaseEntry.value().resource
        } catch is StudioResources.Unmade {
            return nil
        }
    }

    /// A hold on a studio's panorama, painted if it is not kept. Nil where
    /// the engine's pixels would not make one.
    static func claim(_ studio: LusterCore.StudioLighting) async -> Claim? {
        let key = key(studio)
        if key == showcaseKey {
            return (try? await showcaseEntry.value()).map(Claim.init)
        }
        let entry: Entry
        if let i = entries.firstIndex(where: { $0.key == key }) {
            entry = entries.remove(at: i)
            entries.append(entry)
        } else {
            let task =
                painting[key]
                ?? Task {
                    let made = await paint(studio.json, key: key)
                    painting[key] = nil
                    if let made { entries.append(made) }
                    return made
                }
            painting[key] = task
            handing[key, default: 0] += 1
            let made = await task.value
            handing[key]! -= 1
            if handing[key] == 0 { handing[key] = nil }
            guard let made else { return nil }
            entry = made
        }
        let claim = Claim(entry)
        entry.claims.append(Weak(claim: claim))
        tidy()
        return claim
    }

    private static func leave(_ claim: Claim, shown: Duration) {
        let entry = claim.entry
        entry.claims.removeAll { $0.claim == nil || $0.claim === claim }
        if shown >= keepAfter { entry.kept = true }
        tidy()
    }

    /// Lets go of what no scene holds: at once if it was only passed
    /// through, and past the last few otherwise.
    private static func tidy() {
        for entry in entries {
            let held = entry.claims.count
            entry.claims.removeAll { $0.claim == nil }
            // A scene that went without letting go showed it for a while,
            // or made a still of it.
            if entry.claims.count < held { entry.kept = true }
        }
        let idle = { (entry: Entry) in entry.claims.isEmpty && handing[entry.key] == nil }
        entries.removeAll { idle($0) && !$0.kept }
        let kept = entries.filter(idle)
        for old in kept.dropLast(keptIdle) {
            entries.removeAll { $0 === old }
        }
    }

    private static func paint(_ lighting: String, key: String) async -> Entry? {
        let clock = Stopwatch()
        guard let painted = await Studio.shared.environmentImage(lighting) else { return nil }
        clock.lap("paint \(key)")
        guard let resource = try? await StudioResources.environment(painted.image) else {
            return nil
        }
        clock.lap("environment")
        return Entry(key: key, resource: resource, range: painted.range)
    }

    private static func makeShowcase() async throws -> Entry {
        guard let image = await Studio.shared.environmentImage() else {
            throw StudioResources.Unmade()
        }
        let resource = try await StudioResources.environment(image)
        return Entry(key: showcaseKey, resource: resource, range: showcaseRange)
    }
}
