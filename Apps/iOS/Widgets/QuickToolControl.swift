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
