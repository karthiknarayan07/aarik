import AppCore
import CryptoKit
import Foundation
import Synchronization
import Testing

private final class FakeContinuityTransport: ContinuityTransport, @unchecked Sendable {
    struct StartRecord: Sendable {
        let displayName: String
        let deviceKind: ContinuityDeviceKind
        let inboxDirectory: URL
    }

    struct SentRecord: Sendable {
        let fileURL: URL
        let manifest: ContinuityTransferManifest
        let toPeerID: String
    }

    typealias SendHandler = @Sendable (
        URL,
        ContinuityTransferManifest,
        String,
        @escaping @Sendable (Double) -> Void
    ) async throws -> Void

    private struct State: Sendable {
        var startRecords: [StartRecord] = []
        var stopCount = 0
        var sentRecords: [SentRecord] = []
        var onEvent: (@Sendable (ContinuityTransportEvent) -> Void)?
        var sendHandler: SendHandler?
    }

    private let state = Mutex(State())

    var startRecords: [StartRecord] {
        state.withLock { $0.startRecords }
    }

    var stopCount: Int {
        state.withLock { $0.stopCount }
    }

    var sentRecords: [SentRecord] {
        state.withLock { $0.sentRecords }
    }

    func setSendHandler(_ handler: SendHandler?) {
        state.withLock { $0.sendHandler = handler }
    }

    func emit(_ event: ContinuityTransportEvent) {
        let callback = state.withLock { $0.onEvent }
        callback?(event)
    }

    func start(
        displayName: String,
        deviceKind: ContinuityDeviceKind,
        inboxDirectory: URL,
        onEvent: @escaping @Sendable (ContinuityTransportEvent) -> Void
    ) {
        state.withLock { current in
            current.startRecords.append(
                StartRecord(displayName: displayName, deviceKind: deviceKind, inboxDirectory: inboxDirectory)
            )
            current.onEvent = onEvent
        }
    }

    func stop() {
        state.withLock { current in
            current.stopCount += 1
            current.onEvent = nil
        }
    }

    func send(
        fileURL: URL,
        manifest: ContinuityTransferManifest,
        toPeerID: String,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws {
        let handler = state.withLock { current -> SendHandler? in
            current.sentRecords.append(SentRecord(fileURL: fileURL, manifest: manifest, toPeerID: toPeerID))
            return current.sendHandler
        }
        if let handler {
            try await handler(fileURL, manifest, toPeerID, onProgress)
        } else {
            onProgress(0.5)
            onProgress(1.0)
        }
    }
}

@MainActor
@Suite("Local Continuity Drop")
struct LocalContinuityDropTests {
    private func makeTempDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appending(path: "LocalContinuityDropTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func makeDefaults() -> UserDefaults {
        let suite = "LocalContinuityDropTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    private func drainMainActor() async {
        for _ in 0..<5 {
            await Task.yield()
        }
    }

