import AppCore
#if os(macOS)
    import AppKit
#endif
import Foundation
import Observation
import QuickLook
import SwiftUI
import UniformTypeIdentifiers

/// Observable `@MainActor` state for previewing, executing, and undoing rule-based folder organization.
@MainActor
@Observable
public final class SmartFolderOrganizerViewModel {
    @ObservationIgnored private let relaunchGate: RelaunchGate?
    @ObservationIgnored private var currentTask: Task<Void, Never>?
    @ObservationIgnored private var lastReceiptFolderURL: URL?

    public var folderURL: URL?
    public var strategy: FolderOrganizeStrategy = .byFileType
    public var includeSubfolders = false

    public private(set) var plan: FolderOrganizePlan?
    public var selectedIDs: Set<UUID> = []
    public private(set) var lastReceipt: FolderOrganizeReceipt?
    private(set) var lastUndoResult: FolderOrganizeUndoResult?
    private(set) var lastPreviewToken: UUID?
    public private(set) var isWorking = false
    public private(set) var workingLabel = "Previewing folder rules…"
    public private(set) var statusMessage: String?
    public var error: String?

    public init(relaunchGate: RelaunchGate? = nil) {
        self.relaunchGate = relaunchGate
    }

    public var canPreview: Bool {
        !isWorking && folderURL != nil
    }

    public var selectedItems: [FolderOrganizeMoveItem] {
        plan?.items.filter { selectedIDs.contains($0.id) } ?? []
    }

    public var selectedCount: Int {
        selectedItems.count
    }

    public var selectedTotalBytes: Int64 {
        selectedItems.reduce(0) { $0 + $1.byteSize }
    }

    public var canOrganize: Bool {
        !isWorking && plan != nil && selectedCount > 0
    }

    public var canUndo: Bool {
        !isWorking && !(lastReceipt?.movedPairs.isEmpty ?? true)
    }

    public var allSelected: Bool {
        guard let plan, !plan.items.isEmpty else { return false }
        return selectedIDs.count == plan.items.count
    }

    // MARK: - Folder Selection

    @discardableResult
    public func setFolder(_ url: URL) -> Bool {
        guard !isWorking else { return false }
        guard validateFolder(url) else {
            error = "Choose or drop a folder, not an individual file."
            return false
        }
        if folderURL?.standardizedFileURL != url.standardizedFileURL {
            lastReceipt = nil
            lastReceiptFolderURL = nil
        }
        folderURL = url
        plan = nil
        selectedIDs = []
        lastUndoResult = nil
        lastPreviewToken = nil
        statusMessage = nil
        error = nil
        return true
    }

    public func receiveFolders(_ urls: [URL]) {
        guard !isWorking else { return }
        guard let folder = urls.first(where: { validateFolder($0) }) else {
            if !urls.isEmpty {
                error = "Choose or drop a folder to organize."
            }
            return
        }
        if setFolder(folder) {
            buildPreview()
        }
    }

    public func clearAll() {
        currentTask?.cancel()
        currentTask = nil
        folderURL = nil
        plan = nil
        selectedIDs = []
        lastReceipt = nil
        lastReceiptFolderURL = nil
        lastUndoResult = nil
        lastPreviewToken = nil
        statusMessage = nil
        error = nil
        isWorking = false
    }

    public func cancelWork() {
        currentTask?.cancel()
        currentTask = nil
        isWorking = false
    }

    public func cancelAndWait() async {
        currentTask?.cancel()
        await currentTask?.value
        currentTask = nil
        isWorking = false
    }

    func waitForCurrentTask() async {
        await currentTask?.value
    }

    // MARK: - Selection Controls

    public func toggleSelection(for itemID: UUID) {
        if selectedIDs.contains(itemID) {
            selectedIDs.remove(itemID)
        } else {
            selectedIDs.insert(itemID)
        }
    }

