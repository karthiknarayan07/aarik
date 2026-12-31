import AppCore
import Foundation
import Testing

@Suite("PrivateFileStore")
struct PrivateFileStoreTests {
    private func makeTempRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appending(path: "PrivateFileStoreTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(
            at: root,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o755]
        )
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path)
        return root
    }

    private func posixPermissions(at url: URL) throws -> Int {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        let raw = try #require(attributes[.posixPermissions] as? Int)
        return raw & 0o777
    }

    @Test func createDirectoryApplies0700AndSelfHealsExisting0755Ancestors() throws {
        let outerRoot = try makeTempRoot()
        defer { try? FileManager.default.removeItem(at: outerRoot) }

        let container = outerRoot.appending(path: "Container", directoryHint: .isDirectory)
        let existingNested = container.appending(path: "Existing", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(
            at: existingNested,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o755]
        )
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: container.path)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: existingNested.path)

        let leaf = existingNested.appending(path: "Leaf", directoryHint: .isDirectory)
        try PrivateFileStore.createDirectory(at: leaf, container: container)

        #expect(try posixPermissions(at: leaf) == PrivateFileStore.directoryPermissions)
        #expect(try posixPermissions(at: existingNested) == PrivateFileStore.directoryPermissions)
        #expect(try posixPermissions(at: container) == PrivateFileStore.directoryPermissions)
        #expect(try posixPermissions(at: outerRoot) == 0o755)
    }

    @Test func writeCreatesDirectoryAtomicallyAndApplies0600Permissions() throws {
        let outerRoot = try makeTempRoot()
        defer { try? FileManager.default.removeItem(at: outerRoot) }

        let container = outerRoot.appending(path: "PrivateContainer", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(
            at: container,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o755]
        )
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: container.path)

        let subDirectory = container.appending(path: "State", directoryHint: .isDirectory)
        let fileURL = subDirectory.appending(path: "settings.json")

        let firstPayload = Data("{\"version\":1}".utf8)
        try PrivateFileStore.write(firstPayload, to: fileURL, container: container)

        #expect(try Data(contentsOf: fileURL) == firstPayload)
        #expect(try posixPermissions(at: fileURL) == PrivateFileStore.filePermissions)
        #expect(try posixPermissions(at: subDirectory) == PrivateFileStore.directoryPermissions)
        #expect(try posixPermissions(at: container) == PrivateFileStore.directoryPermissions)
        #expect(try posixPermissions(at: outerRoot) == 0o755)

        let secondPayload = Data("{\"version\":2}".utf8)
        try PrivateFileStore.write(secondPayload, to: fileURL, container: container)

        #expect(try Data(contentsOf: fileURL) == secondPayload)
        #expect(try posixPermissions(at: fileURL) == PrivateFileStore.filePermissions)
    }

    @Test func directoriesToTightenRespectsContainmentBoundary() {
        let container = URL(filePath: "/tmp/private-root")
        let nested = URL(filePath: "/tmp/private-root/a/b")

        let nilContainerPaths = PrivateFileStore.directoriesToTighten(from: nested, container: nil).map(\.path)
        #expect(nilContainerPaths == ["/tmp/private-root/a/b"])

        let nestedPaths = PrivateFileStore.directoriesToTighten(from: nested, container: container).map(\.path)
        #expect(nestedPaths == ["/tmp/private-root/a/b", "/tmp/private-root/a", "/tmp/private-root"])

        let equalPaths = PrivateFileStore.directoriesToTighten(from: container, container: container).map(\.path)
        #expect(equalPaths == ["/tmp/private-root"])

        let parentOutside = URL(filePath: "/tmp")
        let parentOutsidePaths = PrivateFileStore.directoriesToTighten(
            from: parentOutside,
            container: container
        ).map(\.path)
        #expect(parentOutsidePaths == ["/tmp"])

        let prefixSibling = URL(filePath: "/tmp/private-root-extra/child")
        let prefixSiblingPaths = PrivateFileStore.directoriesToTighten(
            from: prefixSibling,
            container: container
        ).map(\.path)
        #expect(prefixSiblingPaths == ["/tmp/private-root-extra/child"])

        let escapedTraversal = URL(filePath: "/tmp/private-root/a/../../outside")
        let escapedPaths = PrivateFileStore.directoriesToTighten(
            from: escapedTraversal,
            container: container
        ).map(\.path)
        #expect(escapedPaths == ["/tmp/outside"])
    }

    @Test func directoryByteSizeSumsRegularFilesAndSkipsSymlinks() throws {
        let root = try makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let missing = root.appending(path: "DoesNotExist", directoryHint: .isDirectory)
        #expect(PrivateFileStore.directoryByteSize(at: missing) == 0)

        let measured = root.appending(path: "Measured", directoryHint: .isDirectory)
        let nested = measured.appending(path: "Nested", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        #expect(PrivateFileStore.directoryByteSize(at: measured) == 0)

        let topFile = measured.appending(path: "one.bin")
        let nestedFile = nested.appending(path: "two.bin")
        try Data(repeating: 0x41, count: 128).write(to: topFile)
        try Data(repeating: 0x42, count: 256).write(to: nestedFile)

        let externalDir = root.appending(path: "External", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: externalDir, withIntermediateDirectories: true)
        let externalFile = externalDir.appending(path: "huge.bin")
        try Data(repeating: 0x43, count: 4_096).write(to: externalFile)

        let fileSymlink = measured.appending(path: "link-to-file.bin")
        try FileManager.default.createSymbolicLink(at: fileSymlink, withDestinationURL: externalFile)

        let dirSymlink = measured.appending(path: "link-to-dir")
        try FileManager.default.createSymbolicLink(at: dirSymlink, withDestinationURL: externalDir)

        #expect(PrivateFileStore.directoryByteSize(at: measured) == 384)
        #expect(PrivateFileStore.directoryByteSize(at: dirSymlink) == 0)
        #expect(PrivateFileStore.directoryByteSize(at: topFile) == 0)
    }
}
