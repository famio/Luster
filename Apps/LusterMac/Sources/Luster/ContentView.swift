import Luster
import LusterMacKit
@_spi(Editor) import LusterUI
import SwiftUI

struct ContentView: View {
    @ObservedObject var model: AppModel
    @State private var isDropTarget = false

    var body: some View {
        VStack(spacing: 0) {
            titleBar
            Rectangle().fill(Palette.hairline).frame(height: 1)
            HStack(spacing: 0) {
                // The map is a sibling below the stage, so the badge's view is
                // the same one with it or without: a RealityKit view made anew
                // would strike the badge again.
                VStack(spacing: 0) {
                    stage
                    if model.studio.editing {
                        Rectangle().fill(Palette.sidebarEdge).frame(height: 1)
                        RoomMap(model: model)
                    }
                }
                Rectangle().fill(Palette.sidebarEdge).frame(width: 1)
                SidebarView(model: model)
            }
        }
        .background(Palette.window)
        // Swatches and tiles draw their own selection ring; the system focus
        // ring would duplicate it.
        .focusEffectDisabled()
        .background(UndoManagerReader { model.studio.undoManager = $0 })
        .frame(minWidth: 900, minHeight: 600)
        .alert(item: $model.alert) { alert in
            Alert(
                title: Text(alert.title), message: Text(alert.message),
                dismissButton: .cancel(Text("OK")))
        }
    }

    // MARK: Title bar

    private var titleBar: some View {
        // Centered on the whole bar, not on the space beside the traffic lights.
        Text(verbatim: "LUSTER")
            .font(.system(size: 11, weight: .semibold))
            .kerning(2.4)
            .foregroundStyle(Palette.titleText)
            .frame(maxWidth: .infinity)
            .frame(height: Palette.titleBarHeight)
            .background(Palette.titleBar)
    }

    // MARK: Stage

    private var stage: some View {
        ZStack {
            LusterView(
                source: model.svgData.map { .data($0) },
                options: model.options,
                appearance: model.appearance,
                restingTilt: model.restingTilt,
                restingSpin: model.restingSpin,
                autoRotationEnabled: model.autoRotation,
                autoRotationSpeed: model.autoRotationSpeed,
                entrance: model.playedEntrance,
                entranceDuration: model.entranceDuration
            ) { state in
                switch state {
                case .ready(let badge): model.badge = badge
                case .failed(let error): model.report(error)
                case .idle, .minting: break
                }
            }
            // Only the map's ring watches it, and only while it is shown.
            .onPoseChange { [model] tilt, spin in model.pose.update(tilt: tilt, spin: spin) }
            if model.svgData == nil {
                Text("Open an SVG to make a 3D badge.")
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.fileText)
            }

            VStack {
                Spacer()
                HStack(alignment: .bottom) {
                    Text(model.fileName)
                        .font(.system(size: 10.5, design: .monospaced))
                        .kerning(0.4)
                        .foregroundStyle(Palette.fileText)
                        .padding(.leading, 22)
                        .padding(.bottom, 18)
                    Spacer()
                    Button {
                        model.pickFile()
                    } label: {
                        Label("Open SVG", systemImage: "square.and.arrow.up")
                    }
                    .controlSize(.large)
                    .padding(.trailing, 20)
                    .padding(.bottom, 16)
                }
            }
            .allowsHitTesting(true)

            if model.studio.editing {
                VStack {
                    editingTag.padding(.top, 14)
                    Spacer()
                }
            }

            if isDropTarget { dropVeil }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.window)
        .onDrop(of: SVGDrop.acceptedTypes, isTargeted: $isDropTarget) { providers in
            model.receive(providers)
        }
    }

    /// Says the custom studio is being edited, with a button that shows
    /// the showcase for as long as it is held.
    private var editingTag: some View {
        let comparing = model.studio.comparing
        return HStack(spacing: 10) {
            Circle().fill(Palette.accent).frame(width: 7, height: 7)
            Text("Editing Custom studio")
                .font(.system(size: 12))
                .lineLimit(1)
            Text("Hold to compare with Showcase")
                .font(.system(size: 11))
                .lineLimit(1)
                .padding(.horizontal, 10)
                .padding(.vertical, 3)
                .foregroundStyle(comparing ? Color.white : Color.primary)
                .background(Capsule().fill(comparing ? Color.accentColor : Palette.card))
                .contentShape(Capsule())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { _ in
                            if !model.studio.comparing { model.studio.comparing = true }
                        }
                        .onEnded { _ in model.studio.comparing = false }
                )
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { model.studio.comparing.toggle() }
        }
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .padding(.vertical, 5)
        .background(Capsule().fill(Palette.sidebar))
        .overlay(Capsule().strokeBorder(Palette.hairline))
    }

    private var dropVeil: some View {
        ZStack {
            Palette.dropVeil
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(
                    Palette.accent.opacity(0.55),
                    style: StrokeStyle(lineWidth: 1, dash: [6, 5])
                )
                .frame(width: 210, height: 210)
                .overlay {
                    Text("Drop an SVG")
                        .font(.system(size: 12))
                        .kerning(0.7)
                        .foregroundStyle(Palette.dropText)
                }
        }
        .allowsHitTesting(false)
    }
}

/// Hands the window's undo manager to the studio editor, so ⌘Z and the Edit
/// menu undo its changes.
private struct UndoManagerReader: View {
    @Environment(\.undoManager) private var undoManager
    let found: (UndoManager?) -> Void

    var body: some View {
        Color.clear
            .onAppear { found(undoManager) }
            .onChange(of: undoManager) { found(undoManager) }
    }
}
