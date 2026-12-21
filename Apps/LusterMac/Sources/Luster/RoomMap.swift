import Luster
import LusterMacKit
import SwiftUI

/// The room the badge stands in, laid flat under the stage while the custom
/// studio is edited: round the badge across, from the back through the
/// camera to the back again, and ceiling to floor down. The panels are drawn
/// as the badge sees them, the lamps as markers, and a ring shows what the
/// badge's face reflects. A drag moves a light; a click picks it.
struct RoomMap: View {
    @ObservedObject var model: AppModel

    /// Points a degree.
    static let k: CGFloat = 1.6
    static let width = 360 * k
    static let height = 180 * k

    private var editor: StudioEditor { model.studio }
    private var studio: EditedStudio { editor.studio }

    @State private var drag: Drag?
    @State private var scrollWidth: CGFloat = 0

    /// A light being dragged: where it and the pointer started, degrees.
    private struct Drag {
        var light: PickedLight?
        var from: (azimuth: Double, elevation: Double)
        var moved = false
    }

    var body: some View {
        VStack(spacing: 0) {
            head
            if editor.mapOpen {
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: 8) {
                        yAxis
                        VStack(spacing: 4) {
                            map
                            xAxis
                        }
                    }
                    .padding(.top, 8)
                    .frame(minWidth: scrollWidth)
                }
                .scrollIndicators(.automatic)
                .defaultScrollAnchor(.center)
                .onGeometryChange(for: CGFloat.self) {
                    $0.size.width
                } action: {
                    scrollWidth = $0
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 10)
        .padding(.bottom, 14)
        .background(Palette.sidebar)
    }

    // MARK: Head and axes

    private var head: some View {
        HStack(spacing: 12) {
            Button {
                editor.mapOpen.toggle()
            } label: {
                Text(verbatim: "\(editor.mapOpen ? "▾" : "▸") THE ROOM, AS THE BADGE SEES IT")
                    .font(.system(size: 10, weight: .semibold))
                    .kerning(1.4)
                    .foregroundStyle(Palette.sectionLabel)
            }
            .buttonStyle(.plain)
            .accessibilityValue(Text(verbatim: editor.mapOpen ? "open" : "folded"))
            Spacer()
            Text(verbatim: "Drag a light to move it · click to pick · ⌘Z to undo")
                .font(.system(size: 11))
                .foregroundStyle(Palette.fileText)
                .lineLimit(1)
        }
        .frame(height: 26)
    }

    private var yAxis: some View {
        ZStack(alignment: .topTrailing) {
            axisLabel("Ceiling").offset(y: -6)
            axisLabel("Eye level").offset(y: Self.height / 2 - 6)
            axisLabel("Floor").offset(y: Self.height - 12)
        }
        .frame(width: 56, height: Self.height, alignment: .topTrailing)
    }

    private var xAxis: some View {
        ZStack(alignment: .topLeading) {
            axisLabel("Back")
            axisLabel("Left").position(x: 90 * Self.k, y: 7)
            axisLabel("Front · camera", primary: true).position(x: 180 * Self.k, y: 7)
            axisLabel("Right").position(x: 270 * Self.k, y: 7)
            axisLabel("Back").frame(maxWidth: .infinity, alignment: .trailing)
        }
        .frame(width: Self.width, height: 16, alignment: .topLeading)
    }

    private func axisLabel(_ text: String, primary: Bool = false) -> some View {
        Text(verbatim: text)
            .font(.system(size: 11))
            .foregroundStyle(primary ? Color.primary : Palette.fileText)
            .fixedSize()
    }

    // MARK: The map

    private static func point(_ azimuth: Double, _ elevation: Double) -> CGPoint {
        CGPoint(x: (azimuth + 180) * k, y: (90 - elevation) * k)
    }

    private static let faceBlue = Color(red: 0x8F / 255, green: 0xD3 / 255, blue: 1)
    private static let accent = Color(red: 1, green: 0xCC / 255, blue: 0x85 / 255)

    /// Each panel's outline on the map, a turn to either side as well for
    /// those across the back.
    private func outlines(_ i: Int) -> [Path] {
        let p = studio.panels[i].light
        let shape: StudioGeometry.Shape =
            switch p.shape {
            case .ellipse: .ellipse
            case .rounded: .rounded
            case .rectangle: .rectangle
            }
        let points = StudioGeometry.outline(
            azimuth: Double(p.azimuth), elevation: Double(p.elevation), width: Double(p.width),
            height: Double(p.height), roll: Double(p.roll), shape: shape,
            turn: Double(studio.rotation))
        return [-Self.width, 0, Self.width].map { offset in
            var path = Path()
            path.addLines(
                points.map {
                    Self.point($0.azimuth, $0.elevation).applying(.init(translationX: offset, y: 0))
                })
            path.closeSubpath()
            return path
        }
    }

