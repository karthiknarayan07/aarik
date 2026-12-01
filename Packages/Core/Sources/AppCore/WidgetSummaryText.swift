/// Text shared by the queue widget's visible and accessibility summaries.
public struct WidgetSummaryText: Sendable {
    private let snapshot: WidgetSnapshot

    public init(snapshot: WidgetSnapshot) { self.snapshot = snapshot }

    public var accessibilityQueue: String {
        snapshot.queueCount == 1 ? "1 item in queue" : "\(snapshot.queueCount) items in queue"
    }

    public var queue: String {
        if snapshot.isPaused {
            return snapshot.queueCount > 0 ? "Paused · \(snapshot.queueCount) queued" : "Paused"
        }
        return snapshot.queueCount == 0 ? "Queue empty" : accessibilityQueue
    }

    public var completed: String {
        switch snapshot.completedCount {
        case 0: "No items converted yet"
        case 1: "1 item converted"
        default: "\(snapshot.completedCount) items converted"
        }
    }
}
