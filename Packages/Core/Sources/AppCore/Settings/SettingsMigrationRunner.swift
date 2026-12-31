import Foundation

/// Result of running a single versioned settings migration step.
public enum SettingsMigrationOutcome: Equatable, Sendable {
    case applied
    case skipped
    case recoveredWithNotice(String)
}

/// One idempotent, versioned settings migration step executed at app startup.
public struct SettingsMigrationStep: Sendable {
    public let id: String
    public let run: @Sendable (UserDefaults) throws -> SettingsMigrationOutcome

    public init(
        id: String,
        run: @escaping @Sendable (UserDefaults) throws -> SettingsMigrationOutcome
    ) {
        self.id = id
        self.run = run
    }
}

/// Records a migration step that threw an error during startup migration.
public struct SettingsMigrationFailure: Equatable, Sendable {
    public let stepID: String
    public let message: String

    public init(stepID: String, message: String) {
        self.stepID = stepID
        self.message = message
    }
}

/// Summary returned by `SettingsMigrationRunner.run(steps:in:now:)`.
public struct SettingsMigrationReport: Equatable, Sendable {
    public let appliedStepIDs: [String]
    public let notices: [String]
    public let failures: [SettingsMigrationFailure]
    public let isFirstInstall: Bool

    public init(
        appliedStepIDs: [String] = [],
        notices: [String] = [],
        failures: [SettingsMigrationFailure] = [],
        isFirstInstall: Bool = false
    ) {
        self.appliedStepIDs = appliedStepIDs
        self.notices = notices
        self.failures = failures
        self.isFirstInstall = isFirstInstall
    }
}

/// Runs versioned, fault-isolated settings migrations at startup and records the cohort first-run date.
public enum SettingsMigrationRunner: Sendable {
    public static let completedStepsKey = "settings.completedMigrationIDs"
    public static let firstRunDateKey = "app.firstRunDate"

    /// Default startup migration steps shipped with the app.
    public static let defaultSteps: [SettingsMigrationStep] = [
        SettingsMigrationStep(id: "v1.normalize-appearance") { defaults in
            guard defaults.object(forKey: AppAppearance.defaultsKey) != nil else {
                return .skipped
            }
            guard let raw = defaults.string(forKey: AppAppearance.defaultsKey) else {
                defaults.set(AppAppearance.fallback.rawValue, forKey: AppAppearance.defaultsKey)
                return .recoveredWithNotice("Reset an unrecognized appearance preference to System.")
            }
            if AppAppearance(rawValue: raw) != nil {
                return .skipped
            }
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if let normalized = AppAppearance(rawValue: trimmed) {
                defaults.set(normalized.rawValue, forKey: AppAppearance.defaultsKey)
                return .applied
            }
            defaults.set(AppAppearance.fallback.rawValue, forKey: AppAppearance.defaultsKey)
            return .recoveredWithNotice("Reset an unrecognized appearance preference to System.")
        }
    ]

    /// Records the first-run timestamp if missing and returns `true` when this launch is a fresh install.
    @discardableResult
    public static func recordFirstRunIfNeeded(in defaults: UserDefaults = .standard, now: Date = .now) -> Bool {
        if defaults.object(forKey: firstRunDateKey) is Date {
            return false
        }
        defaults.set(now, forKey: firstRunDateKey)
        return true
    }

    /// Executes all pending migration steps sequentially, isolating failures so one failed step never blocks others.
    @discardableResult
    public static func run(
        steps: [SettingsMigrationStep] = defaultSteps,
        in defaults: UserDefaults = .standard,
        now: Date = .now
    ) -> SettingsMigrationReport {
        let isFirstInstall = recordFirstRunIfNeeded(in: defaults, now: now)
        let storedIDs = defaults.stringArray(forKey: completedStepsKey) ?? []
        var completedSet = Set<String>()
        var orderedCompleted: [String] = []
        for id in storedIDs where completedSet.insert(id).inserted {
            orderedCompleted.append(id)
        }

        var appliedStepIDs: [String] = []
        var notices: [String] = []
        var failures: [SettingsMigrationFailure] = []
        var completedChanged = false

        for step in steps {
            guard !completedSet.contains(step.id) else { continue }
            do {
                let outcome = try step.run(defaults)
                switch outcome {
                case .applied:
                    appliedStepIDs.append(step.id)
                case .skipped:
                    break
                case .recoveredWithNotice(let notice):
                    appliedStepIDs.append(step.id)
                    notices.append(notice)
                }
                if completedSet.insert(step.id).inserted {
                    orderedCompleted.append(step.id)
                    completedChanged = true
                }
            } catch {
                failures.append(SettingsMigrationFailure(stepID: step.id, message: error.localizedDescription))
            }
        }

        if completedChanged {
            defaults.set(orderedCompleted, forKey: completedStepsKey)
        }

        return SettingsMigrationReport(
            appliedStepIDs: appliedStepIDs,
            notices: notices,
            failures: failures,
            isFirstInstall: isFirstInstall
        )
    }
}
