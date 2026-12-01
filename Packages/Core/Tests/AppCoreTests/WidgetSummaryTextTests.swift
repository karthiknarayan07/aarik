import AppCore
import Testing

struct WidgetSummaryTextTests {
    @Test func queueAndCompletedCountsDescribeItems() {
        let empty = WidgetSummaryText(snapshot: .init())
        #expect(empty.queue == "Queue empty")
        #expect(empty.completed == "No items converted yet")
        let single = WidgetSummaryText(snapshot: .init(queueCount: 1, completedCount: 1))
        #expect(single.queue == "1 item in queue")
        #expect(single.completed == "1 item converted")
        #expect(single.accessibilityQueue == "1 item in queue")
        let multiple = WidgetSummaryText(snapshot: .init(queueCount: 2, completedCount: 3))
        #expect(multiple.queue == "2 items in queue")
        #expect(multiple.completed == "3 items converted")
        #expect(multiple.accessibilityQueue == "2 items in queue")
        let paused = WidgetSummaryText(snapshot: .init(queueCount: 2, isPaused: true))
        #expect(paused.queue == "Paused · 2 queued")
    }
}