    public func selectAll() {
        guard let plan else { return }
        selectedIDs = Set(plan.items.map(\.id))
    }

    public func selectNone() {
        selectedIDs = []
    }

    public func setGroupSelection(_ groupName: String, isSelected: Bool) {
        guard let plan else { return }
        let groupIDs = plan.items.filter { $0.groupName == groupName }.map(\.id)
        if isSelected {
            selectedIDs.formUnion(groupIDs)
        } else {
            selectedIDs.subtract(groupIDs)
        }
    }

    public func isGroupFullySelected(_ groupName: String) -> Bool {
        guard let plan else { return false }
        let groupIDs = plan.items.filter { $0.groupName == groupName }.map(\.id)
        guard !groupIDs.isEmpty else { return false }
        return groupIDs.allSatisfy { selectedIDs.contains($0) }
    }

    // MARK: - Dry-Run Preview

    public func buildPreview() {
        guard !isWorking, let folder = folderURL else { return }
        error = nil
        workingLabel = "Previewing folder rules…"
        isWorking = true

        let selectedStrategy = strategy
        let recursive = includeSubfolders
        let gate = relaunchGate
        let token = gate?.beginIndependentWork()

        currentTask = Task { [weak self] in
            defer {
                if let token {
                    gate?.endIndependentWork(token)
                }
            }
            do {
                let nextPlan = try await SmartFolderOrganizer.plan(
                    folder: folder,
                    strategy: selectedStrategy,
                    includeSubfolders: recursive)
                try Task.checkCancellation()
                guard let self else { return }
                self.plan = nextPlan
                self.selectedIDs = Set(nextPlan.items.filter(\.isSelected).map(\.id))
                self.lastPreviewToken = UUID()
                self.isWorking = false
            } catch is CancellationError {
                self?.isWorking = false
            } catch {
                self?.error = error.localizedDescription
                self?.isWorking = false
            }
        }
    }

    // MARK: - Execute & Undo

    public func organizeSelected() {
        guard !isWorking, let currentPlan = plan else { return }
        let idsToMove = selectedIDs
        guard !idsToMove.isEmpty else {
            error = SmartFolderOrganizerError.nothingSelected.localizedDescription
            return
        }

        error = nil
        statusMessage = nil
        lastUndoResult = nil
        workingLabel = "Organizing files…"
        isWorking = true

        let gate = relaunchGate
        let token = gate?.beginIndependentWork()

        currentTask = Task { [weak self] in
            defer {
                if let token {
                    gate?.endIndependentWork(token)
                }
            }
            do {
                let receipt = try await SmartFolderOrganizer.execute(
                    plan: currentPlan,
                    selectedIDs: idsToMove)
                try Task.checkCancellation()
                guard let self else { return }
                self.lastReceipt = receipt
                self.lastReceiptFolderURL = currentPlan.rootURL
                let remainingItems = currentPlan.items.filter { !idsToMove.contains($0.id) }
                self.plan = FolderOrganizePlan(
                    rootURL: currentPlan.rootURL,
                    strategy: currentPlan.strategy,
                    items: remainingItems,
                    skippedHiddenOrSymlinkCount: currentPlan.skippedHiddenOrSymlinkCount)
                self.selectedIDs = []

                let movedCount = receipt.movedPairs.count
                let fileWord = movedCount == 1 ? "file" : "files"
                let dirCount = receipt.createdDirectories.count
                if dirCount > 0 {
                    let dirWord = dirCount == 1 ? "folder" : "folders"
                    self.statusMessage =
                        "Organized \(movedCount) \(fileWord) and created \(dirCount) \(dirWord)."
                } else {
                    self.statusMessage = "Organized \(movedCount) \(fileWord) without overwriting existing files."
                }
                self.isWorking = false
            } catch is CancellationError {
                self?.isWorking = false
            } catch {
                self?.error = error.localizedDescription
                self?.isWorking = false
            }
        }
    }

