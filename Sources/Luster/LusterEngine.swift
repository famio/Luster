import Foundation
internal import LusterCore

/// Entry points to the Rust engine. Minting never runs on the caller's actor.
public enum LusterEngine {
    /// The engine's version.
    public static var version: String { LusterCore.version() }

    /// Mints a badge from an SVG, on the engine's own threads; a web source is
    /// fetched with `loader` first. Fails with a `LusterError` when the
    /// document, its source or the engine fails.
    ///
    /// Cancelling the calling task stops the engine at its next checkpoint and
    /// throws `CancellationError`, unless someone else still wants the same
    /// badge. At most two mints run at once across the process; the rest wait
    /// their turn. Recent badges are kept by their SVG bytes and options, so
    /// asking again for the same source is immediate, and asking for one
    /// already being minted waits for that mint rather than starting another.
    /// The engine does all of this, as it does on every platform.
    public static func mint(
        _ source: LusterSource,
        options: LusterOptions = .init()
    ) async throws -> LusterBadge {
        async let logos = load(options.reverse.parts)
        let data = try await source.load()
        let reverse = zip(options.reverse.parts, try await logos).map { part, logo in
            switch part.mark {
            case .logo: LusterCore.ReversePart(logo: logo, text: "", scale: part.scale)
            case .text(let text):
                LusterCore.ReversePart(logo: Data(), text: text, scale: part.scale)
            }
        }
        try Task.checkCancellation()
        let request = LusterCore.MintRequest(
            svg: data,
            options: .init(
                withoutHiddenFaces: options.withoutHiddenFaces,
                metalLines: options.metalLines,
                reverse: reverse,
                reverseArrangement: .init(options.reverse.arrangement)))
        do {
            // The engine's future does not hear of a cancelled task: it is
            // told.
            return LusterBadge(
                try await withTaskCancellationHandler {
                    try await request.badge()
                } onCancel: {
                    request.cancel()
                })
        } catch LusterCore.LusterError.Cancelled {
            throw CancellationError()
        } catch let error as LusterCore.LusterError {
            throw LusterError(error)
        }
    }

    /// Each part's SVG, fetched together; empty for a text.
    private static func load(_ parts: [LusterReversePart]) async throws -> [Data] {
        try await withThrowingTaskGroup(of: (Int, Data).self) { group in
            for (index, part) in parts.enumerated() {
                if case .logo(let source) = part.mark {
                    group.addTask { (index, try await source.load()) }
                }
            }
            var loaded = [Data](repeating: Data(), count: parts.count)
            for try await (index, data) in group { loaded[index] = data }
            return loaded
        }
    }

    /// Starts making the studio's shared resources (the panorama, its lighting
    /// environment, the reverse's grit, the material prototype, RealityKit's
    /// slow first mesh), so the first badge on screen need not wait for them.
    /// A view starts them as it starts striking its first badge; calling this
    /// early, e.g. at launch, has them ready sooner still.
    public static func prewarm() {
        Task { await LusterScene.prewarm() }
    }
}

extension LusterCore.Arrangement {
    fileprivate init(_ arrangement: LusterArrangement) {
        switch arrangement {
        case .automatic: self = .automatic
        case .vertical: self = .vertical
        case .horizontal: self = .horizontal
        }
    }
}
