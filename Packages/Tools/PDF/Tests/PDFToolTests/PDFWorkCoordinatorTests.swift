import AppCore
import Foundation
import Testing
@testable import PDFTool

@MainActor
private final class TestActivityStarter: ActivityStarter {
    var starts = 0
    var ends = 0

    func begin(reason: String) -> any ActivityToken {
        starts += 1
        return Token(owner: self)
    }

    private final class Token: ActivityToken {
        let owner: TestActivityStarter
        init(owner: TestActivityStarter) { self.owner = owner }
        func end() { owner.ends += 1 }
    }
}

@MainActor
struct PDFWorkCoordinatorTests {
    @Test func cancellingForQuitWaitsForCleanupAndReleasesRelaunch() async {
        let gate = RelaunchGate()
        let coordinator = PDFWorkCoordinator(relaunchGate: gate)
        let (started, signal) = AsyncStream<Void>.makeStream()
        var cleaned = false
        coordinator.start {
            signal.yield()
            do { try await Task.sleep(for: .seconds(30)) } catch {}
            cleaned = true
        }
        var iterator = started.makeAsyncIterator()
        _ = await iterator.next()
        var relaunched = false
        #expect(coordinator.hasWork)
        #expect(gate.postpone { relaunched = true })
        await coordinator.cancelAllAndWait()
        #expect(cleaned)
        #expect(!coordinator.hasWork)
        #expect(!gate.hasIndependentWork)
        #expect(relaunched)
    }
    @Test func finishingOneOfSeveralTasksKeepsTheRelaunchHeld() async throws {
        let gate = RelaunchGate()
        let activity = TestActivityStarter()
        let coordinator = PDFWorkCoordinator(relaunchGate: gate, activityStarter: activity)
        let (finished, signal) = AsyncStream<Int>.makeStream()
        let first = try #require(
            coordinator.start {
                do { try await Task.sleep(for: .seconds(30)) } catch {}
                signal.yield(1)
            })
        _ = try #require(
            coordinator.start {
                do { try await Task.sleep(for: .seconds(30)) } catch {}
                signal.yield(2)
            })
        var iterator = finished.makeAsyncIterator()
        coordinator.cancel(first)
        #expect(await iterator.next() == 1)
        #expect(coordinator.hasWork)
        #expect(gate.hasIndependentWork)
        #expect(activity.starts == 1)
        #expect(activity.ends == 0)
        await coordinator.cancelAllAndWait()
        #expect(activity.ends == 1)
        #expect(!coordinator.hasWork)
        #expect(!gate.hasIndependentWork)
        #expect(coordinator.start {} == nil)
    }

}
