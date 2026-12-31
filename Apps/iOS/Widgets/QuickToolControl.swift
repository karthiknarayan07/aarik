import AppCore
import AppIntents
import SwiftUI
import WidgetKit

/// Opens the app directly to a chosen tool from Control Center or the Lock Screen.
struct OpenToolFromControlIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Tool"
    static let supportedModes: IntentModes = .foreground

    @Parameter(title: "Tool")
    var toolID: String

    @Parameter(title: "Page")
    var page: String?

    init() {
        self.toolID = "pdf"
        self.page = "scan"
    }

    init(toolID: String, page: String? = nil) {
        self.toolID = toolID
        self.page = page
    }

    func perform() async throws -> some IntentResult {
        try? SharedQuickLaunchStore()?.write(SharedQuickLaunchRoute(toolID: toolID, page: page))
        return .result()
    }
}

/// Control Center button that opens the app directly into the document scanner.
struct ScanDocumentControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: WidgetKinds.scanDocumentControl) {
            ControlWidgetButton(action: OpenToolFromControlIntent(toolID: "pdf", page: "scan")) {
                Label("Scan PDF", systemImage: "doc.viewfinder")
            }
        }
        .displayName("Scan Document")
        .description("Opens the offline document scanner right from Control Center.")
    }
}

/// Control Center button that opens the studio hub for quick access to all tools.
struct QuickLaunchControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: WidgetKinds.quickLaunchControl) {
            ControlWidgetButton(action: OpenToolFromControlIntent(toolID: "pdf", page: nil)) {
                Label("PDF Tools", systemImage: "doc.richtext")
            }
        }
        .displayName("PDF Tools")
        .description("Jumps straight to offline PDF tools from Control Center.")
    }
}

/// Control Center button that opens Image Studio directly inside File & Dev Lab.
struct ImageStudioControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: WidgetKinds.imageStudioControl) {
            ControlWidgetButton(action: OpenToolFromControlIntent(toolID: "filelab", page: "image-studio")) {
                Label("Image Studio", systemImage: "photo.stack")
            }
        }
        .displayName("Image Studio")
        .description("Opens the offline image converter and editor right from Control Center.")
    }
}

/// Control Center button that opens metadata scrubbing directly inside Privacy & Files.
struct PrivacyScrubControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: WidgetKinds.privacyScrubControl) {
            ControlWidgetButton(action: OpenToolFromControlIntent(toolID: "metadata", page: "scrub")) {
                Label("Scrub Privacy", systemImage: "shield.checkered")
            }
        }
        .displayName("Privacy Scrub")
        .description("Jumps straight to offline metadata scrubbing from Control Center.")
    }
}
