import AppCore
#if os(macOS)
    import AppKit
#endif
import Foundation
import Observation
import QuickLook
import SwiftUI
import UniformTypeIdentifiers

extension FolderDiffStatus {
    var tintColor: Color {
        switch self {
        case .onlyInLeft: .blue
        case .onlyInRight: .purple
        case .modified: .orange
        case .identical: .green
        }
    }
}

/// Toast payload emitted after safe copy or Trash actions finish in `FolderDiffViewModel`.
struct FolderDiffToast: Equatable, Sendable {
    let id: UUID
    let title: String
    let systemImage: String
    let isTrash: Bool
}

/// Observable `@MainActor` state for comparing two folders and executing safe, duplicate-free merge actions.
@MainActor
@Observable
public final class FolderDiffViewModel {
    @ObservationIgnored private let relaunchGate: RelaunchGate?
    @ObservationIgnored private let trasher: any FileTrasher
    @ObservationIgnored private var currentTask: Task<Void, Never>?

    public var leftFolderURL: URL?
    public var rightFolderURL: URL?
    public var verifySameSizeWithHash = true
    public var selectedFilter: FolderDiffStatus?

    public private(set) var report: FolderDiffReport?
    public private(set) var isWorking = false
    public private(set) var workingLabel = "Comparing folders…"
    public private(set) var scannedFileCount = 0
    public private(set) var statusMessage: String?
    private(set) var lastToast: FolderDiffToast?
    public var error: String?

    public init(
        relaunchGate: RelaunchGate? = nil,
        trasher: any FileTrasher = SystemFileTrasher()
    ) {
        self.relaunchGate = relaunchGate
        self.trasher = trasher
    }

    public var canCompare: Bool {
        !isWorking && leftFolderURL != nil && rightFolderURL != nil
    }

    public var canSwap: Bool {
        !isWorking && (leftFolderURL != nil || rightFolderURL != nil)
    }

    public var filteredEntries: [FolderDiffEntry] {
        report?.entries(for: selectedFilter) ?? []
    }

    public var leftOnlyEntries: [FolderDiffEntry] {
        report?.onlyInLeftEntries ?? []
    }

    public var leftOnlyTotalBytes: Int64 {
        report?.onlyInLeftBytes ?? 0
    }

    public var identicalRightEntries: [FolderDiffEntry] {
        report?.identicalEntries ?? []
    }

    public var identicalRightTotalBytes: Int64 {
        report?.identicalBytes ?? 0
    }

    // MARK: - Folder Selection

    @discardableResult
    public func setLeftFolder(_ url: URL) -> Bool {
        guard !isWorking else { return false }
        guard validateFolder(url) else {
            error = "Choose or drop a folder, not an individual file."
            return false
        }
        leftFolderURL = url
        report = nil
        selectedFilter = nil
        statusMessage = nil
        error = nil
        return true
    }

    @discardableResult
    public func setRightFolder(_ url: URL) -> Bool {
        guard !isWorking else { return false }
        guard validateFolder(url) else {
            error = "Choose or drop a folder, not an individual file."
            return false
        }
        rightFolderURL = url
        report = nil
        selectedFilter = nil
        statusMessage = nil
        error = nil
        return true
    }

    public func receiveFolders(_ urls: [URL]) {
        guard !isWorking else { return }
        let folders = urls.filter { validateFolder($0) }
        guard !folders.isEmpty else {
            if !urls.isEmpty {
                error = "Choose or drop folders to compare."
            }
            return
        }
        if folders.count >= 2 {
            leftFolderURL = folders[0]
            rightFolderURL = folders[1]
        } else if leftFolderURL == nil {
            leftFolderURL = folders[0]
        } else if rightFolderURL == nil {
            rightFolderURL = folders[0]
        } else {
            leftFolderURL = folders[0]
        }
        report = nil
        selectedFilter = nil
        statusMessage = nil
        error = nil
    }

