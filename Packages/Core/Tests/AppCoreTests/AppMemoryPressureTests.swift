import AppCore
import Foundation
import Synchronization
import Testing

@Suite("AppMemoryPressureBus")
struct AppMemoryPressureTests {
    private struct UncheckedBox<Value>: @unchecked Sendable {
        let value: Value
    }

    @Test func notificationNameMatchesExpectedIdentifier() {
        #expect(
            AppMemoryPressureBus.didReceiveMemoryWarningNotification.rawValue == "AppCore.didReceiveMemoryWarning"
        )
    }

    @Test func postLowMemoryDeliversSynchronouslyToObserversOnSameCenterOnly() {
        let centerA = NotificationCenter()
        let centerB = NotificationCenter()
        let countA1 = Mutex(0)
        let countA2 = Mutex(0)
        let countB = Mutex(0)

        let tokenA1 = AppMemoryPressureBus.observeLowMemory(center: centerA) {
            countA1.withLock { $0 += 1 }
        }
        let tokenA2 = AppMemoryPressureBus.observeLowMemory(center: centerA) {
            countA2.withLock { $0 += 1 }
        }
        let tokenB = AppMemoryPressureBus.observeLowMemory(center: centerB) {
            countB.withLock { $0 += 1 }
        }
        defer {
            tokenA1.cancel()
            tokenA2.cancel()
            tokenB.cancel()
        }

        AppMemoryPressureBus.postLowMemory(center: centerA)

        #expect(countA1.withLock { $0 } == 1)
        #expect(countA2.withLock { $0 } == 1)
        #expect(countB.withLock { $0 } == 0)
    }

    @Test func cancelStopsFurtherDeliveriesIsIdempotentAndLeavesOtherTokensActive() {
        let center = NotificationCenter()
        let cancelledCount = Mutex(0)
        let activeCount = Mutex(0)

        let cancelledToken = AppMemoryPressureBus.observeLowMemory(center: center) {
            cancelledCount.withLock { $0 += 1 }
        }
        let activeToken = AppMemoryPressureBus.observeLowMemory(center: center) {
            activeCount.withLock { $0 += 1 }
        }
        defer { activeToken.cancel() }

        AppMemoryPressureBus.postLowMemory(center: center)
        #expect(cancelledCount.withLock { $0 } == 1)
        #expect(activeCount.withLock { $0 } == 1)

        cancelledToken.cancel()
        cancelledToken.cancel()

        AppMemoryPressureBus.postLowMemory(center: center)
        #expect(cancelledCount.withLock { $0 } == 1)
        #expect(activeCount.withLock { $0 } == 2)
    }

    @Test func deinitRemovesObserverAutomatically() {
        let center = NotificationCenter()
        let deliveries = Mutex(0)

        var token: MemoryPressureToken? = AppMemoryPressureBus.observeLowMemory(center: center) {
            deliveries.withLock { $0 += 1 }
        }
        #expect(token != nil)

        AppMemoryPressureBus.postLowMemory(center: center)
        #expect(deliveries.withLock { $0 } == 1)

        token = nil
        #expect(token == nil)

        AppMemoryPressureBus.postLowMemory(center: center)
        #expect(deliveries.withLock { $0 } == 1)
    }

    @Test @MainActor func backgroundPostDoesNotBlockOnMainThread() {
        let center = NotificationCenter()
        let deliveredOffMain = Mutex(false)

        let token = AppMemoryPressureBus.observeLowMemory(center: center) {
            if !Thread.isMainThread {
                deliveredOffMain.withLock { $0 = true }
            }
        }
        defer { token.cancel() }

        let centerBox = UncheckedBox(value: center)
        let finished = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            AppMemoryPressureBus.postLowMemory(center: centerBox.value)
            finished.signal()
        }

        let waitResult = finished.wait(timeout: .now() + .seconds(2))
        #expect(waitResult == .success)
        #expect(deliveredOffMain.withLock { $0 })
    }
}
