import CryptoKit
import Foundation
import Observation
import Synchronization

#if canImport(Darwin)
    import Darwin
#endif

#if canImport(MultipeerConnectivity)
    import MultipeerConnectivity
#endif

#if os(iOS)
    import UIKit
#endif

/// Configuration constants for offline local-network Continuity Drop discovery and transfers.
public enum ContinuityDropConfig: Sendable {
    /// Bonjour and MultipeerConnectivity service type (<= 15 lowercase ASCII/digits/hyphens).
    public static let serviceType = "studio-drop"
    /// Bonjour TCP service name for `Info.plist` `NSBonjourServices`.
    public static let bonjourTCPService = "_studio-drop._tcp"
    /// Bonjour UDP service name for `Info.plist` `NSBonjourServices`.
    public static let bonjourUDPService = "_studio-drop._udp"
    /// Maximum single-file payload size accepted for transfer (2 GiB).
    public static let maxTransferBytes: Int64 = 2 * 1024 * 1024 * 1024
}

/// Hardware form factor advertised by a local Continuity Drop device.
public enum ContinuityDeviceKind: String, CaseIterable, Codable, Sendable {
    case mac
    case iPhone
    case iPad
    case unknown

    public var systemImage: String {
        switch self {
        case .mac: "laptopcomputer"
        case .iPhone: "iphone"
        case .iPad: "ipad"
        case .unknown: "desktopcomputer"
        }
    }

    public var displayName: String {
        switch self {
        case .mac: "Mac"
        case .iPhone: "iPhone"
        case .iPad: "iPad"
        case .unknown: "Device"
        }
    }

    /// Form factor of the current device.
    @MainActor
    public static var current: ContinuityDeviceKind {
        #if os(macOS)
            .mac
        #elseif os(iOS)
            switch UIDevice.current.userInterfaceIdiom {
            case .phone: .iPhone
            case .pad: .iPad
            default: .unknown
            }
        #else
            .unknown
        #endif
    }
}

/// Optional destination tool hint attached to a Continuity Drop transfer.
public enum ContinuityTargetHint: String, CaseIterable, Identifiable, Codable, Sendable {
    case auto
    case convert
    case pdf
    case privacy
    case fileLab
    case cleaner

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .auto: "Auto"
        case .convert: "Media"
        case .pdf: "PDF"
        case .privacy: "Privacy & Files"
        case .fileLab: "File & Dev Lab"
        case .cleaner: "Clean & Dedupe"
        }
    }

    public var systemImage: String {
        switch self {
        case .auto: "wand.and.stars"
        case .convert: "arrow.down.right.and.arrow.up.left"
        case .pdf: "doc.richtext"
        case .privacy: "shield.lefthalf.filled"
        case .fileLab: "wrench.and.screwdriver.fill"
        case .cleaner: "sparkles.rectangle.stack.fill"
        }
    }

    public var toolID: String? {
        switch self {
        case .auto: nil
        case .convert: "downscale-video"
        case .pdf: "pdf"
        case .privacy: "metadata"
        case .fileLab: "filelab"
        case .cleaner: "cleaner"
        }
    }
}

/// Signed metadata sent reliably before streaming a file resource to a peer.
public struct ContinuityTransferManifest: Equatable, Hashable, Codable, Sendable {
    public let transferID: UUID
    public let fileName: String
    public let byteSize: Int64
    public let sha256: String
    public let senderName: String
    public let targetHint: ContinuityTargetHint
    public let createdAt: Date

    public init(
        transferID: UUID = UUID(),
        fileName: String,
        byteSize: Int64,
        sha256: String,
        senderName: String,
        targetHint: ContinuityTargetHint = .auto,
        createdAt: Date = .now
    ) {
        self.transferID = transferID
        self.fileName = fileName
        self.byteSize = byteSize
        self.sha256 = sha256
        self.senderName = senderName
        self.targetHint = targetHint
        self.createdAt = createdAt
    }
}

/// A nearby device discovered on the local network.
public struct ContinuityPeer: Identifiable, Equatable, Hashable, Sendable {
    public let id: String
    public let displayName: String
    public let deviceKind: ContinuityDeviceKind
    public let isConnected: Bool

    public init(
        id: String,
        displayName: String,
        deviceKind: ContinuityDeviceKind = .unknown,
        isConnected: Bool = false
    ) {
        self.id = id
        self.displayName = displayName
        self.deviceKind = deviceKind
        self.isConnected = isConnected
    }
}

/// A received file whose exact byte count and SHA-256 digest matched its transfer manifest.
public struct ContinuityReceivedFile: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let url: URL
    public let fileName: String
    public let byteSize: Int64
    public let senderName: String
    public let targetHint: ContinuityTargetHint
    public let sha256: String
    public let receivedAt: Date

    public init(
        id: UUID = UUID(),
        url: URL,
        fileName: String,
        byteSize: Int64,
        senderName: String,
        targetHint: ContinuityTargetHint = .auto,
        sha256: String,
        receivedAt: Date = .now
    ) {
        self.id = id
        self.url = url
        self.fileName = fileName
        self.byteSize = byteSize
        self.senderName = senderName
        self.targetHint = targetHint
        self.sha256 = sha256
        self.receivedAt = receivedAt
    }
}

/// Live or completed outgoing/incoming transfer displayed in the Continuity Drop ledger.
public struct ContinuityTransferItem: Identifiable, Equatable, Sendable {
    public enum Direction: String, Codable, Equatable, Sendable {
        case outgoing
        case incoming
    }

    public enum Status: Equatable, Sendable {
        case preparing
        case transferring(Double)
        case verifying
        case completed(URL?)
        case failed(String)
        case cancelled
    }

    public let id: UUID
    public let direction: Direction
    public let peerName: String
    public let fileName: String
    public let byteSize: Int64
    public let targetHint: ContinuityTargetHint
    public var status: Status

    public init(
        id: UUID = UUID(),
        direction: Direction,
        peerName: String,
        fileName: String,
        byteSize: Int64,
        targetHint: ContinuityTargetHint = .auto,
        status: Status = .preparing
    ) {
        self.id = id
        self.direction = direction
        self.peerName = peerName
        self.fileName = fileName
        self.byteSize = byteSize
        self.targetHint = targetHint
        self.status = status
    }

