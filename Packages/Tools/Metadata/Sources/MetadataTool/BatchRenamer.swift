import AppCore
import Foundation
import MediaEngine

/// Built-in naming recipes for common media and document cleanup workflows.
public enum RenamePreset: String, CaseIterable, Identifiable, Sendable {
    case dateAndName
    case dateAndCounter
    case dateNameAndResolution
    case cleanSlug
    case custom

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .dateAndName: "Date + Name"
        case .dateAndCounter: "Date + Sequence"
        case .dateNameAndResolution: "Date + Name + Resolution"
        case .cleanSlug: "Clean Filename"
        case .custom: "Custom Pattern"
        }
    }

    public var template: String {
        switch self {
        case .dateAndName: "{Date}_{CleanName}"
        case .dateAndCounter: "{Date}_{Counter}"
        case .dateNameAndResolution: "{Date}_{CleanName}_{Resolution}"
        case .cleanSlug: "{CleanName}"
        case .custom: "{Date}_{Name}_{Counter}"
        }
    }
}

/// Optional case transformation applied to formatted filename stems.
public enum RenameCaseStyle: String, CaseIterable, Identifiable, Codable, Sendable {
    case keep
    case lowercase
    case uppercase

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .keep: "Keep Case"
        case .lowercase: "lowercase"
        case .uppercase: "UPPERCASE"
        }
    }
}

/// Resolution status for one item inside a batch rename dry run.
public enum RenameItemStatus: Equatable, Sendable {
    case ready
    case collisionResolved
    case unchanged
    case failed(String)
}

/// One planned rename row with original and collision-free proposed URL.
public struct RenamePlanItem: Identifiable, Equatable, Sendable {
    public var id: String { originalURL.standardizedFileURL.path }
    public let originalURL: URL
    public let proposedURL: URL
    public let status: RenameItemStatus

    public var proposedName: String { proposedURL.lastPathComponent }
    public var originalName: String { originalURL.lastPathComponent }
    public var needsRename: Bool { originalURL.standardizedFileURL != proposedURL.standardizedFileURL }

    public init(originalURL: URL, proposedURL: URL, status: RenameItemStatus) {
        self.originalURL = originalURL
        self.proposedURL = proposedURL
        self.status = status
    }
}

/// Reversible record of executed renames.
public struct RenameUndoReceipt: Equatable, Sendable {
    public struct Move: Equatable, Sendable {
        public let fromURL: URL
        public let toURL: URL
    }

    public let moves: [Move]
    public let date: Date

    public init(moves: [Move], date: Date = Date()) {
        self.moves = moves
        self.date = date
    }
}

