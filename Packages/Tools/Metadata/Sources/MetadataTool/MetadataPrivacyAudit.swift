import AppCore
import Foundation

/// Plain-English privacy exposure severity computed offline from a file's `MetadataInventory`.
public enum PrivacyRiskLevel: String, Codable, Equatable, Comparable, Sendable {
    case clean
    case low
    case medium
    case high

    private var rank: Int {
        switch self {
        case .clean: 0
        case .low: 1
        case .medium: 2
        case .high: 3
        }
    }

    public static func < (lhs: PrivacyRiskLevel, rhs: PrivacyRiskLevel) -> Bool {
        lhs.rank < rhs.rank
    }

    public var title: String {
        switch self {
        case .clean: "Clean"
        case .low: "Low Risk"
        case .medium: "Medium Risk"
        case .high: "High Risk"
        }
    }

    public var summary: String {
        switch self {
        case .clean:
            "Safe to share. No private location, device, or author tags detected."
        case .low:
            "Capture timestamps embedded. Strip dates if you need extra anonymity."
        case .medium:
            "Device or author details embedded. Clean before sharing publicly."
        case .high:
            "Exact GPS coordinates or hardware serial embedded. Clean before sharing."
        }
    }

    public var systemImage: String {
        switch self {
        case .clean: "checkmark.shield.fill"
        case .low: "info.circle.fill"
        case .medium: "exclamationmark.shield.fill"
        case .high: "exclamationmark.triangle.fill"
        }
    }
}

/// One structured privacy risk finding discovered while auditing metadata tags.
public struct PrivacyRiskFinding: Identifiable, Equatable, Hashable, Sendable {
    public let id: String
    public let category: String
    public let detail: String
    public let severity: PrivacyRiskLevel

    public init(id: String, category: String, detail: String, severity: PrivacyRiskLevel) {
        self.id = id
        self.category = category
        self.detail = detail
        self.severity = severity
    }
}

/// Offline privacy risk audit summary produced from one or more `MetadataInventory` snapshots.
public struct PrivacyAuditReport: Equatable, Sendable {
    public let riskLevel: PrivacyRiskLevel
    public let findings: [PrivacyRiskFinding]
    public let gpsSummary: String?
    public let deviceSummary: String?
    public let authorSummary: String?

    public init(
        riskLevel: PrivacyRiskLevel,
        findings: [PrivacyRiskFinding],
        gpsSummary: String? = nil,
        deviceSummary: String? = nil,
        authorSummary: String? = nil
    ) {
        self.riskLevel = riskLevel
        self.findings = findings
        self.gpsSummary = gpsSummary
        self.deviceSummary = deviceSummary
        self.authorSummary = authorSummary
    }

    /// Compact pill headline such as `"High Risk · GPS + Camera Serial"` or `"Clean · Safe to Share"`.
    public var badgeSummary: String {
        guard riskLevel != .clean, !findings.isEmpty else {
            return "Clean · Safe to Share"
        }
        let topCategories = findings.prefix(2).map(\.category).joined(separator: " + ")
        return "\(riskLevel.title) · \(topCategories)"
    }

    /// Combines multiple per-file audit reports into a single worst-case batch summary.
    public static func aggregate(_ reports: [PrivacyAuditReport]) -> PrivacyAuditReport {
        guard !reports.isEmpty else {
            return PrivacyAuditReport(riskLevel: .clean, findings: [])
        }
        if reports.count == 1, let single = reports.first {
            return single
        }

        var highestRisk: PrivacyRiskLevel = .clean
        var findingsByID: [String: PrivacyRiskFinding] = [:]
        var orderedIDs: [String] = []
        var gpsSummary: String?
        var deviceSummary: String?
        var authorSummary: String?

        for report in reports {
            if report.riskLevel > highestRisk {
                highestRisk = report.riskLevel
            }
            if gpsSummary == nil { gpsSummary = report.gpsSummary }
            if deviceSummary == nil { deviceSummary = report.deviceSummary }
            if authorSummary == nil { authorSummary = report.authorSummary }

            for finding in report.findings {
                if let existing = findingsByID[finding.id] {
                    if finding.severity > existing.severity {
                        findingsByID[finding.id] = finding
                    }
                } else {
                    findingsByID[finding.id] = finding
                    orderedIDs.append(finding.id)
                }
            }
        }

        let mergedFindings = orderedIDs
            .compactMap { findingsByID[$0] }
            .sorted { lhs, rhs in
                if lhs.severity != rhs.severity {
                    return lhs.severity > rhs.severity
                }
                return lhs.id < rhs.id
            }

        return PrivacyAuditReport(
            riskLevel: highestRisk,
            findings: mergedFindings,
            gpsSummary: gpsSummary,
            deviceSummary: deviceSummary,
            authorSummary: authorSummary
        )
    }
}