    public var isFinished: Bool {
        switch status {
        case .completed, .failed, .cancelled: true
        case .preparing, .transferring, .verifying: false
        }
    }
}

/// Errors raised while preparing, transferring, or verifying Continuity Drop files.
public enum ContinuityDropError: LocalizedError, Equatable, Sendable {
    case peerUnavailable(String)
    case fileUnreadable(String)
    case fileTooLarge(Int64)
    case checksumMismatch(expected: String, actual: String)
    case byteSizeMismatch(expected: Int64, actual: Int64)
    case transportFailure(String)

    public var errorDescription: String? {
        switch self {
        case .peerUnavailable(let name):
            return "Peer \"\(name)\" is not currently connected."
        case .fileUnreadable(let name):
            return "Could not read \"\(name)\"."
        case .fileTooLarge(let bytes):
            let limit = ContinuityDropConfig.maxTransferBytes.formatted(.byteCount(style: .file))
            let actual = bytes.formatted(.byteCount(style: .file))
            return "File size (\(actual)) exceeds the \(limit) Continuity Drop limit."
        case .checksumMismatch(let expected, let actual):
            return "SHA-256 verification failed (expected \(expected.prefix(12))…, got \(actual.prefix(12))…)."
        case .byteSizeMismatch(let expected, let actual):
            return "Received byte count (\(actual)) did not match manifest (\(expected))."
        case .transportFailure(let message):
            return message
        }
    }
}

/// Streaming SHA-256 hashing, filename sanitization, and collision-free verified inbox delivery.
public enum ContinuityTransferVerifier: Sendable {
    private static let chunkSize = 256 * 1024
    private static let hexDigits: [UInt8] = Array("0123456789abcdef".utf8)

    /// Computes the lowercase hexadecimal SHA-256 digest of `url` using streaming 256 KB reads.
    public static func sha256(of url: URL) throws -> String {
        let handle: FileHandle
        do {
            handle = try FileHandle(forReadingFrom: url)
        } catch {
            throw ContinuityDropError.fileUnreadable(url.lastPathComponent)
        }
        defer { try? handle.close() }

        var hasher = SHA256()
        while true {
            try Task.checkCancellation()
            let chunk: Data
            do {
                chunk = try handle.read(upToCount: chunkSize) ?? Data()
            } catch {
                throw ContinuityDropError.fileUnreadable(url.lastPathComponent)
            }
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }

        let digest = hasher.finalize()
        var ascii: [UInt8] = []
        ascii.reserveCapacity(64)
        for byte in digest {
            ascii.append(hexDigits[Int(byte >> 4)])
            ascii.append(hexDigits[Int(byte & 0x0F)])
        }
        return String(decoding: ascii, as: UTF8.self)
    }

    /// Strips path components, traversal segments, leading dots, slashes, colons, and control characters.
    public static func sanitizeFileName(_ raw: String) -> String {
        let normalizedSlashes = raw.replacingOccurrences(of: "\\", with: "/")
        let lastSegment =
            normalizedSlashes
            .split(separator: "/", omittingEmptySubsequences: true)
            .last
            .map(String.init) ?? ""

        let filteredScalars = lastSegment.unicodeScalars.filter { scalar in
            let value = scalar.value
            let isControl = value < 0x20 || value == 0x7F || (value >= 0x80 && value <= 0x9F)
            let isForbidden = scalar == "/" || scalar == "\\" || scalar == ":"
            return !isControl && !isForbidden
        }
        var cleaned = String(String.UnicodeScalarView(filteredScalars))

        while cleaned.contains("..") {
            cleaned = cleaned.replacingOccurrences(of: "..", with: "")
        }

        while true {
            let trimmed = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.hasPrefix(".") {
                cleaned = String(trimmed.dropFirst())
            } else {
                cleaned = trimmed
                break
            }
        }

        while cleaned.hasSuffix(".") || cleaned.hasSuffix(" ") {
            cleaned.removeLast()
        }

        return cleaned.isEmpty ? "Dropped-File" : cleaned
    }

    /// Verifies exact byte size and streaming SHA-256 of `stagedURL` against `manifest`, then moves it into
    /// `directory` without ever overwriting an existing file (`-2`, `-3`, … suffixes on collision).
    public static func finalizeReceivedFile(
        stagedURL: URL,
        manifest: ContinuityTransferManifest,
        into directory: URL
    ) throws -> URL {
        let fileManager = FileManager.default
        let stagedPath = stagedURL.path(percentEncoded: false)

        if manifest.byteSize < 0 || manifest.byteSize > ContinuityDropConfig.maxTransferBytes {
            try? fileManager.removeItem(at: stagedURL)
            throw ContinuityDropError.fileTooLarge(manifest.byteSize)
        }

        let actualSize: Int64
        do {
            let attributes = try fileManager.attributesOfItem(atPath: stagedPath)
            guard let sizeNumber = attributes[.size] as? NSNumber else {
                try? fileManager.removeItem(at: stagedURL)
                throw ContinuityDropError.fileUnreadable(stagedURL.lastPathComponent)
            }
            actualSize = sizeNumber.int64Value
        } catch let error as ContinuityDropError {
            throw error
        } catch {
            try? fileManager.removeItem(at: stagedURL)
            throw ContinuityDropError.fileUnreadable(stagedURL.lastPathComponent)
        }

        guard actualSize == manifest.byteSize else {
            try? fileManager.removeItem(at: stagedURL)
            throw ContinuityDropError.byteSizeMismatch(expected: manifest.byteSize, actual: actualSize)
        }

        let actualHash: String
        do {
            actualHash = try sha256(of: stagedURL)
        } catch {
            try? fileManager.removeItem(at: stagedURL)
            throw error
        }

        let expectedHash = manifest.sha256.lowercased()
        guard actualHash == expectedHash else {
            try? fileManager.removeItem(at: stagedURL)
            throw ContinuityDropError.checksumMismatch(expected: expectedHash, actual: actualHash)
        }

        try PrivateFileStore.createDirectory(at: directory, fileManager: fileManager)

        let safeName = sanitizeFileName(manifest.fileName)
        let baseURL = URL(filePath: safeName)
        let ext = baseURL.pathExtension
        let stem = ext.isEmpty ? safeName : baseURL.deletingPathExtension().lastPathComponent

        var attempt = 1
        while true {
            let candidateName: String
            if attempt == 1 {
                candidateName = safeName
            } else if ext.isEmpty {
                candidateName = "\(stem)-\(attempt)"
            } else {
                candidateName = "\(stem)-\(attempt).\(ext)"
            }
            let destination = directory.appending(path: candidateName, directoryHint: .notDirectory)

            if itemExists(at: destination, fileManager: fileManager) {
                attempt += 1
                continue
            }

            do {
                try fileManager.moveItem(at: stagedURL, to: destination)
                return destination
            } catch let error as CocoaError where error.code == .fileWriteFileExists {
                attempt += 1
            } catch {
                try? fileManager.removeItem(at: stagedURL)
                throw error
            }
        }
    }

