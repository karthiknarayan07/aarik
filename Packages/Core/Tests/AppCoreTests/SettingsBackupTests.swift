import AppCore
import Foundation
import Testing

@Suite struct SettingsBackupTests {
    private func makeDefaults() throws -> (defaults: UserDefaults, suite: String) {
        let suite = "SettingsBackupTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        return (defaults, suite)
    }

    private func makeTempDirectory() throws -> URL {
        let directory = URL.temporaryDirectory.appending(
            path: "SettingsBackupTests-\(UUID().uuidString)",
            directoryHint: .isDirectory
        )
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    @Test func registryPortableAndMachineLocalKeysAreDisjointAndComplete() {
        #expect(SettingsBackupRegistry.portableKeys.isDisjoint(with: SettingsBackupRegistry.machineLocalKeys))

        #expect(SettingsBackupRegistry.portableKeys.contains(SettingsStore.Keys.autoStartQueue))
        #expect(SettingsBackupRegistry.portableKeys.contains(SettingsStore.Keys.speed))
        #expect(SettingsBackupRegistry.portableKeys.contains("app.appearance"))
        #expect(SettingsBackupRegistry.portableKeys.contains("tools.disabledIDs"))
        #expect(SettingsBackupRegistry.portableKeys.contains("toolUsage.pinnedToolIDs"))
        #expect(SettingsBackupRegistry.portableKeys.contains("quickLauncher.hotkeyPreset"))
        #expect(SettingsBackupRegistry.portableKeys.contains("recipes.customList"))
        #expect(SettingsBackupRegistry.portableKeys.contains("home.launchpadExpanded"))
        #expect(SettingsBackupRegistry.portableKeys.contains("downscale.preset"))
        #expect(SettingsBackupRegistry.portableKeys.contains("image.defaultResolution"))
        #expect(SettingsBackupRegistry.portableKeys.contains("image.defaultFormat"))
        #expect(SettingsBackupRegistry.portableKeys.contains("image.defaultQualityPercent"))
        #expect(SettingsBackupRegistry.portableKeys.contains("image.defaultLivePhotoMode"))
        #expect(SettingsBackupRegistry.portableKeys.contains("output.keepOriginals"))
        #expect(SettingsBackupRegistry.portableKeys.contains("output.defaultSaveTo"))
        #expect(SettingsBackupRegistry.portableKeys.contains("menuBar.showInMenuBar"))
        #expect(SettingsBackupRegistry.portableKeys.contains("clipboardGuard.autoOptimize"))
        #expect(SettingsBackupRegistry.portableKeys.contains("clipboardGuard.stripMetadata"))
        #expect(SettingsBackupRegistry.portableKeys.contains("clipboardGuard.mode"))

        #expect(SettingsBackupRegistry.machineLocalKeys.contains(SettingsStore.Keys.runActive))
        #expect(SettingsBackupRegistry.machineLocalKeys.contains("output.defaultSaveFolder"))
        #expect(SettingsBackupRegistry.machineLocalKeys.contains("output.originalsFolder"))
        #expect(SettingsBackupRegistry.machineLocalKeys.contains("recentOutputs.entries"))
        #expect(SettingsBackupRegistry.machineLocalKeys.contains("autopilot.watchedFolderRules"))
        #expect(SettingsBackupRegistry.machineLocalKeys.contains("autopilot.processedFilePaths"))
        #expect(SettingsBackupRegistry.machineLocalKeys.contains(ReleaseHighlightsTracker.seenVersionKey))
    }

    @Test func backupValuePreservesBoolVersusIntAndDoubleTypes() throws {
        #expect(SettingsBackupValue(defaultsObject: true) == .bool(true))
        #expect(SettingsBackupValue(defaultsObject: false) == .bool(false))
        #expect(SettingsBackupValue(defaultsObject: NSNumber(value: true)) == .bool(true))
        #expect(SettingsBackupValue(defaultsObject: NSNumber(value: false)) == .bool(false))
        #expect(SettingsBackupValue(defaultsObject: 1) == .int(1))
        #expect(SettingsBackupValue(defaultsObject: 0) == .int(0))
        #expect(SettingsBackupValue(defaultsObject: 42) == .int(42))
        #expect(SettingsBackupValue(defaultsObject: 85.0) == .double(85.0))
        #expect(SettingsBackupValue(defaultsObject: 85.5) == .double(85.5))
        #expect(SettingsBackupValue(defaultsObject: "dark") == .string("dark"))
        #expect(SettingsBackupValue(defaultsObject: ["pdf", "cleaner"]) == .stringArray(["pdf", "cleaner"]))
        #expect(SettingsBackupValue(defaultsObject: Data([0xDE, 0xAD])) == .data(Data([0xDE, 0xAD])))

        #expect(SettingsBackupValue(defaultsObject: Date()) == nil)
        #expect(SettingsBackupValue(defaultsObject: ["nested": 1]) == nil)
        #expect(SettingsBackupValue(defaultsObject: [1, 2, 3]) == nil)
        #expect(SettingsBackupValue(defaultsObject: Double.nan) == nil)
        #expect(SettingsBackupValue(defaultsObject: Double.infinity) == nil)

        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        defaults.set(true, forKey: "boolTrue")
        defaults.set(false, forKey: "boolFalse")
        defaults.set(1, forKey: "intOne")
        defaults.set(0, forKey: "intZero")
        defaults.set(80.0, forKey: "doubleWhole")

        let keys: Set<String> = ["boolTrue", "boolFalse", "intOne", "intZero", "doubleWhole"]
        let exported = SettingsBackupService.exportBackup(
            from: defaults,
            appVersion: "1.0.0",
            portableKeys: keys,
            now: Date(timeIntervalSince1970: 1_765_000_000)
        )
        #expect(exported.preferences["boolTrue"] == .bool(true))
        #expect(exported.preferences["boolFalse"] == .bool(false))
        #expect(exported.preferences["intOne"] == .int(1))
        #expect(exported.preferences["intZero"] == .int(0))
        #expect(exported.preferences["doubleWhole"] == .double(80.0))

        let encoded = try SettingsBackupService.encodeJSON(exported)
        let decoded = try SettingsBackupService.decodeJSON(encoded, allowedKeys: keys)
        #expect(decoded == exported)
    }

    @Test func exportEncodeDecodeAndApplyRoundTripsAndRespectsReplacingMissing() throws {
        let (source, sourceSuite) = try makeDefaults()
        let (destination, destinationSuite) = try makeDefaults()
        defer {
            source.removePersistentDomain(forName: sourceSuite)
            destination.removePersistentDomain(forName: destinationSuite)
        }

        let recipeBytes = Data("[{\"name\":\"Clean\"}]".utf8)
        source.set(false, forKey: SettingsStore.Keys.autoStartQueue)
        source.set("quiet", forKey: SettingsStore.Keys.speed)
        source.set("dark", forKey: "app.appearance")
        source.set(["pdf", "cleaner"], forKey: "toolUsage.pinnedToolIDs")
        source.set(82.5, forKey: "image.defaultQualityPercent")
        source.set(recipeBytes, forKey: "recipes.customList")
        source.set(true, forKey: "clipboardGuard.autoOptimize")

        source.set(true, forKey: SettingsStore.Keys.runActive)
        source.set(Data([1, 2, 3]), forKey: "output.defaultSaveFolder")
        source.set("/Users/local/Originals", forKey: "output.originalsFolder")
        source.set("1.0.0", forKey: ReleaseHighlightsTracker.seenVersionKey)
        source.set("ignored", forKey: "unrelated.customKey")

        let timestamp = Date(timeIntervalSince1970: 1_765_000_000)
        let exported = SettingsBackupService.exportBackup(from: source, appVersion: "2.1.0", now: timestamp)

        #expect(exported.formatVersion == SettingsBackupDocument.currentFormatVersion)
        #expect(exported.appVersion == "2.1.0")
        #expect(exported.exportedAt == timestamp)
        #expect(exported.preferences[SettingsStore.Keys.autoStartQueue] == .bool(false))
        #expect(exported.preferences[SettingsStore.Keys.speed] == .string("quiet"))
        #expect(exported.preferences["app.appearance"] == .string("dark"))
        #expect(exported.preferences["toolUsage.pinnedToolIDs"] == .stringArray(["pdf", "cleaner"]))
        #expect(exported.preferences["image.defaultQualityPercent"] == .double(82.5))
        #expect(exported.preferences["recipes.customList"] == .data(recipeBytes))
        #expect(exported.preferences["clipboardGuard.autoOptimize"] == .bool(true))

        #expect(exported.preferences[SettingsStore.Keys.runActive] == nil)
        #expect(exported.preferences["output.defaultSaveFolder"] == nil)
        #expect(exported.preferences["output.originalsFolder"] == nil)
        #expect(exported.preferences[ReleaseHighlightsTracker.seenVersionKey] == nil)
        #expect(exported.preferences["unrelated.customKey"] == nil)

        let jsonData = try SettingsBackupService.encodeJSON(exported)
        let jsonText = try #require(String(data: jsonData, encoding: .utf8))
        #expect(jsonText.contains("\n"))
        #expect(jsonText.contains("2025-12-06T03:06:40Z"))

        let decoded = try SettingsBackupService.decodeJSON(jsonData)
        #expect(decoded == exported)

        destination.set("smallest", forKey: "downscale.preset")
        destination.set(true, forKey: SettingsStore.Keys.runActive)
        destination.set("/Users/dest/Originals", forKey: "output.originalsFolder")

        SettingsBackupService.apply(decoded, replacingMissing: true, to: destination)

        let restoredAutoStart = try #require(destination.object(forKey: SettingsStore.Keys.autoStartQueue))
        #expect(SettingsBackupValue(defaultsObject: restoredAutoStart) == .bool(false))
        #expect(destination.string(forKey: SettingsStore.Keys.speed) == "quiet")
        #expect(destination.string(forKey: "app.appearance") == "dark")
        #expect(destination.stringArray(forKey: "toolUsage.pinnedToolIDs") == ["pdf", "cleaner"])
        #expect(destination.double(forKey: "image.defaultQualityPercent") == 82.5)
        #expect(destination.data(forKey: "recipes.customList") == recipeBytes)
        #expect(destination.bool(forKey: "clipboardGuard.autoOptimize") == true)
        #expect(destination.object(forKey: "downscale.preset") == nil)
        #expect(destination.bool(forKey: SettingsStore.Keys.runActive) == true)
        #expect(destination.string(forKey: "output.originalsFolder") == "/Users/dest/Originals")

        destination.set("balanced", forKey: "downscale.preset")
        let overlay = SettingsBackupDocument(
            appVersion: "2.1.0",
            exportedAt: timestamp,
            preferences: ["app.appearance": .string("light")]
        )
        SettingsBackupService.apply(overlay, replacingMissing: false, to: destination)
        #expect(destination.string(forKey: "app.appearance") == "light")
        #expect(destination.string(forKey: "downscale.preset") == "balanced")
    }

    @Test func decodeJSONStripsMachineLocalAndUnknownKeysAndAcceptsPlainDeclarativeValues() throws {
        let rawJSON = """
            {
              "appVersion": "2.0.0",
              "exportedAt": "2026-01-15T10:30:00Z",
              "formatVersion": 1,
              "preferences": {
                "app.appearance": "dark",
                "app.lastSeenHighlightsVersion": "9.0.0",
                "image.defaultQualityPercent": 77.5,
                "output.defaultSaveFolder": { "type": "data", "value": "AQID" },
                "queue.autoStart": false,
                "queue.runActive": true,
                "toolUsage.pinnedToolIDs": ["pdf", "audio"],
                "unknown.sneakyKey": "should-be-stripped"
              }
            }
            """
        let data = Data(rawJSON.utf8)

        let expandedAllowed = SettingsBackupRegistry.portableKeys.union(SettingsBackupRegistry.machineLocalKeys)
        let decoded = try SettingsBackupService.decodeJSON(data, allowedKeys: expandedAllowed)

        #expect(decoded.preferences.count == 4)
        #expect(decoded.preferences["app.appearance"] == .string("dark"))
        #expect(decoded.preferences["image.defaultQualityPercent"] == .double(77.5))
        #expect(decoded.preferences["queue.autoStart"] == .bool(false))
        #expect(decoded.preferences["toolUsage.pinnedToolIDs"] == .stringArray(["pdf", "audio"]))
        #expect(decoded.preferences[SettingsStore.Keys.runActive] == nil)
        #expect(decoded.preferences["output.defaultSaveFolder"] == nil)
        #expect(decoded.preferences[ReleaseHighlightsTracker.seenVersionKey] == nil)
        #expect(decoded.preferences["unknown.sneakyKey"] == nil)
    }

    @Test func decodeJSONRejectsUnsupportedVersionsAndMalformedPayloads() {
        let futureJSON = Data(
            """
            {
              "appVersion": "9.0.0",
              "exportedAt": "2030-01-01T00:00:00Z",
              "formatVersion": 99,
              "preferences": { "future": { "nested": [1, 2, 3] } }
            }
            """.utf8
        )
        #expect(throws: SettingsBackupError.unsupportedFormatVersion(99)) {
            try SettingsBackupService.decodeJSON(futureJSON)
        }

        let zeroVersionJSON = Data(
            """
            {
              "appVersion": "0.0.1",
              "exportedAt": "2026-01-01T00:00:00Z",
              "formatVersion": 0,
              "preferences": {}
            }
            """.utf8
        )
        #expect(throws: SettingsBackupError.unsupportedFormatVersion(0)) {
            try SettingsBackupService.decodeJSON(zeroVersionJSON)
        }

