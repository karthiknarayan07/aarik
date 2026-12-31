import Foundation
import Testing

@testable import AppServices

private func makeWatcherScratch() throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appending(
        path: "folder-watcher-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

@Suite struct FolderWatcherTests {
    @Test func scannerIgnoresPartialsHiddenProcessedAndFreshFiles() throws {
        let dir = try makeWatcherScratch()
        defer { try? FileManager.default.removeItem(at: dir) }

        let oldDate = Date().addingTimeInterval(-20)
        let attrs: [FileAttributeKey: Any] = [.modificationDate: oldDate]

        let settledClip = dir.appending(path: "Screen Recording.mov")
        let settledPhoto = dir.appending(path: "Screenshot.png")
        let alreadyShrunk = dir.appending(path: "Clip (Shrunk).mov")
        let hidden = dir.appending(path: ".DS_Store")
        let partial = dir.appending(path: ".video.partial-1234.mov")
        let freshClip = dir.appending(path: "Fresh.mov")
        let seenClip = dir.appending(path: "AlreadySeen.mov")

        for url in [settledClip, settledPhoto, alreadyShrunk, hidden, partial, freshClip, seenClip] {
            try Data("x".utf8).write(to: url)
        }
        for url in [settledClip, settledPhoto, alreadyShrunk, hidden, partial, seenClip] {
            try FileManager.default.setAttributes(attrs, ofItemAtPath: url.path)
        }

        let seenCanonical = seenClip.standardizedFileURL.resolvingSymlinksInPath().path
        let rule = WatchedFolderRule(
            displayName: "Desktop", action: .shrinkMedia, isEnabled: true, minimumAgeSeconds: 5)
        let results = WatchedFolderScanner.scan(directory: dir, rule: rule, processedPaths: [seenCanonical])

        #expect(results.map(\.lastPathComponent) == ["Screen Recording.mov", "Screenshot.png"])

        let videoOnlyRule = WatchedFolderRule(
            displayName: "Desktop", action: .compressVideosOnly, isEnabled: true, minimumAgeSeconds: 5)
        let videoResults = WatchedFolderScanner.scan(
            directory: dir, rule: videoOnlyRule, processedPaths: [seenCanonical])
        #expect(videoResults.map(\.lastPathComponent) == ["Screen Recording.mov"])
    }

    @MainActor @Test func watcherPersistsRulesAcrossInstances() throws {
        let dir = try makeWatcherScratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let suite = "FolderWatcherTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let watcher = FolderWatcher(defaults: defaults)
        try watcher.addFolder(url: dir, action: .compressImagesOnly)
        #expect(watcher.rules.count == 1)
        let id = try #require(watcher.rules.first?.id)
        watcher.toggleRule(id: id)
        #expect(watcher.rules.first?.isEnabled == false)

        let reloaded = FolderWatcher(defaults: defaults)
        #expect(reloaded.rules.count == 1)
        #expect(reloaded.rules.first?.action == .compressImagesOnly)
        #expect(reloaded.rules.first?.isEnabled == false)
        reloaded.removeRule(id: id)
        #expect(reloaded.rules.isEmpty)
    }

    @Test func scannerIgnoresCleanAndPresetOutputsAndCollisionCopies() throws {
        let dir = try makeWatcherScratch()
        defer { try? FileManager.default.removeItem(at: dir) }

        let oldDate = Date().addingTimeInterval(-20)
        let attrs: [FileAttributeKey: Any] = [.modificationDate: oldDate]
        let files = [
            "Fresh.mov",
            "Clip (High).mov",
            "Clip (1080p) 2.mov",
            "Photo_clean.jpg",
        ]
        for name in files {
            let url = dir.appending(path: name)
            try Data("x".utf8).write(to: url)
            try FileManager.default.setAttributes(attrs, ofItemAtPath: url.path)
        }

        let rule = WatchedFolderRule(
            displayName: "Desktop", action: .shrinkMedia, isEnabled: true, minimumAgeSeconds: 5)
        let results = WatchedFolderScanner.scan(directory: dir, rule: rule, processedPaths: [])
        #expect(results.map(\.lastPathComponent) == ["Fresh.mov"])
    }

    @MainActor @Test func watcherIgnoresDuplicateFolderRegistrations() throws {
        let dir = try makeWatcherScratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let suite = "FolderWatcherDedupTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let watcher = FolderWatcher(defaults: defaults)
        try watcher.addFolder(url: dir, action: .shrinkMedia)
        try watcher.addFolder(url: dir, action: .compressVideosOnly)
        #expect(watcher.rules.count == 1)
    }
}