    /// Largest first, so the small ones lie on top.
    private var panelOrder: [Int] {
        studio.panels.indices.sorted {
            let a = studio.panels[$0].light
            let b = studio.panels[$1].light
            return a.width * a.height > b.width * b.height
        }
    }

    private var map: some View {
        ZStack(alignment: .topLeading) {
            Canvas { context, size in drawPanels(&context, size) }
            // A turn to either side as well, for one at the back that the
            // map's edge cuts; only the middle one is read out.
            ForEach(studio.lamps.indices, id: \.self) { i in
                ForEach([-Self.width, 0, Self.width], id: \.self) { offset in
                    lampMarker(i, offset: offset)
                }
            }
            FaceRing(
                pose: model.pose, resting: SIMD2(model.restingTilt, model.restingSpin),
                color: Self.faceBlue, point: Self.point)
        }
        .frame(width: Self.width, height: Self.height)
        .background(Color(red: 0x12 / 255, green: 0x12 / 255, blue: 0x15 / 255))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.hairline))
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged(dragChanged)
                .onEnded { _ in
                    if drag?.moved == true { editor.commit() }
                    drag = nil
                }
        )
        .environment(\.colorScheme, .dark)
    }

    private func drawPanels(_ context: inout GraphicsContext, _ size: CGSize) {
        // A line every 45°.
        var grid = Path()
        for x in stride(from: 0, through: size.width, by: 45 * Self.k) {
            grid.addRect(CGRect(x: x, y: 0, width: 1, height: size.height))
        }
        for y in stride(from: 0, through: size.height, by: 45 * Self.k) {
            grid.addRect(CGRect(x: 0, y: y, width: size.width, height: 1))
        }
        context.fill(grid, with: .color(.white.opacity(0.07)))

        let brightness = pow(2, Double(studio.exposure) / 2)
        for i in panelOrder {
            let shown = studio.panels[i]
            let p = shown.light
            let selected = editor.picked == .panel(i)
            for path in outlines(i) {
                if shown.shown {
                    let a =
                        min(0.92, 0.18 + 0.32 * log10(1 + Double(p.intensity) * 3)) * brightness
                    let color = StudioSidebar.swatch(p.color)
                    // Falloff grades it top to bottom, along its own up as it
                    // rolls.
                    let box = path.boundingRect
                    let roll = Double(p.roll)
                    let half = CGSize(
                        width: sin(roll) * box.width / 2, height: cos(roll) * box.height / 2)
                    let gradient = Gradient(colors: [
                        color.opacity(min(1, a * Double(p.falloffTop))),
                        color.opacity(min(1, a * Double(p.falloffBottom))),
                    ])
                    context.drawLayer { layer in
                        let blur = Double(p.softness) * 10 * 0.72
                        if blur > 0 { layer.addFilter(.blur(radius: blur)) }
                        layer.fill(
                            path,
                            with: .linearGradient(
                                gradient,
                                startPoint: CGPoint(
                                    x: box.midX - half.width, y: box.midY - half.height),
                                endPoint: CGPoint(
                                    x: box.midX + half.width, y: box.midY + half.height)))
                    }
                }
                if selected {
                    context.stroke(path, with: .color(Self.accent), lineWidth: 1.5)
                } else if !shown.shown {
                    context.stroke(
                        path, with: .color(.white.opacity(0.2)),
                        style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                }
            }
        }
    }

    private func lampMarker(_ i: Int, offset: CGFloat) -> some View {
        let shown = studio.lamps[i]
        let lamp = shown.light
        let kind = LampKind(distance: lamp.distance, cone: lamp.cone)
        let selected = editor.picked == .lamp(i)
        let point = lampPoint(lamp)
        let at = CGPoint(x: point.x + offset, y: point.y)
        let icon =
            switch kind {
            case .directional: "sun.max"
            case .point: "lightbulb"
            case .spot: "flashlight.off.fill"
            }
        return ZStack {
            if kind == .spot, let cone = lamp.cone {
                let r = min(90, max(10, Double(cone) * 180 / .pi * Self.k * 0.6))
                Circle()
                    .strokeBorder(
                        .white.opacity(0.55), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3])
                    )
                    .frame(width: r * 2, height: r * 2)
            }
            Circle()
                .fill(StudioSidebar.swatch(lamp.color))
                .overlay(
                    Circle().strokeBorder(selected ? Self.accent : Color(white: 0.04), lineWidth: 2)
                )
                .frame(width: 28, height: 28)
                .background(Circle().fill(Self.accent.opacity(selected ? 0.3 : 0)).padding(-4))
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color(white: 0.04))
        }
        .opacity(shown.shown ? 1 : 0.35)
        .position(at)
        .allowsHitTesting(false)
        .accessibilityElement()
        .accessibilityLabel(Text(verbatim: "Lamp \(i + 1)"))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { editor.picked = .lamp(i) }
        .accessibilityHidden(offset != 0)
    }

    /// A lamp that follows the camera is not turned by the studio's rotation.
    private func lampPoint(_ lamp: LusterLamp) -> CGPoint {
        let turn = lamp.followsCamera ? 0 : Double(studio.rotation)
        let azimuth = StudioGeometry.wrap((Double(lamp.azimuth) + turn) * 180 / .pi)
        return Self.point(azimuth, Double(lamp.elevation) * 180 / .pi)
    }

    // MARK: Picking and dragging

    /// The light under a point: a lamp's marker over the panels, a small
    /// panel over a large one.
    private func light(at point: CGPoint) -> PickedLight? {
        for i in studio.lamps.indices.reversed() {
            let at = lampPoint(studio.lamps[i].light)
            for offset in [-Self.width, 0, Self.width]
            where hypot(at.x + offset - point.x, at.y - point.y) <= 15 {
                return .lamp(i)
            }
        }
        for i in panelOrder.reversed() where outlines(i).contains(where: { $0.contains(point) }) {
            return .panel(i)
        }
        return nil
    }

    private func dragChanged(_ value: DragGesture.Value) {
        if drag == nil {
            let light = light(at: value.startLocation)
            let from: (Double, Double)
            switch light {
            case .panel(let i):
                let p = studio.panels[i].light
                from = (Double(p.azimuth), Double(p.elevation))
            case .lamp(let i):
                let l = studio.lamps[i].light
                from = (Double(l.azimuth), Double(l.elevation))
            case nil:
                from = (0, 0)
            }
            drag = Drag(light: light, from: (from.0 * 180 / .pi, from.1 * 180 / .pi))
            if let light, editor.picked != light { editor.picked = light }
        }
        guard let light = drag?.light, let from = drag?.from, editor.exists(light) else { return }
        let dx = value.translation.width / Self.k
        let dy = value.translation.height / Self.k
        guard drag?.moved == true || hypot(dx, dy) >= 1 else { return }
        drag?.moved = true
        let azimuth = Float(StudioGeometry.wrap(from.azimuth + dx).rounded()) * .pi / 180
        let elevation = Float(min(90, max(-90, from.elevation - dy)).rounded()) * .pi / 180
        switch light {
        case .panel(let i):
            editor.studio.panels[i].light.azimuth = azimuth
            editor.studio.panels[i].light.elevation = elevation
        case .lamp(let i):
            editor.studio.lamps[i].light.azimuth = azimuth
            editor.studio.lamps[i].light.elevation = elevation
        }
    }
}

