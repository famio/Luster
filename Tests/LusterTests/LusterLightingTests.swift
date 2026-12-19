import CoreGraphics
import Foundation
import RealityKit
import Testing

@testable import Luster

/// The engine's two lightings read back from their JSON as themselves, and
/// are known by their names.
@Test func theEnginesLightingsReadBackFromTheirJSON() throws {
    for lighting in LusterLighting.presets {
        #expect(try LusterLighting(json: lighting.json()) == lighting)
        #expect(lighting.name.flatMap(LusterLighting.init(named:)) == lighting)
    }
    #expect(LusterLighting.showcase.panels.count == 13 && LusterLighting.showcase.lamps.isEmpty)
    #expect(LusterLighting.off.lamps.count == 4 && LusterLighting.off.surfaces == .matte)
    #expect(LusterLighting(named: "studio") == nil)
    var moved = LusterLighting.showcase
    moved.exposure = 1
    #expect(moved.name == nil && moved != .showcase)
}

/// What JSON leaves out takes the engine's default, read here or by the
/// engine.
@Test func whatJSONLeavesOutTakesTheEnginesDefault() throws {
    let json = Data(#"{"panels":[{}],"lamps":[{}],"surround":[{}]}"#.utf8)
    let read = try LusterLighting(json: json)
    let decoded = try JSONDecoder().decode(LusterLighting.self, from: json)
    #expect(read.panels == [LusterPanel()] && read.lamps == [LusterLamp()])
    #expect(decoded.panels == read.panels && decoded.lamps == read.lamps)
    #expect(read.surround == decoded.surround)
    #expect(LusterLighting().surround == nil && LusterLighting().surfaces == .polished)
}

/// The JSON is the one every platform writes: camelCase, colours as lists,
/// a falloff as two numbers, and a lamp's distance and cone only when set.
@Test func theJSONIsTheSharedOne() throws {
    let lighting = LusterLighting(
        panels: [LusterPanel(falloffTop: 0.5)],
        lamps: [LusterLamp(distance: 2), LusterLamp(followsCamera: true)])
    let object = try #require(
        JSONSerialization.jsonObject(with: lighting.json()) as? [String: Any])
    #expect(object["version"] as? Int == 1)
    let panel = try #require((object["panels"] as? [[String: Any]])?.first)
    #expect(panel["falloff"] as? [Double] == [0.5, 1] && panel["color"] as? [Double] == [1, 1, 1])
    let lamps = try #require(object["lamps"] as? [[String: Any]])
    #expect(lamps[0]["distance"] as? Double == 2 && lamps[0]["cone"] == nil)
    #expect(lamps[1]["followsCamera"] as? Bool == true && lamps[1]["coneSoftness"] != nil)
    #expect(object["surround"] == nil)
}

