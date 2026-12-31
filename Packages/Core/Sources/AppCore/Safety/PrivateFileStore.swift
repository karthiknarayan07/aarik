import Foundation

/// Writes app-private files and directories with strict owner-only POSIX permissions (`0700`/`0600`).
public enum PrivateFileStore: Sendable {
    public static let directoryPermissions: Int = 0o700
    public static let filePermissions: Int = 0o600

    /// Creates `url` with owner-only permissions and tightens every directory in
    /// `directoriesToTighten(from:container:)` so pre-existing wider permissions self-heal
    /// without modifying ancestors above `container`.
    public static func createDirectory(
        at url: URL,
        container: URL? = nil,
        fileManager: FileManager = .default
    ) throws {
        try fileManager.createDirectory(
            at: url,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: directoryPermissions]
        )
        for directory in directoriesToTighten(from: url, container: container) {
            try fileManager.setAttributes(
                [.posixPermissions: directoryPermissions],
                ofItemAtPath: directory.path
            )
        }
    }

    /// Writes `data` atomically to `url` with owner-only permissions (`0600`) and ensures its
    /// parent directory chain inside `container` is `0700`.
    public static func write(
        _ data: Data,
        to url: URL,
        container: URL? = nil,
        fileManager: FileManager = .default
    ) throws {
        let target = url.standardizedFileURL
        try createDirectory(
            at: target.deletingLastPathComponent(),
            container: container,
            fileManager: fileManager
        )
        try data.write(to: target, options: .atomic)
        try fileManager.setAttributes(
            [.posixPermissions: filePermissions],
            ofItemAtPath: target.path
        )
    }

    /// Returns the standardized `url` followed by every ancestor strictly inside and including
    /// `container`.
    ///
    /// Stops safely with `[url.standardizedFileURL]` when `container` is `nil` or `url` lies
    /// outside `container`.
    public static func directoriesToTighten(from url: URL, container: URL?) -> [URL] {
        let target = url.standardizedFileURL
        guard let container else { return [target] }

        let root = container.standardizedFileURL
        let rootPath = normalizedPath(root)
        let targetPath = normalizedPath(target)

        guard targetPath == rootPath || isDescendant(targetPath, of: rootPath) else {
            return [target]
        }

        var directories: [URL] = [target]
        var current = target
        var currentPath = targetPath

        while currentPath != rootPath {
            let parent = current.deletingLastPathComponent().standardizedFileURL
            let parentPath = normalizedPath(parent)
            if parentPath == currentPath {
                break
            }
            if parentPath == rootPath {
                directories.append(root)
                break
            }
            directories.append(parent)
            current = parent
            currentPath = parentPath
        }

        return directories
    }

    /// Recursively sums the byte sizes of regular files inside `url`, skipping symbolic links
    /// and returning `0` when `url` is missing, a symbolic link, or not a directory.
    public static func directoryByteSize(
        at url: URL,
        fileManager: FileManager = .default
    ) -> Int64 {
        guard
            let rootValues = try? url.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey]),
            rootValues.isSymbolicLink != true,
            rootValues.isDirectory == true
        else {
            return 0
        }

        let keys: [URLResourceKey] = [.isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey]
        let keySet = Set(keys)
        guard
            let enumerator = fileManager.enumerator(
                at: url,
                includingPropertiesForKeys: keys,
                options: []
            )
        else {
            return 0
        }

        var total: Int64 = 0
        while let entry = enumerator.nextObject() as? URL {
            guard let values = try? entry.resourceValues(forKeys: keySet) else { continue }
            if values.isSymbolicLink == true {
                enumerator.skipDescendants()
                continue
            }
            guard values.isRegularFile == true, let fileSize = values.fileSize else { continue }
            let (sum, overflow) = total.addingReportingOverflow(Int64(fileSize))
            total = overflow ? Int64.max : sum
        }
        return total
    }

    private static func normalizedPath(_ url: URL) -> String {
        var path = url.standardizedFileURL.path(percentEncoded: false)
        while path.count > 1 && path.hasSuffix("/") {
            path.removeLast()
        }
        return path
    }

    private static func isDescendant(_ path: String, of rootPath: String) -> Bool {
        if rootPath == "/" {
            return path.hasPrefix("/") && path != "/"
        }
        return path.hasPrefix(rootPath + "/")
    }
}
