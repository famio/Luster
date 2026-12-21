import SwiftUI

/// The sidebar's building blocks, shared by the settings and the studio
/// editor that takes their place.
protocol SidebarPieces {}

extension SidebarPieces {

    func section<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 11) { content() }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(18)
    }

    func label(_ text: LocalizedStringKey) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold))
            .kerning(1.4)
            .foregroundStyle(Palette.sectionLabel)
    }

    /// A setting's name with its switch at the column's right edge.
    func switchRow(_ title: LocalizedStringKey, isOn: Binding<Bool>) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 11))
            Spacer()
            Toggle(title, isOn: isOn)
                .toggleStyle(.switch)
                .tint(Palette.accent)
                .labelsHidden()
        }
    }

    /// A setting's name with its value at the column's right edge, the
    /// slider below them.
    func sliderRow(
        _ title: LocalizedStringKey, value: Binding<Float>, in range: ClosedRange<Float>,
        step: Float, describe: @escaping (Float) -> String
    ) -> some View {
        VStack(spacing: 4) {
            HStack {
                Text(title)
                    .font(.system(size: 11))
                Spacer()
                Text(verbatim: describe(value.wrappedValue))
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(Palette.fileText)
            }
            // Snapped here, not by the slider's own step: a stepped slider
            // draws a tick for each step and leaves its track unfilled.
            Slider(
                value: Binding(
                    get: { value.wrappedValue },
                    set: { raw in
                        let snapped = min(
                            range.upperBound, max(range.lowerBound, (raw / step).rounded() * step))
                        if snapped != value.wrappedValue { value.wrappedValue = snapped }
                    }),
                in: range
            ) { Text(title) }
            .labelsHidden()
            .accessibilityValue(Text(verbatim: describe(value.wrappedValue)))
        }
    }

    var hairline: some View {
        Rectangle().fill(Palette.hairline).frame(height: 1)
    }
}

/// A picker as wide as the column. The current design sizes one to its labels
/// unless asked to stretch; the one before drew it at the column's width.
struct FillWidth: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 26, *) {
            content.buttonSizing(.flexible)
        } else {
            content.frame(maxWidth: .infinity)
        }
    }
}
