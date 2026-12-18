import SwiftUI
import UniformTypeIdentifiers

/// A GLB for SwiftUI's file exporter. It is only ever written.
struct GLBFile: FileDocument {
    static let readableContentTypes: [UTType] = [.glb]
    let data: Data

    init(_ data: Data) { self.data = data }

    init(configuration: ReadConfiguration) throws {
        throw CocoaError(.featureUnsupported)
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