/// One-click privacy scrubbing presets mapping cleanly to `MetadataScrubOptions`.
public enum MetadataPrivacyProfile: String, CaseIterable, Identifiable, Codable, Sendable {
    case shareSafe
    case maximumAnonymity
    case keepCameraEXIF

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .shareSafe: "Share-Safe"
        case .maximumAnonymity: "Maximum Anonymity"
        case .keepCameraEXIF: "Keep Camera EXIF"
        }
    }

    public var subtitle: String {
        switch self {
        case .shareSafe: "Remove GPS, device & author; keep capture date"
        case .maximumAnonymity: "Strip every identifying tag including dates"
        case .keepCameraEXIF: "Remove GPS & author; keep lens & camera specs"
        }
    }

    public var systemImage: String {
        switch self {
        case .shareSafe: "checkmark.shield"
        case .maximumAnonymity: "lock.shield.fill"
        case .keepCameraEXIF: "camera.aperture"
        }
    }

    public var scrubOptions: MetadataScrubOptions {
        switch self {
        case .shareSafe:
            MetadataScrubOptions(
                stripLocation: true,
                stripCameraAndDevice: true,
                stripAuthorAndDocument: true,
                stripDates: false
            )
        case .maximumAnonymity:
            MetadataScrubOptions(
                stripLocation: true,
                stripCameraAndDevice: true,
                stripAuthorAndDocument: true,
                stripDates: true
            )
        case .keepCameraEXIF:
            MetadataScrubOptions(
                stripLocation: true,
                stripCameraAndDevice: false,
                stripAuthorAndDocument: true,
                stripDates: false
            )
        }
    }

    /// Returns the matching preset for `options`, or `nil` when toggles were customized manually.
    public static func matching(_ options: MetadataScrubOptions) -> MetadataPrivacyProfile? {
        allCases.first { $0.scrubOptions == options }
    }
}

/// Offline privacy risk auditor and JSON/CSV metadata exporter.
public enum MetadataPrivacyAuditor {
    /// Audits an inspected `MetadataInventory` locally and returns structured privacy findings.
    public static func audit(_ inventory: MetadataInventory) -> PrivacyAuditReport {
        var gpsItems: [MetadataItem] = []
        var serialValues: [String] = []
        var deviceValues: [String] = []
        var authorValues: [String] = []
        var dateValues: [String] = []

        for item in inventory.items {
            if isFileSystemItem(item) { continue }
            let trimmedValue = item.value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedValue.isEmpty else { continue }

            let lowerKey = item.key.lowercased()
            let lowerName = item.displayName.lowercased()

            if isLocationItem(item, lowerKey: lowerKey, lowerName: lowerName) {
                gpsItems.append(item)
            } else if isSerialItem(lowerKey: lowerKey, lowerName: lowerName) {
                appendUnique(trimmedValue, to: &serialValues)
            } else if isAuthorItem(lowerKey: lowerKey, lowerName: lowerName) {
                appendUnique(trimmedValue, to: &authorValues)
            } else if isDeviceItem(lowerKey: lowerKey, lowerName: lowerName) {
                appendUnique(trimmedValue, to: &deviceValues)
            } else if isDateItem(item, lowerKey: lowerKey, lowerName: lowerName) {
                appendUnique(trimmedValue, to: &dateValues)
            }
        }

        var findings: [PrivacyRiskFinding] = []
        var gpsSummary: String?
        if !gpsItems.isEmpty {
            if let coords = extractCoordinates(from: gpsItems) {
                let rounded = formatRoundedCoordinates(latitude: coords.latitude, longitude: coords.longitude)
                gpsSummary = "Exact GPS coordinates embedded (rounded: \(rounded))"
            } else {
                gpsSummary = "Location metadata embedded"
            }
            if let summary = gpsSummary {
                findings.append(
                    PrivacyRiskFinding(id: "gps", category: "GPS", detail: summary, severity: .high))
            }
        }

        if !serialValues.isEmpty {
            let detail = "Hardware serial embedded: \(serialValues.joined(separator: ", "))"
            findings.append(
                PrivacyRiskFinding(id: "serial", category: "Camera Serial", detail: detail, severity: .high))
        }

        var deviceParts = deviceValues
        if !serialValues.isEmpty {
            deviceParts.append("Serial \(serialValues.joined(separator: ", "))")
        }
        let deviceSummary: String? = deviceParts.isEmpty ? nil : deviceParts.joined(separator: " · ")

        if !deviceValues.isEmpty {
            let detail = "Device & camera tags embedded: \(deviceValues.joined(separator: ", "))"
            findings.append(
                PrivacyRiskFinding(id: "device", category: "Device & Camera", detail: detail, severity: .medium))
        }

        let authorSummary: String? = authorValues.isEmpty ? nil : authorValues.joined(separator: " · ")
        if !authorValues.isEmpty {
            let detail = "Author or owner tags embedded: \(authorValues.joined(separator: ", "))"
            findings.append(
                PrivacyRiskFinding(id: "author", category: "Author & Owner", detail: detail, severity: .medium))
        }

        if !dateValues.isEmpty {
            let detail =
                dateValues.count == 1
                ? "Embedded capture timestamp: \(dateValues[0])"
                : "\(dateValues.count) embedded capture timestamps"
            findings.append(
                PrivacyRiskFinding(id: "dates", category: "Capture Date", detail: detail, severity: .low))
        }

        let riskLevel = findings.map(\.severity).max() ?? .clean
        return PrivacyAuditReport(
            riskLevel: riskLevel,
            findings: findings,
            gpsSummary: gpsSummary,
            deviceSummary: deviceSummary,
            authorSummary: authorSummary
        )
    }