        #expect(throws: SettingsBackupError.invalidFormat) {
            try SettingsBackupService.decodeJSON(Data("not valid json".utf8))
        }

        #expect(throws: SettingsBackupError.invalidFormat) {
            try SettingsBackupService.decodeJSON(Data("{}".utf8))
        }

        let badBase64 = Data(
            """
            {
              "appVersion": "1.0.0",
              "exportedAt": "2026-01-01T00:00:00Z",
              "formatVersion": 1,
              "preferences": { "recipes.customList": { "type": "data", "value": "!!!not-base64!!!" } }
            }
            """.utf8
        )
        #expect(throws: SettingsBackupError.invalidFormat) {
            try SettingsBackupService.decodeJSON(badBase64)
        }

        let errors: [SettingsBackupError] = [
            .invalidFormat,
            .unsupportedFormatVersion(2),
            .unreadableFile,
            .unsafeDestination,
        ]
        for error in errors {
            #expect(error.errorDescription?.isEmpty == false)
        }
    }

    @Test func resetPortablePreferencesClearsPortableKeysWithoutTouchingMachineLocalKeys() throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        defaults.set(false, forKey: SettingsStore.Keys.autoStartQueue)
        defaults.set("dark", forKey: "app.appearance")
        defaults.set(["pdf"], forKey: "tools.disabledIDs")
        defaults.set(true, forKey: SettingsStore.Keys.runActive)
        defaults.set("/Users/local/Originals", forKey: "output.originalsFolder")
        defaults.set("1.2.0", forKey: ReleaseHighlightsTracker.seenVersionKey)
        defaults.set("keep-me", forKey: "custom.unrelated")

        SettingsBackupService.resetPortablePreferences(in: defaults)

        #expect(defaults.object(forKey: SettingsStore.Keys.autoStartQueue) == nil)
        #expect(defaults.object(forKey: "app.appearance") == nil)
        #expect(defaults.object(forKey: "tools.disabledIDs") == nil)

        #expect(defaults.bool(forKey: SettingsStore.Keys.runActive) == true)
        #expect(defaults.string(forKey: "output.originalsFolder") == "/Users/local/Originals")
        #expect(defaults.string(forKey: ReleaseHighlightsTracker.seenVersionKey) == "1.2.0")
        #expect(defaults.string(forKey: "custom.unrelated") == "keep-me")
    }

    @Test func defaultDeclarativeConfigURLResolvesXDGConfigHomeOrFallsBackToHomeConfig() {
        let home = URL(filePath: "/Users/tester", directoryHint: .isDirectory)

        let fromXDG = SettingsBackupService.defaultDeclarativeConfigURL(
            environment: ["XDG_CONFIG_HOME": "/Users/tester/.xdg-config"],
            home: home
        )
        #expect(fromXDG.path(percentEncoded: false) == "/Users/tester/.xdg-config/studio-config/settings.json")

        let customFolder = SettingsBackupService.defaultDeclarativeConfigURL(
            environment: ["XDG_CONFIG_HOME": "/opt/config"],
            home: home,
            folderName: "custom-studio"
        )
        #expect(customFolder.path(percentEncoded: false) == "/opt/config/custom-studio/settings.json")

        let emptyXDG = SettingsBackupService.defaultDeclarativeConfigURL(
            environment: ["XDG_CONFIG_HOME": ""],
            home: home
        )
        #expect(emptyXDG.path(percentEncoded: false) == "/Users/tester/.config/studio-config/settings.json")

        let relativeXDG = SettingsBackupService.defaultDeclarativeConfigURL(
            environment: ["XDG_CONFIG_HOME": "relative/path"],
            home: home
        )
        #expect(relativeXDG.path(percentEncoded: false) == "/Users/tester/.config/studio-config/settings.json")

        let missingXDG = SettingsBackupService.defaultDeclarativeConfigURL(environment: [:], home: home)
        #expect(missingXDG.path(percentEncoded: false) == "/Users/tester/.config/studio-config/settings.json")
    }

    @Test func writeDeclarativeConfigSetsOwnerOnlyPermissionsAndRefusesSymlinksAndDirectories() throws {
        let (defaults, suite) = try makeDefaults()
        let tempDir = try makeTempDirectory()
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: tempDir)
        }

        defaults.set("dark", forKey: "app.appearance")
        defaults.set(false, forKey: SettingsStore.Keys.autoStartQueue)

        let configDir = tempDir.appending(path: "nested-config", directoryHint: .isDirectory)
        let configURL = configDir.appending(path: "settings.json", directoryHint: .notDirectory)

        try SettingsBackupService.writeDeclarativeConfig(from: defaults, appVersion: "1.5.0", to: configURL)

        let dirAttrs = try FileManager.default.attributesOfItem(atPath: configDir.path(percentEncoded: false))
        let fileAttrs = try FileManager.default.attributesOfItem(atPath: configURL.path(percentEncoded: false))
        let dirMode = (dirAttrs[.posixPermissions] as? NSNumber)?.intValue
        let fileMode = (fileAttrs[.posixPermissions] as? NSNumber)?.intValue
        #expect(dirMode == 0o700)
        #expect(fileMode == 0o600)

        let writtenData = try Data(contentsOf: configURL)
        let decoded = try SettingsBackupService.decodeJSON(writtenData)
        #expect(decoded.preferences["app.appearance"] == .string("dark"))
        #expect(decoded.preferences[SettingsStore.Keys.autoStartQueue] == .bool(false))

        defaults.set("light", forKey: "app.appearance")
        try SettingsBackupService.writeDeclarativeConfig(from: defaults, appVersion: "1.5.1", to: configURL)
        let updated = try SettingsBackupService.decodeJSON(try Data(contentsOf: configURL))
        #expect(updated.appVersion == "1.5.1")
        #expect(updated.preferences["app.appearance"] == .string("light"))
        let updatedAttrs = try FileManager.default.attributesOfItem(atPath: configURL.path(percentEncoded: false))
        #expect((updatedAttrs[.posixPermissions] as? NSNumber)?.intValue == 0o600)

        let nixTarget = tempDir.appending(path: "nix-store-settings.json", directoryHint: .notDirectory)
        let originalManaged = Data("{\"managed\":true}".utf8)
        try originalManaged.write(to: nixTarget)
        let symlinkURL = tempDir.appending(path: "linked-settings.json", directoryHint: .notDirectory)
        try FileManager.default.createSymbolicLink(at: symlinkURL, withDestinationURL: nixTarget)

        #expect(throws: SettingsBackupError.unsafeDestination) {
            try SettingsBackupService.writeDeclarativeConfig(from: defaults, appVersion: "1.5.1", to: symlinkURL)
        }
        #expect(try Data(contentsOf: nixTarget) == originalManaged)

        let brokenLinkURL = tempDir.appending(path: "broken-link.json", directoryHint: .notDirectory)
        let missingTarget = tempDir.appending(path: "does-not-exist.json", directoryHint: .notDirectory)
        try FileManager.default.createSymbolicLink(at: brokenLinkURL, withDestinationURL: missingTarget)

        #expect(throws: SettingsBackupError.unsafeDestination) {
            try SettingsBackupService.writeDeclarativeConfig(from: defaults, appVersion: "1.5.1", to: brokenLinkURL)
        }

        let directoryTarget = tempDir.appending(path: "existing-folder", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directoryTarget, withIntermediateDirectories: true)
        #expect(throws: SettingsBackupError.unsafeDestination) {
            try SettingsBackupService.writeDeclarativeConfig(
                from: defaults,
                appVersion: "1.5.1",
                to: directoryTarget
            )
        }
    }

    @Test func applyDeclarativeConfigIfPresentOverlaysReadOnlySymlinkedConfigSafely() throws {
        let (defaults, suite) = try makeDefaults()
        let tempDir = try makeTempDirectory()
        let readOnlyTarget = tempDir.appending(path: "readonly-managed.json", directoryHint: .notDirectory)
        defer {
            try? FileManager.default.setAttributes(
                [.posixPermissions: 0o600],
                ofItemAtPath: readOnlyTarget.path(percentEncoded: false)
            )
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: tempDir)
        }

        let managedJSON = Data(
            """
            {
              "appVersion": "1.6.0",
              "exportedAt": "2026-06-01T12:00:00Z",
              "formatVersion": 1,
              "preferences": {
                "app.appearance": "dark",
                "queue.autoStart": false,
                "queue.runActive": true
              }
            }
            """.utf8
        )
        try managedJSON.write(to: readOnlyTarget)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o444],
            ofItemAtPath: readOnlyTarget.path(percentEncoded: false)
        )

        let symlinkURL = tempDir.appending(path: "settings.json", directoryHint: .notDirectory)
        try FileManager.default.createSymbolicLink(at: symlinkURL, withDestinationURL: readOnlyTarget)

        defaults.set("light", forKey: "app.appearance")
        defaults.set("fastest", forKey: SettingsStore.Keys.speed)

        let appliedCount = SettingsBackupService.applyDeclarativeConfigIfPresent(at: symlinkURL, to: defaults)
        #expect(appliedCount == 2)
        #expect(defaults.string(forKey: "app.appearance") == "dark")
        #expect(defaults.bool(forKey: SettingsStore.Keys.autoStartQueue) == false)
        #expect(defaults.string(forKey: SettingsStore.Keys.speed) == "fastest")
        #expect(defaults.object(forKey: SettingsStore.Keys.runActive) == nil)
        #expect(try Data(contentsOf: readOnlyTarget) == managedJSON)

        let missingURL = tempDir.appending(path: "missing.json", directoryHint: .notDirectory)
        #expect(SettingsBackupService.applyDeclarativeConfigIfPresent(at: missingURL, to: defaults) == 0)

        let brokenLink = tempDir.appending(path: "broken.json", directoryHint: .notDirectory)
        try FileManager.default.createSymbolicLink(at: brokenLink, withDestinationURL: missingURL)
        #expect(SettingsBackupService.applyDeclarativeConfigIfPresent(at: brokenLink, to: defaults) == 0)

        let corruptURL = tempDir.appending(path: "corrupt.json", directoryHint: .notDirectory)
        try Data("{corrupt".utf8).write(to: corruptURL)
        #expect(SettingsBackupService.applyDeclarativeConfigIfPresent(at: corruptURL, to: defaults) == 0)
        #expect(defaults.string(forKey: "app.appearance") == "dark")

        #expect(SettingsBackupService.applyDeclarativeConfigIfPresent(at: tempDir, to: defaults) == 0)
    }
}