    private static func itemExists(at url: URL, fileManager: FileManager) -> Bool {
        #if canImport(Darwin)
            var info = stat()
            return lstat(url.path(percentEncoded: false), &info) == 0
        #else
            return fileManager.fileExists(atPath: url.path(percentEncoded: false))
        #endif
    }
}

/// Asynchronous events emitted by a `ContinuityTransport`.
public enum ContinuityTransportEvent: Sendable {
    case peersChanged([ContinuityPeer])
    case incomingStarted(
        transferID: UUID,
        peerName: String,
        fileName: String,
        byteSize: Int64,
        targetHint: ContinuityTargetHint
    )
    case incomingProgress(transferID: UUID, fraction: Double)
    case incomingFinished(ContinuityReceivedFile)
    case incomingFailed(transferID: UUID, peerName: String, fileName: String, message: String)
    case transportError(String)
}

/// Pluggable local peer-to-peer transport for Continuity Drop.
public protocol ContinuityTransport: Sendable {
    func start(
        displayName: String,
        deviceKind: ContinuityDeviceKind,
        inboxDirectory: URL,
        onEvent: @escaping @Sendable (ContinuityTransportEvent) -> Void
    )
    func stop()
    func send(
        fileURL: URL,
        manifest: ContinuityTransferManifest,
        toPeerID: String,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws
}

/// Local Wi-Fi and peer-to-peer Continuity Drop transport backed by `MultipeerConnectivity`.
public final class MultipeerContinuityTransport: NSObject, ContinuityTransport, @unchecked Sendable {
    #if canImport(MultipeerConnectivity)
        private struct PeerBox: @unchecked Sendable {
            let peerID: MCPeerID
        }

        private struct SessionBox: @unchecked Sendable {
            let session: MCSession
        }

        private struct ObservationBox: @unchecked Sendable {
            let observation: NSKeyValueObservation
        }

        private struct StartResources: @unchecked Sendable {
            let localPeerID: MCPeerID
            let instanceID: String
            let session: MCSession
            let advertiser: MCNearbyServiceAdvertiser
            let browser: MCNearbyServiceBrowser
            let inboxDirectory: URL
            let onEvent: @Sendable (ContinuityTransportEvent) -> Void
        }

        private struct DiscoveredPeer: @unchecked Sendable {
            let peerID: MCPeerID
            let kind: ContinuityDeviceKind
            let instanceID: String?
        }

        private struct SessionState: @unchecked Sendable {
            var localPeerID: MCPeerID?
            var localInstanceID: String = ""
            var session: MCSession?
            var advertiser: MCNearbyServiceAdvertiser?
            var browser: MCNearbyServiceBrowser?
            var inboxDirectory: URL?
            var onEvent: (@Sendable (ContinuityTransportEvent) -> Void)?
            var discoveredPeers: [String: DiscoveredPeer] = [:]
            var connectedPeers: [String: MCPeerID] = [:]
            var connectingPeerIDs: Set<String> = []
            var pendingManifests: [UUID: ContinuityTransferManifest] = [:]
            var incomingObservations: [UUID: NSKeyValueObservation] = [:]
        }

        private struct TeardownResources: @unchecked Sendable {
            let session: MCSession?
            let advertiser: MCNearbyServiceAdvertiser?
            let browser: MCNearbyServiceBrowser?
            let observations: [NSKeyValueObservation]
        }

        private struct PeerConnectionContext: @unchecked Sendable {
            let session: MCSession
            let peer: MCPeerID
        }

        private struct FoundPeerAction: @unchecked Sendable {
            let inviteSession: MCSession?
            let peers: [ContinuityPeer]
            let onEvent: (@Sendable (ContinuityTransportEvent) -> Void)?
        }

        private struct FinishContext: @unchecked Sendable {
            let manifest: ContinuityTransferManifest?
            let inboxDirectory: URL?
            let onEvent: (@Sendable (ContinuityTransportEvent) -> Void)?
            let observation: NSKeyValueObservation?
        }

        private final class OutgoingTransferBox: @unchecked Sendable {
            private enum Outcome {
                case pending
                case completed
                case cancelled
            }

            private struct AttachBox: @unchecked Sendable {
                let progress: Progress?
                let observation: NSKeyValueObservation?
            }

            private struct CompletionResources: @unchecked Sendable {
                let continuation: CheckedContinuation<Void, any Error>?
                let observation: NSKeyValueObservation?
            }

            private struct CancelResources: @unchecked Sendable {
                let continuation: CheckedContinuation<Void, any Error>?
                let progress: Progress?
                let observation: NSKeyValueObservation?
            }

            private struct Inner: @unchecked Sendable {
                var continuation: CheckedContinuation<Void, any Error>?
                var progress: Progress?
                var observation: NSKeyValueObservation?
                var outcome: Outcome = .pending
            }

            private let lock = Mutex(Inner())

            func setContinuation(_ continuation: CheckedContinuation<Void, any Error>) -> Bool {
                let immediateCancel = lock.withLock { inner -> Bool in
                    guard inner.outcome == .pending else { return true }
                    inner.continuation = continuation
                    return false
                }
                if immediateCancel {
                    continuation.resume(throwing: CancellationError())
                    return false
                }
                return true
            }

