import AppCore
import Foundation
import Testing

@testable import MetadataTool

@Suite struct MetadataPrivacyAuditTests {
    @Test func riskLevelOrderingAndDisplayMetadata() {
        #expect(PrivacyRiskLevel.clean < .low)
        #expect(PrivacyRiskLevel.low < .medium)
        #expect(PrivacyRiskLevel.medium < .high)

        #expect(PrivacyRiskLevel.clean.systemImage == "checkmark.shield.fill")
        #expect(PrivacyRiskLevel.low.systemImage == "info.circle.fill")
        #expect(PrivacyRiskLevel.medium.systemImage == "exclamationmark.shield.fill")
        #expect(PrivacyRiskLevel.high.systemImage == "exclamationmark.triangle.fill")

        #expect(!PrivacyRiskLevel.clean.title.isEmpty)
        #expect(!PrivacyRiskLevel.high.summary.isEmpty)
    }

    @Test func auditCleanInventoryIgnoresTechnicalAndFileSystemTags() {
        let emptyReport = MetadataPrivacyAuditor.audit(MetadataInventory())
        #expect(emptyReport.riskLevel == .clean)
        #expect(emptyReport.findings.isEmpty)
        #expect(emptyReport.gpsSummary == nil)
        #expect(emptyReport.deviceSummary == nil)
        #expect(emptyReport.authorSummary == nil)
        #expect(emptyReport.badgeSummary == "Clean · Safe to Share")

        let technicalOnly = MetadataInventory(items: [
            MetadataItem(key: "img.dimensions", category: .image, displayName: "Dimensions", value: "1920x1080"),
            MetadataItem(key: "img.uti", category: .image, displayName: "File format", value: "public.jpeg"),
            MetadataItem(key: "pdf.pageCount", category: .other, displayName: "Pages", value: "3"),
            MetadataItem(key: "fs.size", category: .fileSystem, displayName: "File Size", value: "420 KB"),
            MetadataItem(
                key: "fs.creationDate", category: .fileSystem, displayName: "File creation date",
                value: "2026-08-01T12:00:00Z"),
            MetadataItem(key: "fs.created", category: .date, displayName: "Created", value: "2026-08-01T12:00:00Z"),
        ])

        let report = MetadataPrivacyAuditor.audit(technicalOnly)
        #expect(report.riskLevel == .clean)
        #expect(report.findings.isEmpty)
        #expect(report.badgeSummary == "Clean · Safe to Share")
    }

    @Test func auditDateOnlyInventoryReportsLowRisk() {
        let inventory = MetadataInventory(items: [
            MetadataItem(key: "img.dimensions", category: .image, displayName: "Dimensions", value: "4032x3024"),
            MetadataItem(
                key: "exif.DateTimeOriginal", category: .date, displayName: "Capture date",
                value: "2026:07:14 09:45:00"),
            MetadataItem(
                key: "CreateDate", category: .other, displayName: "Create Date", value: "2026-07-14T09:45:00Z"),
        ])

        let report = MetadataPrivacyAuditor.audit(inventory)
        #expect(report.riskLevel == .low)
        #expect(report.findings.count == 1)
        #expect(report.findings.first?.category == "Capture Date")
        #expect(report.findings.first?.severity == .low)
        #expect(report.gpsSummary == nil)
        #expect(report.deviceSummary == nil)
        #expect(report.authorSummary == nil)
        #expect(report.badgeSummary == "Low Risk · Capture Date")
    }

    @Test func auditCameraOnlyInventoryReportsMediumRisk() {
        let inventory = MetadataInventory(items: [
            MetadataItem(key: "tiff.Make", category: .camera, displayName: "Camera make", value: "Fujifilm"),
            MetadataItem(key: "tiff.Model", category: .camera, displayName: "Camera model", value: "X-T5"),
            MetadataItem(
                key: "img.exif.lensModel", category: .camera, displayName: "Lens model", value: "XF 23mm f/1.4"),
            MetadataItem(key: "tiff.Software", category: .camera, displayName: "Software", value: "Firmware 4.10"),
            MetadataItem(key: "HostComputer", category: .other, displayName: "Host Computer", value: "Studio Mac"),
        ])

        let report = MetadataPrivacyAuditor.audit(inventory)
        #expect(report.riskLevel == .medium)
        #expect(report.findings.count == 1)
        #expect(report.findings.first?.category == "Device & Camera")
        #expect(report.gpsSummary == nil)
        #expect(report.authorSummary == nil)
        #expect(report.deviceSummary?.contains("Fujifilm") == true)
        #expect(report.deviceSummary?.contains("X-T5") == true)
        #expect(report.deviceSummary?.contains("Studio Mac") == true)
    }

