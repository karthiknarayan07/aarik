import CoreFoundation
import Foundation

/// A portable preference value stored in a settings backup or declarative config file.
public enum SettingsBackupValue: Codable, Equatable, Hashable, Sendable {
    case bool(Bool)
    case int(Int)
    case double(Double)
    case string(String)
    case stringArray([String])
    case data(Data)

    /// Wraps a `UserDefaults` object into a typed backup value, distinguishing booleans from numeric types.
    public init?(defaultsObject: Any) {
        if let string = defaultsObject as? String {
            self = .string(string)
            return
        }
        if let data = defaultsObject as? Data {
            self = .data(data)
            return
        }
        if let array = defaultsObject as? [String] {
            self = .stringArray(array)
            return
        }
        if let number = defaultsObject as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                self = .bool(number.boolValue)
                return
            }
            if CFNumberIsFloatType(number as CFNumber) {
                let value = number.doubleValue
                guard value.isFinite else { return nil }
                self = .double(value)
                return
            }
            self = .int(number.intValue)
            return
        }
        return nil
    }

    /// The underlying Foundation value suitable for storing in `UserDefaults`.
    public var defaultsObject: Any {
        switch self {
        case .bool(let value): value
        case .int(let value): value
        case .double(let value): value
        case .string(let value): value
        case .stringArray(let value): value
        case .data(let value): value
        }
    }

    private enum CodingKeys: String, CodingKey {
        case type
        case value
    }

    public init(from decoder: any Decoder) throws {
        if let keyed = try? decoder.container(keyedBy: CodingKeys.self) {
            let kind = try keyed.decode(String.self, forKey: .type)
            switch kind {
            case "bool":
                self = .bool(try keyed.decode(Bool.self, forKey: .value))
            case "int":
                self = .int(try keyed.decode(Int.self, forKey: .value))
            case "double":
                let value = try keyed.decode(Double.self, forKey: .value)
                guard value.isFinite else {
                    throw DecodingError.dataCorruptedError(
                        forKey: .value,
                        in: keyed,
                        debugDescription: "Non-finite floating-point value."
                    )
                }
                self = .double(value)
            case "string":
                self = .string(try keyed.decode(String.self, forKey: .value))
            case "stringArray":
                self = .stringArray(try keyed.decode([String].self, forKey: .value))
            case "data":
                let encoded = try keyed.decode(String.self, forKey: .value)
                guard let decoded = Data(base64Encoded: encoded) else {
                    throw DecodingError.dataCorruptedError(
                        forKey: .value,
                        in: keyed,
                        debugDescription: "Invalid base64 data value."
                    )
                }
                self = .data(decoded)
            default:
                throw DecodingError.dataCorruptedError(
                    forKey: .type,
                    in: keyed,
                    debugDescription: "Unsupported settings value type."
                )
            }
            return
        }

        let single = try decoder.singleValueContainer()
        if let flag = try? single.decode(Bool.self) {
            self = .bool(flag)
        } else if let integer = try? single.decode(Int.self) {
            self = .int(integer)
        } else if let number = try? single.decode(Double.self), number.isFinite {
            self = .double(number)
        } else if let text = try? single.decode(String.self) {
            self = .string(text)
        } else if let list = try? single.decode([String].self) {
            self = .stringArray(list)
        } else {
            throw DecodingError.dataCorruptedError(
                in: single,
                debugDescription: "Unsupported settings backup value."
            )
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .bool(let flag):
            try container.encode("bool", forKey: .type)
            try container.encode(flag, forKey: .value)
        case .int(let integer):
            try container.encode("int", forKey: .type)
            try container.encode(integer, forKey: .value)
        case .double(let number):
            try container.encode("double", forKey: .type)
            try container.encode(number, forKey: .value)
        case .string(let text):
            try container.encode("string", forKey: .type)
            try container.encode(text, forKey: .value)
        case .stringArray(let list):
            try container.encode("stringArray", forKey: .type)
            try container.encode(list, forKey: .value)
        case .data(let bytes):
            try container.encode("data", forKey: .type)
            try container.encode(bytes.base64EncodedString(), forKey: .value)
        }
    }
}

/// Versioned snapshot of portable user preferences for JSON export, restore, and declarative config files.
public struct SettingsBackupDocument: Codable, Equatable, Sendable {
    public static let currentFormatVersion = 1

    public let formatVersion: Int
    public let appVersion: String
    public let exportedAt: Date
    public let preferences: [String: SettingsBackupValue]

    public init(
        formatVersion: Int = SettingsBackupDocument.currentFormatVersion,
        appVersion: String,
        exportedAt: Date = .now,
        preferences: [String: SettingsBackupValue]
    ) {
        self.formatVersion = formatVersion
        self.appVersion = appVersion
        self.exportedAt = exportedAt
        self.preferences = preferences
    }
}

/// Errors produced when decoding or writing a portable settings backup or declarative config file.
public enum SettingsBackupError: LocalizedError, Equatable, Sendable {
    case invalidFormat
    case unsupportedFormatVersion(Int)
    case unreadableFile
    case unsafeDestination

