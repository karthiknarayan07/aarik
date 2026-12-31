import AppCore
import Foundation
import Testing

@Suite("StudioQuickLaunchWidget")
struct StudioQuickLaunchWidgetTests {
    @Test func allTargetsRoundTripThroughDeepLinks() {
        #expect(StudioQuickLaunchTarget.allCases.count == 6)

        for target in StudioQuickLaunchTarget.allCases {
            let built = StudioQuickLaunchLink.url(for: target)
            #expect(target.url == built)
            #expect(built.absoluteString == "studio-launch://open?target=\(target.rawValue)")
            #expect(StudioQuickLaunchLink.target(from: built) == target)
        }
    }

    @Test func linkParserRejectsMalformedAndUnauthorizedURLs() throws {
        let invalidRawURLs = [
            "https://open?target=scanDocument",
            "studio-app://open?target=scanDocument",
            "STUDIO-LAUNCH://open?target=scanDocument",
            "studio-launch://launch?target=scanDocument",
            "studio-launch://close?target=scanDocument",
            "studio-launch://open/extra?target=scanDocument",
            "studio-launch://open",
            "studio-launch://open?other=scanDocument",
            "studio-launch://open?target=",
            "studio-launch://open?target=unknownTarget",
            "file:///tmp/open?target=scanDocument",
        ]

        for raw in invalidRawURLs {
            let url = try #require(URL(string: raw))
            #expect(StudioQuickLaunchLink.target(from: url) == nil, "Expected rejection for \(raw)")
        }
    }

    @Test func targetsExposeDistinctIDsValidMetadataAndCodableRoundTrip() throws {
        let targets = StudioQuickLaunchTarget.allCases
        let uniqueIDs = Set(targets.map(\.id))
        #expect(uniqueIDs.count == targets.count)

        for target in targets {
            #expect(!target.id.isEmpty)
            #expect(!target.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            #expect(!target.symbol.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            #expect(!target.toolID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

            let encoded = try JSONEncoder().encode(target)
            let decoded = try JSONDecoder().decode(StudioQuickLaunchTarget.self, from: encoded)
            #expect(decoded == target)
        }

        #expect(StudioQuickLaunchTarget.scanDocument.title == "Scan")
        #expect(StudioQuickLaunchTarget.scanDocument.symbol == "doc.viewfinder")
        #expect(StudioQuickLaunchTarget.scanDocument.route == SharedQuickLaunchRoute(toolID: "pdf", page: "scan"))

        #expect(StudioQuickLaunchTarget.continuityDrop.title == "Nearby")
        #expect(StudioQuickLaunchTarget.continuityDrop.symbol == "antenna.radiowaves.left.and.right")
        #expect(StudioQuickLaunchTarget.continuityDrop.route == SharedQuickLaunchRoute(toolID: "continuity", page: nil))

        #expect(StudioQuickLaunchTarget.photosHygiene.title == "Photos")
        #expect(StudioQuickLaunchTarget.photosHygiene.symbol == "camera.metering.spot")
        #expect(
            StudioQuickLaunchTarget.photosHygiene.route
                == SharedQuickLaunchRoute(toolID: "cleaner", page: "photosDeepHygiene")
        )

        #expect(StudioQuickLaunchTarget.videoCrop.title == "Crop")
        #expect(StudioQuickLaunchTarget.videoCrop.symbol == "crop")
        #expect(
            StudioQuickLaunchTarget.videoCrop.route
                == SharedQuickLaunchRoute(toolID: "filelab", page: "video-crop")
        )

        #expect(StudioQuickLaunchTarget.recipes.title == "Recipes")
        #expect(StudioQuickLaunchTarget.recipes.symbol == "flowchart")
        #expect(StudioQuickLaunchTarget.recipes.route == SharedQuickLaunchRoute(toolID: "recipes", page: nil))

        #expect(StudioQuickLaunchTarget.pdfOCR.title == "OCR")
        #expect(StudioQuickLaunchTarget.pdfOCR.symbol == "text.viewfinder")
        #expect(StudioQuickLaunchTarget.pdfOCR.route == SharedQuickLaunchRoute(toolID: "pdf", page: "batchOCR"))
    }

    @Test func widgetKindAndSchemeAreStableAndBrandNeutral() {
        let kind = WidgetKinds.studioQuickLaunchWidget
        #expect(kind == "StudioQuickLaunchWidget")
        #expect(!kind.isEmpty)
        #expect(kind.hasPrefix("Studio"))

        let allowedKindScalars = CharacterSet.alphanumerics
        #expect(kind.unicodeScalars.allSatisfy { allowedKindScalars.contains($0) })

        let scheme = StudioQuickLaunchLink.scheme
        #expect(scheme == "studio-launch")
        let allowedSchemeScalars = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789-")
        #expect(scheme.unicodeScalars.allSatisfy { allowedSchemeScalars.contains($0) })
    }
}
