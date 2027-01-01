import AppCore
import AppKit
import Foundation

/// Runs an asynchronous `@MainActor` operation inside a Cocoa Scripting `NSScriptCommand`, suspending and resuming
/// AppleEvent execution cleanly without blocking the main run loop.
@MainActor
func runAsyncScriptCommand(
    _ command: NSScriptCommand,
    operation: @escaping @MainActor () async throws -> String?
) {
    command.suspendExecution()
    Task { @MainActor in
        do {
            let result = try await operation()
            command.resumeExecution(withResult: result)
        } catch {
            command.scriptErrorNumber = errOSAGeneralError
            command.scriptErrorString = error.localizedDescription
            command.resumeExecution(withResult: nil)
        }
    }
}

/// Errors surfaced to AppleScript and `studiocli app` callers.
enum StudioScriptingError: LocalizedError, Sendable {
    case missingFiles
    case fileNotFound(String)
    case recipeNotFound(String)

    var errorDescription: String? {
        switch self {
        case .missingFiles:
            "Provide at least one existing file path."
        case .fileNotFound(let path):
            "File does not exist: \(path)"
        case .recipeNotFound(let name):
            "No workflow recipe named “\(name)” was found."
        }
    }
}

/// JSON summary returned by the `list jobs` scripting command.
private struct ScriptedJobSummary: Encodable {
    let id: String
    let name: String
    let toolID: String
    let state: String
    let progress: Double?
}

extension NSApplication {
    @objc var studioQueuePaused: Bool {
        MainActor.assumeIsolated {
            MacShell.shared.services.queuePause.isPaused
        }
    }

    @objc var studioStatusSummary: String {
        MainActor.assumeIsolated {
            let shell = MacShell.shared
            let activity = shell.services.activity
            let pauseText = shell.services.queuePause.isPaused ? "paused" : "active"
            let runningCount = shell.services.jobs.count {
                if case .running = $0.state { true } else { false }
            }
            let queuedCount = shell.services.jobs.count {
                if case .queued = $0.state { true } else { false }
            }
            return "Queue \(pauseText): \(runningCount) running, \(queuedCount) waiting, "
                + "\(activity.completed) completed, \(activity.failed) failed"
        }
    }

    @objc var studioActiveJobCount: Int {
        MainActor.assumeIsolated {
            MacShell.shared.services.activity.queue
        }
    }

    @objc var studioRecipeNames: [String] {
        MainActor.assumeIsolated {
            RecipeStore(defaults: MacShell.shared.services.defaults).allRecipes().map(\.name)
        }
    }
}

@objc(StudioPauseQueueCommand)
final class StudioPauseQueueCommand: NSScriptCommand {
    override func performDefaultImplementation() -> Any? {
        nonisolated(unsafe) let command = self
        MainActor.assumeIsolated {
            runAsyncScriptCommand(command) {
                let shell = MacShell.shared
                await shell.services.waitUntilStarted()
                if !shell.services.isQueuePaused {
                    shell.services.isQueuePaused = true
                    shell.services.send { await $0.pause() }
                }
                return "Queue paused"
            }
        }
        return nil
    }
}

@objc(StudioResumeQueueCommand)
final class StudioResumeQueueCommand: NSScriptCommand {
    override func performDefaultImplementation() -> Any? {
        nonisolated(unsafe) let command = self
        MainActor.assumeIsolated {
            runAsyncScriptCommand(command) {
                let shell = MacShell.shared
                await shell.services.waitUntilStarted()
                if shell.services.isQueuePaused {
                    shell.services.isQueuePaused = false
                    shell.services.send { await $0.resume() }
                }
                return "Queue resumed"
            }
        }
        return nil
    }
}

