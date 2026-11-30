import Foundation

/// Short-lived copies awaiting export. Only directories created and marked by this store are removed.
struct PDFTemporaryStore: Sendable {
    private let root: URL
    private let marker = PDFOutputName.marker

    init(
        root: URL = FileManager.default.temporaryDirectory.appending(
            path: "PDFTool-Copies", directoryHint: .isDirectory)
    ) {
        self.root = root.standardizedFileURL.resolvingSymlinksInPath()
    }

    func makeOutput(named name: String = "Copy.pdf") throws -> URL {
        guard PDFOutputName.isValid(name) else { throw PDFError.write }
        let manager = FileManager.default
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        let directory = root.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try manager.createDirectory(at: directory, withIntermediateDirectories: false)
        do {
            try Data("PDFTool".utf8).write(to: directory.appending(path: marker), options: .withoutOverwriting)
        } catch {
            try? manager.removeItem(at: directory)
            throw error
        }
        return directory.appending(path: name)
    }

    func discard(_ output: URL) {
        let directory = output.deletingLastPathComponent().standardizedFileURL
        guard PDFOutputName.isValid(output.lastPathComponent), isOwned(directory) else { return }
        try? FileManager.default.removeItem(at: directory)
    }

    /// Called on launch, before this process creates any copies.
    func sweep() {
        guard
            let directories = try? FileManager.default.contentsOfDirectory(
                at: root, includingPropertiesForKeys: nil)
        else { return }
        for directory in directories where isOwned(directory) {
            try? FileManager.default.removeItem(at: directory)
        }
    }

    private func isOwned(_ directory: URL) -> Bool {
        let manager = FileManager.default
        let directory = directory.standardizedFileURL
        guard
            directory.deletingLastPathComponent().resolvingSymlinksInPath().path == root.resolvingSymlinksInPath().path,
            UUID(uuidString: directory.lastPathComponent) != nil,
            directory.resolvingSymlinksInPath().path == directory.path,
            let markerData = try? Data(contentsOf: directory.appending(path: marker)),
            markerData == Data("PDFTool".utf8),
            let children = try? manager.contentsOfDirectory(atPath: directory.path)
        else { return false }
        var outputs = 0
        return children.allSatisfy { name in
            if name == marker { return true }
            if PDFOutputName.isValid(name) {
                outputs += 1
                return outputs == 1
            }
            if name.hasPrefix(".input-"), name.hasSuffix(".pdf") {
                return UUID(uuidString: String(name.dropFirst(".input-".count).dropLast(".pdf".count))) != nil
            }
            guard name.hasPrefix("."), name.hasSuffix(".partial") else { return false }
            return UUID(uuidString: String(name.dropFirst().dropLast(".partial".count))) != nil
        }
    }
}

/// Serializes initial cleanup with creating copies so a live copy is never swept by this process.
actor PDFOutputSession {
    static let shared = PDFOutputSession(store: PDFTemporaryStore())
    private let store: PDFTemporaryStore
    private var prepared = false

    init(store: PDFTemporaryStore) { self.store = store }

    func makeOutput(named name: String = "Copy.pdf") throws -> URL {
        guard PDFOutputName.isValid(name) else { throw PDFError.write }
        if !prepared {
            store.sweep()
            prepared = true
        }
        return try store.makeOutput(named: name)
    }

    func discard(_ output: URL) { store.discard(output) }
}
