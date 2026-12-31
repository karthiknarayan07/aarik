import Foundation

public enum DevTextUtilityError: LocalizedError, Equatable, Sendable {
    case emptyInput
    case invalidJSON(String)
    case invalidBase64
    case invalidUTF8
    case invalidURLPercentEncoding
    case malformedJWT(String)
    case invalidTimestamp(String)

    public var errorDescription: String? {
        switch self {
        case .emptyInput:
            "Enter text to transform."
        case .invalidJSON(let reason):
            "Invalid JSON: \(reason)"
        case .invalidBase64:
            "Input is not valid Base64."
        case .invalidUTF8:
            "Decoded bytes are not valid UTF-8 text."
        case .invalidURLPercentEncoding:
            "Input contains invalid URL percent-encoding."
        case .malformedJWT(let reason):
            "Malformed JWT: \(reason)"
        case .invalidTimestamp(let reason):
            "Invalid timestamp: \(reason)"
        }
    }
}

/// Pure offline developer text, encoding, JWT inspection, timestamp, and UUID utilities.
public enum DevTextUtilities: Sendable {
    public static let jwtOfflineDisclaimer = "Decoded locally without signature verification"

    private static let rfc3986Unreserved = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"
    )

    /// Formats JSON either pretty-printed with sorted keys or compactly minified.
    public static func formatJSON(_ input: String, pretty: Bool) throws -> String {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw DevTextUtilityError.emptyInput }

        let inputData = Data(trimmed.utf8)
        let parsed: Any
        do {
            parsed = try JSONSerialization.jsonObject(with: inputData, options: [.fragmentsAllowed])
        } catch {
            let nsError = error as NSError
            let reason = (nsError.userInfo[NSDebugDescriptionErrorKey] as? String) ?? error.localizedDescription
            throw DevTextUtilityError.invalidJSON(reason)
        }

        var options: JSONSerialization.WritingOptions = [.sortedKeys, .withoutEscapingSlashes, .fragmentsAllowed]
        if pretty {
            options.insert(.prettyPrinted)
        }
        let outputData: Data
        do {
            outputData = try JSONSerialization.data(withJSONObject: parsed, options: options)
        } catch {
            throw DevTextUtilityError.invalidJSON(error.localizedDescription)
        }
        guard let output = String(data: outputData, encoding: .utf8) else {
            throw DevTextUtilityError.invalidUTF8
        }
        return output
    }

    /// Encodes a UTF-8 string into standard or URL-safe (unpadded) Base64.
    public static func encodeBase64(_ input: String, urlSafe: Bool = false) -> String {
        let encoded = Data(input.utf8).base64EncodedString()
        guard urlSafe else { return encoded }
        return encoded
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// Decodes standard or URL-safe Base64 (with or without `=` padding) into UTF-8 text.
    public static func decodeBase64(_ input: String) throws -> String {
        let data = try decodeBase64Data(input)
        guard let output = String(data: data, encoding: .utf8) else {
            throw DevTextUtilityError.invalidUTF8
        }
        return output
    }

    /// Percent-encodes text using the RFC 3986 unreserved character set.
    public static func encodeURL(_ input: String) -> String {
        input.addingPercentEncoding(withAllowedCharacters: Self.rfc3986Unreserved) ?? input
    }

    /// Decodes percent-encoded URL text, throwing when percent escapes or UTF-8 bytes are invalid.
    public static func decodeURL(_ input: String) throws -> String {
        guard !input.isEmpty else { throw DevTextUtilityError.emptyInput }
        guard let decoded = input.removingPercentEncoding else {
            throw DevTextUtilityError.invalidURLPercentEncoding
        }
        return decoded
    }

    /// Decodes a JWT header and payload locally without verifying any cryptographic signature.
    public static func decodeJWTPayload(_ token: String) throws -> (headerJSON: String, payloadJSON: String) {
        var cleaned = token.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.lowercased().hasPrefix("bearer ") {
            cleaned = String(cleaned.dropFirst(7)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !cleaned.isEmpty else { throw DevTextUtilityError.emptyInput }

        let segments = cleaned.split(separator: ".", omittingEmptySubsequences: false)
        guard segments.count == 3, !segments[0].isEmpty, !segments[1].isEmpty else {
            throw DevTextUtilityError.malformedJWT(
                "Expected 3 dot-separated segments (header.payload.signature)."
            )
        }

        let headerJSON = try decodeJWTSegment(segments[0], label: "Header")
        let payloadJSON = try decodeJWTSegment(segments[1], label: "Payload")
        return (headerJSON: headerJSON, payloadJSON: payloadJSON)
    }

    /// Formats a Unix timestamp (seconds since 1970) as UTC ISO-8601 and a localized date-time string.
    public static func formatTimestamp(_ unixSeconds: Double) -> (iso8601UTC: String, localFormatted: String) {
        let safeSeconds = unixSeconds.isFinite ? unixSeconds : 0
        let date = Date(timeIntervalSince1970: safeSeconds)

        let isoFormatter = ISO8601DateFormatter()
        isoFormatter.timeZone = TimeZone(secondsFromGMT: 0)
        let hasFraction = abs(safeSeconds.truncatingRemainder(dividingBy: 1)) > 1e-9
        isoFormatter.formatOptions =
            hasFraction
            ? [.withInternetDateTime, .withFractionalSeconds]
            : [.withInternetDateTime]

        let localFormatter = DateFormatter()
        localFormatter.dateStyle = .medium
        localFormatter.timeStyle = .long
        localFormatter.timeZone = .current

        return (iso8601UTC: isoFormatter.string(from: date), localFormatted: localFormatter.string(from: date))
    }

    /// Parses an ISO-8601 timestamp string into Unix epoch seconds.
    public static func parseISO8601(_ text: String) throws -> Int64 {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw DevTextUtilityError.emptyInput }

        let candidates: [ISO8601DateFormatter.Options] = [
            [.withInternetDateTime, .withFractionalSeconds],
            [.withInternetDateTime],
            [.withFullDate, .withDashSeparatorInDate],
        ]
        for options in candidates {
            let formatter = ISO8601DateFormatter()
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
            formatter.formatOptions = options
            if let date = formatter.date(from: trimmed) {
                return Int64(date.timeIntervalSince1970)
            }
        }
        throw DevTextUtilityError.invalidTimestamp("Expected an ISO-8601 date such as 2026-01-15T12:00:00Z.")
    }

    /// Generates an RFC 4122 random UUID string.
    public static func generateUUID(lowercase: Bool = false) -> String {
        let raw = UUID().uuidString
        return lowercase ? raw.lowercased() : raw
    }

    private static func decodeBase64Data(_ input: String) throws -> Data {
        let compact = input.components(separatedBy: .whitespacesAndNewlines).joined()
        guard !compact.isEmpty else { throw DevTextUtilityError.emptyInput }

        var normalized = compact
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = normalized.utf8.count % 4
        if remainder == 1 {
            throw DevTextUtilityError.invalidBase64
        }
        if remainder > 0 {
            normalized += String(repeating: "=", count: 4 - remainder)
        }
        guard let data = Data(base64Encoded: normalized) else {
            throw DevTextUtilityError.invalidBase64
        }
        return data
    }

    private static func decodeJWTSegment(_ segment: Substring, label: String) throws -> String {
        let data: Data
        do {
            data = try decodeBase64Data(String(segment))
        } catch {
            throw DevTextUtilityError.malformedJWT("\(label) is not valid Base64URL.")
        }

        let parsed: Any
        do {
            parsed = try JSONSerialization.jsonObject(with: data, options: [])
        } catch {
            throw DevTextUtilityError.malformedJWT("\(label) is not valid JSON.")
        }
        guard parsed is [String: Any] else {
            throw DevTextUtilityError.malformedJWT("\(label) must be a JSON object.")
        }

        let outputData: Data
        do {
            outputData = try JSONSerialization.data(
                withJSONObject: parsed,
                options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            )
        } catch {
            throw DevTextUtilityError.malformedJWT("\(label) could not be formatted as JSON.")
        }
        guard let output = String(data: outputData, encoding: .utf8) else {
            throw DevTextUtilityError.invalidUTF8
        }
        return output
    }
}
