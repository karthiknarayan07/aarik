import AppleArchive
import Compression
import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import CryptoKit
import Darwin
import Foundation
import ImageIO
import MediaEngine
import System
import UniformTypeIdentifiers
import Vision

// MARK: - Streaming Checksums

public struct FileChecksumReport: Equatable, Sendable {
    public let fileName: String
    public let byteSize: Int64
    public let sha256: String
    public let sha512: String

    public func matches(expected: String) -> Bool? {
        let normalized = expected.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalized.isEmpty else { return nil }
        return normalized == sha256 || normalized == sha512
    }
}

public enum FileChecksumService {
    private static let chunkSize = 1_048_576

    public static func compute(for url: URL) async throws -> FileChecksumReport {
        try await Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }

            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }

            var sha256 = SHA256()
            var sha512 = SHA512()
            var totalBytes: Int64 = 0

            while true {
                try Task.checkCancellation()
                guard let chunk = try handle.read(upToCount: chunkSize), !chunk.isEmpty else { break }
                totalBytes += Int64(chunk.count)
                sha256.update(data: chunk)
                sha512.update(data: chunk)
            }

            let hex256 = sha256.finalize().map { String(format: "%02x", $0) }.joined()
            let hex512 = sha512.finalize().map { String(format: "%02x", $0) }.joined()
            return FileChecksumReport(
                fileName: url.lastPathComponent,
                byteSize: totalBytes,
                sha256: hex256,
                sha512: hex512
            )
        }.value
    }
}

// MARK: - QR & Barcode Studio

public struct DecodedBarcode: Identifiable, Equatable, Sendable {
    public let id = UUID()
    public let payload: String
    public let symbology: String
}

public enum QRBarcodeService {
    public static func generateQRCodePNG(text: String, pixelSize: Int = 512) throws -> Data {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw FileLabError.emptyInput }

        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(trimmed.utf8)
        filter.correctionLevel = "M"
        guard let outputImage = filter.outputImage else { throw FileLabError.qrFailed }

        let ciContext = CIContext(options: [.useSoftwareRenderer: true])
        guard let rawQR = ciContext.createCGImage(outputImage, from: outputImage.extent) else {
            throw FileLabError.qrFailed
        }

        // Render crisp black modules on an opaque sRGB white quiet zone so Vision and cameras read it reliably.
        let canvasSize = max(pixelSize, 128)
        let quietZone = max(16, canvasSize / 10)
        let drawSize = canvasSize - quietZone * 2
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil,
                width: canvasSize,
                height: canvasSize,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        else {
            throw FileLabError.qrFailed
        }
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: canvasSize, height: canvasSize))
        context.interpolationQuality = .none
        context.draw(rawQR, in: CGRect(x: quietZone, y: quietZone, width: drawSize, height: drawSize))

        guard let cgImage = context.makeImage() else {
            throw FileLabError.qrFailed
        }

        let mutable = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(mutable, UTType.png.identifier as CFString, 1, nil) else {
            throw FileLabError.qrFailed
        }
        CGImageDestinationAddImage(dest, cgImage, nil)
        guard CGImageDestinationFinalize(dest) else { throw FileLabError.qrFailed }
        return mutable as Data
    }

    public static func decodeBarcodes(in imageURL: URL) async throws -> [DecodedBarcode] {
        try await Task.detached(priority: .userInitiated) {
            let accessed = imageURL.startAccessingSecurityScopedResource()
            defer { if accessed { imageURL.stopAccessingSecurityScopedResource() } }

            guard let source = CGImageSourceCreateWithURL(imageURL as CFURL, nil),
                let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil)
            else { throw FileLabError.invalidInput }

            let request = VNDetectBarcodesRequest()
            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            var results: [DecodedBarcode] = []
            if (try? handler.perform([request])) != nil {
                results = (request.results ?? []).compactMap { obs in
                    guard let payload = obs.payloadStringValue, !payload.isEmpty else { return nil }
                    return DecodedBarcode(payload: payload, symbology: obs.symbology.rawValue)
                }
            }
            if results.isEmpty {
                let ciContext = CIContext(options: [.useSoftwareRenderer: true])
                let detector = CIDetector(
                    ofType: CIDetectorTypeQRCode,
                    context: ciContext,
                    options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]
                )
                let ciImage = CIImage(cgImage: cgImage)
                let features = detector?.features(in: ciImage) as? [CIQRCodeFeature] ?? []
                results = features.compactMap { feature in
                    guard let msg = feature.messageString, !msg.isEmpty else { return nil }
                    return DecodedBarcode(payload: msg, symbology: "org.iso.QRCode")
                }
            }
            return results
        }.value
    }
}

