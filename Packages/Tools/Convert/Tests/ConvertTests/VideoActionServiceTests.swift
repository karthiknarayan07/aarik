import AppCore
import Foundation
import MediaEngine
import MediaTestSupport
import PhotosLibrary
import Testing

@testable import Convert

@Suite struct VideoActionServiceTests {
    @Test func audioReservationAccountsForLongLowBitrateInputs() throws {
        let bytes = try VideoActionService.audioReservation(duration: 3_600, sourceSize: 1_000_000)
        #expect(bytes >= 3_600 * 192_000)
        #expect(throws: VideoAudioExtractionError.unsupported) {
            try VideoActionService.audioReservation(duration: .infinity, sourceSize: 1)
        }
    }
    @Test(.timeLimit(.minutes(5))) func gifCreatesANewFileAndKeepsOriginal() async throws {
        let source = try await RunnerFixture.smallSource()
        let folder = source.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: folder) }
        let existing = folder.appending(path: "small (Animation).gif")
        let contents = Data("mine".utf8)
        try contents.write(to: existing)
        let result = try await VideoActionService(diskSpace: RunnerFixture.roomy).run(
            source: source, destination: folder, action: .gif(GIFOptions())
        ) { _ in }
        #expect(result.lastPathComponent == "small (Animation) 2.gif")
        #expect(try Data(contentsOf: existing) == contents)
        #expect(FileManager.default.fileExists(atPath: source.path))
    }

    @Test(.timeLimit(.minutes(5))) func fullDiskStopsBeforeCreatingAnyOutput() async throws {
        let source = try await RunnerFixture.smallSource()
        let folder = source.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: folder) }
        let disk = DiskSpaceCheck(provider: FakeDiskSpace(available: 0), ledger: SpaceLedger())
        await #expect(throws: NotEnoughSpaceError.self) {
            try await VideoActionService(diskSpace: disk).run(
                source: source, destination: folder, action: .extractAudio
            ) { _ in }
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == [source.lastPathComponent])
    }

    @Test(.timeLimit(.minutes(5))) func photosActionReplacesItsExistingSpaceReservation() async throws {
        let source = try await RunnerFixture.smallSource()
        let folder = source.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: folder) }
        let ledger = SpaceLedger()
        let disk = DiskSpaceCheck(provider: FakeDiskSpace(available: 1_200_000_000), ledger: ledger)
        let owner = UUID()
        try disk.verify([SpaceNeed(url: folder, bytes: 180_000_000)], reservingFor: owner)
        defer { disk.release(owner: owner) }
        let result = try await VideoActionService(diskSpace: disk).run(
            source: source, destination: folder, action: .extractAudio, reservationOwner: owner,
            additionalSpace: [SpaceNeed(url: source, bytes: Int64(try #require(RunnerFixture.size(source))))]
        ) { _ in }
        #expect(FileManager.default.fileExists(atPath: result.path))
    }

    @Test(.timeLimit(.minutes(5))) func fileQueueRunsAnActionWithoutApplyingTheSavingsRule() async throws {
        let source = try await RunnerFixture.smallSource()
        let folder = source.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: folder) }
        let action = VideoAction.gif(GIFOptions())
        let settings = ConvertJobSettings(
            saveTo: .nextToOriginal, predictedLost: action.lossDescriptions, videoAction: action)
        let encoded = try JSONEncoder().encode(settings)
        #expect(try JSONDecoder().decode(ConvertJobSettings.self, from: encoded).videoAction == settings.videoAction)
        let state = try await RunnerFixture.runner().run(try RunnerFixture.job(source, settings)) { _ in }
        guard case .completed(let result) = state else { Issue.record("Expected an output"); return }
        #expect(result.output.pathExtension == "gif")
        #expect(!result.replacedOriginal)
        #expect(FileManager.default.fileExists(atPath: source.path))
        #expect(FileManager.default.fileExists(atPath: result.output.path))
    }

    @Test(.timeLimit(.minutes(5))) func actionCannotReplaceTheOriginal() async throws {
        let source = try await RunnerFixture.smallSource()
        defer { try? FileManager.default.removeItem(at: source.deletingLastPathComponent()) }
        let settings = ConvertJobSettings(
            saveTo: .replace, predictedLost: VideoAction.extractAudio.lossDescriptions, videoAction: .extractAudio)
        await #expect(throws: VideoActionError.copyDestinationRequired) {
            try await RunnerFixture.runner().run(try RunnerFixture.job(source, settings)) { _ in }
        }
        #expect(FileManager.default.fileExists(atPath: source.path))
    }

    @Test(.timeLimit(.minutes(5))) func fileQueueExtractsAudioAsASeparateCopy() async throws {
        let source = try await RunnerFixture.smallSource()
        defer { try? FileManager.default.removeItem(at: source.deletingLastPathComponent()) }
        let settings = ConvertJobSettings(
            saveTo: .nextToOriginal, predictedLost: VideoAction.extractAudio.lossDescriptions,
            videoAction: .extractAudio)
        let state = try await RunnerFixture.runner().run(try RunnerFixture.job(source, settings)) { _ in }
        guard case .completed(let result) = state else { Issue.record("Expected extracted audio"); return }
        #expect(result.output.pathExtension == "m4a")
        #expect(result.report.lost.contains { $0.key.hasPrefix("video.") })
        #expect(FileManager.default.fileExists(atPath: source.path))
    }

    @Test(.timeLimit(.minutes(5))) func fileQueueCreatesTrimmedAndMutedCopies() async throws {
        let source = try await RunnerFixture.smallSource()
        defer { try? FileManager.default.removeItem(at: source.deletingLastPathComponent()) }
        for action in [VideoAction.trim(start: 0, end: 0.5), .mute] {
            let settings = ConvertJobSettings(
                saveTo: .nextToOriginal, predictedLost: action.lossDescriptions, videoAction: action)
            let state = try await RunnerFixture.runner().run(try RunnerFixture.job(source, settings)) { _ in }
            guard case .completed(let result) = state else { Issue.record("Expected a copy"); return }
            #expect(FileManager.default.fileExists(atPath: result.output.path))
            #expect(!result.replacedOriginal)
        }
        #expect(FileManager.default.fileExists(atPath: source.path))
    }

    @Test(.timeLimit(.minutes(5))) func photosActionWritesToFolderAndNeverChangesLibrary() async throws {
        let rig = try await PhotosRig()
        let folder = rig.directory.appending(path: "Out", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let settings = ConvertJobSettings(
            saveTo: .nextToOriginal, predictedLost: VideoAction.extractAudio.lossDescriptions,
            photosDestination: .folder(bookmark: try folder.bookmarkData()), videoAction: .extractAudio)
        let job = Job(
            toolID: ConvertTool.photosToolID, source: PhotoAssetURL.url(for: rig.asset.id), sourceBookmark: Data(),
            settings: try JSONEncoder().encode(settings))
        let state = try await rig.runner().run(job) { _ in }
        guard case .completed(let result) = state else { Issue.record("Expected an audio copy"); return }
        #expect(result.output.lastPathComponent == "IMG_0001 (Audio).m4a")
        #expect(FileManager.default.fileExists(atPath: result.output.path))
        #expect(rig.store.saves.isEmpty)
        #expect(rig.store.deletedIDs.isEmpty)
        #expect(rig.workContents.isEmpty)
    }

    @Test(.timeLimit(.minutes(5))) func unacknowledgedActionIsRefusedBeforeWriting() async throws {
        let source = try await RunnerFixture.smallSource()
        let folder = source.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: folder) }
        let settings = ConvertJobSettings(saveTo: .nextToOriginal, videoAction: .gif(GIFOptions()))
        await #expect(throws: VideoActionError.changesNotAcknowledged) {
            try await RunnerFixture.runner().run(try RunnerFixture.job(source, settings)) { _ in }
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == [source.lastPathComponent])
    }

    @Test(.timeLimit(.minutes(5))) func photosActionRefusesReplacementBeforeDownloading() async throws {
        let rig = try await PhotosRig()
        let settings = ConvertJobSettings(saveTo: .nextToOriginal, photosDestination: .replace, videoAction: .mute)
        let job = Job(
            toolID: ConvertTool.photosToolID, source: PhotoAssetURL.url(for: rig.asset.id), sourceBookmark: Data(),
            settings: try JSONEncoder().encode(settings))
        await #expect(throws: VideoActionError.copyDestinationRequired) {
            try await rig.runner().run(job) { _ in }
        }
        #expect(rig.store.inputRequests.isEmpty)
        #expect(rig.store.deletedIDs.isEmpty)
    }
}
