internal import LusterCore

/// Why a badge could not be made.
public enum LusterError: Error, Sendable, Hashable {
    /// The data is not an SVG document.
    case invalidSVG(String)
    /// The SVG exceeds the engine's limits (shapes, path segments, …).
    case inputTooComplex(String)
    /// The SVG draws nothing a badge can be made of.
    case nothingToMint
    /// The reverse's text holds these characters, which the engine has no
    /// outlines for.
    case unsupportedText(String)
    /// The source is larger than `LusterSource.maximumBytes`.
    case tooLarge(Int)
    /// The file or URL could not be read.
    case unreadableSource(String)
    /// The engine itself went wrong: a bug, not the document's doing.
    case engineFailure(String)
    /// A lighting's JSON is no lighting, or one of a newer version than this
    /// engine reads.
    case invalidLighting(String)

    init(_ error: LusterCore.LusterError) {
        switch error {
        case .InvalidSvg(let reason): self = .invalidSVG(reason)
        case .InputTooComplex(let reason): self = .inputTooComplex(reason)
        case .NothingToMint: self = .nothingToMint
        case .UnsupportedText(let characters): self = .unsupportedText(characters)
        case .Internal(let reason): self = .engineFailure(reason)
        case .InvalidLighting(let reason): self = .invalidLighting(reason)
        case .Cancelled: preconditionFailure("cancellation is a CancellationError")
        }
    }
}
