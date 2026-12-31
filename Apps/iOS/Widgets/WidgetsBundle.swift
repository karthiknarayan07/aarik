import SwiftUI
import WidgetKit

@main
struct WidgetsBundle: WidgetBundle {
    var body: some Widget {
        QueueSummaryWidget()
        StudioQuickLaunchWidget()
        QueuePauseControl()
        ScanDocumentControl()
        QuickLaunchControl()
        ImageStudioControl()
        PrivacyScrubControl()
        ConvertLiveActivity()
    }
}