    private func expectedSHA256Hex(of data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Config, Types & Manifest

    @Test func bonjourConfigIsValidAndBrandNeutral() {
        let service = ContinuityDropConfig.serviceType
        #expect(service == "studio-drop")
        #expect(!service.isEmpty)
        #expect(service.count <= 15)
        #expect(!service.hasPrefix("-"))
        #expect(!service.hasSuffix("-"))
        #expect(!service.contains("--"))

        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789-")
        #expect(service.unicodeScalars.allSatisfy { allowed.contains($0) })
        #expect(ContinuityDropConfig.bonjourTCPService == "_\(service)._tcp")
        #expect(ContinuityDropConfig.bonjourUDPService == "_\(service)._udp")
        #expect(ContinuityDropConfig.maxTransferBytes == 2 * 1024 * 1024 * 1024)
    }

    @Test func deviceKindAndTargetHintMetadataRoundTrip() throws {
        #expect(ContinuityDeviceKind.mac.systemImage == "laptopcomputer")
        #expect(ContinuityDeviceKind.iPhone.systemImage == "iphone")
        #expect(ContinuityDeviceKind.iPad.systemImage == "ipad")
        #expect(ContinuityDeviceKind.unknown.systemImage == "desktopcomputer")

        for kind in ContinuityDeviceKind.allCases {
            let encoded = try JSONEncoder().encode(kind)
            let decoded = try JSONDecoder().decode(ContinuityDeviceKind.self, from: encoded)
            #expect(decoded == kind)
        }

        #expect(ContinuityTargetHint.auto.toolID == nil)
        #expect(ContinuityTargetHint.convert.toolID == "downscale-video")
        #expect(ContinuityTargetHint.pdf.toolID == "pdf")
        #expect(ContinuityTargetHint.privacy.toolID == "metadata")
        #expect(ContinuityTargetHint.fileLab.toolID == "filelab")
        #expect(ContinuityTargetHint.cleaner.toolID == "cleaner")

        for hint in ContinuityTargetHint.allCases {
            #expect(hint.id == hint.rawValue)
            #expect(!hint.title.isEmpty)
            #expect(!hint.systemImage.isEmpty)
            let encoded = try JSONEncoder().encode(hint)
            let decoded = try JSONDecoder().decode(ContinuityTargetHint.self, from: encoded)
            #expect(decoded == hint)
        }
    }

    @Test func manifestCodableRoundTripPreservesAllFields() throws {
        let fixedDate = Date(timeIntervalSince1970: 1_765_000_000)
        let manifest = ContinuityTransferManifest(
            transferID: UUID(),
            fileName: "holiday-4k.mov",
            byteSize: 42_000_123,
            sha256: "b94d27b9934d3e08a52e52d7da7dabfac484efe37a5380ee9088f7ace2efcde9",
            senderName: "Studio iPhone",
            targetHint: .convert,
            createdAt: fixedDate
        )

        let data = try JSONEncoder().encode(manifest)
        let decoded = try JSONDecoder().decode(ContinuityTransferManifest.self, from: data)
        #expect(decoded == manifest)
        #expect(decoded.transferID == manifest.transferID)
        #expect(decoded.fileName == "holiday-4k.mov")
        #expect(decoded.byteSize == 42_000_123)
        #expect(decoded.sha256 == manifest.sha256)
        #expect(decoded.senderName == "Studio iPhone")
        #expect(decoded.targetHint == .convert)
        #expect(decoded.createdAt == fixedDate)
    }

    // MARK: - Verifier & Sanitization

    @Test func streamingSHA256MatchesKnownAndMultiChunkDigests() throws {
        let tempDir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let emptyFile = tempDir.appending(path: "empty.bin")
        try Data().write(to: emptyFile)
        #expect(
            try ContinuityTransferVerifier.sha256(of: emptyFile)
                == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
        )

        let helloFile = tempDir.appending(path: "hello.txt")
        try Data("hello world".utf8).write(to: helloFile)
        #expect(
            try ContinuityTransferVerifier.sha256(of: helloFile)
                == "b94d27b9934d3e08a52e52d7da7dabfac484efe37a5380ee9088f7ace2efcde9"
        )

        // 640 KB spans multiple 256 KB streaming reads.
        var largeBytes = Data(count: 640 * 1024)
        for index in largeBytes.indices {
            largeBytes[index] = UInt8(truncatingIfNeeded: index &* 31 &+ 7)
        }
        let largeFile = tempDir.appending(path: "large.dat")
        try largeBytes.write(to: largeFile)
        #expect(try ContinuityTransferVerifier.sha256(of: largeFile) == expectedSHA256Hex(of: largeBytes))