    public func swapFolders() {
        guard canSwap else { return }
        let previousLeft = leftFolderURL
        leftFolderURL = rightFolderURL
        rightFolderURL = previousLeft
        report = nil
        selectedFilter = nil
        statusMessage = nil
        error = nil
    }

    public func clearAll() {
        currentTask?.cancel()
        currentTask = nil
        leftFolderURL = nil
        rightFolderURL = nil
        report = nil
        selectedFilter = nil
        scannedFileCount = 0
        statusMessage = nil
        lastToast = nil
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

    // MARK: - Comparison

    public func compareFolders() {
        guard !isWorking, let left = leftFolderURL, let right = rightFolderURL else { return }
        if left.resolvingSymlinksInPath().standardizedFileURL == right.resolvingSymlinksInPath().standardizedFileURL {
            error = FolderDiffError.sameFolder.localizedDescription
            return
        }

        error = nil
        statusMessage = nil
        scannedFileCount = 0
        workingLabel = "Comparing folders…"
        isWorking = true

        let verifyHash = verifySameSizeWithHash
        let gate = relaunchGate
        let token = gate?.beginIndependentWork()
        let onProgress: @Sendable (Int) -> Void = { [weak self] count in
            Task { @MainActor in
                self?.scannedFileCount = count
            }
        }

        currentTask = Task { [weak self] in
            defer {
                if let token {
                    gate?.endIndependentWork(token)
                }
            }
            do {
                let result = try await Self.runDetached {
                    try FolderDiffAnalyzer.compare(
                        left: left,
                        right: right,
                        verifySameSizeWithHash: verifyHash,
                        progress: onProgress)
                }
                try Task.checkCancellation()
                guard let self else { return }
                self.report = result
                self.selectedFilter = nil
                let diffCount = result.onlyInLeftCount + result.onlyInRightCount + result.modifiedCount
                if diffCount == 0 {
                    self.lastToast = FolderDiffToast(
                        id: UUID(),
                        title: "Folders match · 0 differences",
                        systemImage: "checkmark.circle.fill",
                        isTrash: false
                    )
                } else {
                    let diffWord = diffCount == 1 ? "difference" : "differences"
                    self.lastToast = FolderDiffToast(
                        id: UUID(),
                        title: "Comparison complete · \(diffCount) \(diffWord)",
                        systemImage: "checkmark.circle.fill",
                        isTrash: false
                    )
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

    // MARK: - Safe Merge Actions

    /// Copies Left-only files into Right without ever overwriting existing files.
    public func copyLeftOnlyToRight() {
        guard !isWorking, let currentReport = report else { return }
        let entries = currentReport.onlyInLeftEntries
        guard !entries.isEmpty else { return }

        let destinationRoot = currentReport.rightRoot
        error = nil
        statusMessage = nil
        workingLabel = "Copying missing files…"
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
                let copiedURLs = try await Self.runDetached {
                    try FolderDiffAnalyzer.copyMissingFiles(entries, to: destinationRoot)
                }
                try Task.checkCancellation()
                guard let self else { return }
                self.report = currentReport.markingCopiedToRight(
                    copiedURLs: copiedURLs,
                    destinationRoot: destinationRoot)
                if copiedURLs.isEmpty {
                    self.statusMessage =
                        "All Left-only files already exist in Right — nothing was overwritten."
                    self.lastToast = FolderDiffToast(
                        id: UUID(),
                        title: "No missing files to copy",
                        systemImage: "checkmark.circle.fill",
                        isTrash: false
                    )
                } else {
                    let count = copiedURLs.count
                    let fileWord = count == 1 ? "file" : "files"
                    self.statusMessage =
                        "Copied \(count) missing \(fileWord) to Right without overwriting existing files."
                    self.lastToast = FolderDiffToast(
                        id: UUID(),
                        title: "Copied \(count) missing \(fileWord) to Right",
                        systemImage: "checkmark.circle.fill",
                        isTrash: false
                    )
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

    /// Moves identical Right copies to Trash via `FileTrasher`, strictly keeping Left originals untouched.
    public func moveIdenticalRightCopiesToTrash() {
        guard !isWorking, let currentReport = report else { return }
        let targets = currentReport.identicalEntries.compactMap { entry -> URL? in
            guard let rightURL = entry.rightURL, let leftURL = entry.leftURL else { return nil }
            let resolvedLeft = leftURL.resolvingSymlinksInPath().standardizedFileURL
            let resolvedRight = rightURL.resolvingSymlinksInPath().standardizedFileURL
            guard resolvedLeft != resolvedRight else { return nil }
            return rightURL
        }
        guard !targets.isEmpty else { return }

        error = nil
        statusMessage = nil
        workingLabel = "Moving identical copies to Trash…"
        isWorking = true

        let trasher = self.trasher
        let gate = relaunchGate
        let token = gate?.beginIndependentWork()

        currentTask = Task { [weak self] in
            defer {
                if let token {
                    gate?.endIndependentWork(token)
                }
            }
            do {
                let summary = try await CleanerTrashService.moveToTrash(urls: targets, trasher: trasher)
                try Task.checkCancellation()
                let removedPaths = Set(targets.map { $0.standardizedFileURL.path })
                let count = removedPaths.count
                let copyWord = count == 1 ? "copy" : "copies"
                let reclaimed = ByteCountFormatter.string(
                    fromByteCount: summary.reclaimedBytes, countStyle: .file)
                guard let self else { return }
                self.report = currentReport.removingTrashedRightCopies(standardizedPaths: removedPaths)
                self.statusMessage = "\(summary.statusText) Left originals stayed untouched."
                self.lastToast = FolderDiffToast(
                    id: UUID(),
                    title: "Moved \(count) identical \(copyWord) (\(reclaimed)) to Trash",
                    systemImage: "trash",
                    isTrash: true
                )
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

    private static func runDetached<T: Sendable>(
        _ operation: @escaping @Sendable () throws -> T
    ) async throws -> T {
        let work = Task.detached(priority: .userInitiated) {
            try operation()
        }
        return try await withTaskCancellationHandler {
            try await work.value
        } onCancel: {
            work.cancel()
        }
    }
}

private enum FolderPickSide {
    case left
    case right
}

/// Interactive folder diff and duplicate-free merge preview workspace for macOS and iOS.
public struct FolderDiffView: View {
    @Bindable private var model: FolderDiffViewModel
    @Environment(\.studioDensity) private var density
    @Environment(\.studioToast) private var studioToast
    @State private var pickingSide: FolderPickSide?
    @State private var isShowingFolderImporter = false
    @State private var isConfirmingCopy = false
    @State private var isConfirmingTrash = false
    @State private var isHeroDropTargeted = false
    @State private var isLeftDropTargeted = false
    @State private var isRightDropTargeted = false
    @State private var previewURL: URL?
    @State private var showAllEntries = false
    @State private var searchText = ""
    @FocusState private var isSearchFocused: Bool

    private let initialDisplayLimit = 200

    public init(model: FolderDiffViewModel) {
        self.model = model
    }

    private var showsHeroEmptyState: Bool {
        model.leftFolderURL == nil && model.rightFolderURL == nil && model.report == nil
    }

    private var trimmedQuery: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public var body: some View {
        Group {
            if showsHeroEmptyState {
                emptyState
            } else {
                diffForm
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .tint(CleanerAction.folderDiff.color)
        .safeAreaBar(edge: .bottom) {
            if !showsHeroEmptyState {
                bottomBar.padding(.horizontal).padding(.vertical, 12)
            }
        }
        #if os(iOS)
            .navigationTitle(CleanerAction.folderDiff.title)
        #endif
        .studioFileImporter(
            isPresented: $isShowingFolderImporter,
            allowedContentTypes: [.folder],
            allowsMultipleSelection: false
        ) { result in
            let side = pickingSide
            pickingSide = nil
            if case .success(let urls) = result, let url = urls.first {
                switch side {
                case .left:
                    model.setLeftFolder(url)
                case .right:
                    model.setRightFolder(url)
                case nil:
                    break
                }
            }
        }
        .confirmationDialog(
            "Copy Left-Only Files to Right?",
            isPresented: $isConfirmingCopy,
            titleVisibility: .visible
        ) {
            let count = model.leftOnlyEntries.count
            let fileWord = count == 1 ? "File" : "Files"
            Button("Copy \(count) \(fileWord) to Right") {
                model.copyLeftOnlyToRight()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            let count = model.leftOnlyEntries.count
            let fileWord = count == 1 ? "file" : "files"
            let bytes = ByteCountFormatter.string(fromByteCount: model.leftOnlyTotalBytes, countStyle: .file)
            Text(
                "Copies \(count) missing \(fileWord) (\(bytes)) into Folder B (Right). "
                    + "Existing files in Right are never overwritten.")
        }
        .overlay {
            Color.clear
                .frame(width: 0, height: 0)
                .confirmationDialog(
                    "Move Identical Right Copies to Trash?",
                    isPresented: $isConfirmingTrash,
                    titleVisibility: .visible
                ) {
                    let count = model.identicalRightEntries.count
                    let copyWord = count == 1 ? "Copy" : "Copies"
                    Button("Move \(count) Right \(copyWord) to Trash", role: .destructive) {
                        model.moveIdenticalRightCopiesToTrash()
                    }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    let count = model.identicalRightEntries.count
                    let copyWord = count == 1 ? "copy" : "copies"
                    let bytes = ByteCountFormatter.string(
                        fromByteCount: model.identicalRightTotalBytes, countStyle: .file)
                    Text(
                        "Moves \(count) identical \(copyWord) (\(bytes)) from Folder B (Right) to Trash. "
                            + "Originals in Folder A (Left) stay untouched.")
                }
        }
        .quickLookPreview($previewURL)
        .onChange(of: model.selectedFilter) {
            showAllEntries = false
        }
        .onChange(of: model.report) { _, newReport in
            showAllEntries = false
            if newReport == nil {
                searchText = ""
            }
        }
        .onChange(of: model.lastToast) { _, newToast in
            guard let newToast else { return }
            StudioHaptics.success()
            studioToast?.show(
                newToast.title,
                systemImage: newToast.systemImage,
                tint: newToast.isTrash ? .orange : .green
            )
        }
    }

    // MARK: - Empty State

    private var emptyState: some View {
        VStack {
            Spacer(minLength: 16)
            VStack(spacing: density.sectionSpacing) {
                StudioHeroDropCanvas(
                    title: "Compare Two Folders Safely",
                    subtitle:
                        "Spot missing, modified, and identical files with SHA-256 verification. "
                        + "Copies never overwrite and cleanup only uses Trash.",
                    systemImage: CleanerAction.folderDiff.systemImage,
                    tint: CleanerAction.folderDiff.color,
                    badges: ["SHA-256", "Non-Overwriting Copy", "Trash Only"],
                    primaryButtonTitle: "Choose Left Folder…",
                    secondaryButtonTitle: "Choose Right Folder…",
                    isTargeted: isHeroDropTargeted,
                    onPrimaryAction: {
                        pickingSide = .left
                        isShowingFolderImporter = true
                    },
                    onSecondaryAction: {
                        pickingSide = .right
                        isShowingFolderImporter = true
                    }
                )
                .frame(maxWidth: 640)
                .dropDestination(for: URL.self) { urls, _ in
                    guard !urls.isEmpty else { return false }
                    model.receiveFolders(urls)
                    return true
                } isTargeted: { targeted in
                    isHeroDropTargeted = targeted
                }

                if let error = model.error {
                    errorBanner(error)
                        .padding(.horizontal, density.cardPadding)
                        .padding(.vertical, density.rowVerticalPadding + 2)
                        .frame(maxWidth: 640, alignment: .leading)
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

    private var diffForm: some View {
        Form {
            foldersSection
            optionsSection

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

            if model.isWorking && model.report == nil {
                comparingProgressSection
            } else if let report = model.report {
                if report.onlyInLeftCount == 0 && report.onlyInRightCount == 0 && report.modifiedCount == 0 {
                    identicalFoldersSection(report)
                }
                summaryAndActionsSection(report)
                resultsSection(report)
            }
        }
        .formStyle(.grouped)
    }

    private var comparingProgressSection: some View {
        Section {
            HStack(spacing: 12) {
                ProgressView()
                    .controlSize(.small)
                VStack(alignment: .leading, spacing: 2) {
                    let label =
                        model.scannedFileCount > 0
                        ? "\(model.workingLabel) (\(model.scannedFileCount) files)"
                        : model.workingLabel
                    Text(label)
                        .font(.callout.weight(.semibold).monospacedDigit())
                    Text("Inspecting paths and verifying content locally.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(density.cardPadding)
            .studioGlassSurface(cornerRadius: density.cardCornerRadius, tint: CleanerAction.folderDiff.color)
            .listRowInsets(EdgeInsets(top: 6, leading: 6, bottom: 6, trailing: 6))
            .listRowBackground(Color.clear)
        }
    }

    private func identicalFoldersSection(_ report: FolderDiffReport) -> some View {
        let count = report.identicalCount
        let fileWord = count == 1 ? "file" : "files"
        let detail =
            report.entries.isEmpty
            ? "Both folders are empty (0 differences)."
            : "All \(count) \(fileWord) match across \(report.leftRoot.lastPathComponent) and "
                + "\(report.rightRoot.lastPathComponent) with 0 differences."

        return Section {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.title2)
                    .foregroundStyle(.green)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 4) {
                    Text("Folders Are Identical")
                        .font(.headline)
                        .foregroundStyle(.primary)
                    Text(detail)
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(density.cardPadding)
            .studioGlassSurface(cornerRadius: density.cardCornerRadius, tint: .green)
            .listRowInsets(EdgeInsets(top: 6, leading: 6, bottom: 6, trailing: 6))
            .listRowBackground(Color.clear)
            .accessibilityElement(children: .combine)
        }
    }

    // MARK: - Dual Folder Targets

    private var foldersSection: some View {
        Section("Folders to Compare") {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 12) {
                    folderTargetCard(
                        title: "Folder A (Left)",
                        subtitle: "Originals & source side",
                        url: model.leftFolderURL,
                        tint: .blue,
                        isTargeted: $isLeftDropTargeted,
                        onChoose: {
                            pickingSide = .left
                            isShowingFolderImporter = true
                        },
                        onDrop: { model.setLeftFolder($0) }
                    )
                    folderTargetCard(
                        title: "Folder B (Right)",
                        subtitle: "Merge destination & duplicate check",
                        url: model.rightFolderURL,
                        tint: .purple,
                        isTargeted: $isRightDropTargeted,
                        onChoose: {
                            pickingSide = .right
                            isShowingFolderImporter = true
                        },
                        onDrop: { model.setRightFolder($0) }
                    )
                }

                VStack(spacing: 12) {
                    folderTargetCard(
                        title: "Folder A (Left)",
                        subtitle: "Originals & source side",
                        url: model.leftFolderURL,
                        tint: .blue,
                        isTargeted: $isLeftDropTargeted,
                        onChoose: {
                            pickingSide = .left
                            isShowingFolderImporter = true
                        },
                        onDrop: { model.setLeftFolder($0) }
                    )
                    folderTargetCard(
                        title: "Folder B (Right)",
                        subtitle: "Merge destination & duplicate check",
                        url: model.rightFolderURL,
                        tint: .purple,
                        isTargeted: $isRightDropTargeted,
                        onChoose: {
                            pickingSide = .right
                            isShowingFolderImporter = true
                        },
                        onDrop: { model.setRightFolder($0) }
                    )
                }
            }
            .padding(.vertical, 4)
        }
    }

    private func folderTargetCard(
        title: String,
        subtitle: String,
        url: URL?,
        tint: Color,
        isTargeted: Binding<Bool>,
        onChoose: @escaping () -> Void,
        onDrop: @escaping (URL) -> Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: url == nil ? "folder.badge.plus" : "folder.fill")
                    .font(.title3)
                    .foregroundStyle(tint)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.headline)
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }

            if let url {
                VStack(alignment: .leading, spacing: 2) {
                    Text(url.lastPathComponent)
                        .font(.callout.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(url.deletingLastPathComponent().path)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.head)
                }
            } else {
                Text("Drop a folder here or choose one.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 8) {
                Button(url == nil ? "Choose…" : "Change…", action: onChoose)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(model.isWorking)

                #if os(macOS)
                    if let url {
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
                .fill(isTargeted.wrappedValue ? tint.opacity(0.14) : Color.secondary.opacity(0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(
                    isTargeted.wrappedValue ? tint : Color.secondary.opacity(0.22),
                    style: StrokeStyle(lineWidth: isTargeted.wrappedValue ? 2 : 1, dash: url == nil ? [5] : [])
                )
        )
        .dropDestination(for: URL.self) { urls, _ in
            guard let first = urls.first else { return false }
            return onDrop(first)
        } isTargeted: { targeted in
            isTargeted.wrappedValue = targeted
        }
    }

    // MARK: - Options

    private var optionsSection: some View {
        Section("Comparison Options") {
            Toggle(isOn: $model.verifySameSizeWithHash) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Verify with SHA-256")
                    Text("Streams content hashes when two files share the same path and size.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .disabled(model.isWorking)
        }
    }

    // MARK: - Summary & Merge Actions

    @ViewBuilder
    private func summaryAndActionsSection(_ report: FolderDiffReport) -> some View {
        Section("Merge Preview") {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    let count = report.entries.count
                    let fileWord = count == 1 ? "file" : "files"
                    Text("\(count) \(fileWord) compared")
                        .font(.headline.monospacedDigit())
                    Text("\(report.leftRoot.lastPathComponent) vs \(report.rightRoot.lastPathComponent)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer()
                if model.selectedFilter != nil {
                    Button("Show All") {
                        model.selectedFilter = nil
                    }
                    .font(.caption.weight(.medium))
                    .buttonStyle(.borderless)
                }
            }

            filterPills(report)

            if report.onlyInLeftCount > 0 {
                let count = report.onlyInLeftCount
                let fileWord = count == 1 ? "file" : "files"
                let bytes = ByteCountFormatter.string(fromByteCount: report.onlyInLeftBytes, countStyle: .file)
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Copy \(count) Left-Only \(fileWord) (\(bytes))")
                            .font(.callout.weight(.medium).monospacedDigit())
                        Text("Adds missing files into Right without overwriting anything already there.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Copy Left-Only to Right…") {
                        isConfirmingCopy = true
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.isWorking)
                }
                .padding(.vertical, 2)
            }

            if report.identicalCount > 0 {
                let count = report.identicalCount
                let copyWord = count == 1 ? "copy" : "copies"
                let bytes = ByteCountFormatter.string(fromByteCount: report.identicalBytes, countStyle: .file)
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Reclaim \(bytes) from \(count) Identical Right \(copyWord)")
                            .font(.callout.weight(.medium).monospacedDigit())
                        Text("Moves Right duplicates to Trash while keeping every Left original intact.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Move Identical Right Copies to Trash…", role: .destructive) {
                        isConfirmingTrash = true
                    }
                    .buttonStyle(.bordered)
                    .disabled(model.isWorking)
                }
                .padding(.vertical, 2)
            }
        }
    }

    private func filterPills(_ report: FolderDiffReport) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                filterPill(
                    title: "All",
                    count: report.entries.count,
                    symbol: nil,
                    tint: CleanerAction.folderDiff.color,
                    isSelected: model.selectedFilter == nil
                ) {
                    model.selectedFilter = nil
                }

                ForEach(FolderDiffStatus.allCases) { status in
                    filterPill(
                        title: status.title,
                        count: report.count(for: status),
                        symbol: status.systemImage,
                        tint: status.tintColor,
                        isSelected: model.selectedFilter == status
                    ) {
                        model.selectedFilter = status
                    }
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func filterPill(
        title: String,
        count: Int,
        symbol: String?,
        tint: Color,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            StudioHaptics.selection()
            action()
        } label: {
            HStack(spacing: 5) {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.caption2)
                        .accessibilityHidden(true)
                }
                Text("\(title) (\(count))")
                    .font(.caption.weight(isSelected ? .semibold : .medium).monospacedDigit())
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .foregroundStyle(isSelected ? Color.white : Color.primary)
            .background(
                Capsule()
                    .fill(isSelected ? tint : Color.secondary.opacity(0.14))
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // MARK: - Results List

    private var resultsFilterField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)

            TextField("Filter files by path…", text: $searchText)
                .textFieldStyle(.plain)
                .font(.subheadline)
                .focused($isSearchFocused)
                .onSubmit {}
                .onKeyPress(.escape) {
                    guard !searchText.isEmpty || isSearchFocused else { return .ignored }
                    if !searchText.isEmpty {
                        StudioHaptics.selection()
                        searchText = ""
                    } else {
                        isSearchFocused = false
                    }
                    return .handled
                }

            if !searchText.isEmpty {
                Button {
                    StudioHaptics.selection()
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                #if os(macOS)
                    .help("Clear filter (Esc)")
                #endif
                .accessibilityLabel("Clear filter")
            }
        }
        #if os(macOS)
            .background {
                Button("") {
                    isSearchFocused = true
                }
                .keyboardShortcut("f", modifiers: .command)
                .hidden()
            }
        #endif
    }

    @ViewBuilder
    private func resultsSection(_ report: FolderDiffReport) -> some View {
        let query = trimmedQuery
        let entries =
            query.isEmpty
            ? model.filteredEntries
            : model.filteredEntries.filter { $0.relativePath.localizedCaseInsensitiveContains(query) }
        let visibleEntries = showAllEntries ? entries : Array(entries.prefix(initialDisplayLimit))

        Section(resultsHeaderTitle(count: entries.count)) {
            if !report.entries.isEmpty {
                resultsFilterField
            }

            if entries.isEmpty {
                Text(emptyResultsMessage(for: report, query: query))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 4)
            } else {
                ForEach(visibleEntries) { entry in
                    diffEntryRow(entry)
                }

                if !showAllEntries && entries.count > initialDisplayLimit {
                    Button("Show All \(entries.count) Files") {
                        showAllEntries = true
                    }
                    .monospacedDigit()
                }
            }
        }
    }

    private func resultsHeaderTitle(count: Int) -> String {
        if let status = model.selectedFilter {
            return "\(status.title) (\(count))"
        }
        return "Files (\(count))"
    }

    private func emptyResultsMessage(for report: FolderDiffReport, query: String) -> String {
        if !query.isEmpty {
            return "No files match \"\(query)\"."
        }
        if let status = model.selectedFilter {
            return "No files classified as \(status.title)."
        }
        if report.entries.isEmpty {
            return "Both folders are empty (or contain only hidden files and symlinks)."
        }
        return "No matching files."
    }

    private func diffEntryRow(_ entry: FolderDiffEntry) -> some View {
        HStack(spacing: 10) {
            Image(systemName: entry.status.systemImage)
                .foregroundStyle(entry.status.tintColor)
                .frame(width: 20)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(entry.relativePath)
                    .font(.callout)
                    .lineLimit(1)
                    .truncationMode(.middle)
                HStack(spacing: 6) {
                    Text(entry.status.title)
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(entry.status.tintColor.opacity(0.16), in: .capsule)
                        .foregroundStyle(entry.status.tintColor)
                    Text(sizeDetailText(for: entry))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }

            Spacer(minLength: 8)

            if let primaryURL = entry.primaryURL {
                Button {
                    previewURL = primaryURL
                } label: {
                    Image(systemName: "eye")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .help("Quick Look")
                .accessibilityLabel("Quick Look \(entry.fileName)")
            }

            #if os(macOS)
                revealButton(for: entry)
            #endif
        }
    }

    #if os(macOS)
        @ViewBuilder
        private func revealButton(for entry: FolderDiffEntry) -> some View {
            if let leftURL = entry.leftURL, let rightURL = entry.rightURL {
                Menu {
                    Button("Reveal Left Copy in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([leftURL])
                        StudioHaptics.selection()
                        studioToast?.show(
                            "Revealed \(entry.fileName) in Finder",
                            systemImage: "folder",
                            tint: .secondary
                        )
                    }
                    Button("Reveal Right Copy in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([rightURL])
                        StudioHaptics.selection()
                        studioToast?.show(
                            "Revealed \(entry.fileName) in Finder",
                            systemImage: "folder",
                            tint: .secondary
                        )
                    }
                } label: {
                    Image(systemName: "folder")
                        .foregroundStyle(.secondary)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Reveal in Finder")
                .accessibilityLabel("Reveal \(entry.fileName) in Finder")
            } else if let url = entry.primaryURL {
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                    StudioHaptics.selection()
                    studioToast?.show(
                        "Revealed \(entry.fileName) in Finder",
                        systemImage: "folder",
                        tint: .secondary
                    )
                } label: {
                    Image(systemName: "folder")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .help("Reveal in Finder")
                .accessibilityLabel("Reveal \(entry.fileName) in Finder")
            }
        }
    #endif

    private func sizeDetailText(for entry: FolderDiffEntry) -> String {
        switch entry.status {
        case .onlyInLeft:
            let bytes = entry.leftBytes ?? 0
            return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
        case .onlyInRight:
            let bytes = entry.rightBytes ?? 0
            return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
        case .identical:
            let bytes = entry.leftBytes ?? entry.rightBytes ?? 0
            return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
        case .modified:
            let leftText = ByteCountFormatter.string(fromByteCount: entry.leftBytes ?? 0, countStyle: .file)
            let rightText = ByteCountFormatter.string(fromByteCount: entry.rightBytes ?? 0, countStyle: .file)
            if entry.leftBytes == entry.rightBytes {
                return "\(leftText) (content differs)"
            }
            return "Left \(leftText) · Right \(rightText)"
        }
    }

    // MARK: - Bottom Bar

    @ViewBuilder
    private var bottomBar: some View {
        HStack(spacing: 10) {
            if model.isWorking {
                ProgressView().controlSize(.small)
                let label =
                    model.scannedFileCount > 0
                    ? "\(model.workingLabel) (\(model.scannedFileCount))"
                    : model.workingLabel
                Text(label)
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Cancel", role: .cancel) {
                    StudioHaptics.selection()
                    model.cancelWork()
                }
                .keyboardShortcut(.cancelAction)
            } else {
                Button("Compare Folders") {
                    StudioHaptics.lightImpact()
                    model.compareFolders()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.return, modifiers: .command)
                #if os(macOS)
                    .help("Compare selected folders (⌘↩)")
                #endif
                .disabled(!model.canCompare)

                Button {
                    StudioHaptics.selection()
                    model.swapFolders()
                    studioToast?.show(
                        "Swapped Left and Right folders",
                        systemImage: "arrow.left.arrow.right",
                        tint: CleanerAction.folderDiff.color
                    )
                } label: {
                    Label("Swap", systemImage: "arrow.left.arrow.right")
                }
                .buttonStyle(.bordered)
                .disabled(!model.canSwap)
                .help("Swap Left and Right folders")
                .accessibilityLabel("Swap Left and Right folders")

                Spacer()

                if model.leftFolderURL != nil || model.rightFolderURL != nil {
                    Button("Clear", role: .destructive) {
                        StudioHaptics.selection()
                        searchText = ""
                        model.clearAll()
                    }
                    .buttonStyle(.borderless)
                    .help("Clear selected folders and comparison results")
                    .accessibilityLabel("Clear selected folders")
                }
            }
        }
    }
}