/// The badge's pose on screen, as the view tells it while the studio is
/// edited. Watched by the ring alone, so the rest of the window is not drawn
/// again each frame the badge turns.
@MainActor
final class LivePose: ObservableObject {
    /// Tilt and spin, radians; nil until the view has told one.
    @Published private(set) var pose: SIMD2<Float>?

    func update(tilt: Float, spin: Float) {
        pose = SIMD2(tilt, spin)
    }
}

/// What the badge's face reflects: the ring follows the badge as it is
/// dragged, coasts, turns on its own, or is put to a new resting pose.
private struct FaceRing: View {
    @ObservedObject var pose: LivePose
    /// Shown until the view tells a pose.
    let resting: SIMD2<Float>
    let color: Color
    let point: (Double, Double) -> CGPoint

    var body: some View {
        let shown = pose.pose ?? resting
        let face = StudioGeometry.faceReflects(tilt: Double(shown.x), spin: Double(shown.y))
        let at = point(face.azimuth, face.elevation)
        ZStack(alignment: .topLeading) {
            Circle()
                .strokeBorder(color, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                .frame(width: 26, height: 26)
                .position(at)
            Text(verbatim: "face reflects")
                .font(.system(size: 10))
                .foregroundStyle(color)
                .shadow(color: .black, radius: 1, y: 1)
                .fixedSize()
                .position(x: at.x, y: at.y + 22)
        }
        .allowsHitTesting(false)
    }
}