    public func undoLastOrganize() {
        guard !isWorking, let receipt = lastReceipt, !receipt.movedPairs.isEmpty else { return }

        error = nil
        statusMessage = nil
        lastUndoResult = nil
        workingLabel = "Undoing last organize…"
        isWorking = true

        let scopeFolder = lastReceiptFolderURL ?? folderURL
        let activeFolder = folderURL
        let currentStrategy = strategy
        let recursive = includeSubfolders
        let gate = relaunchGate
        let token = gate?.beginIndependentWork()

        currentTask = Task { [weak self] in
            let accessed = scopeFolder?.startAccessingSecurityScopedResource() ?? false
            defer {
                if accessed {
                    scopeFolder?.stopAccessingSecurityScopedResource()
                }
                if let token {
                    gate?.endIndependentWork(token)
                }
            }
            do {
                let undoResult = try await SmartFolderOrganizer.undo(receipt: receipt)
                try Task.checkCancellation()

                var refreshedPlan: FolderOrganizePlan?
                if let activeFolder {
                    refreshedPlan = try? await SmartFolderOrganizer.plan(
                        folder: activeFolder,
                        strategy: currentStrategy,
                        includeSubfolders: recursive)
                }

                guard let self else { return }
                self.lastReceipt = nil
                self.lastReceiptFolderURL = nil
                self.lastUndoResult = undoResult
                if let refreshedPlan {
                    self.plan = refreshedPlan
                    self.selectedIDs = Set(refreshedPlan.items.filter(\.isSelected).map(\.id))
                }

                let fileWord = undoResult.restoredCount == 1 ? "file" : "files"
                if undoResult.removedEmptyDirectoryCount > 0 {
                    let dirWord = undoResult.removedEmptyDirectoryCount == 1 ? "folder" : "folders"
                    self.statusMessage =
                        "Restored \(undoResult.restoredCount) \(fileWord) and removed "
                        + "\(undoResult.removedEmptyDirectoryCount) empty \(dirWord)."
                } else {
                    self.statusMessage =
                        "Restored \(undoResult.restoredCount) \(fileWord) to their original locations."
                }
                self.isWorking = false
            } catch is CancellationError {
                self?.isWorking = false
            } catch {
                self?.error = error.localizedDescription
                self?.isWorking = false
            }
        }
    }

    // MARK: - Helpers

    private func validateFolder(_ url: URL) -> Bool {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
    }
}

private struct OrganizeSummaryCardItem: Identifiable {
    let groupName: String
    let count: Int
    let totalBytes: Int64
    var id: String { groupName }
}

private struct OrganizePreviewGroup: Identifiable {
    let groupName: String
    let items: [FolderOrganizeMoveItem]
    let totalCount: Int
    let totalBytes: Int64
    var id: String { groupName }
}

/// Interactive dry-run folder organizer workspace with selectable grouped moves and full Undo.
public struct SmartFolderOrganizerView: View {
    @Bindable private var model: SmartFolderOrganizerViewModel
    private let tint: Color
    @Environment(\.studioDensity) private var density
    @Environment(\.studioToast) private var studioToast
    @State private var isPickingFolder = false
    @State private var isConfirmingOrganize = false
    @State private var isDropTargeted = false
    @State private var previewURL: URL?
    @State private var showAllItems = false

    private let initialDisplayLimit = 200

    public init(model: SmartFolderOrganizerViewModel, tint: Color = .indigo) {
        self.model = model
        self.tint = tint
    }

