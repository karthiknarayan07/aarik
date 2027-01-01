import Foundation
import UniformTypeIdentifiers

/// The general pasteboard. Adapter: `SystemPasteboard`. Tests use `FakePasteboard` (MediaTestSupport).
@MainActor
public protocol Pasteboarding: AnyObject {
    func copy(text: String)
    func copy(fileURLs: [URL])
}

/// What a drag carries: both the file URL (for instant in-app `.dropDestination(for: URL.self)` routing) and the
/// typed file representation (for dropping into Mail, Files, Finder, or other apps).
public enum DragOut {
    public static func itemProvider(for url: URL) -> NSItemProvider {
        let provider = NSItemProvider()
        provider.suggestedName = url.lastPathComponent
        provider.registerObject(url as NSURL, visibility: .all)
        if url.isFileURL {
            let contentType = UTType(filenameExtension: url.pathExtension.lowercased()) ?? .data
            provider.registerFileRepresentation(
                forTypeIdentifier: contentType.identifier,
                fileOptions: [],
                visibility: .all
            ) { completion in
                completion(url, false, nil)
                return nil
            }
        }
        return provider
    }
}
