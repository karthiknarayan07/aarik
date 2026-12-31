import Foundation
import Testing

@testable import FileLabTool

@Suite struct DevTextUtilitiesTests {
    @Test func jsonPrettyPrintSortsKeysAndMinifiesCompactly() throws {
        let raw = #"{"z":[true,null],"b":"https://example.com","a":1}"#

        let pretty = try DevTextUtilities.formatJSON(raw, pretty: true)
        #expect(pretty.contains("\n"))
        #expect(pretty.contains("https://example.com"))
        let rangeA = try #require(pretty.range(of: "\"a\""))
        let rangeB = try #require(pretty.range(of: "\"b\""))
        let rangeZ = try #require(pretty.range(of: "\"z\""))
        #expect(rangeA.lowerBound < rangeB.lowerBound)
        #expect(rangeB.lowerBound < rangeZ.lowerBound)

        let minified = try DevTextUtilities.formatJSON(pretty, pretty: false)
        #expect(minified == #"{"a":1,"b":"https://example.com","z":[true,null]}"#)
    }

    @Test func jsonRejectsInvalidAndEmptyInputWithReason() {
        #expect(throws: DevTextUtilityError.emptyInput) {
            try DevTextUtilities.formatJSON("   \n  ", pretty: true)
        }
        do {
            _ = try DevTextUtilities.formatJSON(#"{"broken": [1, 2,}"#, pretty: true)
            Issue.record("Expected invalid JSON to throw")
        } catch let error as DevTextUtilityError {
            if case .invalidJSON(let reason) = error {
                #expect(!reason.isEmpty)
            } else {
                Issue.record("Expected invalidJSON error, got \(error)")
            }
        } catch {
            Issue.record("Unexpected error type: \(error)")
        }
    }

    @Test func base64StandardURLSafeAndUnpaddedRoundTrip() throws {
        let sample = "a?b>c~>??>"

        let standard = DevTextUtilities.encodeBase64(sample)
        #expect(standard == "YT9iPmN+Pj8/Pg==")
        #expect(try DevTextUtilities.decodeBase64(standard) == sample)

        let urlSafe = DevTextUtilities.encodeBase64(sample, urlSafe: true)
        #expect(urlSafe == "YT9iPmN-Pj8_Pg")
        #expect(!urlSafe.contains("+"))
        #expect(!urlSafe.contains("/"))
        #expect(!urlSafe.contains("="))
        #expect(try DevTextUtilities.decodeBase64(urlSafe) == sample)

        let unpaddedStandard = standard.replacingOccurrences(of: "=", with: "")
        #expect(try DevTextUtilities.decodeBase64(unpaddedStandard) == sample)
        #expect(try DevTextUtilities.decodeBase64("  YT9i\nPmN+Pj8/Pg  ") == sample)
    }