/// A lighting that is none, or newer than this engine, is refused; one with
/// numbers JSON cannot hold still writes, and is equal to itself.
@Test func whatIsNoLightingIsRefused() throws {
    #expect(throws: LusterError.self) { try LusterLighting(json: Data("{".utf8)) }
    #expect(throws: LusterError.self) { try LusterLighting(json: Data(#"{"version":2}"#.utf8)) }
    do {
        _ = try LusterLighting(json: Data(#"{"panels":"left"}"#.utf8))
        Issue.record("read what is no lighting")
    } catch let LusterError.invalidLighting(reason) {
        #expect(!reason.isEmpty)
    }
    let wild = LusterLighting(
        panels: [LusterPanel(width: .nan, intensity: .infinity)], exposure: .nan)
    #expect(wild == wild)
    let read = try LusterLighting(json: wild.json())
    #expect(read.panels[0].width == 0.5 && read.panels[0].intensity == 1000 && read.exposure == 0)
}

/// A studio of one's own is painted and lit as it says; the two lightings
/// share the showcase's panorama, which the lamps' lighting leaves dark.
@MainActor
@Test func aStudioOfOnesOwnIsPaintedAndLit() async throws {
    let badge = try await LusterEngine.mint(.url(fixture("sample-badge.svg")))
    let scene = try await LusterScene.make(badge, appearance: .init())
    let showcase = try #require(scene.shownEnvironment)
    #expect(scene.shownLamps.isEmpty)
    await scene.apply(.init(lighting: .off))
    #expect(scene.shownEnvironment == showcase && scene.shownLamps.count == 4)

    var own = LusterLighting.showcase
    own.panels[0].intensity = 12
    own.lamps = [LusterLamp(distance: 2), LusterLamp(distance: 3, cone: 0.4)]
    await scene.apply(.init(lighting: own))
    #expect(scene.shownEnvironment != showcase)
    #expect(scene.shownLamps.map { type(of: $0) == PointLight.self } == [true, false])
    #expect(scene.shownLamps.last is SpotLight)

    // Turned and brighter, it is the same panorama.
    let painted = scene.shownEnvironment
    own.rotation = 1
    own.exposure = 1
    await scene.apply(.init(lighting: own))
    #expect(scene.shownEnvironment == painted)
}

/// Lightings asked for quickly, as a slider asks, end on the last; a
/// panorama shown only a moment is not kept once it is let go, and one
/// shown a while is.
@MainActor
@Test func lightingsAskedForQuicklyEndOnTheLast() async throws {
    let badge = try await LusterEngine.mint(.url(fixture("sample-badge.svg")))
    let scene = try await LusterScene.make(badge, appearance: .init())
    func studio(_ intensity: Float) -> LusterAppearance {
        var lighting = LusterLighting.showcase
        lighting.panels[1].intensity = intensity
        return LusterAppearance(lighting: lighting)
    }
    let asked = (0..<6).map { studio(2.5 + Float($0) / 10) }
    await withTaskGroup { group in
        for appearance in asked {
            group.addTask { await scene.apply(appearance) }
            await Task.yield()
        }
    }
    #expect(scene.appearance == asked.last)
    let last = scene.shownEnvironment
    #expect(last != nil && Environments.keys.contains(last!))
    // Held a while, then let go: kept. Those passed through were not.
    try await Task.sleep(for: .milliseconds(600))
    await scene.apply(.init())
    #expect(Environments.keys.contains(last!))
    // The cache is the process's, and other tests use it at once: only the
    // panoramas asked for here count.
    let ours = Set(try asked.map { try LusterScene.studio($0.lighting).environmentKey })
    let passed = Set(Environments.keys).intersection(ours).subtracting([last!])
    #expect(passed.count <= 1, "\(passed)")
}

/// A spot is as bright at the badge's centre as a directional lamp of the
/// same intensity, and a point lamp too, near or far.
@MainActor
@Test func aNearLampIsAsBrightAsAFarOne() async throws {
    let badge = try await LusterEngine.mint(.url(fixture("sample-badge.svg")))
    func centre(_ lamp: LusterLamp) async throws -> Double {
        let lighting = LusterLighting(lamps: [lamp], surround: [], surfaces: .matte)
        let image = try await LusterSnapshot.image(
            badge, appearance: .init(lighting: lighting), pose: .zero, pixelSize: 64,
            background: LusterColor(red: 0, green: 0, blue: 0))
        return brightness(image, around: 32)
    }
    let far = try await centre(LusterLamp(intensity: 60))
    for lamp in [
        LusterLamp(intensity: 60, distance: 2), LusterLamp(intensity: 60, distance: 8),
        LusterLamp(intensity: 60, distance: 4, cone: 0.6, coneSoftness: 0),
        LusterLamp(intensity: 60, distance: 2, cone: 1.2, coneSoftness: 0.3),
    ] {
        let near = try await centre(lamp)
        #expect(abs(near - far) < 0.03 * far, "\(lamp): \(near) against \(far)")
    }
}

/// The mean of the 8 by 8 pixels about (`at`, `at`).
private func brightness(_ image: CGImage, around at: Int) -> Double {
    let size = image.width
    var bytes = [UInt8](repeating: 0, count: size * size * 4)
    let context = CGContext(
        data: &bytes, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
    var sum = 0.0
    for y in (at - 4)..<(at + 4) {
        for x in (at - 4)..<(at + 4) {
            let i = (y * size + x) * 4
            sum += Double(bytes[i]) + Double(bytes[i + 1]) + Double(bytes[i + 2])
        }
    }
    return sum / 64 / 3
}

/// Re-plating alone, the lighting as it was, plates the badge anew.
@MainActor
@Test func aNewMetalAloneReplatesTheBadge() async throws {
    let badge = try await LusterEngine.mint(.url(fixture("sample-badge.svg")))
    let scene = try await LusterScene.make(badge, appearance: .init(metal: .gold))
    let gold = scene.model.model?.materials.compactMap { $0 as? PhysicallyBasedMaterial }
        .map { $0.baseColor.tint }
    await scene.apply(.init(metal: .silver))
    let silver = scene.model.model?.materials.compactMap { $0 as? PhysicallyBasedMaterial }
        .map { $0.baseColor.tint }
    #expect(gold != silver)
}

/// A panorama just painted is kept for whoever asked for it, even when
/// another scene lets go of one before that caller has it in hand.
@MainActor
@Test func aPanoramaJustPaintedIsNotLetGoBeforeItIsClaimed() async throws {
    func lighting(_ intensity: Float) -> LusterLighting {
        var lighting = LusterLighting.showcase
        lighting.panels[3].intensity = intensity
        return lighting
    }
    // Something else held, to let go of at the wrong moment.
    let other = try #require(await Environments.claim(try LusterScene.studio(lighting(0.31))))
    let fresh = try LusterScene.studio(lighting(0.37))
    let asking = Task { await Environments.claim(fresh) }
    while !Environments.keys.contains(fresh.environmentKey) { await Task.yield() }
    other.leave(shown: .zero)
    let claim = try #require(await asking.value)
    #expect(Environments.keys.contains(claim.entry.key))
}