            func attach(progress: Progress?, observation: NSKeyValueObservation?) {
                let box = AttachBox(progress: progress, observation: observation)
                let outcome = lock.withLock { inner -> Outcome in
                    if inner.outcome == .pending {
                        inner.progress = box.progress
                        inner.observation = box.observation
                    }
                    return inner.outcome
                }
                switch outcome {
                case .pending:
                    break
                case .completed:
                    box.observation?.invalidate()
                case .cancelled:
                    box.observation?.invalidate()
                    box.progress?.cancel()
                }
            }

            func complete(with result: Result<Void, any Error>) {
                let resources = lock.withLock { inner -> CompletionResources in
                    guard inner.outcome == .pending else {
                        return CompletionResources(continuation: nil, observation: nil)
                    }
                    inner.outcome = .completed
                    let cont = inner.continuation
                    let obs = inner.observation
                    inner.continuation = nil
                    inner.observation = nil
                    inner.progress = nil
                    return CompletionResources(continuation: cont, observation: obs)
                }
                resources.observation?.invalidate()
                resources.continuation?.resume(with: result)
            }

            func cancel() {
                let resources = lock.withLock { inner -> CancelResources in
                    guard inner.outcome == .pending else {
                        return CancelResources(continuation: nil, progress: nil, observation: nil)
                    }
                    inner.outcome = .cancelled
                    let cont = inner.continuation
                    let prog = inner.progress
                    let obs = inner.observation
                    inner.continuation = nil
                    inner.progress = nil
                    inner.observation = nil
                    return CancelResources(continuation: cont, progress: prog, observation: obs)
                }
                resources.observation?.invalidate()
                resources.progress?.cancel()
                resources.continuation?.resume(throwing: CancellationError())
            }
        }

        private let sessionState = Mutex(SessionState())
    #endif

    public override init() {
        super.init()
    }

    deinit {
        stop()
    }

    public func start(
        displayName: String,
        deviceKind: ContinuityDeviceKind,
        inboxDirectory: URL,
        onEvent: @escaping @Sendable (ContinuityTransportEvent) -> Void
    ) {
        #if canImport(MultipeerConnectivity)
            stop()

            let safeName = Self.sanitizedPeerDisplayName(displayName)
            let instanceID = UUID().uuidString
            let localPeerID = MCPeerID(displayName: safeName)
            let session = MCSession(peer: localPeerID, securityIdentity: nil, encryptionPreference: .required)
            session.delegate = self

            let advertiser = MCNearbyServiceAdvertiser(
                peer: localPeerID,
                discoveryInfo: [
                    "kind": deviceKind.rawValue,
                    "id": instanceID,
                ],
                serviceType: ContinuityDropConfig.serviceType
            )
            advertiser.delegate = self

            let browser = MCNearbyServiceBrowser(peer: localPeerID, serviceType: ContinuityDropConfig.serviceType)
            browser.delegate = self

            let resources = StartResources(
                localPeerID: localPeerID,
                instanceID: instanceID,
                session: session,
                advertiser: advertiser,
                browser: browser,
                inboxDirectory: inboxDirectory,
                onEvent: onEvent
            )

            sessionState.withLock { state in
                state.localPeerID = resources.localPeerID
                state.localInstanceID = resources.instanceID
                state.session = resources.session
                state.advertiser = resources.advertiser
                state.browser = resources.browser
                state.inboxDirectory = resources.inboxDirectory
                state.onEvent = resources.onEvent
            }

            advertiser.startAdvertisingPeer()
            browser.startBrowsingForPeers()
            onEvent(.peersChanged([]))
        #else
            onEvent(.transportError("Local Continuity Drop requires MultipeerConnectivity."))
        #endif
    }

    public func stop() {
        #if canImport(MultipeerConnectivity)
            let resources = sessionState.withLock { state -> TeardownResources in
                let result = TeardownResources(
                    session: state.session,
                    advertiser: state.advertiser,
                    browser: state.browser,
                    observations: Array(state.incomingObservations.values)
                )
                state.localPeerID = nil
                state.localInstanceID = ""
                state.session = nil
                state.advertiser = nil
                state.browser = nil
                state.inboxDirectory = nil
                state.onEvent = nil
                state.discoveredPeers.removeAll()
                state.connectedPeers.removeAll()
                state.connectingPeerIDs.removeAll()
                state.pendingManifests.removeAll()
                state.incomingObservations.removeAll()
                return result
            }

            for observation in resources.observations {
                observation.invalidate()
            }
            resources.advertiser?.delegate = nil
            resources.advertiser?.stopAdvertisingPeer()
            resources.browser?.delegate = nil
            resources.browser?.stopBrowsingForPeers()
            resources.session?.delegate = nil
            resources.session?.disconnect()
        #endif
    }

    public func send(
        fileURL: URL,
        manifest: ContinuityTransferManifest,
        toPeerID: String,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws {
        #if canImport(MultipeerConnectivity)
            let context: PeerConnectionContext? = sessionState.withLock { state in
                guard let session = state.session else { return nil }
                guard let peer = state.connectedPeers[toPeerID]
                    ?? session.connectedPeers.first(where: { $0.displayName == toPeerID })
                else {
                    return nil
                }
                return PeerConnectionContext(session: session, peer: peer)
            }

            guard let context else {
                throw ContinuityDropError.peerUnavailable(toPeerID)
            }

            let manifestData: Data
            do {
                manifestData = try JSONEncoder().encode(manifest)
            } catch {
                throw ContinuityDropError.transportFailure("Could not encode transfer manifest.")
            }

            do {
                try context.session.send(manifestData, toPeers: [context.peer], with: .reliable)
            } catch {
                throw ContinuityDropError.transportFailure(error.localizedDescription)
            }

            try Task.checkCancellation()

            let transferBox = OutgoingTransferBox()
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                    guard transferBox.setContinuation(continuation) else { return }
                    let progress = context.session.sendResource(
                        at: fileURL,
                        withName: manifest.transferID.uuidString,
                        toPeer: context.peer
                    ) { error in
                        if let error {
                            transferBox.complete(
                                with: .failure(ContinuityDropError.transportFailure(error.localizedDescription))
                            )
                        } else {
                            onProgress(1.0)
                            transferBox.complete(with: .success(()))
                        }
                    }
                    let observation = progress?.observe(\.fractionCompleted, options: [.new]) { observed, _ in
                        onProgress(min(1, max(0, observed.fractionCompleted)))
                    }
                    transferBox.attach(progress: progress, observation: observation)
                }
            } onCancel: {
                transferBox.cancel()
            }
        #else
            throw ContinuityDropError.transportFailure("MultipeerConnectivity is unavailable on this platform.")
        #endif
    }

