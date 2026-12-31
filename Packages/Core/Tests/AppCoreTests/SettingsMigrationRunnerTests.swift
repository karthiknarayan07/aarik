import AppCore
import Foundation
import Synchronization
import Testing

@Suite("SettingsMigrationRunner")
struct SettingsMigrationRunnerTests {
    private struct SampleFailure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    private func makeDefaults() throws -> (defaults: UserDefaults, suite: String) {
        let suite = "SettingsMigrationRunnerTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        return (defaults, suite)
    }

    @Test func recordFirstRunIfNeededRecordsTimestampOnce() throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let firstDate = Date(timeIntervalSince1970: 1_700_000_000)
        let laterDate = Date(timeIntervalSince1970: 1_700_086_400)

        #expect(SettingsMigrationRunner.recordFirstRunIfNeeded(in: defaults, now: firstDate))
        #expect(defaults.object(forKey: SettingsMigrationRunner.firstRunDateKey) as? Date == firstDate)

        #expect(!SettingsMigrationRunner.recordFirstRunIfNeeded(in: defaults, now: laterDate))
        #expect(defaults.object(forKey: SettingsMigrationRunner.firstRunDateKey) as? Date == firstDate)
    }

    @Test func runTracksCompletedStepsAndSkipsThemOnSubsequentLaunches() throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let executed = Mutex<[String]>([])
        let steps = [
            SettingsMigrationStep(id: "v1.step-a") { defaults in
                executed.withLock { $0.append("v1.step-a") }
                defaults.set("migrated", forKey: "test.keyA")
                return .applied
            },
            SettingsMigrationStep(id: "v1.step-b") { _ in
                executed.withLock { $0.append("v1.step-b") }
                return .skipped
            },
        ]

        let firstRun = SettingsMigrationRunner.run(steps: steps, in: defaults, now: Date(timeIntervalSince1970: 1000))
        #expect(firstRun.isFirstInstall)
        #expect(firstRun.appliedStepIDs == ["v1.step-a"])
        #expect(firstRun.notices.isEmpty)
        #expect(firstRun.failures.isEmpty)
        #expect(defaults.string(forKey: "test.keyA") == "migrated")
        #expect(defaults.stringArray(forKey: SettingsMigrationRunner.completedStepsKey) == ["v1.step-a", "v1.step-b"])
        #expect(executed.withLock { $0 } == ["v1.step-a", "v1.step-b"])

        let secondRun = SettingsMigrationRunner.run(steps: steps, in: defaults, now: Date(timeIntervalSince1970: 2000))
        #expect(!secondRun.isFirstInstall)
        #expect(secondRun.appliedStepIDs.isEmpty)
        #expect(secondRun.notices.isEmpty)
        #expect(secondRun.failures.isEmpty)
        #expect(executed.withLock { $0 } == ["v1.step-a", "v1.step-b"])
    }

    @Test func failedStepIsIsolatedAndRetriedLaterWhileSubsequentStepsStillRun() throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let shouldFail = Mutex(true)
        let steps = [
            SettingsMigrationStep(id: "v1.first") { defaults in
                defaults.set(true, forKey: "test.first")
                return .applied
            },
            SettingsMigrationStep(id: "v1.flaky") { defaults in
                if shouldFail.withLock({ $0 }) {
                    throw SampleFailure(message: "temporary failure")
                }
                defaults.set(true, forKey: "test.flaky")
                return .applied
            },
            SettingsMigrationStep(id: "v1.third") { defaults in
                defaults.set("recovered", forKey: "test.third")
                return .recoveredWithNotice("Recovered a damaged preference.")
            },
        ]

        let firstReport = SettingsMigrationRunner.run(steps: steps, in: defaults)

        #expect(firstReport.isFirstInstall)
        #expect(firstReport.appliedStepIDs == ["v1.first", "v1.third"])
        #expect(firstReport.notices == ["Recovered a damaged preference."])
        #expect(
            firstReport.failures == [
                SettingsMigrationFailure(stepID: "v1.flaky", message: "temporary failure")
            ]
        )
        #expect(defaults.bool(forKey: "test.first"))
        #expect(!defaults.bool(forKey: "test.flaky"))
        #expect(defaults.string(forKey: "test.third") == "recovered")
        #expect(
            defaults.stringArray(forKey: SettingsMigrationRunner.completedStepsKey) == ["v1.first", "v1.third"]
        )

        shouldFail.withLock { $0 = false }
        let retryReport = SettingsMigrationRunner.run(steps: steps, in: defaults)

        #expect(!retryReport.isFirstInstall)
        #expect(retryReport.appliedStepIDs == ["v1.flaky"])
        #expect(retryReport.notices.isEmpty)
        #expect(retryReport.failures.isEmpty)
        #expect(defaults.bool(forKey: "test.flaky"))
        #expect(
            defaults.stringArray(forKey: SettingsMigrationRunner.completedStepsKey) == [
                "v1.first", "v1.third", "v1.flaky",
            ]
        )
    }

    @Test func defaultAppearanceMigrationSanitizesUnknownValuesAndPreservesValidOnes() throws {
        let (unknownDefaults, unknownSuite) = try makeDefaults()
        defer { unknownDefaults.removePersistentDomain(forName: unknownSuite) }
        unknownDefaults.set("midnight", forKey: AppAppearance.defaultsKey)

        let unknownReport = SettingsMigrationRunner.run(in: unknownDefaults)

        #expect(unknownDefaults.string(forKey: AppAppearance.defaultsKey) == AppAppearance.system.rawValue)
        #expect(unknownReport.appliedStepIDs == ["v1.normalize-appearance"])
        #expect(unknownReport.notices.count == 1)
        #expect(unknownReport.failures.isEmpty)

        for valid in AppAppearance.allCases {
            let (validDefaults, validSuite) = try makeDefaults()
            defer { validDefaults.removePersistentDomain(forName: validSuite) }
            validDefaults.set(valid.rawValue, forKey: AppAppearance.defaultsKey)

            let report = SettingsMigrationRunner.run(in: validDefaults)

            #expect(validDefaults.string(forKey: AppAppearance.defaultsKey) == valid.rawValue)
            #expect(report.appliedStepIDs.isEmpty)
            #expect(report.notices.isEmpty)
            #expect(report.failures.isEmpty)
            #expect(
                validDefaults.stringArray(forKey: SettingsMigrationRunner.completedStepsKey) == [
                    "v1.normalize-appearance"
                ]
            )
        }

        let (unsetDefaults, unsetSuite) = try makeDefaults()
        defer { unsetDefaults.removePersistentDomain(forName: unsetSuite) }

        let unsetReport = SettingsMigrationRunner.run(in: unsetDefaults)

        #expect(unsetDefaults.object(forKey: AppAppearance.defaultsKey) == nil)
        #expect(unsetReport.appliedStepIDs.isEmpty)
        #expect(unsetReport.notices.isEmpty)

        let (paddedDefaults, paddedSuite) = try makeDefaults()
        defer { paddedDefaults.removePersistentDomain(forName: paddedSuite) }
        paddedDefaults.set("  Dark \n", forKey: AppAppearance.defaultsKey)

        let paddedReport = SettingsMigrationRunner.run(in: paddedDefaults)

        #expect(paddedDefaults.string(forKey: AppAppearance.defaultsKey) == AppAppearance.dark.rawValue)
        #expect(paddedReport.appliedStepIDs == ["v1.normalize-appearance"])
        #expect(paddedReport.notices.isEmpty)

        let (nonStringDefaults, nonStringSuite) = try makeDefaults()
        defer { nonStringDefaults.removePersistentDomain(forName: nonStringSuite) }
        nonStringDefaults.set(Data([1, 2, 3]), forKey: AppAppearance.defaultsKey)

        let nonStringReport = SettingsMigrationRunner.run(in: nonStringDefaults)

        #expect(nonStringDefaults.string(forKey: AppAppearance.defaultsKey) == AppAppearance.system.rawValue)
        #expect(nonStringReport.appliedStepIDs == ["v1.normalize-appearance"])
        #expect(nonStringReport.notices.count == 1)
    }
}