// MARK: - Clean Zip & Encrypted AppleArchive Vault

public enum FileArchiveMode: String, CaseIterable, Identifiable, Sendable {
    case cleanZip
    case encryptedVault

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .cleanZip: "Clean ZIP (No .DS_Store)"
        case .encryptedVault: "Encrypted Vault (.aar)"
        }
    }
}

public enum FileLabError: LocalizedError, Equatable {
    case emptyInput
    case invalidInput
    case passwordRequired
    case passwordTooShort
    case wrongPasswordOrCorrupt
    case archiveFailed
    case qrFailed
    case outputExists

    public var errorDescription: String? {
        switch self {
        case .emptyInput: "Provide content or select at least one file."
        case .invalidInput: "The selected file could not be read."
        case .passwordRequired: "Enter a passphrase for an encrypted vault."
        case .passwordTooShort: "Use a passphrase of at least 20 characters for an encrypted vault."
        case .wrongPasswordOrCorrupt: "Could not open vault. Check the passphrase or file integrity."
        case .archiveFailed: "Could not create or extract the archive."
        case .qrFailed: "Could not generate the QR code image."
        case .outputExists: "An output file already exists at that destination."
        }
    }
}

public enum ArchiveService {
    private static let ignoredNames: Set<String> = [".DS_Store", "__MACOSX", ".Spotlight-V100", ".Trashes"]

    /// Creates a clean `.zip` archive excluding macOS metadata clutter (`.DS_Store`, `__MACOSX`).
    public static func createCleanZip(inputs: [URL], output: URL) async throws {
        try await Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            guard !inputs.isEmpty else { throw FileLabError.emptyInput }
            if FileManager.default.fileExists(atPath: output.path) { throw FileLabError.outputExists }

            let stageRoot = URL.temporaryDirectory.appending(
                path: "zip-stage-\(UUID().uuidString)", directoryHint: .isDirectory)
            let payloadDir = stageRoot.appending(path: "Archive", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: payloadDir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: stageRoot) }

            for url in inputs {
                let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                try copyCleanTree(from: url, into: payloadDir)
            }

            var coordinationError: NSError?
            var copyError: (any Error)?
            let partial = output.deletingLastPathComponent().appending(path: ".\(UUID().uuidString).partial.zip")
            defer { try? FileManager.default.removeItem(at: partial) }