    #if canImport(MultipeerConnectivity)
        private static func sanitizedPeerDisplayName(_ raw: String) -> String {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            let candidate = trimmed.isEmpty ? "Local Device" : trimmed
            var result = ""
            var byteCount = 0
            for character in candidate {
                let charBytes = character.utf8.count
                if byteCount + charBytes > 63 { break }
                result.append(character)
                byteCount += charBytes
            }
            return result.isEmpty ? "Local Device" : result
        }

        private static func snapshotPeers(from state: SessionState) -> [ContinuityPeer] {
            var allKeys = Set(state.discoveredPeers.keys)
            allKeys.formUnion(state.connectedPeers.keys)
            let peers = allKeys.map { key -> ContinuityPeer in
                let discovered = state.discoveredPeers[key]
                let connected = state.connectedPeers[key] != nil
                let displayName = discovered?.peerID.displayName ?? state.connectedPeers[key]?.displayName ?? key
                let kind = discovered?.kind ?? .unknown
                return ContinuityPeer(id: key, displayName: displayName, deviceKind: kind, isConnected: connected)
            }
            return peers.sorted { lhs, rhs in
                if lhs.isConnected != rhs.isConnected {
                    return lhs.isConnected && !rhs.isConnected
                }
                return lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName) == .orderedAscending
            }
        }
    #endif
}