    public var errorDescription: String? {
        switch self {
        case .invalidFormat:
            "The settings backup file is not in a valid format."
        case .unsupportedFormatVersion(let version):
            "This settings backup uses format version \(version), which is newer than this app supports."
        case .unreadableFile:
            "The settings file could not be read."
        case .unsafeDestination:
            "Refused to write settings because the destination is a symbolic link or not a regular file."
        }
    }
}

/// Canonical registry separating portable preferences from machine-local bookmarks, paths, and transient state.
public enum SettingsBackupRegistry: Sendable {
    /// Preference keys that safely transfer between machines and into declarative config files.
    public static let portableKeys: Set<String> = [
        SettingsStore.Keys.autoStartQueue,
        SettingsStore.Keys.speed,
        "app.appearance",
        LiquidGlassPreference.defaultsKey,
        StudioDensity.defaultsKey,
        "sidebar.showSubTools",
        "tools.disabledIDs",
        "toolUsage.pinnedToolIDs",
        "quickLauncher.hotkeyPreset",
        "quickLauncher.customShortcut",
        "recipes.customList",
        "home.launchpadExpanded",
        "downscale.preset",
        "downscale.defaultResolution",
        "downscale.defaultBitRateMbps",
        "downscale.defaultKeepOriginalBitRate",
        "downscale.defaultFrameRate",
        "downscale.defaultCodec",
        "image.defaultResolution",
        "image.defaultFormat",
        "image.defaultQualityPercent",
        "image.defaultLossless",
        "image.defaultLivePhotoMode",
        "compress.preset",
        "output.keepOriginals",
        "output.defaultSaveTo",
        "menuBar.showInMenuBar",
        "clipboardGuard.autoOptimize",
        "clipboardGuard.stripMetadata",
        "clipboardGuard.mode",
    ]

    /// Keys tied to one machine (bookmarks, local paths, active run flags, local signatures, highlight markers).
    public static let machineLocalKeys: Set<String> = [
        SettingsStore.Keys.runActive,
        "output.defaultSaveFolder",
        "output.originalsFolder",
        "recentOutputs.entries",
        "autopilot.watchedFolderRules",
        "autopilot.processedFilePaths",
        "pdf.localSignature.strokes",
        "pdf.localSignature.typed",
        "app.lastSeenHighlightsVersion",
    ]
}

/// Exports, restores, resets, and overlays portable preferences and XDG declarative config files.
public enum SettingsBackupService: Sendable {
    private struct FormatVersionHeader: Decodable {
        let formatVersion: Int
    }

    /// Exports portable preferences from `defaults` into a versioned backup document.
    public static func exportBackup(
        from defaults: UserDefaults = .standard,
        appVersion: String,
        portableKeys: Set<String> = SettingsBackupRegistry.portableKeys,
        now: Date = .now
    ) -> SettingsBackupDocument {
        var preferences: [String: SettingsBackupValue] = [:]
        let allowed = portableKeys.subtracting(SettingsBackupRegistry.machineLocalKeys)
        for key in allowed {
            guard let raw = defaults.object(forKey: key),
                let value = SettingsBackupValue(defaultsObject: raw)
            else { continue }
            preferences[key] = value
        }
        return SettingsBackupDocument(
            formatVersion: SettingsBackupDocument.currentFormatVersion,
            appVersion: appVersion,
            exportedAt: now,
            preferences: preferences
        )
    }