    public var body: some View {
        Group {
            if model.folderURL == nil && model.lastReceipt == nil {
                emptyState
            } else {
                organizerForm
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .tint(tint)
        .safeAreaBar(edge: .bottom) {
            if model.folderURL != nil || model.lastReceipt != nil {
                bottomBar.padding(.horizontal).padding(.vertical, 12)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard let first = urls.first else { return false }
            let accepted = model.setFolder(first)
            if accepted {
                model.buildPreview()
            }
            return accepted
        } isTargeted: { targeted in
            isDropTargeted = targeted
        }
        #if os(iOS)
            .navigationTitle("Organize Folder")
        #endif
        .studioFileImporter(
            isPresented: $isPickingFolder,
            allowedContentTypes: [.folder]
        ) { result in
            if case .success(let folder) = result {
                if model.setFolder(folder) {
                    model.buildPreview()
                }
            }
        }
        .confirmationDialog(
            "Organize Selected Files?",
            isPresented: $isConfirmingOrganize,
            titleVisibility: .visible
        ) {
            let count = model.selectedCount
            let fileWord = count == 1 ? "File" : "Files"
            Button("Organize \(count) \(fileWord)") {
                model.organizeSelected()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            let count = model.selectedCount
            let fileWord = count == 1 ? "file" : "files"
            let bytes = ByteCountFormatter.string(fromByteCount: model.selectedTotalBytes, countStyle: .file)
            let folderName = model.folderURL?.lastPathComponent ?? "the selected folder"
            Text(
                "Moves \(count) \(fileWord) (\(bytes)) into organized subfolders inside \(folderName). "
                    + "Existing files are never overwritten, and you can revert everything with Undo Last Organize.")
        }
        .quickLookPreview($previewURL)
        .onChange(of: model.strategy) {
            if model.folderURL != nil {
                model.buildPreview()
            }
        }
        .onChange(of: model.includeSubfolders) {
            if model.folderURL != nil {
                model.buildPreview()
            }
        }
        .onChange(of: model.plan) {
            showAllItems = false
        }
        .onChange(of: model.lastPreviewToken) { _, newToken in
            guard newToken != nil, let plan = model.plan else { return }
            if plan.items.isEmpty {
                StudioHaptics.success()
                studioToast?.show(
                    "Nothing to move · Folder already matches rules",
                    systemImage: "checkmark.circle.fill",
                    tint: .green
                )
            } else {
                let count = plan.items.count
                let fileWord = count == 1 ? "file" : "files"
                StudioHaptics.selection()
                studioToast?.show(
                    "Preview ready · \(count) \(fileWord) to organize",
                    systemImage: "checkmark.circle.fill",
                    tint: tint
                )
            }
        }
        .onChange(of: model.lastReceipt) { _, newReceipt in
            guard let newReceipt, !newReceipt.movedPairs.isEmpty else { return }
            let count = newReceipt.movedPairs.count
            let fileWord = count == 1 ? "file" : "files"
            StudioHaptics.success()
            studioToast?.show(
                "Organized \(count) \(fileWord)",
                systemImage: "checkmark.circle.fill",
                tint: .green,
                duration: .seconds(4.0),
                actionLabel: "Undo",
                onAction: { model.undoLastOrganize() }
            )
        }
        .onChange(of: model.lastUndoResult) { _, undoResult in
            guard let undoResult else { return }
            let count = undoResult.restoredCount
            let fileWord = count == 1 ? "file" : "files"
            StudioHaptics.success()
            studioToast?.show(
                "Restored \(count) \(fileWord)",
                systemImage: "arrow.uturn.backward.circle.fill",
                tint: tint
            )
        }
    }

    // MARK: - Empty State

    private var emptyState: some View {
        VStack {
            Spacer(minLength: 16)
            VStack(spacing: density.sectionSpacing) {
                StudioHeroDropCanvas(
                    title: "Organize a Folder Safely",
                    subtitle:
                        "Preview moves by category or date before touching any file, "
                        + "with automatic collision safety and one-click undo.",
                    systemImage: "folder.badge.gearshape",
                    tint: tint,
                    badges: ["Category", "Date YYYY/MM", "Dry-Run", "1-Click Undo"],
                    primaryButtonTitle: "Choose Folder…",
                    isTargeted: isDropTargeted,
                    onPrimaryAction: { isPickingFolder = true }
                )
                .frame(maxWidth: 620)

                if let error = model.error {
                    errorBanner(error)
                        .padding(.horizontal, density.cardPadding)
                        .padding(.vertical, density.rowVerticalPadding + 2)
                        .frame(maxWidth: 620, alignment: .leading)
                        .studioGlassSurface(cornerRadius: density.cardCornerRadius, tint: .red)
                }
            }
            .padding(density.cardPadding)
            Spacer(minLength: 16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "xmark.octagon.fill")
                    .foregroundStyle(.red)
                    .accessibilityHidden(true)
                Text(message)
                    .font(.callout)
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .accessibilityElement(children: .combine)

            Button("Dismiss") {
                model.error = nil
            }
            .buttonStyle(.borderless)
            .font(.caption.weight(.semibold))
            #if os(macOS)
                .help("Dismiss error")
            #endif
        }
    }

    private var organizerForm: some View {
        Form {
            if let receipt = model.lastReceipt, !receipt.movedPairs.isEmpty {
                undoBannerSection(receipt)
            }

            folderSection
            strategySection

            if let message = model.statusMessage {
                Section {
                    Label(message, systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                }
            }

            if let error = model.error {
                Section {
                    errorBanner(error)
                }
            }

            if model.isWorking {
                workingProgressSection
            }

            if let plan = model.plan {
                if plan.items.isEmpty {
                    emptyPlanSection(plan)
                } else {
                    summarySection(plan)
                    previewSection(plan)
                }
            }
        }
        .formStyle(.grouped)
    }

    private var workingProgressSection: some View {
        Section {
            HStack(spacing: 12) {
                ProgressView()
                    .controlSize(.small)
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.workingLabel)
                        .font(.callout.weight(.semibold))
                    Text("Inspecting rules without touching files until you confirm.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(density.cardPadding)
            .studioGlassSurface(cornerRadius: density.cardCornerRadius, tint: tint)
            .listRowInsets(EdgeInsets(top: 6, leading: 6, bottom: 6, trailing: 6))
            .listRowBackground(Color.clear)
        }
    }

    private func emptyPlanSection(_ plan: FolderOrganizePlan) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.title2)
                        .foregroundStyle(.green)
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 4) {
                        Text("Nothing to move · Folder already matches rules")
                            .font(.headline)
                            .foregroundStyle(.primary)
                        Text(
                            "Everything in \(plan.rootURL.lastPathComponent) is already organized for "
                                + "\(plan.strategy.title)."
                        )
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }

                if plan.skippedHiddenOrSymlinkCount > 0 {
                    let skipped = plan.skippedHiddenOrSymlinkCount
                    let itemWord = skipped == 1 ? "item" : "items"
                    Label(
                        "Skipped \(skipped) hidden or symlink \(itemWord) for safety.",
                        systemImage: "shield.checkmark"
                    )
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                }
            }
            .padding(density.cardPadding)
            .studioGlassSurface(cornerRadius: density.cardCornerRadius, tint: .green)
            .listRowInsets(EdgeInsets(top: 6, leading: 6, bottom: 6, trailing: 6))
            .listRowBackground(Color.clear)
            .accessibilityElement(children: .combine)
        }
    }

    // MARK: - Undo Banner

    private func undoBannerSection(_ receipt: FolderOrganizeReceipt) -> some View {
        Section {
            let count = receipt.movedPairs.count
            let fileWord = count == 1 ? "file" : "files"
            let dirCount = receipt.createdDirectories.count
            HStack(spacing: 12) {
                Image(systemName: "arrow.uturn.backward.circle.fill")
                    .font(.title2)
                    .foregroundStyle(tint)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Organized \(count) \(fileWord)")
                        .font(.headline.monospacedDigit())
                    if dirCount > 0 {
                        let dirWord = dirCount == 1 ? "folder" : "folders"
                        Text(
                            "Undo restores every file to its original path and cleans up "
                                + "\(dirCount) empty \(dirWord).")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Undo restores every file back to its original path without overwriting.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer(minLength: 8)

                Button("Undo Last Organize") {
                    model.undoLastOrganize()
                }
                .buttonStyle(.borderedProminent)
                .disabled(!model.canUndo)
            }
            .padding(.vertical, 4)
        }
    }

    // MARK: - Folder Target

    private var folderSection: some View {
        Section("Folder to Organize") {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: model.folderURL == nil ? "folder.badge.plus" : "folder.fill")
                        .font(.title3)
                        .foregroundStyle(tint)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(model.folderURL?.lastPathComponent ?? "No Folder Selected")
                            .font(.headline)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        if let url = model.folderURL {
                            Text(url.deletingLastPathComponent().path)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.head)
                        } else {
                            Text("Drop a folder here or choose one to preview moves safely.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 0)
                }

                HStack(spacing: 8) {
                    Button(model.folderURL == nil ? "Choose Folder…" : "Change Folder…") {
                        isPickingFolder = true
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(model.isWorking)

                    #if os(macOS)
                        if let url = model.folderURL {
                            Button {
                                NSWorkspace.shared.activateFileViewerSelecting([url])
                            } label: {
                                Image(systemName: "folder")
                            }
                            .buttonStyle(.borderless)
                            .help("Reveal in Finder")
                            .accessibilityLabel("Reveal \(url.lastPathComponent) in Finder")
                        }
                    #endif
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(isDropTargeted ? tint.opacity(0.14) : Color.secondary.opacity(0.08))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(
                        isDropTargeted ? tint : Color.secondary.opacity(0.22),
                        style: StrokeStyle(
                            lineWidth: isDropTargeted ? 2 : 1,
                            dash: model.folderURL == nil ? [5] : []
                        )
                    )
            )
            .padding(.vertical, 4)
        }
    }

    // MARK: - Strategy & Options

    private var strategySection: some View {
        Section("Organize Rules") {
            VStack(alignment: .leading, spacing: 8) {
                Picker("Strategy", selection: $model.strategy) {
                    ForEach(FolderOrganizeStrategy.allCases) { strategy in
                        Text(strategy.title).tag(strategy)
                    }
                }
                .pickerStyle(.segmented)
                .disabled(model.isWorking)

                Text(model.strategy.summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 2)

            Toggle(isOn: $model.includeSubfolders) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Include subfolders")
                    Text("Also scan files inside nested folders; hidden files, symlinks, and packages are skipped.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .disabled(model.isWorking)
        }
    }

    // MARK: - Summary Cards

    private func summarySection(_ plan: FolderOrganizePlan) -> some View {
        let cards = plan.groupSummaries.map {
            OrganizeSummaryCardItem(groupName: $0.groupName, count: $0.count, totalBytes: $0.totalBytes)
        }

        return Section("Dry-Run Summary") {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    let count = plan.items.count
                    let fileWord = count == 1 ? "file" : "files"
                    let bytes = ByteCountFormatter.string(fromByteCount: plan.totalBytes, countStyle: .file)
                    Text("\(count) \(fileWord) to organize (\(bytes))")
                        .font(.headline.monospacedDigit())
                    Text("No files have been moved yet — review destinations below before organizing.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                if plan.collisionCount > 0 {
                    let word = plan.collisionCount == 1 ? "collision" : "collisions"
                    Text("\(plan.collisionCount) \(word) auto-renamed")
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.orange.opacity(0.16), in: .capsule)
                        .foregroundStyle(.orange)
                }
            }

            if !cards.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(cards) { card in
                            summaryCard(card)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }

            if plan.skippedHiddenOrSymlinkCount > 0 {
                let skipped = plan.skippedHiddenOrSymlinkCount
                let itemWord = skipped == 1 ? "item" : "items"
                Label(
                    "Skipped \(skipped) hidden or symlink \(itemWord) for safety.",
                    systemImage: "shield.checkmark"
                )
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            }
        }
    }

    private func summaryCard(_ card: OrganizeSummaryCardItem) -> some View {
        let fileWord = card.count == 1 ? "file" : "files"
        let formattedSize = ByteCountFormatter.string(fromByteCount: card.totalBytes, countStyle: .file)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: "folder.fill")
                    .foregroundStyle(tint)
                    .accessibilityHidden(true)
                Text(card.groupName)
                    .font(.callout.weight(.semibold))
                    .lineLimit(1)
            }
            Text("\(card.count) \(fileWord) · \(formattedSize)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(Color.secondary.opacity(0.09), in: RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(Color.secondary.opacity(0.18), lineWidth: 1)
        )
        .accessibilityElement(children: .combine)
    }