#if canImport(MultipeerConnectivity)
    extension MultipeerContinuityTransport: MCNearbyServiceBrowserDelegate {
        public func browser(
            _ browser: MCNearbyServiceBrowser,
            foundPeer peerID: MCPeerID,
            withDiscoveryInfo info: [String: String]?
        ) {
            let peerBox = PeerBox(peerID: peerID)
            let peerKey = peerID.displayName
            let kind = info?["kind"].flatMap(ContinuityDeviceKind.init(rawValue:)) ?? .unknown
            let remoteInstanceID = info?["id"]

            let action: FoundPeerAction = sessionState.withLock { state in
                guard let localPeerID = state.localPeerID, peerBox.peerID != localPeerID else {
                    return FoundPeerAction(inviteSession: nil, peers: [], onEvent: nil)
                }

                state.discoveredPeers[peerKey] = DiscoveredPeer(
                    peerID: peerBox.peerID,
                    kind: kind,
                    instanceID: remoteInstanceID
                )

                var sessionToInvite: MCSession?
                let alreadyConnected = state.connectedPeers[peerKey] != nil
                let alreadyConnecting = state.connectingPeerIDs.contains(peerKey)
                if !alreadyConnected, !alreadyConnecting, let session = state.session {
                    let localName = localPeerID.displayName
                    let remoteName = peerBox.peerID.displayName
                    let shouldInitiate: Bool
                    if localName != remoteName {
                        shouldInitiate = localName < remoteName
                    } else if let remoteInstanceID {
                        shouldInitiate = state.localInstanceID < remoteInstanceID
                    } else {
                        shouldInitiate = true
                    }
                    if shouldInitiate {
                        state.connectingPeerIDs.insert(peerKey)
                        sessionToInvite = session
                    }
                }

                return FoundPeerAction(
                    inviteSession: sessionToInvite,
                    peers: Self.snapshotPeers(from: state),
                    onEvent: state.onEvent
                )
            }

            if let inviteSession = action.inviteSession {
                browser.invitePeer(peerID, to: inviteSession, withContext: nil, timeout: 30)
            }
            if let onEvent = action.onEvent {
                onEvent(.peersChanged(action.peers))
            }
        }

        public func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {
            let peerKey = peerID.displayName
            let update: (
                peers: [ContinuityPeer],
                onEvent: (@Sendable (ContinuityTransportEvent) -> Void)?
            ) = sessionState.withLock { state in
                state.discoveredPeers.removeValue(forKey: peerKey)
                state.connectingPeerIDs.remove(peerKey)
                return (Self.snapshotPeers(from: state), state.onEvent)
            }
            update.onEvent?(.peersChanged(update.peers))
        }

        public func browser(_ browser: MCNearbyServiceBrowser, didNotStartBrowsingForPeers error: any Error) {
            let onEvent = sessionState.withLock { $0.onEvent }
            onEvent?(.transportError(error.localizedDescription))
        }
    }

    extension MultipeerContinuityTransport: MCNearbyServiceAdvertiserDelegate {
        public func advertiser(
            _ advertiser: MCNearbyServiceAdvertiser,
            didReceiveInvitationFromPeer peerID: MCPeerID,
            withContext context: Data?,
            invitationHandler: @escaping (Bool, MCSession?) -> Void
        ) {
            let sessionBox: SessionBox? = sessionState.withLock { state in
                state.session.map(SessionBox.init)
            }
            if let sessionBox {
                invitationHandler(true, sessionBox.session)
            } else {
                invitationHandler(false, nil)
            }
        }

        public func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didNotStartAdvertisingPeer error: any Error) {
            let onEvent = sessionState.withLock { $0.onEvent }
            onEvent?(.transportError(error.localizedDescription))
        }
    }

    extension MultipeerContinuityTransport: MCSessionDelegate {
        public func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
            let peerBox = PeerBox(peerID: peerID)
            let peerKey = peerID.displayName
            let update: (
                peers: [ContinuityPeer],
                onEvent: (@Sendable (ContinuityTransportEvent) -> Void)?
            ) = sessionState.withLock { current in
                switch state {
                case .connected:
                    current.connectedPeers[peerKey] = peerBox.peerID
                    current.connectingPeerIDs.remove(peerKey)
                case .connecting:
                    current.connectingPeerIDs.insert(peerKey)
                case .notConnected:
                    current.connectedPeers.removeValue(forKey: peerKey)
                    current.connectingPeerIDs.remove(peerKey)
                @unknown default:
                    break
                }
                return (Self.snapshotPeers(from: current), current.onEvent)
            }
            update.onEvent?(.peersChanged(update.peers))
        }

        public func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {
            guard let manifest = try? JSONDecoder().decode(ContinuityTransferManifest.self, from: data) else {
                return
            }
            sessionState.withLock { state in
                state.pendingManifests[manifest.transferID] = manifest
            }
        }

        public func session(
            _ session: MCSession,
            didReceive stream: InputStream,
            withName streamName: String,
            fromPeer peerID: MCPeerID
        ) {
            stream.close()
        }

        public func session(
            _ session: MCSession,
            didStartReceivingResourceWithName resourceName: String,
            fromPeer peerID: MCPeerID,
            with progress: Progress
        ) {
            let transferID = UUID(uuidString: resourceName) ?? UUID()
            let metadata: (
                manifest: ContinuityTransferManifest?,
                onEvent: (@Sendable (ContinuityTransportEvent) -> Void)?
            ) = sessionState.withLock { state in
                (state.pendingManifests[transferID], state.onEvent)
            }

            let peerName = metadata.manifest?.senderName ?? peerID.displayName
            let fileName = metadata.manifest?.fileName ?? resourceName
            let byteSize = metadata.manifest?.byteSize ?? max(0, progress.totalUnitCount)
            let targetHint = metadata.manifest?.targetHint ?? .auto

            if let onEvent = metadata.onEvent {
                let observation = progress.observe(\.fractionCompleted, options: [.new]) { observed, _ in
                    let fraction = min(1, max(0, observed.fractionCompleted))
                    onEvent(.incomingProgress(transferID: transferID, fraction: fraction))
                }
                let observationBox = ObservationBox(observation: observation)
                let replaced: ObservationBox? = sessionState.withLock { state in
                    let previous = state.incomingObservations[transferID].map(ObservationBox.init)
                    state.incomingObservations[transferID] = observationBox.observation
                    return previous
                }
                replaced?.observation.invalidate()

                onEvent(
                    .incomingStarted(
                        transferID: transferID,
                        peerName: peerName,
                        fileName: fileName,
                        byteSize: byteSize,
                        targetHint: targetHint
                    )
                )
            }
        }

        public func session(
            _ session: MCSession,
            didFinishReceivingResourceWithName resourceName: String,
            fromPeer peerID: MCPeerID,
            at localURL: URL?,
            withError error: (any Error)?
        ) {
            let parsedID = UUID(uuidString: resourceName)
            let transferID = parsedID ?? UUID()

            let context: FinishContext = sessionState.withLock { state in
                let manifest = parsedID.flatMap { state.pendingManifests.removeValue(forKey: $0) }
                let observation = parsedID.flatMap { state.incomingObservations.removeValue(forKey: $0) }
                return FinishContext(
                    manifest: manifest,
                    inboxDirectory: state.inboxDirectory,
                    onEvent: state.onEvent,
                    observation: observation
                )
            }
            context.observation?.invalidate()

            let peerName = context.manifest?.senderName ?? peerID.displayName
            let fileName = context.manifest?.fileName ?? resourceName

            if let error {
                context.onEvent?(
                    .incomingFailed(
                        transferID: transferID,
                        peerName: peerName,
                        fileName: fileName,
                        message: error.localizedDescription
                    )
                )
                return
            }

            guard let localURL, let inboxDirectory = context.inboxDirectory else {
                context.onEvent?(
                    .incomingFailed(
                        transferID: transferID,
                        peerName: peerName,
                        fileName: fileName,
                        message: "Received file location was unavailable."
                    )
                )
                return
            }

            guard let manifest = context.manifest else {
                context.onEvent?(
                    .incomingFailed(
                        transferID: transferID,
                        peerName: peerName,
                        fileName: fileName,
                        message: "Transfer manifest was missing; rejected unverified file."
                    )
                )
                return
            }

            // MultipeerConnectivity removes `localURL` as soon as this callback returns; stage it synchronously first.
            let stagingDirectory = inboxDirectory.appending(path: ".staging", directoryHint: .isDirectory)
            let stagedURL = stagingDirectory.appending(
                path: "\(manifest.transferID.uuidString).part",
                directoryHint: .notDirectory
            )

            do {
                try PrivateFileStore.createDirectory(at: stagingDirectory)
                if FileManager.default.fileExists(atPath: stagedURL.path(percentEncoded: false)) {
                    try FileManager.default.removeItem(at: stagedURL)
                }
                do {
                    try FileManager.default.moveItem(at: localURL, to: stagedURL)
                } catch {
                    try FileManager.default.copyItem(at: localURL, to: stagedURL)
                }
            } catch {
                context.onEvent?(
                    .incomingFailed(
                        transferID: manifest.transferID,
                        peerName: manifest.senderName,
                        fileName: manifest.fileName,
                        message: error.localizedDescription
                    )
                )
                return
            }

            let onEvent = context.onEvent
            Task.detached(priority: .utility) {
                do {
                    let finalURL = try ContinuityTransferVerifier.finalizeReceivedFile(
                        stagedURL: stagedURL,
                        manifest: manifest,
                        into: inboxDirectory
                    )
                    let received = ContinuityReceivedFile(
                        id: manifest.transferID,
                        url: finalURL,
                        fileName: finalURL.lastPathComponent,
                        byteSize: manifest.byteSize,
                        senderName: manifest.senderName,
                        targetHint: manifest.targetHint,
                        sha256: manifest.sha256,
                        receivedAt: .now
                    )
                    onEvent?(.incomingFinished(received))
                } catch {
                    try? FileManager.default.removeItem(at: stagedURL)
                    onEvent?(
                        .incomingFailed(
                            transferID: manifest.transferID,
                            peerName: manifest.senderName,
                            fileName: manifest.fileName,
                            message: error.localizedDescription
                        )
                    )
                }
            }
        }
    }
#endif

/// Observable controller coordinating offline Mac <-> iPhone/iPad Continuity Drop sessions and transfers.
@MainActor
@Observable
public final class LocalContinuityDropModel {
    @ObservationIgnored private let transport: any ContinuityTransport
    @ObservationIgnored private let relaunchGate: RelaunchGate?
    @ObservationIgnored private let recentOutputs: RecentOutputsStore?
    @ObservationIgnored private let onOpenReceived: ((ContinuityReceivedFile) -> Void)?
    @ObservationIgnored private var activeSendTasks: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var incomingWorkTokens: [UUID: UUID] = [:]
    @ObservationIgnored private var sessionGeneration: UInt64 = 0