    @Test func auditGPSSerialAndAuthorInventoryReportsHighRiskWithRoundedCoordinates() {
        let inventory = MetadataInventory(items: [
            MetadataItem(
                key: "img.gps.location", category: .location, displayName: "Location", value: "37.7749,-122.4194"),
            MetadataItem(
                key: "exif.BodySerialNumber", category: .camera, displayName: "Body Serial Number", value: "SN-440219"),
            MetadataItem(key: "tiff.Make", category: .camera, displayName: "Camera make", value: "Apple"),
            MetadataItem(key: "tiff.Model", category: .camera, displayName: "Camera model", value: "iPhone 17 Pro"),
            MetadataItem(key: "tiff.Artist", category: .other, displayName: "Artist", value: "Jordan Rivera"),
            MetadataItem(key: "pdf.author", category: .other, displayName: "Author", value: "Jordan Rivera"),
            MetadataItem(key: "tiff.Copyright", category: .other, displayName: "Copyright", value: "2026 Jordan"),
        ])

        let report = MetadataPrivacyAuditor.audit(inventory)
        #expect(report.riskLevel == .high)
        #expect(report.gpsSummary == "Exact GPS coordinates embedded (rounded: 37.77° N, 122.42° W)")
        #expect(report.deviceSummary?.contains("SN-440219") == true)
        #expect(report.deviceSummary?.contains("iPhone 17 Pro") == true)
        #expect(report.authorSummary?.contains("Jordan Rivera") == true)
        #expect(report.authorSummary?.contains("2026 Jordan") == true)
        #expect(report.badgeSummary == "High Risk · GPS + Camera Serial")
        #expect(report.findings.contains { $0.category == "GPS" && $0.severity == .high })
        #expect(report.findings.contains { $0.category == "Camera Serial" && $0.severity == .high })
        #expect(report.findings.contains { $0.category == "Author & Owner" && $0.severity == .medium })
    }

    @Test func auditParsesISO6709AndSplitGPSCoordinatesOffline() {
        let quickTime = MetadataInventory(items: [
            MetadataItem(
                key: "qt.com.apple.quicktime.location.ISO6709", category: .location, displayName: "Location",
                value: "+37.7749-122.4194+015.0/"),
        ])
        let qtReport = MetadataPrivacyAuditor.audit(quickTime)
        #expect(qtReport.riskLevel == .high)
        #expect(qtReport.gpsSummary == "Exact GPS coordinates embedded (rounded: 37.77° N, 122.42° W)")

        let split = MetadataInventory(items: [
            MetadataItem(key: "GPSLatitude", category: .location, displayName: "Latitude", value: "33.8688"),
            MetadataItem(key: "GPSLatitudeRef", category: .location, displayName: "Latitude Ref", value: "S"),
            MetadataItem(key: "GPSLongitude", category: .location, displayName: "Longitude", value: "151.2093"),
            MetadataItem(key: "GPSLongitudeRef", category: .location, displayName: "Longitude Ref", value: "E"),
        ])
        let splitReport = MetadataPrivacyAuditor.audit(split)
        #expect(splitReport.riskLevel == .high)
        #expect(splitReport.gpsSummary == "Exact GPS coordinates embedded (rounded: 33.87° S, 151.21° E)")
    }

    @Test func privacyProfileMapsToExpectedScrubOptions() {
        let shareSafe = MetadataPrivacyProfile.shareSafe.scrubOptions
        #expect(shareSafe.stripLocation)
        #expect(shareSafe.stripCameraAndDevice)
        #expect(shareSafe.stripAuthorAndDocument)
        #expect(!shareSafe.stripDates)
        #expect(MetadataPrivacyProfile.matching(shareSafe) == .shareSafe)

        let maxAnon = MetadataPrivacyProfile.maximumAnonymity.scrubOptions
        #expect(maxAnon.stripLocation)
        #expect(maxAnon.stripCameraAndDevice)
        #expect(maxAnon.stripAuthorAndDocument)
        #expect(maxAnon.stripDates)
        #expect(MetadataPrivacyProfile.matching(maxAnon) == .maximumAnonymity)

        let keepEXIF = MetadataPrivacyProfile.keepCameraEXIF.scrubOptions
        #expect(keepEXIF.stripLocation)
        #expect(!keepEXIF.stripCameraAndDevice)
        #expect(keepEXIF.stripAuthorAndDocument)
        #expect(!keepEXIF.stripDates)
        #expect(MetadataPrivacyProfile.matching(keepEXIF) == .keepCameraEXIF)

        let custom = MetadataScrubOptions(
            stripLocation: false, stripCameraAndDevice: true, stripAuthorAndDocument: false, stripDates: true)
        #expect(MetadataPrivacyProfile.matching(custom) == nil)
    }