    // MARK: - Grouped Dry-Run Preview

    @ViewBuilder
    private func previewSection(_ plan: FolderOrganizePlan) -> some View {
        let groups = groupedItems(from: plan)

        Section {
            if plan.items.isEmpty {
                Text("Nothing to move · Folder already matches rules.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 4)
            } else {
                HStack(spacing: 12) {
                    Text("\(model.selectedCount) of \(plan.items.count) selected")
                        .font(.caption.weight(.medium).monospacedDigit())
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Select All") {
                        StudioHaptics.selection()
                        model.selectAll()
                    }
                    .font(.caption.weight(.medium))
                    .buttonStyle(.borderless)
                    .disabled(model.isWorking || model.allSelected)

                    Button("Select None") {
                        StudioHaptics.selection()
                        model.selectNone()
                    }
                    .font(.caption.weight(.medium))
                    .buttonStyle(.borderless)
                    .disabled(model.isWorking || model.selectedCount == 0)
                }

                let displayedGroups = limitedGroups(groups)
                ForEach(displayedGroups) { group in
                    groupHeaderRow(group)
                    ForEach(group.items) { item in
                        moveItemRow(item)
                    }
                }

                if !showAllItems && plan.items.count > initialDisplayLimit {
                    Button("Show All \(plan.items.count) Planned Moves") {
                        StudioHaptics.selection()
                        showAllItems = true
                    }
                    .monospacedDigit()
                }
            }
        } header: {
            Text("Planned Moves (\(plan.items.count))")
        }
    }