    public let inboxDirectory: URL
    public private(set) var isActive = false
    public private(set) var peers: [ContinuityPeer] = []
    public private(set) var queuedFiles: [URL] = []
    public var selectedTargetHint: ContinuityTargetHint = .auto
    public private(set) var transfers: [ContinuityTransferItem] = []
    public private(set) var receivedFiles: [ContinuityReceivedFile] = []
    public var error: String?

    public var isWorking: Bool {
        !activeSendTasks.isEmpty || transfers.contains { !$0.isFinished }
    }

    public init(
        transport: any ContinuityTransport = MultipeerContinuityTransport(),
        relaunchGate: RelaunchGate? = nil,
        recentOutputs: RecentOutputsStore? = nil,
        inboxDirectory: URL? = nil,
        onOpenReceived: ((ContinuityReceivedFile) -> Void)? = nil
    ) {
        self.transport = transport
        self.relaunchGate = relaunchGate
        self.recentOutputs = recentOutputs
        self.inboxDirectory = inboxDirectory ?? Self.defaultInboxDirectory()
        self.onOpenReceived = onOpenReceived
    }

    deinit {
        transport.stop()
    }

    public func start() {
        guard !isActive else { return }
        error = nil
        try? PrivateFileStore.createDirectory(at: inboxDirectory)
        sessionGeneration &+= 1
        let generation = sessionGeneration
        isActive = true

        transport.start(
            displayName: Self.defaultDisplayName(),
            deviceKind: ContinuityDeviceKind.current,
            inboxDirectory: inboxDirectory
        ) { [weak self] event in
            Task { @MainActor [weak self] in
                self?.handle(event, generation: generation)
            }
        }
    }

    public func stop() {
        guard isActive else { return }
        isActive = false
        sessionGeneration &+= 1

        for task in activeSendTasks.values {
            task.cancel()
        }
        activeSendTasks.removeAll()

        for token in incomingWorkTokens.values {
            relaunchGate?.endIndependentWork(token)
        }
        incomingWorkTokens.removeAll()

        transport.stop()
        peers = []
    }

    public func setActive(_ active: Bool) {
        if active {
            start()
        } else {
            stop()
        }
    }

    public func addFiles(_ urls: [URL]) {
        var existingPaths = Set(queuedFiles.map { $0.standardizedFileURL.path(percentEncoded: false) })
        for url in urls where url.isFileURL {
            let scoped = url.startAccessingSecurityScopedResource()
            defer {
                if scoped {
                    url.stopAccessingSecurityScopedResource()
                }
            }
            if let values = try? url.resourceValues(forKeys: [.isDirectoryKey]), values.isDirectory == true {
                continue
            }
            let normalized = url.standardizedFileURL.path(percentEncoded: false)
            if existingPaths.insert(normalized).inserted {
                queuedFiles.append(url)
            }
        }
    }

    public func removeQueuedFile(at index: Int) {
        guard queuedFiles.indices.contains(index) else { return }
        queuedFiles.remove(at: index)
    }

    public func removeQueuedFile(at offsets: IndexSet) {
        for index in offsets.sorted(by: >) where queuedFiles.indices.contains(index) {
            queuedFiles.remove(at: index)
        }
    }

    public func clearQueuedFiles() {
        queuedFiles.removeAll()
    }

    @discardableResult
    public func sendQueuedFiles(to peer: ContinuityPeer) -> Task<Void, Never> {
        guard !queuedFiles.isEmpty else {
            return Task {}
        }
        guard isActive else {
            error = "Enable discoverability before sending files."
            return Task {}
        }

        error = nil
        let filesToSend = queuedFiles
        let targetHint = selectedTargetHint
        let senderName = Self.defaultDisplayName()
        let batchID = UUID()
        let gate = relaunchGate
        let workToken = gate?.beginIndependentWork()

        let task = Task { [weak self] in
            defer {
                if let workToken {
                    gate?.endIndependentWork(workToken)
                }
                self?.activeSendTasks.removeValue(forKey: batchID)
            }
            guard let self else { return }

            for fileURL in filesToSend {
                let transferID = UUID()
                let fileName = fileURL.lastPathComponent

                if Task.isCancelled {
                    self.upsertTransfer(
                        ContinuityTransferItem(
                            id: transferID,
                            direction: .outgoing,
                            peerName: peer.displayName,
                            fileName: fileName,
                            byteSize: 0,
                            targetHint: targetHint,
                            status: .cancelled
                        )
                    )
                    continue
                }

                let scoped = fileURL.startAccessingSecurityScopedResource()
                defer {
                    if scoped {
                        fileURL.stopAccessingSecurityScopedResource()
                    }
                }

                do {
                    let byteSize = try Self.fileByteSize(of: fileURL)
                    if byteSize > ContinuityDropConfig.maxTransferBytes {
                        throw ContinuityDropError.fileTooLarge(byteSize)
                    }

                    self.upsertTransfer(
                        ContinuityTransferItem(
                            id: transferID,
                            direction: .outgoing,
                            peerName: peer.displayName,
                            fileName: fileName,
                            byteSize: byteSize,
                            targetHint: targetHint,
                            status: .preparing
                        )
                    )

                    let digest = try await Task.detached(priority: .userInitiated) {
                        try ContinuityTransferVerifier.sha256(of: fileURL)
                    }.value

                    try Task.checkCancellation()

                    let manifest = ContinuityTransferManifest(
                        transferID: transferID,
                        fileName: fileName,
                        byteSize: byteSize,
                        sha256: digest,
                        senderName: senderName,
                        targetHint: targetHint,
                        createdAt: .now
                    )

                    self.updateTransferStatus(id: transferID, status: .transferring(0))

                    try await self.transport.send(
                        fileURL: fileURL,
                        manifest: manifest,
                        toPeerID: peer.id
                    ) { [weak self] fraction in
                        Task { @MainActor [weak self] in
                            self?.updateTransferProgress(id: transferID, fraction: fraction)
                        }
                    }

                    self.updateTransferStatus(id: transferID, status: .completed(fileURL))
                    self.removeQueuedURL(fileURL)
                } catch is CancellationError {
                    self.updateTransferStatus(id: transferID, status: .cancelled)
                } catch {
                    let message = error.localizedDescription
                    if self.transfers.contains(where: { $0.id == transferID }) {
                        self.updateTransferStatus(id: transferID, status: .failed(message))
                    } else {
                        self.upsertTransfer(
                            ContinuityTransferItem(
                                id: transferID,
                                direction: .outgoing,
                                peerName: peer.displayName,
                                fileName: fileName,
                                byteSize: 0,
                                targetHint: targetHint,
                                status: .failed(message)
                            )
                        )
                    }
                    self.error = message
                }
            }
        }

        activeSendTasks[batchID] = task
        return task
    }

