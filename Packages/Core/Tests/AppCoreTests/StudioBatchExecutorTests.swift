import AppCore
import Foundation
import Testing

private struct BatchSampleError: LocalizedError, Equatable {
    let message: String

    var errorDescription: String? {
        message
    }
}

private actor ConcurrencyTracker {
    private(set) var currentActive = 0
    private(set) var peakActive = 0
    private(set) var totalStarted = 0

    func enter() {
        currentActive += 1
        totalStarted += 1
        if currentActive > peakActive {
            peakActive = currentActive
        }
    }

    func leave() {
        currentActive -= 1
    }
}

private actor ProgressRecorder {
    private(set) var events: [StudioBatchProgress] = []

    func record(_ progress: StudioBatchProgress) {
        events.append(progress)
    }
}

private actor StartGate {
    private var hasStarted = false
    private var waiter: CheckedContinuation<Void, Never>?
    private(set) var startedCount = 0

    func recordStart() {
        startedCount += 1
        if !hasStarted {
            hasStarted = true
            waiter?.resume()
            waiter = nil
        }
    }

    func waitForFirstStart() async {
        if hasStarted {
            return
        }
        await withCheckedContinuation { continuation in
            if hasStarted {
                continuation.resume()
            } else {
                waiter = continuation
            }
        }
    }
}

@Suite("StudioBatchExecutor")
struct StudioBatchExecutorTests {
    // MARK: - StudioBatchPolicy & Progress

    @Test func policyClampsMaxConcurrencyToAtLeastOne() {
        #expect(StudioBatchPolicy(maxConcurrency: -4).maxConcurrency == 1)
        #expect(StudioBatchPolicy(maxConcurrency: 0).maxConcurrency == 1)
        #expect(StudioBatchPolicy(maxConcurrency: 1).maxConcurrency == 1)
        #expect(StudioBatchPolicy(maxConcurrency: 5).maxConcurrency == 5)
    }