    /// Exports all inspected metadata groups and entries as pretty-printed, key-sorted JSON.
    public static func exportJSON(_ inventory: MetadataInventory) throws -> String {
        struct ExportEntry: Codable {
            let displayName: String
            let key: String
            let value: String
        }

        var grouped: [String: [ExportEntry]] = [:]
        for item in inventory.items {
            let group = groupName(for: item.category)
            grouped[group, default: []].append(
                ExportEntry(displayName: item.displayName, key: item.key, value: item.value))
        }
        for key in grouped.keys {
            grouped[key]?.sort { lhs, rhs in
                if lhs.key != rhs.key { return lhs.key < rhs.key }
                return lhs.value < rhs.value
            }
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(grouped)
        return String(decoding: data, as: UTF8.self)
    }

    /// Exports all inspected metadata rows as RFC 4180 escaped CSV (`Group,Key,Value`).
    public static func exportCSV(_ inventory: MetadataInventory) -> String {
        var lines = ["Group,Key,Value"]
        let sortedItems = inventory.items.sorted { lhs, rhs in
            let leftGroup = groupName(for: lhs.category)
            let rightGroup = groupName(for: rhs.category)
            if leftGroup != rightGroup { return leftGroup < rightGroup }
            if lhs.key != rhs.key { return lhs.key < rhs.key }
            return lhs.value < rhs.value
        }
        for item in sortedItems {
            let group = csvEscape(groupName(for: item.category))
            let key = csvEscape(item.key)
            let value = csvEscape(item.value)
            lines.append("\(group),\(key),\(value)")
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - Classification Helpers

    private static func isFileSystemItem(_ item: MetadataItem) -> Bool {
        item.category == .fileSystem || item.key.lowercased().hasPrefix("fs.")
    }

    private static func isLocationItem(_ item: MetadataItem, lowerKey: String, lowerName: String) -> Bool {
        if item.category == .location { return true }
        return containsAny(lowerKey, tokens: ["gps", "latitude", "longitude", "location"])
            || containsAny(lowerName, tokens: ["gps", "latitude", "longitude", "location"])
    }

    private static func isSerialItem(lowerKey: String, lowerName: String) -> Bool {
        lowerKey.contains("serial") || lowerName.contains("serial")
    }

    private static func isAuthorItem(lowerKey: String, lowerName: String) -> Bool {
        let tokens = ["author", "creator", "artist", "copyright", "owner", "producer"]
        return containsAny(lowerKey, tokens: tokens) || containsAny(lowerName, tokens: tokens)
    }

    private static func isDeviceItem(lowerKey: String, lowerName: String) -> Bool {
        let keyTokens = ["make", "model", "lens", "software", "hostcomputer", "makerapple", "maker.apple"]
        let nameTokens = [
            "camera make", "camera model", "lens", "software", "host computer",
            "apple maker note", "apple camera notes",
        ]
        return containsAny(lowerKey, tokens: keyTokens) || containsAny(lowerName, tokens: nameTokens)
    }

    private static func isDateItem(_ item: MetadataItem, lowerKey: String, lowerName: String) -> Bool {
        if item.category == .date { return true }
        let keyTokens = ["datetime", "creationdate", "createdate", "dateoriginal", "datedigitized"]
        let nameTokens = ["capture date", "creation date"]
        return containsAny(lowerKey, tokens: keyTokens) || containsAny(lowerName, tokens: nameTokens)
    }

    private static func containsAny(_ text: String, tokens: [String]) -> Bool {
        tokens.contains { text.contains($0) }
    }

    private static func appendUnique(_ value: String, to list: inout [String]) {
        if !list.contains(value) {
            list.append(value)
        }
    }

    // MARK: - Offline Coordinate Parsing

    private static func extractCoordinates(from items: [MetadataItem]) -> (latitude: Double, longitude: Double)? {
        for item in items {
            if let pair = parseCommaCoordinates(item.value) ?? parseISO6709Coordinates(item.value) {
                return pair
            }
        }

        var latitude: Double?
        var longitude: Double?
        var latRef: String?
        var lonRef: String?

        for item in items {
            let lowerKey = item.key.lowercased()
            let lowerName = item.displayName.lowercased()
            let value = item.value.trimmingCharacters(in: .whitespacesAndNewlines)

            if lowerKey.contains("latituderef") || lowerKey.contains("latref") {
                latRef = value.uppercased()
            } else if lowerKey.contains("longituderef") || lowerKey.contains("lonref") {
                lonRef = value.uppercased()
            } else if lowerKey.contains("latitude") || lowerName.contains("latitude") {
                latitude = parseCoordinateComponent(value)
            } else if lowerKey.contains("longitude") || lowerName.contains("longitude") {
                longitude = parseCoordinateComponent(value)
            }
        }

        guard var lat = latitude, var lon = longitude else { return nil }
        if latRef == "S", lat > 0 { lat = -lat }
        if lonRef == "W", lon > 0 { lon = -lon }
        guard isValidCoordinate(latitude: lat, longitude: lon) else { return nil }
        return (lat, lon)
    }

    private static func parseCommaCoordinates(_ raw: String) -> (latitude: Double, longitude: Double)? {
        let parts = raw.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard parts.count == 2,
            let lat = parseCoordinateComponent(parts[0]),
            let lon = parseCoordinateComponent(parts[1]),
            isValidCoordinate(latitude: lat, longitude: lon)
        else { return nil }
        return (lat, lon)
    }

    private static func parseISO6709Coordinates(_ raw: String) -> (latitude: Double, longitude: Double)? {
        let cleaned = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard cleaned.hasPrefix("+") || cleaned.hasPrefix("-") else { return nil }

        var signedNumbers: [Double] = []
        var index = cleaned.startIndex
        while index < cleaned.endIndex {
            let signChar = cleaned[index]
            guard signChar == "+" || signChar == "-" else { break }
            var end = cleaned.index(after: index)
            while end < cleaned.endIndex {
                let ch = cleaned[end]
                if ch.isNumber || ch == "." {
                    end = cleaned.index(after: end)
                } else {
                    break
                }
            }
            guard let value = Double(cleaned[index..<end]) else { return nil }
            signedNumbers.append(value)
            index = end
        }

        guard signedNumbers.count >= 2,
            isValidCoordinate(latitude: signedNumbers[0], longitude: signedNumbers[1])
        else { return nil }
        return (signedNumbers[0], signedNumbers[1])
    }

    private static func parseCoordinateComponent(_ raw: String) -> Double? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        var signMultiplier = 1.0
        if text.hasSuffix("S") || text.hasSuffix("W") {
            signMultiplier = -1.0
            text.removeLast()
        } else if text.hasSuffix("N") || text.hasSuffix("E") {
            text.removeLast()
        }
        text = text.replacingOccurrences(of: "°", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard let numeric = Double(text) else { return nil }
        if signMultiplier < 0, numeric > 0 {
            return -numeric
        }
        return numeric
    }

    private static func isValidCoordinate(latitude: Double, longitude: Double) -> Bool {
        (-90.0...90.0).contains(latitude) && (-180.0...180.0).contains(longitude)
    }

    private static func formatRoundedCoordinates(latitude: Double, longitude: Double) -> String {
        let posix = Locale(identifier: "en_US_POSIX")
        let latDir = latitude >= 0 ? "N" : "S"
        let lonDir = longitude >= 0 ? "E" : "W"
        let latText = String(format: "%.2f", locale: posix, abs(latitude))
        let lonText = String(format: "%.2f", locale: posix, abs(longitude))
        return "\(latText)° \(latDir), \(lonText)° \(lonDir)"
    }

    // MARK: - Formatting Helpers

    private static func groupName(for category: MetadataCategory) -> String {
        switch category {
        case .camera: "Camera"
        case .location: "Location"
        case .date: "Date"
        case .video: "Video"
        case .image: "Image"
        case .hdr: "HDR"
        case .audio: "Audio"
        case .timedMetadata: "Timed Metadata"
        case .track: "Track"
        case .fileSystem: "File System"
        case .other: "Other"
        }
    }

    private static func csvEscape(_ field: String) -> String {
        let needsQuotes =
            field.contains(",") || field.contains("\"") || field.contains("\n") || field.contains("\r")
        guard needsQuotes else { return field }
        let escaped = field.replacingOccurrences(of: "\"", with: "\"\"")
        return "\"\(escaped)\""
    }
}
