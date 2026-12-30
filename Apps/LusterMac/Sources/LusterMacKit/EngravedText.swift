import Foundation

/// The text for a badge's back, as the engine can engrave it.
public enum EngravedText {

    /// `typed` with its full-width letters, and the quotes and dashes a
    /// keyboard makes of the plain ones, as ASCII: the engine has outlines for
    /// that and 年月日 only.
    public static func plain(_ typed: String) -> String {
        typed.precomposedStringWithCompatibilityMapping
            .replacing(/[‘’]/, with: "'")
            .replacing(/[“”]/, with: "\"")
            .replacing("—", with: "--")
            .replacing(/[–−]/, with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
