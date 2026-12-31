import Foundation

/// Progress snapshot emitted as items finish in a `StudioBatchExecutor` run.
public struct StudioBatchProgress: Equatable, Sendable {
    public let completed: Int
    public let total: Int
    public let activeConcurrency: Int

    public init(completed: Int, total: Int, activeConcurrency: Int) {
        self.completed = completed
        self.total = total
        self.activeConcurrency = activeConcurrency
    }

    /// Completion fraction from `0.0` to `1.0`, returning `1.0` when `total` is zero.
    public var fraction: Double {
        total > 0 ? Double(completed) / Double(total) : 1.0
    }
}

/// Per-item outcome returned by `StudioBatchExecutor.mapResilient`.
public enum StudioBatchItemOutcome<Output: Sendable>: Sendable {
    case success(Output)
    case failure(String)

    /// The successful output value, or `nil` when the item failed.
    public var value: Output? {
        switch self {
        case .success(let output):
            output
        case .failure:
            nil
        }
    }

    /// The error description when the item failed, or `nil` on success.
    public var errorMessage: String? {
        switch self {
        case .success:
            nil
        case .failure(let message):
            message
        }
    }
}

extension StudioBatchItemOutcome: Equatable where Output: Equatable {}

/// Concurrency policy governing how many batch items execute simultaneously.
public struct StudioBatchPolicy: Equatable, Sendable {
    public let maxConcurrency: Int

    public init(maxConcurrency: Int) {
        self.maxConcurrency = max(1, maxConcurrency)
    }

    /// Computes a deterministic, pressure-aware concurrency cap from speed preference and system state.
    public static func recommended(
        speed: SpeedSetting = .balanced,
        thermalState: ProcessInfo.ThermalState = ProcessInfo.processInfo.thermalState,
        isLowPowerMode: Bool = ProcessInfo.processInfo.isLowPowerModeEnabled,
        processorCount: Int = ProcessInfo.processInfo.activeProcessorCount
    ) -> StudioBatchPolicy {
        let cores = max(1, processorCount)
        if isLowPowerMode || speed == .quiet {
            return StudioBatchPolicy(maxConcurrency: 1)
        }

        switch thermalState {
        case .critical:
            return StudioBatchPolicy(maxConcurrency: 1)
        case .serious:
            return StudioBatchPolicy(maxConcurrency: max(1, min(2, cores / 4)))
        case .nominal, .fair:
            switch speed {
            case .quiet:
                return StudioBatchPolicy(maxConcurrency: 1)
            case .balanced:
                return StudioBatchPolicy(maxConcurrency: max(2, min(4, cores / 2)))
            case .fastest:
                return StudioBatchPolicy(maxConcurrency: max(2, min(6, cores - 1)))
            }
        @unknown default:
            return StudioBatchPolicy(maxConcurrency: max(1, min(2, cores / 4)))
        }
    }
}

/// Bounded, pressure-aware parallel batch executor that preserves input order.
public enum StudioBatchExecutor: Sendable {
    /// Runs `operation` across `inputs` using a bounded sliding window, cancelling remaining work on first error
    /// or task cancellation, and returns outputs in original input index order.
    @concurrent
    public static func mapOrdered<Input: Sendable, Output: Sendable>(
        _ inputs: [Input],
        policy: StudioBatchPolicy = .recommended(),
        onProgress: (@Sendable (StudioBatchProgress) async -> Void)? = nil,
        operation: @escaping @Sendable (Int, Input) async throws -> Output
    ) async throws -> [Output] {
        try Task.checkCancellation()
        guard !inputs.isEmpty else { return [] }

        let total = inputs.count
        let activeConcurrency = min(policy.maxConcurrency, total)

        return try await withThrowingTaskGroup(of: (Int, Output).self) { group in
            var results = [Output?](repeating: nil, count: total)
            var nextIndex = 0
            var completed = 0

            while nextIndex < activeConcurrency {
                try Task.checkCancellation()
                let index = nextIndex
                let input = inputs[index]
                nextIndex += 1
                group.addTask {
                    try Task.checkCancellation()
                    let output = try await operation(index, input)
                    return (index, output)
                }
            }

            while let (index, output) = try await group.next() {
                try Task.checkCancellation()
                results[index] = output
                completed += 1

                if nextIndex < total {
                    let launchIndex = nextIndex
                    let input = inputs[launchIndex]
                    nextIndex += 1
                    group.addTask {
                        try Task.checkCancellation()
                        let value = try await operation(launchIndex, input)
                        return (launchIndex, value)
                    }
                }

                if let onProgress {
                    await onProgress(
                        StudioBatchProgress(
                            completed: completed,
                            total: total,
                            activeConcurrency: activeConcurrency
                        )
                    )
                }
            }

            try Task.checkCancellation()
            return results.compactMap { $0 }
        }
    }

    /// Runs `operation` across `inputs` using a bounded sliding window while isolating non-cancellation failures
    /// per item so one failing input does not abort sibling items, returning outcomes in original input index order.
    @concurrent
    public static func mapResilient<Input: Sendable, Output: Sendable>(
        _ inputs: [Input],
        policy: StudioBatchPolicy = .recommended(),
        onProgress: (@Sendable (StudioBatchProgress) async -> Void)? = nil,
        operation: @escaping @Sendable (Int, Input) async throws -> Output
    ) async throws -> [StudioBatchItemOutcome<Output>] {
        return try await mapOrdered(
            inputs,
            policy: policy,
            onProgress: onProgress
        ) { index, input -> StudioBatchItemOutcome<Output> in
            do {
                let output = try await operation(index, input)
                return .success(output)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                if Task.isCancelled {
                    throw CancellationError()
                }
                return .failure(error.localizedDescription)
            }
        }
    }
}
