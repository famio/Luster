import Foundation

/// The arithmetic behind the studio editor's map and controls, apart from
/// the views so it can be tested. Angles in are radians; the map's are
/// degrees: azimuth across, from the back on the left (-180) through the
/// camera (0) to the back on the right (180), elevation up from the horizon.
public enum StudioGeometry {

    /// Degrees, kept to -180 up to 180.
    public static func wrap(_ degrees: Double) -> Double {
        let d = (degrees + 180).truncatingRemainder(dividingBy: 360)
        return (d < 0 ? d + 360 : d) - 180
    }

    /// Where in the room the face of a badge turned to `tilt` (about x) and
    /// `spin` (about y) mirrors the camera's view to: the part of the room it
    /// shows, in degrees. The face looks down +z, toward the camera, when
    /// unturned. Its back, facing the camera, shows the same place.
    public static func faceReflects(tilt: Double, spin: Double) -> (
        azimuth: Double, elevation: Double
    ) {
        let n = (x: sin(spin), y: -sin(tilt) * cos(spin), z: cos(tilt) * cos(spin))
        // The view down -z, reflected in the face.
        let r = (x: 2 * n.z * n.x, y: 2 * n.z * n.y, z: -1 + 2 * n.z * n.z)
        return (degrees(atan2(r.x, r.z)), degrees(asin(min(1, max(-1, r.y)))))
    }

    /// How round a panel's corners are, as the painter draws its edge: the
    /// exponent of a superellipse.
    public enum Shape: Sendable {
        case ellipse, rounded, rectangle

        var power: Double {
            switch self {
            case .ellipse: 2
            case .rounded: 4
            case .rectangle: 8
            }
        }
    }

    /// A panel's outline on the map, in degrees: its edge on its own plane,
    /// as the painter lays it out, turned into azimuth and elevation. It is
    /// kept unwrapped about its centre, so one across the back runs past an
    /// edge and is drawn a turn to either side as well. One over the zenith
    /// or the nadir goes round the whole room: it is closed along the map's
    /// top or bottom edge, its seam where its edge crosses the back.
    /// `turn` is the studio's rotation, radians.
    public static func outline(
        azimuth: Double, elevation: Double, width: Double, height: Double, roll: Double,
        shape: Shape, turn: Double = 0, points count: Int = 64
    ) -> [(azimuth: Double, elevation: Double)] {
        let az = azimuth + turn
        let el = elevation
        let c = [cos(el) * sin(az), sin(el), cos(el) * cos(az)]
        let across0 = [cos(az), 0, -sin(az)]
        let up0 = [-sin(el) * sin(az), cos(el), -sin(el) * cos(az)]
        let (s, co) = (sin(roll), cos(roll))
        let across = (0..<3).map { across0[$0] * co + up0[$0] * s }
        let up = (0..<3).map { -across0[$0] * s + up0[$0] * co }
        let half = [tan(min(width, 3) / 2), tan(min(height, 3) / 2)]
        let exponent = 2 / shape.power
        var points: [(azimuth: Double, elevation: Double)] = []
        var last = degrees(az)
        for k in 0..<count {
            let a = Double(k) / Double(count) * 2 * .pi
            let x = sign(cos(a)) * pow(abs(cos(a)), exponent) * half[0]
            let y = sign(sin(a)) * pow(abs(sin(a)), exponent) * half[1]
            let d = (0..<3).map { c[$0] + x * across[$0] + y * up[$0] }
            var pointAz = degrees(atan2(d[0], d[2]))
            // Kept beside the last point, past ±180 if need be.
            pointAz += 360 * ((last - pointAz) / 360).rounded()
            last = pointAz
            let length = (d[0] * d[0] + d[1] * d[1] + d[2] * d[2]).squareRoot()
            points.append((pointAz, degrees(asin(min(1, max(-1, d[1] / length))))))
        }
        guard let first = points.first, let end = points.last,
            abs(end.azimuth - first.azimuth) > 180
        else { return points }

        // Round the room: start where the edge is nearest the back, so the
        // seam lies along the map's own edge.
        let atBack = { (az: Double) in abs(wrap(az)) }
        let j = points.indices.max { atBack(points[$0].azimuth) < atBack(points[$1].azimuth) } ?? 0
        var round = Array(points[j...] + points[..<j])
        for k in 1..<round.count {
            let az = round[k].azimuth
            round[k].azimuth = az + 360 * ((round[k - 1].azimuth - az) / 360).rounded()
        }
        let start = round[0].azimuth
        let back = start + (round[round.count - 1].azimuth - start > 0 ? 360 : -360)
        let pole: Double = c[1] > 0 ? 90 : -90
        round.append((back, round[0].elevation))
        round.append((back, pole))
        round.append((start, pole))
        return round
    }

    private static func degrees(_ radians: Double) -> Double { radians * 180 / .pi }
    private static func sign(_ v: Double) -> Double { v < 0 ? -1 : v > 0 ? 1 : 0 }
}

/// A light's intensity, 0 to 1000, on a slider of five decades from 0.01,
/// its far left 0.
public enum IntensityScale {
    public static let range: ClosedRange<Double> = 0...1000

    public static func slider(_ intensity: Double) -> Double {
        intensity <= 0.01 ? 0 : min(1, log10(intensity / 0.01) / 5)
    }

    /// Three figures, as a typed value would be.
    public static func intensity(_ slider: Double) -> Double {
        guard slider > 0 else { return 0 }
        let v = 0.01 * pow(10, 5 * min(1, slider))
        let scale = pow(10, 2 - floor(log10(v)))
        return (v * scale).rounded() / scale
    }
}

/// What a lamp is, as the engine reads one: a cone counts only with a
/// distance.
public enum LampKind: String, CaseIterable, Sendable {
    case directional = "Directional"
    case point = "Point"
    case spot = "Spot"

    public init(distance: Float?, cone: Float?) {
        self = distance == nil ? .directional : cone == nil ? .point : .spot
    }
}

/// The studio's colours are linear; a colour well is sRGB.
public enum LinearColor {
    public static func srgb(_ linear: Double) -> Double {
        let v = min(1, max(0, linear))
        return v <= 0.003_130_8 ? 12.92 * v : 1.055 * pow(v, 1 / 2.4) - 0.055
    }

    public static func linear(_ srgb: Double) -> Double {
        let v = min(1, max(0, srgb))
        return v <= 0.040_45 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
    }
}