    private func groupHeaderRow(_ group: OrganizePreviewGroup) -> some View {
        let isFullySelected = model.isGroupFullySelected(group.groupName)
        let bytes = ByteCountFormatter.string(fromByteCount: group.totalBytes, countStyle: .file)
        let fileWord = group.totalCount == 1 ? "file" : "files"

        return HStack(spacing: 8) {
            Image(systemName: "folder.fill")
                .font(.caption)
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            Text(group.groupName)
                .font(.subheadline.weight(.semibold))
            Text("\(group.totalCount) \(fileWord) · \(bytes)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            Spacer()
            Button(isFullySelected ? "Deselect Group" : "Select Group") {
                StudioHaptics.selection()
                model.setGroupSelection(group.groupName, isSelected: !isFullySelected)
            }
            .font(.caption2.weight(.medium))
            .buttonStyle(.borderless)
            .disabled(model.isWorking)
        }
        .padding(.top, 4)
    }

    private func moveItemRow(_ item: FolderOrganizeMoveItem) -> some View {
        let isSelected = model.selectedIDs.contains(item.id)
        let formattedSize = ByteCountFormatter.string(fromByteCount: item.byteSize, countStyle: .file)

        return HStack(spacing: 10) {
            Button {
                StudioHaptics.selection()
                model.toggleSelection(for: item.id)
            } label: {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isSelected ? tint : Color.secondary)
            }
            .buttonStyle(.borderless)
            .disabled(model.isWorking)
            #if os(macOS)
                .help(isSelected ? "Deselect \(item.fileName)" : "Select \(item.fileName)")
            #endif
            .accessibilityLabel(isSelected ? "Deselect \(item.fileName)" : "Select \(item.fileName)")
            .accessibilityAddTraits(isSelected ? .isSelected : [])

            VStack(alignment: .leading, spacing: 2) {
                Text(item.fileName)
                    .font(.callout)
                    .lineLimit(1)
                    .truncationMode(.middle)

                HStack(spacing: 6) {
                    Text("→ \(item.groupName)/\(item.destinationFileName)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Text(formattedSize)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)

                    if item.hadCollisionResolved {
                        Text("Renamed")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Color.orange.opacity(0.16), in: .capsule)
                            .foregroundStyle(.orange)
                    }
                }
            }

            Spacer(minLength: 8)

            Button {
                previewURL = item.sourceURL
            } label: {
                Image(systemName: "eye")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .help("Quick Look")
            .accessibilityLabel("Quick Look \(item.fileName)")

            #if os(macOS)
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([item.sourceURL])
                    StudioHaptics.selection()
                    studioToast?.show(
                        "Revealed \(item.fileName) in Finder",
                        systemImage: "folder",
                        tint: .secondary
                    )
                } label: {
                    Image(systemName: "folder")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .help("Reveal in Finder")
                .accessibilityLabel("Reveal \(item.fileName) in Finder")
            #endif
        }
    }

    private func groupedItems(from plan: FolderOrganizePlan) -> [OrganizePreviewGroup] {
        let grouped = Dictionary(grouping: plan.items, by: \.groupName)
        return plan.groupSummaries.compactMap { summary in
            guard let items = grouped[summary.groupName], !items.isEmpty else { return nil }
            return OrganizePreviewGroup(
                groupName: summary.groupName,
                items: items,
                totalCount: summary.count,
                totalBytes: summary.totalBytes)
        }
    }

    private func limitedGroups(_ groups: [OrganizePreviewGroup]) -> [OrganizePreviewGroup] {
        guard !showAllItems else { return groups }
        var remaining = initialDisplayLimit
        var result: [OrganizePreviewGroup] = []
        for group in groups {
            guard remaining > 0 else { break }
            let slice = Array(group.items.prefix(remaining))
            remaining -= slice.count
            result.append(
                OrganizePreviewGroup(
                    groupName: group.groupName,
                    items: slice,
                    totalCount: group.totalCount,
                    totalBytes: group.totalBytes))
        }
        return result
    }

    // MARK: - Bottom Bar

    @ViewBuilder
    private var bottomBar: some View {
        HStack(spacing: 10) {
            if model.isWorking {
                ProgressView().controlSize(.small)
                Text(model.workingLabel)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Cancel", role: .cancel) {
                    StudioHaptics.selection()
                    model.cancelWork()
                }
                .keyboardShortcut(.cancelAction)
            } else {
                let count = model.selectedCount
                let fileWord = count == 1 ? "File" : "Files"
                let organizeTitle = count > 0 ? "Organize \(count) \(fileWord)" : "Organize Files"

                Button(organizeTitle) {
                    isConfirmingOrganize = true
                }
                .monospacedDigit()
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.return, modifiers: .command)
                #if os(macOS)
                    .help("Review and organize selected files (⌘↩)")
                #endif
                .disabled(!model.canOrganize)

                Button {
                    StudioHaptics.lightImpact()
                    model.buildPreview()
                } label: {
                    Label("Refresh Preview", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                #if os(macOS)
                    .help("Rebuild dry-run preview")
                #endif
                .disabled(!model.canPreview)

                Spacer()

                if model.folderURL != nil || model.lastReceipt != nil {
                    Button("Clear", role: .destructive) {
                        StudioHaptics.selection()
                        model.clearAll()
                    }
                    .buttonStyle(.borderless)
                }
            }
        }
    }
}
