import Foundation

/// Short-lived copies awaiting export. Only directories created and marked by this store are removed.
struct PDFTemporaryStore: Sendable {
    private let root: URL
    private let marker = ".pdf-tool-owned"
    private let outputName = "result.pdf"

    public init(
        root: URL = FileManager.default.temporaryDirectory.appending(
            path: "PDFTool-Copies", directoryHint: .isDirectory)
    ) {
        self.root = root.standardizedFileURL.resolvingSymlinksInPath()
    }

    func makeOutput() throws -> URL {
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
        return directory.appending(path: outputName)
    }

    func discard(_ output: URL) {
        let directory = output.deletingLastPathComponent().standardizedFileURL
        guard output.lastPathComponent == outputName, isOwned(directory) else { return }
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
        return children.allSatisfy { name in
            if name == marker || name == outputName { return true }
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

    func makeOutput() throws -> URL {
        if !prepared {
            store.sweep()
            prepared = true
        }
        return try store.makeOutput()
    }

    func discard(_ output: URL) { store.discard(output) }
}
