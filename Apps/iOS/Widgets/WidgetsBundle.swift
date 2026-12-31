import SwiftUI
import WidgetKit

@main
struct WidgetsBundle: WidgetBundle {
    var body: some Widget {
        QueueSummaryWidget()
        QueuePauseControl()
        ScanDocumentControl()
        QuickLaunchControl()
        ConvertLiveActivity()
    }
}