    @Test func recommendedPolicyAcrossSpeedSettingsAndProcessorCounts() {
        for thermal in [ProcessInfo.ThermalState.nominal, .fair] {
            #expect(
                StudioBatchPolicy.recommended(
                    speed: .quiet,
                    thermalState: thermal,
                    isLowPowerMode: false,
                    processorCount: 12
                ).maxConcurrency == 1
            )

            #expect(
                StudioBatchPolicy.recommended(
                    speed: .balanced,
                    thermalState: thermal,
                    isLowPowerMode: false,
                    processorCount: 2
                ).maxConcurrency == 2
            )
            #expect(
                StudioBatchPolicy.recommended(
                    speed: .balanced,
                    thermalState: thermal,
                    isLowPowerMode: false,
                    processorCount: 6
                ).maxConcurrency == 3
            )
            #expect(
                StudioBatchPolicy.recommended(
                    speed: .balanced,
                    thermalState: thermal,
                    isLowPowerMode: false,
                    processorCount: 8
                ).maxConcurrency == 4
            )
            #expect(
                StudioBatchPolicy.recommended(
                    speed: .balanced,
                    thermalState: thermal,
                    isLowPowerMode: false,
                    processorCount: 16
                ).maxConcurrency == 4
            )

            #expect(
                StudioBatchPolicy.recommended(
                    speed: .fastest,
                    thermalState: thermal,
                    isLowPowerMode: false,
                    processorCount: 2
                ).maxConcurrency == 2
            )
            #expect(
                StudioBatchPolicy.recommended(
                    speed: .fastest,
                    thermalState: thermal,
                    isLowPowerMode: false,
                    processorCount: 4
                ).maxConcurrency == 3
            )
            #expect(
                StudioBatchPolicy.recommended(
                    speed: .fastest,
                    thermalState: thermal,
                    isLowPowerMode: false,
                    processorCount: 8
                ).maxConcurrency == 6
            )
            #expect(
                StudioBatchPolicy.recommended(
                    speed: .fastest,
                    thermalState: thermal,
                    isLowPowerMode: false,
                    processorCount: 16
                ).maxConcurrency == 6
            )
        }
    }

    @Test func recommendedPolicyRespondsToSeriousCriticalAndLowPowerMode() {
        for speed in SpeedSetting.allCases {
            #expect(
                StudioBatchPolicy.recommended(
                    speed: speed,
                    thermalState: .critical,
                    isLowPowerMode: false,
                    processorCount: 12
                ).maxConcurrency == 1
            )
            #expect(
                StudioBatchPolicy.recommended(
                    speed: speed,
                    thermalState: .nominal,
                    isLowPowerMode: true,
                    processorCount: 12
                ).maxConcurrency == 1
            )
            #expect(
                StudioBatchPolicy.recommended(
                    speed: speed,
                    thermalState: .serious,
                    isLowPowerMode: true,
                    processorCount: 12
                ).maxConcurrency == 1
            )
        }

        #expect(
            StudioBatchPolicy.recommended(
                speed: .quiet,
                thermalState: .serious,
                isLowPowerMode: false,
                processorCount: 12
            ).maxConcurrency == 1
        )
        #expect(
            StudioBatchPolicy.recommended(
                speed: .balanced,
                thermalState: .serious,
                isLowPowerMode: false,
                processorCount: 4
            ).maxConcurrency == 1
        )
        #expect(
            StudioBatchPolicy.recommended(
                speed: .balanced,
                thermalState: .serious,
                isLowPowerMode: false,
                processorCount: 8
            ).maxConcurrency == 2
        )
        #expect(
            StudioBatchPolicy.recommended(
                speed: .fastest,
                thermalState: .serious,
                isLowPowerMode: false,
                processorCount: 16
            ).maxConcurrency == 2
        )
    }

    @Test func progressFractionHandlesZeroAndPositiveTotals() {
        let empty = StudioBatchProgress(completed: 0, total: 0, activeConcurrency: 1)
        #expect(empty.fraction == 1.0)

        let half = StudioBatchProgress(completed: 2, total: 4, activeConcurrency: 2)
        #expect(half.fraction == 0.5)

        let done = StudioBatchProgress(completed: 4, total: 4, activeConcurrency: 2)
        #expect(done.fraction == 1.0)
    }

    // MARK: - mapOrdered

    @Test func mapOrderedReturnsEmptyForEmptyInputWithoutReportingProgress() async throws {
        let recorder = ProgressRecorder()
        let results: [Int] = try await StudioBatchExecutor.mapOrdered(
            [Int](),
            policy: StudioBatchPolicy(maxConcurrency: 4),
            onProgress: { progress in
                await recorder.record(progress)
            }
        ) { _, value in
            value * 2
        }

        #expect(results.isEmpty)
        #expect(await recorder.events.isEmpty)
    }

    @Test(.timeLimit(.minutes(1))) func mapOrderedPreservesExactInputOrderWhenEarlierItemsSleepLonger() async throws {
        let inputs = ["first", "second", "third", "fourth", "fifth", "sixth"]
        let recorder = ProgressRecorder()

        let outputs = try await StudioBatchExecutor.mapOrdered(
            inputs,
            policy: StudioBatchPolicy(maxConcurrency: 4),
            onProgress: { progress in
                await recorder.record(progress)
            }
        ) { index, text in
            let delayMilliseconds = (inputs.count - index) * 12
            try await Task.sleep(for: .milliseconds(delayMilliseconds))
            return "\(index):\(text)"
        }

        #expect(outputs == ["0:first", "1:second", "2:third", "3:fourth", "4:fifth", "5:sixth"])

        let events = await recorder.events
        #expect(events.map(\.completed) == Array(1...inputs.count))
        #expect(events.allSatisfy { $0.total == inputs.count && $0.activeConcurrency == 4 })
        #expect(events.last?.fraction == 1.0)
    }

    @Test(.timeLimit(.minutes(1))) func mapOrderedStrictlyBoundsPeakConcurrency() async throws {
        let tracker = ConcurrencyTracker()
        let limit = 3
        let inputs = Array(0..<15)

        let outputs = try await StudioBatchExecutor.mapOrdered(
            inputs,
            policy: StudioBatchPolicy(maxConcurrency: limit)
        ) { _, value in
            await tracker.enter()
            do {
                try await Task.sleep(for: .milliseconds(15))
                await tracker.leave()
                return value * 10
            } catch {
                await tracker.leave()
                throw error
            }
        }

        #expect(outputs == inputs.map { $0 * 10 })
        #expect(await tracker.peakActive <= limit)
        #expect(await tracker.peakActive >= 1)
        #expect(await tracker.currentActive == 0)
        #expect(await tracker.totalStarted == inputs.count)

        let serialTracker = ConcurrencyTracker()
        let serialInputs = Array(0..<6)
        let serialOutputs = try await StudioBatchExecutor.mapOrdered(
            serialInputs,
            policy: StudioBatchPolicy(maxConcurrency: 1)
        ) { _, value in
            await serialTracker.enter()
            do {
                try await Task.sleep(for: .milliseconds(5))
                await serialTracker.leave()
                return value + 1
            } catch {
                await serialTracker.leave()
                throw error
            }
        }

        #expect(serialOutputs == serialInputs.map { $0 + 1 })
        #expect(await serialTracker.peakActive == 1)
        #expect(await serialTracker.currentActive == 0)
        #expect(await serialTracker.totalStarted == serialInputs.count)
    }

    @Test(.timeLimit(.minutes(1))) func mapOrderedPropagatesCancellationAndAbortsRemainingWork() async {
        let gate = StartGate()
        let inputs = Array(0..<20)
        let policy = StudioBatchPolicy(maxConcurrency: 2)

        let batchTask = Task {
            try await StudioBatchExecutor.mapOrdered(inputs, policy: policy) { _, value in
                await gate.recordStart()
                try await Task.sleep(for: .seconds(5))
                return value
            }
        }

        await gate.waitForFirstStart()
        batchTask.cancel()

        await #expect(throws: CancellationError.self) {
            _ = try await batchTask.value
        }

        let started = await gate.startedCount
        #expect(started <= policy.maxConcurrency)
        #expect(started < inputs.count)
    }

    @Test(.timeLimit(.minutes(1))) func mapOrderedPropagatesFirstErrorAndCancelsRemainingWork() async {
        let tracker = ConcurrencyTracker()
        let inputs = Array(0..<12)
        let policy = StudioBatchPolicy(maxConcurrency: 2)

        await #expect(throws: BatchSampleError.self) {
            _ = try await StudioBatchExecutor.mapOrdered(inputs, policy: policy) { index, value in
                await tracker.enter()
                do {
                    if index == 0 {
                        throw BatchSampleError(message: "Item 0 failed")
                    }
                    try await Task.sleep(for: .seconds(5))
                    await tracker.leave()
                    return value
                } catch {
                    await tracker.leave()
                    throw error
                }
            }
        }

        #expect(await tracker.totalStarted <= policy.maxConcurrency)
        #expect(await tracker.currentActive == 0)
    }

    // MARK: - mapResilient

    @Test(.timeLimit(.minutes(1)))
    func mapResilientIsolatesFailuresPreservesOrderAndReportsFullProgress() async throws {
        let inputs = Array(0..<8)
        let failingIndices: Set<Int> = [2, 5]
        let recorder = ProgressRecorder()
        let policy = StudioBatchPolicy(maxConcurrency: 3)

        let outcomes = try await StudioBatchExecutor.mapResilient(
            inputs,
            policy: policy,
            onProgress: { progress in
                await recorder.record(progress)
            }
        ) { index, value in
            let delayMilliseconds = (inputs.count - index) * 8
            try await Task.sleep(for: .milliseconds(delayMilliseconds))
            if failingIndices.contains(index) {
                throw BatchSampleError(message: "Corrupt item \(index)")
            }
            return value * 100
        }

        #expect(outcomes.count == inputs.count)
        for index in inputs.indices {
            if failingIndices.contains(index) {
                #expect(outcomes[index].value == nil)
                #expect(outcomes[index].errorMessage == "Corrupt item \(index)")
                #expect(outcomes[index] == .failure("Corrupt item \(index)"))
            } else {
                #expect(outcomes[index].value == index * 100)
                #expect(outcomes[index].errorMessage == nil)
                #expect(outcomes[index] == .success(index * 100))
            }
        }

        let events = await recorder.events
        #expect(events.map(\.completed) == Array(1...inputs.count))
        #expect(events.allSatisfy { $0.total == inputs.count && $0.activeConcurrency == policy.maxConcurrency })
        #expect(events.last?.fraction == 1.0)
    }

    @Test func mapResilientReturnsEmptyForEmptyInput() async throws {
        let outcomes: [StudioBatchItemOutcome<String>] = try await StudioBatchExecutor.mapResilient(
            [String](),
            policy: StudioBatchPolicy(maxConcurrency: 2)
        ) { _, value in
            value
        }

        #expect(outcomes.isEmpty)
    }

    @Test(.timeLimit(.minutes(1))) func mapResilientRethrowsCancellationImmediately() async {
        let gate = StartGate()
        let inputs = Array(0..<10)
        let policy = StudioBatchPolicy(maxConcurrency: 2)

        let batchTask = Task {
            try await StudioBatchExecutor.mapResilient(inputs, policy: policy) { _, value in
                await gate.recordStart()
                try await Task.sleep(for: .seconds(5))
                return value
            }
        }

        await gate.waitForFirstStart()
        batchTask.cancel()

        await #expect(throws: CancellationError.self) {
            _ = try await batchTask.value
        }

        #expect(await gate.startedCount <= policy.maxConcurrency)
    }
}