/// Pure template formatter, collision-free dry-run planner, and transactional rename executor with Undo support.
public enum BatchRenamer {
    /// Produces a collision-free dry-run plan for `urls` using `template`, `startingCounter`, and `caseStyle`.
    public static func plan(
        urls: [URL],
        template: String,
        startingCounter: Int = 1,
        caseStyle: RenameCaseStyle = .keep,
        smartStemOverrides: [String: String] = [:]
    ) async -> [RenamePlanItem] {
        guard !urls.isEmpty else { return [] }
        let worker = Task.detached(priority: .userInitiated) { () -> [RenamePlanItem] in
            let width = max(3, String(startingCounter + urls.count).count)

            // Precompute existing sibling paths on disk so proposed names never collide with untouched files.
            let directories = Set(urls.map { $0.deletingLastPathComponent().standardizedFileURL })
            var occupiedByDirectory: [URL: Set<String>] = [:]
            let originalStandardizedSet = Set(urls.map { $0.standardizedFileURL.path })

            for dir in directories {
                if Task.isCancelled { return [] }
                let children =
                    (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil))
                    ?? []
                // Exclude the files currently being renamed as a batch because swaps (`a->b`, `b->a`) are handled
                // atomically.
                let untouched =
                    children
                    .map { $0.standardizedFileURL }
                    .filter { !originalStandardizedSet.contains($0.path) }
                    .map { $0.lastPathComponent.lowercased() }
                occupiedByDirectory[dir] = Set(untouched)
            }

            var items: [RenamePlanItem] = []
            items.reserveCapacity(urls.count)

            for (index, url) in urls.enumerated() {
                if Task.isCancelled { return [] }
                let dir = url.deletingLastPathComponent().standardizedFileURL
                let ext = url.pathExtension
                let originalStem = url.deletingPathExtension().lastPathComponent
                let capture = await CaptureDateFixer.detectCaptureDate(of: url).date
                let resolutionTag = await resolveResolutionTag(of: url)
                let counterString = paddedCounter(startingCounter + index, width: width)

                var rawStem: String
                if let overrideStem = smartStemOverrides[url.standardizedFileURL.path], !overrideStem.isEmpty {
                    rawStem = overrideStem
                } else {
                    rawStem = substitute(
                        template: template,
                        date: capture,
                        originalStem: originalStem,
                        counter: counterString,
                        resolution: resolutionTag,
                        ext: ext)
                }
                rawStem = sanitizeFilenameComponent(rawStem)
                if rawStem.isEmpty { rawStem = originalStem.isEmpty ? "file_\(counterString)" : originalStem }

                switch caseStyle {
                case .keep: break
                case .lowercase: rawStem = rawStem.lowercased()
                case .uppercase: rawStem = rawStem.uppercased()
                }

                let candidateName = ext.isEmpty ? rawStem : "\(rawStem).\(ext)"
                var taken = occupiedByDirectory[dir] ?? []

                var finalName = candidateName
                var status: RenameItemStatus = .ready

                if taken.contains(finalName.lowercased()) {
                    var suffix = 2
                    while true {
                        let alt = ext.isEmpty ? "\(rawStem)-\(suffix)" : "\(rawStem)-\(suffix).\(ext)"
                        if !taken.contains(alt.lowercased()) {
                            finalName = alt
                            status = .collisionResolved
                            break
                        }
                        suffix += 1
                    }
                }

                taken.insert(finalName.lowercased())
                occupiedByDirectory[dir] = taken

                let proposedURL = url.deletingLastPathComponent().appending(path: finalName)
                if proposedURL.standardizedFileURL == url.standardizedFileURL {
                    status = .unchanged
                }
                items.append(RenamePlanItem(originalURL: url, proposedURL: proposedURL, status: status))
            }

            return items
        }
        return await withTaskCancellationHandler {
            await worker.value
        } onCancel: {
            worker.cancel()
        }
    }

    /// Executes the planned renames using unique staging intermediates so cycles/swaps never overwrite or collide,
    /// returning an Undo receipt on success.
    public static func execute(plan: [RenamePlanItem]) throws -> RenameUndoReceipt {
        let pending = plan.filter(\.needsRename)
        guard !pending.isEmpty else { return RenameUndoReceipt(moves: []) }

        let scoped = pending.map { ($0.originalURL, $0.originalURL.startAccessingSecurityScopedResource()) }
        defer {
            for (url, started) in scoped where started {
                url.stopAccessingSecurityScopedResource()
            }
        }

        // Two-phase move (originals -> unique staging sibling -> final URL via `AtomicOutput.moveWithoutReplacing`)
        // eliminates intra-batch collisions like swapping A <-> B or shifting 001 -> 002 -> 003.
        var staged: [(original: URL, staged: URL, final: URL)] = []
        do {
            for item in pending {
                let stagedURL = item.originalURL.deletingLastPathComponent()
                    .appending(path: ".\(UUID().uuidString).rename-tmp.\(item.originalURL.pathExtension)")
                try AtomicOutput.moveWithoutReplacing(item.originalURL, to: stagedURL)
                staged.append((original: item.originalURL, staged: stagedURL, final: item.proposedURL))
            }

            var finalizedEntries: [(original: URL, staged: URL, final: URL)] = []
            do {
                for entry in staged {
                    try AtomicOutput.moveWithoutReplacing(entry.staged, to: entry.final)
                    finalizedEntries.append(entry)
                }
                let moves = finalizedEntries.map { RenameUndoReceipt.Move(fromURL: $0.original, toURL: $0.final) }
                return RenameUndoReceipt(moves: moves)
            } catch {
                // Phase 1 rollback: move every finalized file back to its guaranteed-unique staging path so
                // cyclic/shifted moves never collide with already-occupied slots.
                for entry in finalizedEntries.reversed() {
                    try? AtomicOutput.moveWithoutReplacing(entry.final, to: entry.staged)
                }
                // Phase 2 rollback: restore every staged file back to its original path.
                for entry in staged where FileManager.default.fileExists(atPath: entry.staged.path) {
                    try? AtomicOutput.moveWithoutReplacing(entry.staged, to: entry.original)
                }
                throw error
            }
        } catch {
            for entry in staged where FileManager.default.fileExists(atPath: entry.staged.path) {
                try? AtomicOutput.moveWithoutReplacing(entry.staged, to: entry.original)
            }
            throw error
        }
    }

    /// Reverts a completed batch rename receipt safely.
    public static func undo(_ receipt: RenameUndoReceipt) throws {
        let reversePlan = receipt.moves.map {
            RenamePlanItem(originalURL: $0.toURL, proposedURL: $0.fromURL, status: .ready)
        }
        _ = try execute(plan: reversePlan)
    }

    // MARK: - Token Formatting

    private static func substitute(
        template: String,
        date: Date,
        originalStem: String,
        counter: String,
        resolution: String?,
        ext: String
    ) -> String {
        let components = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
        let year = String(format: "%04d", components.year ?? 2026)
        let month = String(format: "%02d", components.month ?? 1)
        let day = String(format: "%02d", components.day ?? 1)
        let dateString = "\(year)-\(month)-\(day)"

        let cleanName = cleanSlug(originalStem)

        var output = template
        output = output.replacingOccurrences(of: "{Date}", with: dateString)
        output = output.replacingOccurrences(of: "{Year}", with: year)
        output = output.replacingOccurrences(of: "{Month}", with: month)
        output = output.replacingOccurrences(of: "{Day}", with: day)
        output = output.replacingOccurrences(of: "{Name}", with: originalStem)
        output = output.replacingOccurrences(of: "{CleanName}", with: cleanName)
        output = output.replacingOccurrences(of: "{Counter}", with: counter)
        output = output.replacingOccurrences(of: "{Ext}", with: ext.lowercased())

        if let resolution {
            output = output.replacingOccurrences(of: "{Resolution}", with: resolution)
        } else {
            output = output.replacingOccurrences(of: "_{Resolution}", with: "")
            output = output.replacingOccurrences(of: "-{Resolution}", with: "")
            output = output.replacingOccurrences(of: "{Resolution}", with: "")
        }

        // Collapse trailing/duplicate separators left if optional tokens were empty.
        while output.contains("__") { output = output.replacingOccurrences(of: "__", with: "_") }
        return output.trimmingCharacters(in: CharacterSet(charactersIn: "_- "))
    }

    private static func cleanSlug(_ input: String) -> String {
        let folded = input.folding(options: [.diacriticInsensitive, .widthInsensitive], locale: .current)
        let allowed = CharacterSet.alphanumerics
        var tokens: [String] = []
        var current = ""
        for scalar in folded.unicodeScalars {
            if allowed.contains(scalar) {
                current.unicodeScalars.append(scalar)
            } else if !current.isEmpty {
                tokens.append(current)
                current = ""
            }
        }
        if !current.isEmpty { tokens.append(current) }
        return tokens.joined(separator: "_")
    }

    private static func sanitizeFilenameComponent(_ raw: String) -> String {
        raw.replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .replacingOccurrences(of: "\0", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func paddedCounter(_ value: Int, width: Int) -> String {
        let raw = String(value)
        if raw.count >= width { return raw }
        return String(repeating: "0", count: width - raw.count) + raw
    }

    private static func resolveResolutionTag(of url: URL) async -> String? {
        switch MetadataFileKind.detect(for: url) {
        case .image:
            guard let inspection = try? ImageInspector().inspect(url: url),
                inspection.pixelSize.width > 0, inspection.pixelSize.height > 0
            else { return nil }
            return "\(Int(inspection.pixelSize.width))x\(Int(inspection.pixelSize.height))"
        case .video:
            guard let inv = try? await MediaInspector().inventory(of: url),
                let item = inv["track.dimensions"] ?? inv["video.dimensions"]
            else { return nil }
            return item.value.replacingOccurrences(of: " ", with: "")
        case .audio, .pdf, .other:
            return nil
        }
    }
}
