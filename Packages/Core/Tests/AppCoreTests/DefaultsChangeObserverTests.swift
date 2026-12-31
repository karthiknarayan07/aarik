import AppCore
import Foundation
import Synchronization
import Testing

@Suite("DefaultsChangeObserver")
struct DefaultsChangeObserverTests {
    private struct UncheckedBox<Value>: @unchecked Sendable {
        let value: Value
    }

    private final class DeliveryTracker: Sendable {
        private let state = Mutex<(count: Int, ranOnMainThread: Bool)>((0, false))

        func record(onMainThread: Bool) {
            state.withLock { current in
                current.count += 1
                current.ranOnMainThread = current.ranOnMainThread || onMainThread
            }
        }

        var count: Int { state.withLock { $0.count } }
        var ranOnMainThread: Bool { state.withLock { $0.ranOnMainThread } }
    }

    @MainActor
    private static func runOffMainWhileBlockingMain(
        _ work: @escaping @Sendable () -> Void
    ) -> DispatchTimeoutResult {
        let finished = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            work()
            finished.signal()
        }
        return finished.wait(timeout: .now() + .seconds(2))
    }

    private static func waitUntil(
        attempts: Int = 100,
        interval: Duration = .milliseconds(10),
        condition: @Sendable () -> Bool
    ) async -> Bool {
        for _ in 0..<attempts {
            if condition() { return true }
            try? await Task.sleep(for: interval)
        }
        return condition()
    }

    @Test @MainActor func offMainPostDeliversOnMainActorWithoutBlockingWriter() async throws {
        let suite = "DefaultsChangeObserverTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let center = NotificationCenter()
        let tracker = DeliveryTracker()

        let token = DefaultsChangeObserver.observe(defaults: defaults, center: center) {
            MainActor.assertIsolated()
            tracker.record(onMainThread: Thread.isMainThread)
        }
        defer { token.cancel() }

        let centerBox = UncheckedBox(value: center)
        let defaultsBox = UncheckedBox(value: defaults)
        let result = Self.runOffMainWhileBlockingMain {
            centerBox.value.post(name: UserDefaults.didChangeNotification, object: defaultsBox.value)
        }
        #expect(result == .success)

        let delivered = await Self.waitUntil { tracker.count == 1 }
        #expect(delivered)
        #expect(tracker.count == 1)
        #expect(tracker.ranOnMainThread)
    }

    @Test @MainActor func cancelStopsFurtherDeliveriesAndIsIdempotent() async throws {
        let suite = "DefaultsChangeObserverTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let center = NotificationCenter()
        let tracker = DeliveryTracker()

        let token = DefaultsChangeObserver.observe(defaults: defaults, center: center) {
            tracker.record(onMainThread: Thread.isMainThread)
        }

        center.post(name: UserDefaults.didChangeNotification, object: defaults)
        let delivered = await Self.waitUntil { tracker.count == 1 }
        #expect(delivered)

        token.cancel()
        token.cancel()

        center.post(name: UserDefaults.didChangeNotification, object: defaults)
        try await Task.sleep(for: .milliseconds(50))
        #expect(tracker.count == 1)
    }

    @Test @MainActor func deinitRemovesObserverAutomatically() async throws {
        let suite = "DefaultsChangeObserverTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let center = NotificationCenter()
        let tracker = DeliveryTracker()

        var token: DefaultsChangeToken? = DefaultsChangeObserver.observe(defaults: defaults, center: center) {
            tracker.record(onMainThread: Thread.isMainThread)
        }
        #expect(token != nil)

        center.post(name: UserDefaults.didChangeNotification, object: defaults)
        let delivered = await Self.waitUntil { tracker.count == 1 }
        #expect(delivered)

        token = nil
        #expect(token == nil)

        center.post(name: UserDefaults.didChangeNotification, object: defaults)
        try await Task.sleep(for: .milliseconds(50))
        #expect(tracker.count == 1)
    }

    @Test @MainActor func filtersNotificationsByDefaultsInstance() async throws {
        let suiteA = "DefaultsChangeObserverTests.A.\(UUID().uuidString)"
        let suiteB = "DefaultsChangeObserverTests.B.\(UUID().uuidString)"
        let defaultsA = try #require(UserDefaults(suiteName: suiteA))
        let defaultsB = try #require(UserDefaults(suiteName: suiteB))
        defer {
            defaultsA.removePersistentDomain(forName: suiteA)
            defaultsB.removePersistentDomain(forName: suiteB)
        }

        let center = NotificationCenter()
        let tracker = DeliveryTracker()

        let token = DefaultsChangeObserver.observe(defaults: defaultsA, center: center) {
            tracker.record(onMainThread: Thread.isMainThread)
        }
        defer { token.cancel() }

        center.post(name: UserDefaults.didChangeNotification, object: defaultsB)
        try await Task.sleep(for: .milliseconds(50))
        #expect(tracker.count == 0)

        center.post(name: UserDefaults.didChangeNotification, object: defaultsA)
        let delivered = await Self.waitUntil { tracker.count == 1 }
        #expect(delivered)
        #expect(tracker.count == 1)
    }

    @Test @MainActor func realBackgroundDefaultsWriteDoesNotDeadlockAndDeliversOnMainActor() async throws {
        let suite = "DefaultsChangeObserverTests.Live.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let tracker = DeliveryTracker()
        let token = DefaultsChangeObserver.observe(defaults: defaults) {
            MainActor.assertIsolated()
            tracker.record(onMainThread: Thread.isMainThread)
        }
        defer { token.cancel() }

        let defaultsBox = UncheckedBox(value: defaults)
        let result = Self.runOffMainWhileBlockingMain {
            defaultsBox.value.set(true, forKey: "probe.flag")
        }
        #expect(result == .success)

        let delivered = await Self.waitUntil { tracker.count >= 1 }
        #expect(delivered)
        #expect(tracker.ranOnMainThread)
    }
}