            NSFileCoordinator().coordinate(readingItemAt: payloadDir, options: .forUploading, error: &coordinationError)
            {
                zippedURL in
                do {
                    try FileManager.default.copyItem(at: zippedURL, to: partial)
                } catch {
                    copyError = error
                }
            }
            if let coordinationError { throw coordinationError }
            if let copyError { throw copyError }
            do {
                try AtomicOutput.moveWithoutReplacing(partial, to: output)
            } catch let error as POSIXError where error.code == .EEXIST {
                throw FileLabError.outputExists
            } catch {
                throw FileLabError.archiveFailed
            }
        }.value
    }

    /// Creates an AES-CTR-HMAC-SHA256 encrypted AppleArchive (`.aar`) vault from the provided files or folders.
    public static func createEncryptedVault(inputs: [URL], passphrase: String, output: URL) async throws {
        try await Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            guard !inputs.isEmpty else { throw FileLabError.emptyInput }
            guard !passphrase.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw FileLabError.passwordRequired
            }
            if FileManager.default.fileExists(atPath: output.path) { throw FileLabError.outputExists }

            let stageRoot = URL.temporaryDirectory.appending(
                path: "aar-stage-\(UUID().uuidString)", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: stageRoot, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: stageRoot) }

            for url in inputs {
                let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                try copyCleanTree(from: url, into: stageRoot)
            }

            let partial = output.deletingLastPathComponent().appending(path: ".\(UUID().uuidString).partial.aar")
            defer { try? FileManager.default.removeItem(at: partial) }

            let context = ArchiveEncryptionContext(
                profile: .hkdf_sha256_aesctr_hmac__scrypt__none, compressionAlgorithm: .lzfse)
            do {
                try context.setPassword(passphrase)
            } catch ArchiveError.invalidValue {
                throw FileLabError.passwordTooShort
            }

            guard
                let fileStream = ArchiveByteStream.fileStream(
                    path: FilePath(partial.path),
                    mode: .writeOnly,
                    options: [.create, .truncate],
                    permissions: FilePermissions(rawValue: 0o600)
                )
            else { throw FileLabError.archiveFailed }
            defer { try? fileStream.close() }

            guard
                let encStream = ArchiveByteStream.encryptionStream(
                    writingTo: fileStream,
                    encryptionContext: context
                )
            else { throw FileLabError.archiveFailed }
            defer { try? encStream.close() }

            guard let encodeStream = ArchiveStream.encodeStream(writingTo: encStream) else {
                throw FileLabError.archiveFailed
            }
            defer { try? encodeStream.close() }

            guard let keySet = ArchiveHeader.FieldKeySet("TYP,PAT,DEV,DAT,UID,GID,MOD,FLG,MTM,BTM,CTM") else {
                throw FileLabError.archiveFailed
            }
            try encodeStream.writeDirectoryContents(archiveFrom: FilePath(stageRoot.path), keySet: keySet)
            try encodeStream.close()
            try encStream.close()
            try fileStream.close()

            do {
                try AtomicOutput.moveWithoutReplacing(partial, to: output)
            } catch let error as POSIXError where error.code == .EEXIST {
                throw FileLabError.outputExists
            } catch {
                throw FileLabError.archiveFailed
            }
        }.value
    }

    /// Decrypts and extracts an `.aar` encrypted vault into `outputDirectory`.
    public static func extractEncryptedVault(archiveURL: URL, passphrase: String, outputDirectory: URL) async throws {
        try await Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            guard !passphrase.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw FileLabError.passwordRequired
            }
            let accessed = archiveURL.startAccessingSecurityScopedResource()
            defer { if accessed { archiveURL.stopAccessingSecurityScopedResource() } }

            let stageDir = URL.temporaryDirectory.appending(
                path: "filelab-extract-\(UUID().uuidString)", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: stageDir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: stageDir) }

            guard
                let fileStream = ArchiveByteStream.fileStream(
                    path: FilePath(archiveURL.path),
                    mode: .readOnly,
                    options: [],
                    permissions: FilePermissions(rawValue: 0o600)
                )
            else { throw FileLabError.invalidInput }
            defer { try? fileStream.close() }

            guard
                let context = ArchiveEncryptionContext(from: fileStream),
                context.encryptionMode == .scrypt
            else {
                throw FileLabError.wrongPasswordOrCorrupt
            }
            do {
                try context.setPassword(passphrase)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                throw FileLabError.wrongPasswordOrCorrupt
            }

            guard
                let decStream = ArchiveByteStream.decryptionStream(
                    readingFrom: fileStream,
                    encryptionContext: context
                )
            else { throw FileLabError.wrongPasswordOrCorrupt }
            defer { try? decStream.close() }

            guard let decodeStream = ArchiveStream.decodeStream(readingFrom: decStream) else {
                throw FileLabError.wrongPasswordOrCorrupt
            }
            defer { try? decodeStream.close() }

            guard let extractStream = ArchiveStream.extractStream(extractingTo: FilePath(stageDir.path)) else {
                throw FileLabError.archiveFailed
            }
            defer { try? extractStream.close() }

            do {
                _ = try ArchiveStream.process(readingFrom: decodeStream, writingTo: extractStream)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                throw FileLabError.wrongPasswordOrCorrupt
            }

            try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
            let extracted = try FileManager.default.contentsOfDirectory(
                at: stageDir, includingPropertiesForKeys: nil)
            for item in extracted {
                let target = uniqueChildURL(named: item.lastPathComponent, inside: outputDirectory)
                try FileManager.default.moveItem(at: item, to: target)
            }
        }.value
    }

    private static func copyCleanTree(from source: URL, into destinationParent: URL) throws {
        try Task.checkCancellation()
        let name = source.lastPathComponent
        if ignoredNames.contains(name) || name.hasPrefix("._") { return }

        // Skip symlinks so directory symlink loops cannot recurse infinitely or escape the chosen folder.
        let values = try? source.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey])
        if values?.isSymbolicLink == true { return }

        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: source.path, isDirectory: &isDir) else {
            throw FileLabError.invalidInput
        }
        let target = uniqueChildURL(named: name, inside: destinationParent)
        if isDir.boolValue {
            try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
            let children = try FileManager.default.contentsOfDirectory(
                at: source, includingPropertiesForKeys: [.isSymbolicLinkKey])
            for child in children {
                try copyCleanTree(from: child, into: target)
            }
        } else {
            try FileManager.default.copyItem(at: source, to: target)
        }
    }

    private static func uniqueChildURL(named name: String, inside dir: URL) -> URL {
        var candidate = dir.appending(path: name)
        var counter = 2
        let stem = candidate.deletingPathExtension().lastPathComponent
        let ext = candidate.pathExtension
        while FileManager.default.fileExists(atPath: candidate.path) {
            let alt = ext.isEmpty ? "\(stem)-\(counter)" : "\(stem)-\(counter).\(ext)"
            candidate = dir.appending(path: alt)
            counter += 1
        }
        return candidate
    }
}
