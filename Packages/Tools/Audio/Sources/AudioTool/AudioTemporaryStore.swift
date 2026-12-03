import Foundation

/// Safe, self-sweeping temporary directory store for AudioTool outputs and intermediate audio staging.
struct AudioTemporaryStore: Sendable {
    static let marker = ".audio-tool-owned"
    let root: URL

    init(root: URL = AudioTemporaryStore.defaultRoot()) {
        self.root = root
    }

    static func defaultRoot() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "AudioTool-Copies", directoryHint: .isDirectory)
    }

    func sweep() {
        let base = root.resolvingSymlinksInPath()
        guard
            let entries = try? FileManager.default.contentsOfDirectory(
                at: base, includingPropertiesForKeys: [.isSymbolicLinkKey, .isDirectoryKey],
                options: [.skipsHiddenFiles])
        else { return }
        for entry in entries {
            let values = try? entry.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey])
            guard values?.isSymbolicLink != true, values?.isDirectory == true else { continue }
            let resolved = entry.resolvingSymlinksInPath()
            guard resolved.deletingLastPathComponent() == base else { continue }
            let markerFile = resolved.appending(path: Self.marker)
            guard let data = try? Data(contentsOf: markerFile), data == Data("AudioTool".utf8) else { continue }
            try? FileManager.default.removeItem(at: resolved)
        }
    }

    func makeOutput(named fileName: String) throws -> URL {
        guard Self.isSafeFileName(fileName) else { throw AudioError.write }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let dir = root.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("AudioTool".utf8).write(to: dir.appending(path: Self.marker), options: .withoutOverwriting)
        return dir.appending(path: fileName)
    }

    func makeStagingFile(extension ext: String) throws -> URL {
        try makeOutput(named: "\(UUID().uuidString).\(ext)")
    }

    func discard(_ url: URL) {
        let base = root.resolvingSymlinksInPath()
        let dir = url.deletingLastPathComponent().resolvingSymlinksInPath()
        guard dir.deletingLastPathComponent() == base else { return }
        let markerFile = dir.appending(path: Self.marker)
        guard let data = try? Data(contentsOf: markerFile), data == Data("AudioTool".utf8) else { return }
        try? FileManager.default.removeItem(at: url)
        let remaining = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        if remaining == [Self.marker] || remaining.isEmpty {
            try? FileManager.default.removeItem(at: dir)
        }
    }

    static func isSafeFileName(_ name: String) -> Bool {
        guard !name.isEmpty, !name.hasPrefix("."), name.utf8.count <= 255 else { return false }
        return !name.unicodeScalars.contains {
            $0 == "/" || $0 == ":" || $0 == "\\" || $0 == "\0" || $0.properties.generalCategory == .control
        }
    }
}

enum AudioOutputName {
    static func stem(of url: URL) -> String {
        let raw = url.deletingPathExtension().lastPathComponent
        let clean = String(
            String.UnicodeScalarView(
                raw.unicodeScalars.compactMap { scalar in
                    if scalar == "/" || scalar == ":" || scalar == "\\" { return "-" }
                    return scalar.properties.generalCategory == .control ? nil : scalar
                })
        ).trimmingCharacters(in: CharacterSet(charactersIn: ". ").union(.whitespacesAndNewlines))
        let clipped = clean.count > 80 ? String(clean.prefix(80)) : clean
        return clipped.isEmpty ? "Recording" : clipped
    }

    static func make(source: URL, suffix: String, pathExtension: String) -> String {
        "\(stem(of: source)) (\(suffix)).\(pathExtension)"
    }
}