@objc(StudioListJobsCommand)
final class StudioListJobsCommand: NSScriptCommand {
    override func performDefaultImplementation() -> Any? {
        nonisolated(unsafe) let command = self
        MainActor.assumeIsolated {
            runAsyncScriptCommand(command) {
                let shell = MacShell.shared
                await shell.services.waitUntilStarted()
                let summaries = shell.services.jobs.map { job -> ScriptedJobSummary in
                    let (label, progress): (String, Double?) =
                        switch job.state {
                        case .queued: ("queued", nil)
                        case .running(let fraction): ("running", fraction)
                        case .completed: ("completed", 1.0)
                        case .failed: ("failed", nil)
                        case .keptAsIs: ("keptAsIs", 1.0)
                        }
                    return ScriptedJobSummary(
                        id: job.id.uuidString,
                        name: job.displayName,
                        toolID: job.toolID,
                        state: label,
                        progress: progress
                    )
                }
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                let data = try encoder.encode(summaries)
                return String(decoding: data, as: UTF8.self)
            }
        }
        return nil
    }
}

@objc(StudioEnqueueFilesCommand)
final class StudioEnqueueFilesCommand: NSScriptCommand {
    override func performDefaultImplementation() -> Any? {
        let rawPaths = (directParameter as? [String]) ?? (directParameter as? String).map { [$0] } ?? []
        nonisolated(unsafe) let command = self
        MainActor.assumeIsolated {
            runAsyncScriptCommand(command) {
                let urls = try Self.validatedURLs(from: rawPaths)
                let shell = MacShell.shared
                await shell.services.waitUntilStarted()
                shell.runQuickly(urls, origin: .background)
                let word = urls.count == 1 ? "file" : "files"
                return "Queued \(urls.count) \(word)"
            }
        }
        return nil
    }

    private static func validatedURLs(from paths: [String]) throws -> [URL] {
        let cleaned = paths.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard !cleaned.isEmpty else { throw StudioScriptingError.missingFiles }
        var urls: [URL] = []
        for path in cleaned {
            guard FileManager.default.fileExists(atPath: path) else {
                throw StudioScriptingError.fileNotFound(path)
            }
            urls.append(URL(filePath: path))
        }
        return urls
    }
}

@objc(StudioRunRecipeCommand)
final class StudioRunRecipeCommand: NSScriptCommand {
    override func performDefaultImplementation() -> Any? {
        let recipeName = (directParameter as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let rawPaths = (evaluatedArguments?["filePaths"] as? [String]) ?? []
        nonisolated(unsafe) let command = self
        MainActor.assumeIsolated {
            runAsyncScriptCommand(command) {
                let cleaned = rawPaths.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                guard !cleaned.isEmpty else { throw StudioScriptingError.missingFiles }
                var urls: [URL] = []
                for path in cleaned {
                    guard FileManager.default.fileExists(atPath: path) else {
                        throw StudioScriptingError.fileNotFound(path)
                    }
                    urls.append(URL(filePath: path))
                }

                let shell = MacShell.shared
                await shell.services.waitUntilStarted()
                let recipes = RecipeStore(defaults: shell.services.defaults).allRecipes()
                guard
                    let recipe = recipes.first(where: {
                        $0.name.localizedCaseInsensitiveCompare(recipeName) == .orderedSame
                    })
                else {
                    throw StudioScriptingError.recipeNotFound(recipeName)
                }

                let outputDir = urls[0].deletingLastPathComponent()
                let workToken = shell.services.relaunchGate.beginIndependentWork()
                defer { shell.services.relaunchGate.endIndependentWork(workToken) }

                let result = try await RecipeExecutor.run(
                    recipe: recipe,
                    inputs: urls,
                    outputDirectory: outputDir
                )
                shell.recentOutputs.record(
                    toolID: "recipes",
                    actionTitle: recipe.name,
                    outputs: result.outputURLs,
                    inputCount: urls.count,
                    bytesSaved: 0
                )
                let word = result.outputURLs.count == 1 ? "output" : "outputs"
                return "Ran “\(recipe.name)”: \(result.outputURLs.count) \(word)"
            }
        }
        return nil
    }
}