    /// Encodes a backup document as deterministic, pretty-printed JSON with sorted keys and ISO-8601 dates.
    public static func encodeJSON(_ document: SettingsBackupDocument) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(document)
    }

    /// Decodes a backup document, rejecting unsupported format versions and stripping disallowed or machine-local keys.
    public static func decodeJSON(
        _ data: Data,
        allowedKeys: Set<String> = SettingsBackupRegistry.portableKeys
    ) throws -> SettingsBackupDocument {
        let header: FormatVersionHeader
        do {
            header = try JSONDecoder().decode(FormatVersionHeader.self, from: data)
        } catch {
            throw SettingsBackupError.invalidFormat
        }
        guard header.formatVersion >= 1,
            header.formatVersion <= SettingsBackupDocument.currentFormatVersion
        else {
            throw SettingsBackupError.unsupportedFormatVersion(header.formatVersion)
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded: SettingsBackupDocument
        do {
            decoded = try decoder.decode(SettingsBackupDocument.self, from: data)
        } catch {
            throw SettingsBackupError.invalidFormat
        }

        let permitted = allowedKeys.subtracting(SettingsBackupRegistry.machineLocalKeys)
        let filtered = decoded.preferences.filter { permitted.contains($0.key) }
        return SettingsBackupDocument(
            formatVersion: decoded.formatVersion,
            appVersion: decoded.appVersion,
            exportedAt: decoded.exportedAt,
            preferences: filtered
        )
    }

    /// Applies portable preferences from `document` to `defaults`, optionally removing missing portable keys.
    public static func apply(
        _ document: SettingsBackupDocument,
        replacingMissing: Bool = true,
        to defaults: UserDefaults = .standard,
        allowedKeys: Set<String> = SettingsBackupRegistry.portableKeys
    ) {
        let permitted = allowedKeys.subtracting(SettingsBackupRegistry.machineLocalKeys)
        if replacingMissing {
            for key in permitted where document.preferences[key] == nil {
                defaults.removeObject(forKey: key)
            }
        }
        for (key, value) in document.preferences where permitted.contains(key) {
            write(value, forKey: key, to: defaults)
        }
    }

    /// Removes all portable preferences from `defaults` so the app returns to its built-in defaults.
    public static func resetPortablePreferences(
        in defaults: UserDefaults = .standard,
        portableKeys: Set<String> = SettingsBackupRegistry.portableKeys
    ) {
        let removable = portableKeys.subtracting(SettingsBackupRegistry.machineLocalKeys)
        for key in removable {
            defaults.removeObject(forKey: key)
        }
    }

    /// Returns the default XDG config path (`$XDG_CONFIG_HOME/<folderName>/settings.json` or `~/.config/…`).
    public static func defaultDeclarativeConfigURL(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        home: URL = .homeDirectory,
        folderName: String = "studio-config"
    ) -> URL {
        let baseDirectory: URL
        if let xdg = environment["XDG_CONFIG_HOME"], !xdg.isEmpty, xdg.hasPrefix("/") {
            baseDirectory = URL(filePath: xdg, directoryHint: .isDirectory)
        } else {
            baseDirectory = home.appending(path: ".config", directoryHint: .isDirectory)
        }
        return baseDirectory
            .appending(path: folderName, directoryHint: .isDirectory)
            .appending(path: "settings.json", directoryHint: .notDirectory)
    }

    /// Atomically writes a declarative config snapshot with owner-only permissions (`0o600` in a `0o700` directory).
    /// Refuses to overwrite a symbolic link or non-regular file so read-only managed links stay untouched.
    public static func writeDeclarativeConfig(
        from defaults: UserDefaults = .standard,
        appVersion: String,
        to url: URL,
        fileManager: FileManager = .default
    ) throws {
        let targetPath = url.path(percentEncoded: false)
        if let values = try? url.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey]) {
            if values.isSymbolicLink == true || values.isRegularFile != true {
                throw SettingsBackupError.unsafeDestination
            }
        }
        if let attrs = try? fileManager.attributesOfItem(atPath: targetPath) {
            let fileType = attrs[.type] as? FileAttributeType
            if fileType != .typeRegular {
                throw SettingsBackupError.unsafeDestination
            }
        }

        let directory = url.deletingLastPathComponent()
        let directoryPath = directory.path(percentEncoded: false)
        var isDirectory: ObjCBool = false
        if fileManager.fileExists(atPath: directoryPath, isDirectory: &isDirectory) {
            guard isDirectory.boolValue else {
                throw SettingsBackupError.unsafeDestination
            }
            try? fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directoryPath)
        } else {
            try fileManager.createDirectory(
                at: directory,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            try? fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directoryPath)
        }

        let document = exportBackup(from: defaults, appVersion: appVersion)
        let data = try encodeJSON(document)

        let tempURL = directory.appending(
            path: ".\(url.lastPathComponent).tmp-\(UUID().uuidString)",
            directoryHint: .notDirectory
        )
        let tempPath = tempURL.path(percentEncoded: false)
        guard fileManager.createFile(atPath: tempPath, contents: data, attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        var committed = false
        defer {
            if !committed {
                try? fileManager.removeItem(at: tempURL)
            }
        }
        try fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: tempPath)
        if fileManager.fileExists(atPath: targetPath) {
            _ = try fileManager.replaceItemAt(url, withItemAt: tempURL)
        } else {
            try fileManager.moveItem(at: tempURL, to: url)
        }
        committed = true
        try fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: targetPath)
    }

    /// Reads a declarative config file (resolving symlinks read-only) and overlays its portable keys onto `defaults`.
    @discardableResult
    public static func applyDeclarativeConfigIfPresent(
        at url: URL,
        to defaults: UserDefaults = .standard,
        fileManager: FileManager = .default
    ) -> Int {
        let resolvedURL = url.resolvingSymlinksInPath()
        let resolvedPath = resolvedURL.path(percentEncoded: false)
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: resolvedPath, isDirectory: &isDirectory),
            !isDirectory.boolValue
        else { return 0 }

        guard let data = try? Data(contentsOf: resolvedURL),
            let document = try? decodeJSON(data)
        else { return 0 }

        apply(document, replacingMissing: false, to: defaults)
        return document.preferences.count
    }

    private static func write(_ value: SettingsBackupValue, forKey key: String, to defaults: UserDefaults) {
        switch value {
        case .bool(let flag): defaults.set(flag, forKey: key)
        case .int(let integer): defaults.set(integer, forKey: key)
        case .double(let number): defaults.set(number, forKey: key)
        case .string(let text): defaults.set(text, forKey: key)
        case .stringArray(let list): defaults.set(list, forKey: key)
        case .data(let bytes): defaults.set(bytes, forKey: key)
        }
    }
}
