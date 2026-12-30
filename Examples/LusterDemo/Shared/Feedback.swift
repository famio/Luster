import Foundation
import LusterUI

/// What the demo tells the person using it, and the status line that tells a
/// developer more: how long a badge took and the longest frame gap, which
/// mean nothing to the rest, so it is there only with `-status`.
enum Feedback {
    /// Whether the status line is shown: the UI tests read it, and so does
    /// a developer timing the frames.
    static var showsStatus: Bool { CommandLine.arguments.contains("-status") }

    /// What the badge's place says when no badge could be made of the SVG.
    static let failureTitle = "Couldn't make a badge"

    /// What went wrong, as a person would read it.
    static func describe(_ error: any Error) -> String {
        guard let error = error as? LusterError else { return error.localizedDescription }
        switch error {
        case .invalidSVG(let reason): return "Not an SVG: \(reason)"
        case .inputTooComplex(let reason): return "Too complex: \(reason)"
        case .nothingToMint: return "The SVG draws nothing to make a badge of."
        case .unsupportedText(let characters): return "Can't engrave: \(characters)"
        case .tooLarge(let bytes): return "Too large: \(bytes / 1024) KB."
        case .unreadableSource(let reason): return "Couldn't read it: \(reason)"
        case .engineFailure(let reason): return "The engine went wrong: \(reason)"
        case .invalidLighting(let reason): return "Not a lighting: \(reason)"
        }
    }

    /// What the passing note says when the badge on screen stays because no
    /// other could be made.
    static func failed(_ error: any Error) -> String {
        "\(failureTitle): \(describe(error))"
    }

    /// What the passing note says once `bytes` are saved as `name`.
    static func saved(_ bytes: Data, as name: String) -> String {
        "Saved \(name).glb (\(bytes.count / 1024) KB)"
    }

    static let notSaved = "Not saved"

    static func notSaved(_ error: any Error) -> String {
        "Couldn't save: \(describe(error))"
    }
}