        let missingFile = tempDir.appending(path: "does-not-exist.bin")
        #expect(throws: ContinuityDropError.fileUnreadable("does-not-exist.bin")) {
            _ = try ContinuityTransferVerifier.sha256(of: missingFile)
        }
    }

    @Test func sanitizeFileNameStripsTraversalHiddenDotsAndUnsafeCharacters() {
        #expect(ContinuityTransferVerifier.sanitizeFileName("clip 2026.mov") == "clip 2026.mov")
        #expect(ContinuityTransferVerifier.sanitizeFileName("/Users/alice/Desktop/report.pdf") == "report.pdf")
        #expect(ContinuityTransferVerifier.sanitizeFileName("../../etc/passwd") == "passwd")
        #expect(ContinuityTransferVerifier.sanitizeFileName("folder\\sub\\scan.png") == "scan.png")
        #expect(ContinuityTransferVerifier.sanitizeFileName(".DS_Store") == "DS_Store")
        #expect(ContinuityTransferVerifier.sanitizeFileName("..secret.txt") == "secret.txt")
        #expect(ContinuityTransferVerifier.sanitizeFileName("foo..bar.txt") == "foobar.txt")
        #expect(ContinuityTransferVerifier.sanitizeFileName("a:b\u{0000}\u{0007}c.jpg") == "abc.jpg")
        #expect(ContinuityTransferVerifier.sanitizeFileName("") == "Dropped-File")
        #expect(ContinuityTransferVerifier.sanitizeFileName("   ") == "Dropped-File")
        #expect(ContinuityTransferVerifier.sanitizeFileName(".") == "Dropped-File")
        #expect(ContinuityTransferVerifier.sanitizeFileName("..") == "Dropped-File")
        #expect(ContinuityTransferVerifier.sanitizeFileName("../..") == "Dropped-File")
    }

    @Test func finalizeReceivedFileCreatesCollisionFreeNumberedCopies() throws {
        let tempDir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let stagingDir = tempDir.appending(path: "staging", directoryHint: .isDirectory)
        let inboxDir = tempDir.appending(path: "inbox", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: stagingDir, withIntermediateDirectories: true)

        let payloads = [
            Data("first copy".utf8),
            Data("second copy".utf8),
            Data("third copy".utf8),
        ]
        var finalizedURLs: [URL] = []

        for (index, payload) in payloads.enumerated() {
            let stagedURL = stagingDir.appending(path: "staged-\(index).part")
            try payload.write(to: stagedURL)
            let manifest = ContinuityTransferManifest(
                fileName: "../../report.pdf",
                byteSize: Int64(payload.count),
                sha256: expectedSHA256Hex(of: payload),
                senderName: "iPhone",
                targetHint: .pdf
            )
            let destination = try ContinuityTransferVerifier.finalizeReceivedFile(
                stagedURL: stagedURL,
                manifest: manifest,
                into: inboxDir
            )
            finalizedURLs.append(destination)
            #expect(!FileManager.default.fileExists(atPath: stagedURL.path(percentEncoded: false)))
        }

        #expect(finalizedURLs.map(\.lastPathComponent) == ["report.pdf", "report-2.pdf", "report-3.pdf"])
        for (url, expectedData) in zip(finalizedURLs, payloads) {
            #expect(try Data(contentsOf: url) == expectedData)
        }

        // Also verify extensionless collision numbering.
        for index in 0..<2 {
            let data = Data("readme-\(index)".utf8)
            let staged = stagingDir.appending(path: "readme-\(index).part")
            try data.write(to: staged)
            let manifest = ContinuityTransferManifest(
                fileName: "README",
                byteSize: Int64(data.count),
                sha256: expectedSHA256Hex(of: data),
                senderName: "Mac"
            )
            let url = try ContinuityTransferVerifier.finalizeReceivedFile(
                stagedURL: staged,
                manifest: manifest,
                into: inboxDir
            )
            let expectedName = index == 0 ? "README" : "README-2"
            #expect(url.lastPathComponent == expectedName)
        }
    }

    @Test func finalizeReceivedFileRemovesStagedFileOnChecksumOrSizeMismatch() throws {
        let tempDir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let inboxDir = tempDir.appending(path: "inbox", directoryHint: .isDirectory)
        let payload = Data("tampered payload".utf8)

        let badHashStaged = tempDir.appending(path: "bad-hash.part")
        try payload.write(to: badHashStaged)
        let badHashManifest = ContinuityTransferManifest(
            fileName: "notes.txt",
            byteSize: Int64(payload.count),
            sha256: String(repeating: "0", count: 64),
            senderName: "iPad"
        )

        #expect(
            throws: ContinuityDropError.checksumMismatch(
                expected: String(repeating: "0", count: 64),
                actual: expectedSHA256Hex(of: payload)
            )
        ) {
            _ = try ContinuityTransferVerifier.finalizeReceivedFile(
                stagedURL: badHashStaged,
                manifest: badHashManifest,
                into: inboxDir
            )
        }
        #expect(!FileManager.default.fileExists(atPath: badHashStaged.path(percentEncoded: false)))
        #expect(!FileManager.default.fileExists(atPath: inboxDir.path(percentEncoded: false)))

        let badSizeStaged = tempDir.appending(path: "bad-size.part")
        try payload.write(to: badSizeStaged)
        let badSizeManifest = ContinuityTransferManifest(
            fileName: "notes.txt",
            byteSize: Int64(payload.count + 10),
            sha256: expectedSHA256Hex(of: payload),
            senderName: "iPad"
        )

        #expect(
            throws: ContinuityDropError.byteSizeMismatch(
                expected: Int64(payload.count + 10),
                actual: Int64(payload.count)
            )
        ) {
            _ = try ContinuityTransferVerifier.finalizeReceivedFile(
                stagedURL: badSizeStaged,
                manifest: badSizeManifest,
                into: inboxDir
            )
        }
        #expect(!FileManager.default.fileExists(atPath: badSizeStaged.path(percentEncoded: false)))
    }

    // MARK: - Model Behaviour

    @Test func modelDiscoversPeersManagesQueueAndSendsFilesWithRelaunchGate() async throws {
        let tempDir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let inboxDir = tempDir.appending(path: "Inbox", directoryHint: .isDirectory)
        let fileA = tempDir.appending(path: "clip.mp4")
        let fileB = tempDir.appending(path: "scan.pdf")
        let dataA = Data("video-bytes".utf8)
        let dataB = Data("pdf-bytes".utf8)
        try dataA.write(to: fileA)
        try dataB.write(to: fileB)

        let transport = FakeContinuityTransport()
        let gate = RelaunchGate()
        let model = LocalContinuityDropModel(
            transport: transport,
            relaunchGate: gate,
            inboxDirectory: inboxDir
        )

        #expect(!model.isActive)
        model.setActive(true)
        #expect(model.isActive)
        #expect(transport.startRecords.count == 1)

        let peer = ContinuityPeer(id: "iphone-1", displayName: "Studio iPhone", deviceKind: .iPhone, isConnected: true)
        transport.emit(.peersChanged([peer]))
        await drainMainActor()
        #expect(model.peers == [peer])

        // Deduplicates and supports removing / clearing.
        model.addFiles([fileA, fileA, fileB])
        #expect(model.queuedFiles.count == 2)
        model.removeQueuedFile(at: 1)
        #expect(model.queuedFiles == [fileA])
        model.clearQueuedFiles()
        #expect(model.queuedFiles.isEmpty)

        model.addFiles([fileA])
        model.selectedTargetHint = .convert

        let gateBusyDuringSend = Mutex(false)
        transport.setSendHandler { _, _, _, onProgress in
            let busy = await MainActor.run { gate.isBusy }
            gateBusyDuringSend.withLock { $0 = busy }
            onProgress(0.4)
            onProgress(1.0)
        }

        let sendTask = model.sendQueuedFiles(to: peer)
        await sendTask.value
        await drainMainActor()

        #expect(gateBusyDuringSend.withLock { $0 })
        #expect(!gate.isBusy)
        #expect(model.queuedFiles.isEmpty)
        #expect(model.error == nil)
        #expect(transport.sentRecords.count == 1)

        let sent = try #require(transport.sentRecords.first)
        #expect(sent.toPeerID == peer.id)
        #expect(sent.manifest.fileName == "clip.mp4")
        #expect(sent.manifest.byteSize == Int64(dataA.count))
        #expect(sent.manifest.sha256 == expectedSHA256Hex(of: dataA))
        #expect(sent.manifest.targetHint == .convert)

        let transfer = try #require(model.transfers.first)
        #expect(transfer.direction == .outgoing)
        #expect(transfer.status == .completed(fileA))

        model.setActive(false)
        #expect(!model.isActive)
        #expect(model.peers.isEmpty)
        #expect(transport.stopCount == 1)
    }

    @Test func modelRecordsVerifiedIncomingFileAndInvokesOpenCallback() async throws {
        let tempDir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let inboxDir = tempDir.appending(path: "Inbox", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: inboxDir, withIntermediateDirectories: true)
        let receivedURL = inboxDir.appending(path: "contract.pdf")
        let payload = Data("verified pdf content".utf8)
        try payload.write(to: receivedURL)

        let transport = FakeContinuityTransport()
        let gate = RelaunchGate()
        let recentOutputs = RecentOutputsStore(defaults: makeDefaults())
        var openedFiles: [ContinuityReceivedFile] = []

        let model = LocalContinuityDropModel(
            transport: transport,
            relaunchGate: gate,
            recentOutputs: recentOutputs,
            inboxDirectory: inboxDir,
            onOpenReceived: { file in
                openedFiles.append(file)
            }
        )

        model.start()
        let transferID = UUID()
        transport.emit(
            .incomingStarted(
                transferID: transferID,
                peerName: "MacBook Pro",
                fileName: "contract.pdf",
                byteSize: Int64(payload.count),
                targetHint: .pdf
            )
        )
        await drainMainActor()

        #expect(gate.isBusy)
        #expect(model.isWorking)
        #expect(model.transfers.first?.status == .transferring(0))

        transport.emit(.incomingProgress(transferID: transferID, fraction: 0.6))
        await drainMainActor()
        #expect(model.transfers.first?.status == .transferring(0.6))

        transport.emit(.incomingProgress(transferID: transferID, fraction: 1.0))
        await drainMainActor()
        #expect(model.transfers.first?.status == .verifying)

        let received = ContinuityReceivedFile(
            id: transferID,
            url: receivedURL,
            fileName: "contract.pdf",
            byteSize: Int64(payload.count),
            senderName: "MacBook Pro",
            targetHint: .pdf,
            sha256: expectedSHA256Hex(of: payload),
            receivedAt: Date(timeIntervalSince1970: 1_765_001_000)
        )
        transport.emit(.incomingFinished(received))
        await drainMainActor()

        #expect(!gate.isBusy)
        #expect(!model.isWorking)
        #expect(model.receivedFiles == [received])
        #expect(model.transfers.first?.status == .completed(receivedURL))

        let recentEntry = try #require(recentOutputs.entries.first)
        #expect(recentEntry.toolID == "continuity")
        #expect(recentEntry.actionTitle == "Continuity Drop")
        #expect(recentEntry.outputURLs == [receivedURL])
        #expect(recentEntry.inputCount == 1)

        model.openReceived(received)
        #expect(openedFiles == [received])
    }

    @Test func modelHandlesErrorsClearCompletedAndCancellation() async throws {
        let tempDir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let fileURL = tempDir.appending(path: "photo.heic")
        try Data("image-data".utf8).write(to: fileURL)

        let transport = FakeContinuityTransport()
        let gate = RelaunchGate()
        let model = LocalContinuityDropModel(
            transport: transport,
            relaunchGate: gate,
            inboxDirectory: tempDir.appending(path: "Inbox", directoryHint: .isDirectory)
        )

        let peer = ContinuityPeer(id: "ipad-1", displayName: "Studio iPad", deviceKind: .iPad, isConnected: true)

        // Sending while inactive reports an error without invoking transport.
        model.addFiles([fileURL])
        await model.sendQueuedFiles(to: peer).value
        #expect(model.error != nil)
        #expect(transport.sentRecords.isEmpty)

        model.start()
        transport.emit(.transportError("Local network permission required."))
        await drainMainActor()
        #expect(model.error == "Local network permission required.")

        // Outgoing send failure retains queued file for retry.
        transport.setSendHandler { _, _, _, _ in
            throw ContinuityDropError.peerUnavailable("Studio iPad")
        }
        await model.sendQueuedFiles(to: peer).value
        #expect(model.queuedFiles == [fileURL])
        let unavailableMessage = ContinuityDropError.peerUnavailable("Studio iPad").localizedDescription
        #expect(model.transfers.first?.status == .failed(unavailableMessage))
        #expect(!gate.isBusy)

        // Incoming failure marks failed and releases relaunch gate.
        let failedIncomingID = UUID()
        transport.emit(
            .incomingStarted(
                transferID: failedIncomingID,
                peerName: "Studio iPad",
                fileName: "broken.zip",
                byteSize: 100,
                targetHint: .fileLab
            )
        )
        await drainMainActor()
        #expect(gate.isBusy)

        transport.emit(
            .incomingFailed(
                transferID: failedIncomingID,
                peerName: "Studio iPad",
                fileName: "broken.zip",
                message: "Checksum mismatch."
            )
        )
        await drainMainActor()
        #expect(!gate.isBusy)
        #expect(model.transfers.first(where: { $0.id == failedIncomingID })?.status == .failed("Checksum mismatch."))

        model.clearCompletedTransfers()
        #expect(model.transfers.isEmpty)

        // Cancellation via cancelAndWait stops an in-flight outgoing send cleanly.
        transport.setSendHandler { _, _, _, _ in
            try await Task.sleep(for: .seconds(30))
        }
        _ = model.sendQueuedFiles(to: peer)
        await drainMainActor()
        #expect(gate.isBusy)

        await model.cancelAndWait()
        await drainMainActor()
        #expect(!gate.isBusy)
        #expect(model.transfers.first?.status == .cancelled)
    }
}