    @Test func base64RejectsInvalidAndNonUTF8Input() {
        #expect(throws: DevTextUtilityError.emptyInput) {
            try DevTextUtilities.decodeBase64("   ")
        }
        #expect(throws: DevTextUtilityError.invalidBase64) {
            try DevTextUtilities.decodeBase64("!!!not-base64!!!")
        }
        #expect(throws: DevTextUtilityError.invalidBase64) {
            try DevTextUtilities.decodeBase64("abcde")
        }
        #expect(throws: DevTextUtilityError.invalidUTF8) {
            try DevTextUtilities.decodeBase64("//4=")
        }
    }

    @Test func urlEncodeAndDecodeRoundTripAndRejectMalformedEscapes() throws {
        let original = "hello world & a=1+2/3?x=✓"
        let encoded = DevTextUtilities.encodeURL(original)
        #expect(encoded == "hello%20world%20%26%20a%3D1%2B2%2F3%3Fx%3D%E2%9C%93")
        #expect(try DevTextUtilities.decodeURL(encoded) == original)

        #expect(throws: DevTextUtilityError.emptyInput) {
            try DevTextUtilities.decodeURL("")
        }
        #expect(throws: DevTextUtilityError.invalidURLPercentEncoding) {
            try DevTextUtilities.decodeURL("bad%ZZescape")
        }
        #expect(throws: DevTextUtilityError.invalidURLPercentEncoding) {
            try DevTextUtilities.decodeURL("truncated%2")
        }
    }

    @Test func jwtDecodesHeaderAndPayloadLocally() throws {
        let token =
            "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9."
            + "eyJzdWIiOiIxMjM0NTY3ODkwIiwibmFtZSI6IkFkYSBMb3ZlbGFjZSIsImlhdCI6MTcwMDAwMDAwMH0."
            + "signature-ignored"

        let decoded = try DevTextUtilities.decodeJWTPayload(token)
        #expect(decoded.headerJSON.contains("\"alg\""))
        #expect(decoded.headerJSON.contains("HS256"))
        #expect(decoded.headerJSON.contains("JWT"))
        #expect(decoded.payloadJSON.contains("Ada Lovelace"))
        #expect(decoded.payloadJSON.contains("1700000000"))

        let withBearer = try DevTextUtilities.decodeJWTPayload("Bearer \(token)")
        #expect(withBearer.headerJSON == decoded.headerJSON)
        #expect(withBearer.payloadJSON == decoded.payloadJSON)
        #expect(DevTextUtilities.jwtOfflineDisclaimer == "Decoded locally without signature verification")
    }

    @Test func jwtRejectsMalformedTokens() {
        #expect(throws: DevTextUtilityError.emptyInput) {
            try DevTextUtilities.decodeJWTPayload("   ")
        }
        for bad in ["only-one-part", "two.parts", "a.b.c.d", "!!!.!!!.sig", "MTIz.MTIz.sig"] {
            do {
                _ = try DevTextUtilities.decodeJWTPayload(bad)
                Issue.record("Expected malformed JWT error for \(bad)")
            } catch let error as DevTextUtilityError {
                if case .malformedJWT = error {
                    // Expected
                } else {
                    Issue.record("Expected malformedJWT for \(bad), got \(error)")
                }
            } catch {
                Issue.record("Unexpected error for \(bad): \(error)")
            }
        }
    }

    @Test func timestampFormatsAndParsesISO8601RoundTrip() throws {
        let epoch = DevTextUtilities.formatTimestamp(0)
        #expect(epoch.iso8601UTC == "1970-01-01T00:00:00Z")
        #expect(!epoch.localFormatted.isEmpty)
        #expect(try DevTextUtilities.parseISO8601(epoch.iso8601UTC) == 0)

        let sample: Double = 1_700_000_000
        let formatted = DevTextUtilities.formatTimestamp(sample)
        #expect(formatted.iso8601UTC == "2023-11-14T22:13:20Z")
        #expect(!formatted.localFormatted.isEmpty)
        #expect(try DevTextUtilities.parseISO8601(formatted.iso8601UTC) == 1_700_000_000)

        #expect(try DevTextUtilities.parseISO8601("2023-11-15T03:43:20+05:30") == 1_700_000_000)
        #expect(try DevTextUtilities.parseISO8601("2023-11-14T22:13:20.500Z") == 1_700_000_000)
        #expect(try DevTextUtilities.parseISO8601("2026-01-15") == 1_768_435_200)

        let fractional = DevTextUtilities.formatTimestamp(1_700_000_000.5)
        #expect(fractional.iso8601UTC == "2023-11-14T22:13:20.500Z")

        #expect(throws: DevTextUtilityError.emptyInput) {
            try DevTextUtilities.parseISO8601("")
        }
        do {
            _ = try DevTextUtilities.parseISO8601("not-a-timestamp")
            Issue.record("Expected invalidTimestamp error")
        } catch let error as DevTextUtilityError {
            if case .invalidTimestamp = error {
                // Expected
            } else {
                Issue.record("Expected invalidTimestamp, got \(error)")
            }
        }
    }

    @Test func generateUUIDSupportsUppercaseAndLowercaseAndUniqueness() {
        let upper = DevTextUtilities.generateUUID()
        let lower = DevTextUtilities.generateUUID(lowercase: true)

        #expect(UUID(uuidString: upper) != nil)
        #expect(UUID(uuidString: lower) != nil)
        #expect(upper == upper.uppercased())
        #expect(lower == lower.lowercased())
        #expect(upper.lowercased() != lower)
    }

    @MainActor
    @Test func devUtilsModelTransformsAndResetsState() async {
        let model = DevUtilsModel()
        model.paste(#"{"b":2,"a":1}"#)
        await model.waitForCurrentTask()
        #expect(model.error == nil)
        #expect(model.outputText.contains("\"a\""))

        model.selectMode(.uuid)
        #expect(UUID(uuidString: model.outputText) != nil)

        model.selectMode(.timestamp)
        model.timestampNow()
        #expect(!model.timestampUTC.isEmpty)
        #expect(!model.timestampUnix.isEmpty)

        model.clear()
        #expect(model.inputText.isEmpty)
        #expect(!model.hasOutput)
    }
}