    @Test func exportJSONProducesPrettyPrintedSortedGroups() throws {
        let inventory = MetadataInventory(items: [
            MetadataItem(key: "tiff.Model", category: .camera, displayName: "Camera model", value: "Q3"),
            MetadataItem(key: "tiff.Make", category: .camera, displayName: "Camera make", value: "Leica"),
            MetadataItem(key: "img.gps.location", category: .location, displayName: "Location", value: "37.77,-122.42"),
        ])

        let json = try MetadataPrivacyAuditor.exportJSON(inventory)
        #expect(json.contains("\n"))

        let data = try #require(json.data(using: .utf8))
        let decoded = try JSONDecoder().decode([String: [[String: String]]].self, from: data)
        #expect(decoded["Camera"]?.count == 2)
        #expect(decoded["Camera"]?.first?["key"] == "tiff.Make")
        #expect(decoded["Camera"]?.last?["key"] == "tiff.Model")
        #expect(decoded["Location"]?.first?["value"] == "37.77,-122.42")

        let cameraIndex = try #require(json.range(of: "\"Camera\"")?.lowerBound)
        let locationIndex = try #require(json.range(of: "\"Location\"")?.lowerBound)
        #expect(cameraIndex < locationIndex)
    }

    @Test func exportCSVEscapesCommasQuotesAndNewlinesPerRFC4180() {
        let inventory = MetadataInventory(items: [
            MetadataItem(key: "tiff.Make", category: .camera, displayName: "Make", value: "Apple"),
            MetadataItem(
                key: "exif.UserComment", category: .other, displayName: "Comment",
                value: "Shot in \"Paris\", France"),
            MetadataItem(
                key: "iptc.Caption", category: .other, displayName: "Caption",
                value: "Line one\nLine two, with comma"),
        ])

        let csv = MetadataPrivacyAuditor.exportCSV(inventory)
        let lines = csv.components(separatedBy: "\n")
        #expect(lines.first == "Group,Key,Value")
        #expect(csv.contains("Camera,tiff.Make,Apple"))
        #expect(csv.contains("Other,exif.UserComment,\"Shot in \"\"Paris\"\", France\""))
        #expect(csv.contains("Other,iptc.Caption,\"Line one\nLine two, with comma\""))
    }

    @Test func aggregateCombinesMultipleAuditReportsIntoWorstCase() {
        let clean = MetadataPrivacyAuditor.audit(MetadataInventory())
        let medium = MetadataPrivacyAuditor.audit(
            MetadataInventory(items: [
                MetadataItem(key: "pdf.author", category: .other, displayName: "Author", value: "Sam")
            ]))
        let high = MetadataPrivacyAuditor.audit(
            MetadataInventory(items: [
                MetadataItem(
                    key: "img.gps.location", category: .location, displayName: "Location", value: "37.77,-122.42")
            ]))

        let combined = PrivacyAuditReport.aggregate([clean, medium, high])
        #expect(combined.riskLevel == .high)
        #expect(combined.gpsSummary == "Exact GPS coordinates embedded (rounded: 37.77° N, 122.42° W)")
        #expect(combined.authorSummary == "Sam")
        #expect(combined.findings.first?.category == "GPS")
        #expect(combined.findings.contains { $0.category == "Author & Owner" })
    }

    @MainActor
    @Test func workspaceProfileSelectionAndScrubHandoffUpdateModelState() async {
        let workspace = MetadataWorkspace()
        let scrubModel = workspace.model(for: .scrub)

        scrubModel.applyPrivacyProfile(.keepCameraEXIF)
        #expect(scrubModel.activePrivacyProfile == .keepCameraEXIF)
        #expect(!scrubModel.scrubOptions.stripCameraAndDevice)

        scrubModel.applyPrivacyProfile(.maximumAnonymity)
        #expect(scrubModel.activePrivacyProfile == .maximumAnonymity)
        #expect(scrubModel.scrubOptions.stripDates)

        let fileURL = URL(filePath: "/tmp/example-audit-photo.jpg")
        workspace.sendToScrub(fileURL)
        #expect(scrubModel.inputURLs == [fileURL])

        await workspace.cancelAllAndWait()
    }
}
