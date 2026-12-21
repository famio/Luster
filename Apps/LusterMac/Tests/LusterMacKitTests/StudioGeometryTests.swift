import XCTest

@testable import LusterMacKit

final class StudioGeometryTests: XCTestCase {

    private func radians(_ degrees: Double) -> Double { degrees * .pi / 180 }

    func testWrapKeepsDegreesWithinATurn() {
        XCTAssertEqual(StudioGeometry.wrap(190), -170, accuracy: 1e-9)
        XCTAssertEqual(StudioGeometry.wrap(-190), 170, accuracy: 1e-9)
        XCTAssertEqual(StudioGeometry.wrap(540), -180, accuracy: 1e-9)
        XCTAssertEqual(StudioGeometry.wrap(45), 45, accuracy: 1e-9)
    }

    /// Unturned, the face mirrors the camera's view straight back at it.
    func testAnUnturnedFaceReflectsTheCamera() {
        let face = StudioGeometry.faceReflects(tilt: 0, spin: 0)
        XCTAssertEqual(face.azimuth, 0, accuracy: 1e-9)
        XCTAssertEqual(face.elevation, 0, accuracy: 1e-9)
    }

    /// A mirror turned by an angle turns what it shows by twice that.
    func testATurnedFaceReflectsTwiceItsTurn() {
        let face = StudioGeometry.faceReflects(tilt: 0, spin: radians(-20))
        XCTAssertEqual(face.azimuth, -40, accuracy: 1e-6)
        XCTAssertEqual(face.elevation, 0, accuracy: 1e-6)
        let tilted = StudioGeometry.faceReflects(tilt: radians(7), spin: 0)
        XCTAssertEqual(tilted.elevation, -14, accuracy: 1e-6)
    }

    /// Its back, facing the camera, shows the same place.
    func testTheBackReflectsWhereTheFaceWould() {
        let face = StudioGeometry.faceReflects(tilt: 0.1, spin: 0.3)
        let back = StudioGeometry.faceReflects(tilt: 0.1, spin: 0.3 + .pi)
        XCTAssertEqual(face.azimuth, back.azimuth, accuracy: 1e-6)
        XCTAssertEqual(face.elevation, back.elevation, accuracy: 1e-6)
    }

    /// A small panel ahead spans about its own angles on the map.
    func testASmallPanelSpansItsAngles() {
        let points = StudioGeometry.outline(
            azimuth: 0, elevation: 0, width: radians(20), height: radians(10), roll: 0,
            shape: .rectangle)
        XCTAssertEqual(points.count, 64)
        let azimuths = points.map(\.azimuth)
        let elevations = points.map(\.elevation)
        XCTAssertEqual(azimuths.max()! - azimuths.min()!, 20, accuracy: 0.5)
        XCTAssertEqual(elevations.max()! - elevations.min()!, 10, accuracy: 0.5)
    }

    /// Rolled a quarter turn, a wide panel stands tall.
    func testARolledPanelTurnsOnTheMap() {
        let points = StudioGeometry.outline(
            azimuth: 0, elevation: 0, width: radians(30), height: radians(6),
            roll: .pi / 2, shape: .rectangle)
        let azimuths = points.map(\.azimuth)
        let elevations = points.map(\.elevation)
        XCTAssertLessThan(azimuths.max()! - azimuths.min()!, 8)
        XCTAssertGreaterThan(elevations.max()! - elevations.min()!, 28)
    }

    /// One across the back runs past ±180 rather than jumping across.
    func testAPanelAcrossTheBackStaysInOnePiece() {
        let points = StudioGeometry.outline(
            azimuth: radians(179), elevation: 0, width: radians(20), height: radians(20), roll: 0,
            shape: .ellipse)
        let azimuths = points.map(\.azimuth)
        XCTAssertGreaterThan(azimuths.max()!, 180)
        XCTAssertLessThan(azimuths.max()! - azimuths.min()!, 25)
    }

    /// The studio's rotation moves it round.
    func testTheStudiosRotationTurnsAPanel() {
        let points = StudioGeometry.outline(
            azimuth: 0, elevation: 0, width: radians(10), height: radians(10), roll: 0,
            shape: .ellipse, turn: radians(30))
        let mean = points.map(\.azimuth).reduce(0, +) / Double(points.count)
        XCTAssertEqual(mean, 30, accuracy: 0.5)
    }

    /// One over the zenith covers the map to its top edge, all the way
    /// across, with its seam at the back.
    func testAPanelOverTheZenithFillsToTheTop() {
        let points = StudioGeometry.outline(
            azimuth: 0, elevation: radians(75), width: radians(60), height: radians(60), roll: 0,
            shape: .rectangle)
        let azimuths = points.map(\.azimuth)
        XCTAssertEqual(azimuths.max()! - azimuths.min()!, 360, accuracy: 1e-6)
        XCTAssertEqual(points.suffix(2).map(\.elevation), [90, 90])
        XCTAssertEqual(abs(StudioGeometry.wrap(points[0].azimuth)), 180, accuracy: 6)
    }

    func testAPanelUnderTheNadirFillsToTheBottom() {
        let points = StudioGeometry.outline(
            azimuth: 0, elevation: radians(-80), width: radians(40), height: radians(40), roll: 0,
            shape: .ellipse)
        XCTAssertEqual(points.last!.elevation, -90)
    }

    func testIntensityRunsFiveDecadesFromZero() {
        XCTAssertEqual(IntensityScale.slider(0), 0)
        XCTAssertEqual(IntensityScale.slider(1000), 1, accuracy: 1e-9)
        XCTAssertEqual(IntensityScale.slider(1), 0.4, accuracy: 1e-9)
        XCTAssertEqual(IntensityScale.intensity(0), 0)
        XCTAssertEqual(IntensityScale.intensity(1), 1000)
        XCTAssertEqual(IntensityScale.intensity(0.4), 1)
        // Three figures.
        XCTAssertEqual(IntensityScale.intensity(IntensityScale.slider(3.456)), 3.46)
    }

    /// A cone without a distance is a directional lamp, as the engine reads it.
    func testALampsKindIsTheEngines() {
        XCTAssertEqual(LampKind(distance: nil, cone: nil), .directional)
        XCTAssertEqual(LampKind(distance: nil, cone: 0.4), .directional)
        XCTAssertEqual(LampKind(distance: 3, cone: nil), .point)
        XCTAssertEqual(LampKind(distance: 3, cone: 0.4), .spot)
    }

    func testColoursGoBetweenLinearAndSRGB() {
        for v in [0, 0.002, 0.2, 0.5, 1.0] {
            XCTAssertEqual(LinearColor.linear(LinearColor.srgb(v)), v, accuracy: 1e-9)
        }
        XCTAssertEqual(LinearColor.srgb(0.214_041), 0.5, accuracy: 1e-4)
    }
}