    public func openReceived(_ file: ContinuityReceivedFile) {
        onOpenReceived?(file)
    }

    public func clearCompletedTransfers() {
        transfers.removeAll { $0.isFinished }
    }

    public func cancelAndWait() async {
        let tasks = Array(activeSendTasks.values)
        for task in tasks {
            task.cancel()
        }
        for task in tasks {
            await task.value
        }
    }

    // MARK: - Event Handling

    private func handle(_ event: ContinuityTransportEvent, generation: UInt64) {
        guard isActive, generation == sessionGeneration else { return }

        switch event {
        case .peersChanged(let updatedPeers):
            peers = updatedPeers

        case .incomingStarted(let transferID, let peerName, let fileName, let byteSize, let targetHint):
            if incomingWorkTokens[transferID] == nil, let token = relaunchGate?.beginIndependentWork() {
                incomingWorkTokens[transferID] = token
            }
            upsertTransfer(
                ContinuityTransferItem(
                    id: transferID,
                    direction: .incoming,
                    peerName: peerName,
                    fileName: fileName,
                    byteSize: byteSize,
                    targetHint: targetHint,
                    status: .transferring(0)
                )
            )

        case .incomingProgress(let transferID, let fraction):
            let clamped = min(1, max(0, fraction))
            if clamped >= 1.0 {
                updateTransferStatus(id: transferID, status: .verifying)
            } else {
                updateTransferProgress(id: transferID, fraction: clamped)
            }

        case .incomingFinished(let received):
            if let token = incomingWorkTokens.removeValue(forKey: received.id) {
                relaunchGate?.endIndependentWork(token)
            }
            if transfers.contains(where: { $0.id == received.id }) {
                updateTransferStatus(id: received.id, status: .completed(received.url))
            } else {
                upsertTransfer(
                    ContinuityTransferItem(
                        id: received.id,
                        direction: .incoming,
                        peerName: received.senderName,
                        fileName: received.fileName,
                        byteSize: received.byteSize,
                        targetHint: received.targetHint,
                        status: .completed(received.url)
                    )
                )
            }

            receivedFiles.removeAll { $0.id == received.id }
            receivedFiles.insert(received, at: 0)

            recentOutputs?.record(
                toolID: "continuity",
                actionTitle: "Continuity Drop",
                outputs: [received.url],
                inputCount: 1,
                bytesSaved: 0,
                at: received.receivedAt
            )

        case .incomingFailed(let transferID, let peerName, let fileName, let message):
            if let token = incomingWorkTokens.removeValue(forKey: transferID) {
                relaunchGate?.endIndependentWork(token)
            }
            if transfers.contains(where: { $0.id == transferID }) {
                updateTransferStatus(id: transferID, status: .failed(message))
            } else {
                upsertTransfer(
                    ContinuityTransferItem(
                        id: transferID,
                        direction: .incoming,
                        peerName: peerName,
                        fileName: fileName,
                        byteSize: 0,
                        targetHint: .auto,
                        status: .failed(message)
                    )
                )
            }
            error = message

        case .transportError(let message):
            error = message
        }
    }

    private func upsertTransfer(_ item: ContinuityTransferItem) {
        if let index = transfers.firstIndex(where: { $0.id == item.id }) {
            transfers[index] = item
        } else {
            transfers.insert(item, at: 0)
        }
    }

    private func updateTransferStatus(id: UUID, status: ContinuityTransferItem.Status) {
        guard let index = transfers.firstIndex(where: { $0.id == id }) else { return }
        transfers[index].status = status
    }

    private func updateTransferProgress(id: UUID, fraction: Double) {
        guard let index = transfers.firstIndex(where: { $0.id == id }) else { return }
        guard !transfers[index].isFinished else { return }
        transfers[index].status = .transferring(min(1, max(0, fraction)))
    }

    private func removeQueuedURL(_ url: URL) {
        let targetPath = url.standardizedFileURL.path(percentEncoded: false)
        queuedFiles.removeAll { $0.standardizedFileURL.path(percentEncoded: false) == targetPath }
    }

    private static func fileByteSize(of url: URL) throws -> Int64 {
        let path = url.path(percentEncoded: false)
        do {
            let attributes = try FileManager.default.attributesOfItem(atPath: path)
            guard let sizeNumber = attributes[.size] as? NSNumber else {
                throw ContinuityDropError.fileUnreadable(url.lastPathComponent)
            }
            return sizeNumber.int64Value
        } catch let error as ContinuityDropError {
            throw error
        } catch {
            throw ContinuityDropError.fileUnreadable(url.lastPathComponent)
        }
    }

    private static func defaultInboxDirectory() -> URL {
        let bundleID = Bundle.main.bundleIdentifier ?? "studio.local"
        if let support = try? FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: false
        ) {
            return support
                .appending(path: bundleID, directoryHint: .isDirectory)
                .appending(path: "ContinuityInbox", directoryHint: .isDirectory)
        }
        return FileManager.default.temporaryDirectory
            .appending(path: "ContinuityInbox", directoryHint: .isDirectory)
    }

    private static func defaultDisplayName() -> String {
        #if os(macOS)
            let raw = ProcessInfo.processInfo.hostName
                .replacingOccurrences(of: ".local", with: "", options: [.anchored, .backwards, .caseInsensitive])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return raw.isEmpty ? "Mac" : raw
        #elseif os(iOS)
            let raw = UIDevice.current.name.trimmingCharacters(in: .whitespacesAndNewlines)
            return raw.isEmpty ? ContinuityDeviceKind.current.displayName : raw
        #else
            return "Local Device"
        #endif
    }
}
