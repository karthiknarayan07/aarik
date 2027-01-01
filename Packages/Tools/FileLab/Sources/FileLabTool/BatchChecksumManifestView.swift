import AppCore
import Foundation
import Observation
import SwiftUI
import UniformTypeIdentifiers

#if os(macOS)
    import AppKit
#elseif canImport(UIKit)
    import UIKit
#endif

/// Operating mode for the offline folder integrity manifest studio.
public enum BatchChecksumManifestMode: String, CaseIterable, Identifiable, Sendable {
    case generate
    case verify

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .generate: "Generate"
        case .verify: "Verify"
        }
    }

    public var systemImage: String {
        switch self {
        case .generate: "doc.badge.plus"
        case .verify: "checkmark.shield"
        }
    }
}

private actor ManifestProgressThrottle {
    private var lastEmit: ContinuousClock.Instant?
    private let interval: Duration

    init(interval: Duration = .milliseconds(80)) {
        self.interval = interval
    }

    func shouldEmit(_ progress: StudioBatchProgress) -> Bool {
        if progress.completed >= progress.total || progress.completed <= 1 {
            lastEmit = .now
            return true
        }
        let now = ContinuousClock.now
        if let lastEmit, now - lastEmit < interval {
            return false
        }
        self.lastEmit = now
        return true
    }
}

@MainActor
@Observable
public final class BatchChecksumManifestModel {
    @ObservationIgnored private let relaunchGate: RelaunchGate?
    @ObservationIgnored private let recentOutputs: RecentOutputsStore?
    @ObservationIgnored private var currentTask: Task<Void, Never>?
    @ObservationIgnored private var temporaryExportDir: URL?

    public var mode: BatchChecksumManifestMode = .generate
    public private(set) var folderURL: URL?
    public private(set) var manifestURL: URL?
    public var algorithm: ChecksumManifestAlgorithm = .sha256
    public var skipMacOSJunk = true
    public var statusFilter: ChecksumVerificationStatus?
    public var searchQuery = ""
    public private(set) var progress: StudioBatchProgress?
    public private(set) var manifestReport: ChecksumManifestReport?
    public private(set) var verificationReport: ChecksumVerificationReport?
    public private(set) var lastExportURL: URL?
    public private(set) var isWorking = false
    public private(set) var statusText: String?
    public var error: String?

    public init(relaunchGate: RelaunchGate? = nil, recentOutputs: RecentOutputsStore? = nil) {
        self.relaunchGate = relaunchGate
        self.recentOutputs = recentOutputs
    }

    public var filteredManifestEntries: [ChecksumManifestEntry] {
        guard let entries = manifestReport?.entries else { return [] }
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return entries }
        return entries.filter { entry in
            entry.relativePath.localizedStandardContains(query)
                || entry.hexDigest.localizedStandardContains(query)
        }
    }

    public var filteredVerificationItems: [ChecksumVerificationItem] {
        guard let items = verificationReport?.items else { return [] }
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        return items.filter { item in
            if let statusFilter, item.status != statusFilter {
                return false
            }
            guard !query.isEmpty else { return true }
            if item.relativePath.localizedStandardContains(query) {
                return true
            }
            if let expected = item.expectedDigest, expected.localizedStandardContains(query) {
                return true
            }
            if let actual = item.actualDigest, actual.localizedStandardContains(query) {
                return true
            }
            return false
        }
    }

    public var canGenerate: Bool {
        !isWorking && folderURL != nil
    }

    public var canVerify: Bool {
        !isWorking && folderURL != nil && manifestURL != nil
    }

    public var canExportManifest: Bool {
        !isWorking && manifestReport != nil
    }

    public func selectFolder(_ url: URL) {
        currentTask?.cancel()
        currentTask = nil
        cleanupTemporaryExportDir()

        folderURL = url
        manifestReport = nil
        verificationReport = nil
        lastExportURL = nil
        statusFilter = nil
        searchQuery = ""
        progress = nil
        error = nil
        isWorking = false
        statusText = nil
    }

    public func selectManifest(_ url: URL) {
        guard !isWorking else { return }
        manifestURL = url
        verificationReport = nil
        statusFilter = nil
        error = nil
        mode = .verify
    }

    public func generate() {
        guard !isWorking, let directory = folderURL else { return }

        currentTask?.cancel()
        currentTask = nil
        cleanupTemporaryExportDir()

        let selectedAlgorithm = algorithm
        let skipJunk = skipMacOSJunk
        let gate = relaunchGate
        let token = gate?.beginIndependentWork()
        let throttle = ManifestProgressThrottle()

        error = nil
        lastExportURL = nil
        progress = nil
        isWorking = true
        statusText = "Hashing folder with \(selectedAlgorithm.title)…"

        let onProgress: @Sendable (StudioBatchProgress) async -> Void = { [weak self] update in
            guard await throttle.shouldEmit(update) else { return }
            await self?.updateProgress(update)
        }

        currentTask = Task { [weak self] in
            defer {
                if let token {
                    Task { @MainActor in gate?.endIndependentWork(token) }
                }
            }
            do {
                let report = try await BatchChecksumManifestService.generateManifest(
                    for: directory,
                    algorithm: selectedAlgorithm,
                    skipMacOSJunk: skipJunk,
                    onProgress: onProgress
                )
                guard !Task.isCancelled else {
                    self?.finishWorkCancelled()
                    return
                }
                self?.finishGenerateSuccess(report)
            } catch is CancellationError {
                self?.finishWorkCancelled()
            } catch {
                self?.finishWorkFailure(error.localizedDescription)
            }
        }
    }

    public func verify() {
        guard !isWorking, let directory = folderURL, let manifest = manifestURL else { return }

        currentTask?.cancel()
        currentTask = nil

        let skipJunk = skipMacOSJunk
        let gate = relaunchGate
        let token = gate?.beginIndependentWork()
        let throttle = ManifestProgressThrottle()

        error = nil
        statusFilter = nil
        progress = nil
        isWorking = true
        statusText = "Verifying folder integrity…"

        let onProgress: @Sendable (StudioBatchProgress) async -> Void = { [weak self] update in
            guard await throttle.shouldEmit(update) else { return }
            await self?.updateProgress(update)
        }

        currentTask = Task { [weak self] in
            defer {
                if let token {
                    Task { @MainActor in gate?.endIndependentWork(token) }
                }
            }
            do {
                let report = try await BatchChecksumManifestService.verifyFolder(
                    directory,
                    against: manifest,
                    skipMacOSJunk: skipJunk,
                    onProgress: onProgress
                )
                guard !Task.isCancelled else {
                    self?.finishWorkCancelled()
                    return
                }
                self?.finishVerifySuccess(report)
            } catch is CancellationError {
                self?.finishWorkCancelled()
            } catch {
                self?.finishWorkFailure(error.localizedDescription)
            }
        }
    }

    public func exportManifest(to directory: URL) {
        startManifestExport(to: directory, isTemporary: false)
    }

    public func exportManifestToTemporaryDirectory() {
        guard canExportManifest else { return }
        let tempDir = URL.temporaryDirectory.appending(
            path: "filelab-checksum-manifest-\(UUID().uuidString)",
            directoryHint: .isDirectory
        )
        startManifestExport(to: tempDir, isTemporary: true)
    }

    public func copyManifestText() {
        guard let report = manifestReport else { return }
        let text = BatchChecksumManifestService.formatManifest(report.entries)
        Self.copyToPasteboard(text)
    }

    public func copyVerificationMarkdown() {
        guard let report = verificationReport else { return }
        let markdown = BatchChecksumManifestService.renderVerificationMarkdown(report)
        Self.copyToPasteboard(markdown)
    }

    public func copyDigest(_ digest: String) {
        Self.copyToPasteboard(digest)
    }

    public func clear() {
        currentTask?.cancel()
        currentTask = nil
        cleanupTemporaryExportDir()
        folderURL = nil
        manifestURL = nil
        manifestReport = nil
        verificationReport = nil
        lastExportURL = nil
        statusFilter = nil
        searchQuery = ""
        progress = nil
        error = nil
        isWorking = false
        statusText = nil
    }

    public func cancelWork() {
        currentTask?.cancel()
        currentTask = nil
        isWorking = false
        statusText = nil
        progress = nil
    }

    public func cancelAndWait() async {
        currentTask?.cancel()
        await currentTask?.value
        currentTask = nil
        isWorking = false
        statusText = nil
        progress = nil
        cleanupTemporaryExportDir()
    }

    func waitForCurrentTask() async {
        await currentTask?.value
    }

    // MARK: - Private Helpers

    private func startManifestExport(to directory: URL, isTemporary: Bool) {
        guard canExportManifest, let report = manifestReport else { return }

        currentTask?.cancel()
        currentTask = nil
        cleanupTemporaryExportDir()
        if isTemporary {
            temporaryExportDir = directory
        }

        let content = BatchChecksumManifestService.formatManifest(report.entries)
        let folderName = report.rootDirectory.lastPathComponent
        let baseName = folderName.isEmpty ? "checksums" : folderName
        let selectedAlgorithm = report.algorithm
        let fileCount = report.entries.count
        let gate = relaunchGate
        let token = gate?.beginIndependentWork()

        error = nil
        lastExportURL = nil
        progress = nil
        isWorking = true
        statusText = "Saving manifest file…"

        currentTask = Task { [weak self] in
            defer {
                if let token {
                    Task { @MainActor in gate?.endIndependentWork(token) }
                }
            }
            do {
                let outputURL = try await BatchChecksumManifestService.writeManifestFile(
                    content,
                    baseName: baseName,
                    algorithm: selectedAlgorithm,
                    into: directory
                )
                guard !Task.isCancelled else {
                    if isTemporary {
                        try? FileManager.default.removeItem(at: directory)
                    }
                    self?.finishExportCancelled(isTemporary: isTemporary)
                    return
                }
                self?.finishExportSuccess(outputURL, inputCount: fileCount)
            } catch is CancellationError {
                if isTemporary {
                    try? FileManager.default.removeItem(at: directory)
                }
                self?.finishExportCancelled(isTemporary: isTemporary)
            } catch {
                if isTemporary {
                    try? FileManager.default.removeItem(at: directory)
                }
                self?.finishExportFailure(error.localizedDescription, isTemporary: isTemporary)
            }
        }
    }

    private func updateProgress(_ update: StudioBatchProgress) {
        guard isWorking else { return }
        progress = update
    }

    private func finishGenerateSuccess(_ report: ChecksumManifestReport) {
        manifestReport = report
        isWorking = false
        statusText = nil
        progress = nil
    }

    private func finishVerifySuccess(_ report: ChecksumVerificationReport) {
        verificationReport = report
        algorithm = report.algorithm
        isWorking = false
        statusText = nil
        progress = nil
    }

    private func finishWorkCancelled() {
        isWorking = false
        statusText = nil
        progress = nil
    }

    private func finishWorkFailure(_ message: String) {
        error = message
        isWorking = false
        statusText = nil
        progress = nil
    }

    private func finishExportSuccess(_ outputURL: URL, inputCount: Int) {
        lastExportURL = outputURL
        isWorking = false
        statusText = nil
        progress = nil
        recentOutputs?.record(
            toolID: FileLabTool().id,
            actionTitle: "Folder Integrity",
            outputs: [outputURL],
            inputCount: inputCount
        )
    }

    private func finishExportCancelled(isTemporary: Bool) {
        if isTemporary {
            temporaryExportDir = nil
        }
        isWorking = false
        statusText = nil
        progress = nil
    }

    private func finishExportFailure(_ message: String, isTemporary: Bool) {
        if isTemporary {
            temporaryExportDir = nil
        }
        error = message
        isWorking = false
        statusText = nil
        progress = nil
    }

    private func cleanupTemporaryExportDir() {
        if let dir = temporaryExportDir {
            if recentOutputs?.containsAnyFile(in: dir) != true {
                try? FileManager.default.removeItem(at: dir)
            }
            temporaryExportDir = nil
        }
    }

    private static func copyToPasteboard(_ text: String) {
        #if os(macOS)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        #elseif canImport(UIKit)
            UIPasteboard.general.string = text
        #endif
    }
}

public struct BatchChecksumManifestView: View {
    private static let accentColor: Color = .green

    private static var manifestContentTypes: [UTType] {
        var types: [UTType] = [.plainText, .text, .data]
        if let sha256Type = UTType(filenameExtension: "sha256") {
            types.insert(sha256Type, at: 0)
        }
        if let sha512Type = UTType(filenameExtension: "sha512") {
            types.insert(sha512Type, at: 0)
        }
        return types
    }

    @Bindable private var model: BatchChecksumManifestModel
    @Environment(\.studioDensity) private var density
    @Environment(\.studioToast) private var studioToast
    @State private var isPickingFolder = false
    @State private var isPickingManifest = false
    @State private var isDropTargeted = false
    #if os(macOS)
        @State private var isInspectorPresented = true
        @State private var isPickingOutputFolder = false
    #else
        @State private var isInspectorPresented = false
    #endif

    public init(model: BatchChecksumManifestModel) {
        self.model = model
    }

    public var body: some View {
        Group {
            if let folderURL = model.folderURL {
                StudioCanvasInspectorLayout(
                    inspectorTitle: "Integrity Options",
                    isInspectorPresented: $isInspectorPresented
                ) {
                    canvasWorkspace(folderURL: folderURL)
                } inspector: {
                    inspectorForm
                }
            } else {
                emptyDropStage
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .tint(Self.accentColor)
        .safeAreaBar(edge: .bottom) {
            if model.isWorking {
                workingBottomBar
            }
        }
        #if os(macOS)
            .toolbar {
                if model.folderURL != nil {
                    ToolbarItem(placement: .automatic) {
                        Button {
                            isInspectorPresented.toggle()
                        } label: {
                            Label(
                                isInspectorPresented ? "Hide Inspector" : "Show Inspector",
                                systemImage: "sidebar.trailing"
                            )
                        }
                        .help(isInspectorPresented ? "Hide Inspector" : "Show Inspector")
                        .accessibilityLabel(isInspectorPresented ? "Hide Inspector" : "Show Inspector")
                    }
                }
            }
        #else
            .navigationTitle("Folder Integrity")
        #endif
        .dropDestination(for: URL.self) { urls, _ in
            handleDroppedURLs(urls)
        } isTargeted: { targeted in
            isDropTargeted = targeted
        }
        .studioFileImporter(
            isPresented: $isPickingFolder,
            allowedContentTypes: [.folder]
        ) { result in
            if case .success(let url) = result {
                model.selectFolder(url)
            }
        }
        .studioFileImporter(
            isPresented: $isPickingManifest,
            allowedContentTypes: Self.manifestContentTypes
        ) { result in
            if case .success(let url) = result {
                model.selectManifest(url)
            }
        }
        #if os(macOS)
            .studioFileImporter(
                isPresented: $isPickingOutputFolder,
                allowedContentTypes: [.folder]
            ) { result in
                if case .success(let folder) = result {
                    model.exportManifest(to: folder)
                }
            }
        #endif
        .onChange(of: model.lastExportURL) { _, newURL in
            guard let newURL else { return }
            StudioHaptics.success()
            studioToast?.show(
                "Saved \(newURL.lastPathComponent)",
                systemImage: "checkmark.circle.fill",
                tint: .green
            )
        }
        .onChange(of: model.verificationReport) { _, newReport in
            guard let newReport else { return }
            StudioHaptics.success()
            if newReport.isAllVerified {
                studioToast?.show(
                    "All \(newReport.verifiedCount) files verified",
                    systemImage: "checkmark.shield.fill",
                    tint: .green
                )
            } else {
                let issueCount = newReport.modifiedCount + newReport.missingCount + newReport.extraCount
                let issueLabel = issueCount == 1 ? "1 integrity issue found" : "\(issueCount) integrity issues found"
                studioToast?.show(
                    issueLabel,
                    systemImage: "exclamationmark.triangle.fill",
                    tint: .orange
                )
            }
        }
    }

    // MARK: - Empty State

    private var emptyDropStage: some View {
        VStack {
            Spacer(minLength: 16)
            VStack(spacing: density.sectionSpacing) {
                StudioHeroDropCanvas(
                    title: "Folder Integrity & Checksum Manifests",
                    subtitle:
                        "Hash entire folders in parallel with streaming SHA-256 or SHA-512, "
                        + "save standard shasum manifests, and audit for tampered, missing, or extra files.",
                    systemImage: "checkmark.shield",
                    tint: Self.accentColor,
                    badges: ["SHA-256", "SHA-512", "Parallel Streaming", "shasum Format", "Tamper Audit"],
                    primaryButtonTitle: "Choose Folder…",
                    isTargeted: isDropTargeted,
                    onPrimaryAction: { isPickingFolder = true }
                )
                .frame(maxWidth: 660)

                if let error = model.error {
                    errorBanner(error)
                        .frame(maxWidth: 660)
                }
            }
            .padding(density.cardPadding)
            Spacer(minLength: 16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Canvas Workspace

    private func canvasWorkspace(folderURL: URL) -> some View {
        VStack(spacing: density.sectionSpacing) {
            folderHeaderCard(folderURL: folderURL)

            if model.isWorking {
                liveProgressCard
            }

            if model.mode == .verify, let report = model.verificationReport {
                verificationSummaryStrip(report)
            } else if model.mode == .generate, let report = model.manifestReport {
                manifestSummaryStrip(report)
            }

            if hasActiveResults {
                searchFilterBar(visibleCount: currentVisibleCount)
            }

            resultsListCard

            if let error = model.error {
                errorBanner(error)
            }

            if let exportURL = model.lastExportURL, !model.isWorking {
                exportResultBar(exportURL)
            }
        }
        .padding(density.cardPadding)
        #if os(iOS)
            .padding(.bottom, 64)
        #endif
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay {
            if isDropTargeted {
                let shape = RoundedRectangle(cornerRadius: density.cardCornerRadius, style: .continuous)
                shape
                    .strokeBorder(Self.accentColor, style: StrokeStyle(lineWidth: 2.5, dash: [9, 5]))
                    .background(Self.accentColor.opacity(0.08), in: shape)
                    .padding(8)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }

    private var hasActiveResults: Bool {
        switch model.mode {
        case .generate: model.manifestReport != nil
        case .verify: model.verificationReport != nil
        }
    }

    private var currentVisibleCount: Int {
        switch model.mode {
        case .generate: model.filteredManifestEntries.count
        case .verify: model.filteredVerificationItems.count
        }
    }

    private func folderHeaderCard(folderURL: URL) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "folder.badge.questionmark")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Self.accentColor)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(folderURL.lastPathComponent)
                        .font(.headline)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Text(folderURL.path(percentEncoded: false))
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Spacer(minLength: 8)

                HStack(spacing: 8) {
                    Button("Replace…", systemImage: "folder") {
                        isPickingFolder = true
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(model.isWorking)

                    Button("Clear", role: .destructive) {
                        model.clear()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(model.isWorking)
                }
                .fixedSize(horizontal: true, vertical: false)
            }

            HStack(spacing: 12) {
                Picker("Mode", selection: $model.mode) {
                    ForEach(BatchChecksumManifestMode.allCases) { mode in
                        Label(mode.title, systemImage: mode.systemImage)
                            .tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .disabled(model.isWorking)
                .frame(maxWidth: 280)

                Spacer(minLength: 8)

                if model.mode == .verify, let manifestURL = model.manifestURL {
                    HStack(spacing: 5) {
                        Image(systemName: "doc.text")
                            .font(.caption2.weight(.semibold))
                        Text(manifestURL.lastPathComponent)
                            .font(.caption.monospaced())
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.secondary.opacity(0.12), in: Capsule())
                }
            }
        }
        .padding(.horizontal, density.cardPadding)
        .padding(.vertical, density.rowVerticalPadding + 4)
        .studioGlassSurface(cornerRadius: density.cardCornerRadius)
    }

    private var liveProgressCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Text(model.statusText ?? "Processing…")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)

                Spacer()

                if let progress = model.progress {
                    Text("\(progress.completed) of \(progress.total) · \(progress.activeConcurrency) workers")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }

            if let progress = model.progress {
                ProgressView(value: progress.fraction)
                    .tint(Self.accentColor)
            } else {
                ProgressView()
                    .progressViewStyle(.linear)
                    .tint(Self.accentColor)
            }
        }
        .padding(.horizontal, density.cardPadding)
        .padding(.vertical, density.rowVerticalPadding + 4)
        .studioGlassSurface(cornerRadius: density.cardCornerRadius, tint: Self.accentColor)
    }

    private func manifestSummaryStrip(_ report: ChecksumManifestReport) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                statPill(
                    label: report.fileCount == 1 ? "1 file hashed" : "\(report.fileCount) files hashed",
                    systemImage: "checkmark.circle.fill",
                    tint: Self.accentColor
                )

                statPill(
                    label: report.totalBytes.formatted(.byteCount(style: .file)),
                    systemImage: "internaldrive",
                    tint: .secondary
                )

                statPill(
                    label: report.algorithm.title,
                    systemImage: "lock.shield",
                    tint: Self.accentColor
                )

                if report.skippedJunkCount > 0 {
                    let junkText = report.skippedJunkCount == 1
                        ? "1 macOS junk skipped"
                        : "\(report.skippedJunkCount) macOS junk skipped"
                    statPill(
                        label: junkText,
                        systemImage: "sparkles",
                        tint: .orange
                    )
                }
            }
        }
    }

    private func verificationSummaryStrip(_ report: ChecksumVerificationReport) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                filterStatusPill(
                    label: "All (\(report.items.count))",
                    systemImage: "line.3.horizontal.decrease.circle",
                    tint: .secondary,
                    isSelected: model.statusFilter == nil
                ) {
                    StudioHaptics.selection()
                    model.statusFilter = nil
                }

                filterStatusPill(
                    label: "Verified (\(report.verifiedCount))",
                    systemImage: ChecksumVerificationStatus.verified.systemImage,
                    tint: .green,
                    isSelected: model.statusFilter == .verified
                ) {
                    toggleStatusFilter(.verified)
                }

                filterStatusPill(
                    label: "Modified (\(report.modifiedCount))",
                    systemImage: ChecksumVerificationStatus.modified.systemImage,
                    tint: .orange,
                    isSelected: model.statusFilter == .modified
                ) {
                    toggleStatusFilter(.modified)
                }

                filterStatusPill(
                    label: "Missing (\(report.missingCount))",
                    systemImage: ChecksumVerificationStatus.missing.systemImage,
                    tint: .red,
                    isSelected: model.statusFilter == .missing
                ) {
                    toggleStatusFilter(.missing)
                }

                filterStatusPill(
                    label: "Extra (\(report.extraCount))",
                    systemImage: ChecksumVerificationStatus.extra.systemImage,
                    tint: .blue,
                    isSelected: model.statusFilter == .extra
                ) {
                    toggleStatusFilter(.extra)
                }
            }
        }
    }

    private func toggleStatusFilter(_ status: ChecksumVerificationStatus) {
        StudioHaptics.selection()
        model.statusFilter = model.statusFilter == status ? nil : status
    }

    private func filterStatusPill(
        label: String,
        systemImage: String,
        tint: Color,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: systemImage)
                    .font(.caption2.weight(.semibold))
                Text(label)
                    .font(.caption.monospacedDigit().weight(isSelected ? .semibold : .medium))
            }
            .foregroundStyle(isSelected ? .white : tint)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(isSelected ? tint : tint.opacity(0.12), in: Capsule())
            .overlay {
                Capsule().strokeBorder(tint.opacity(isSelected ? 0.8 : 0.28), lineWidth: 0.75)
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func statPill(label: String, systemImage: String, tint: Color) -> some View {
        HStack(spacing: 5) {
            Image(systemName: systemImage)
                .font(.caption2.weight(.semibold))
            Text(label)
                .font(.caption.monospacedDigit().weight(.medium))
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(tint.opacity(0.12), in: Capsule())
        .overlay {
            Capsule().strokeBorder(tint.opacity(0.22), lineWidth: 0.75)
        }
    }

    private func searchFilterBar(visibleCount: Int) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)

            TextField("Filter files or hex digests…", text: $model.searchQuery)
                .textFieldStyle(.plain)
                .disabled(model.isWorking)

            if !model.searchQuery.isEmpty {
                Button {
                    model.searchQuery = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }

            Text("\(visibleCount) shown")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Color.secondary.opacity(0.12), in: Capsule())
        }
        .padding(.horizontal, density.cardPadding)
        .padding(.vertical, density.rowVerticalPadding + 2)
        .studioGlassSurface(cornerRadius: density.cardCornerRadius)
    }

    private var resultsListCard: some View {
        Group {
            switch model.mode {
            case .generate:
                generateResultsContent
            case .verify:
                verifyResultsContent
            }
        }
        .frame(maxWidth: .infinity, minHeight: 220, maxHeight: .infinity)
        .studioGlassSurface(cornerRadius: density.cardCornerRadius)
    }

    @ViewBuilder
    private var generateResultsContent: some View {
        if let report = model.manifestReport {
            let entries = model.filteredManifestEntries
            if entries.isEmpty {
                emptyListPlaceholder(
                    systemImage: "line.3.horizontal.decrease.circle",
                    message: "No hashed files match your search.",
                    actionTitle: nil,
                    action: nil
                )
            } else {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(entries) { entry in
                            manifestEntryRow(entry, algorithm: report.algorithm)
                        }
                    }
                    .padding(density.rowVerticalPadding + 2)
                }
            }
        } else {
            emptyListPlaceholder(
                systemImage: "checkmark.shield",
                message: "Ready to hash this folder with \(model.algorithm.title).",
                actionTitle: "Generate Manifest",
                action: {
                    StudioHaptics.lightImpact()
                    model.generate()
                }
            )
        }
    }

    @ViewBuilder
    private var verifyResultsContent: some View {
        if model.verificationReport != nil {
            let items = model.filteredVerificationItems
            if items.isEmpty {
                emptyListPlaceholder(
                    systemImage: "line.3.horizontal.decrease.circle",
                    message: "No verification entries match the active filter.",
                    actionTitle: model.statusFilter != nil ? "Show All" : nil,
                    action: {
                        StudioHaptics.selection()
                        model.statusFilter = nil
                        model.searchQuery = ""
                    }
                )
            } else {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(items) { item in
                            verificationItemRow(item)
                        }
                    }
                    .padding(density.rowVerticalPadding + 2)
                }
            }
        } else if let manifestURL = model.manifestURL {
            emptyListPlaceholder(
                systemImage: "doc.text.magnifyingglass",
                message: "Manifest \"\(manifestURL.lastPathComponent)\" is ready for verification.",
                actionTitle: "Verify Folder",
                action: {
                    StudioHaptics.lightImpact()
                    model.verify()
                }
            )
        } else {
            emptyListPlaceholder(
                systemImage: "doc.badge.gearshape",
                message: "Choose a .sha256 or .sha512 manifest file to audit this folder.",
                actionTitle: "Choose .sha256 Manifest…",
                action: { isPickingManifest = true }
            )
        }
    }

    private func emptyListPlaceholder(
        systemImage: String,
        message: String,
        actionTitle: String?,
        action: (() -> Void)?
    ) -> some View {
        VStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.title2)
                .foregroundStyle(.secondary)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 360)

            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.borderedProminent)
                    .tint(Self.accentColor)
                    .disabled(model.isWorking)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }

    private func manifestEntryRow(
        _ entry: ChecksumManifestEntry,
        algorithm: ChecksumManifestAlgorithm
    ) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "doc.text")
                .font(.subheadline)
                .foregroundStyle(Self.accentColor)
                .frame(width: 20)

            VStack(alignment: .leading, spacing: 2) {
                Text(entry.relativePath)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                HStack(spacing: 8) {
                    Text(Self.abbreviateDigest(entry.hexDigest))
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)

                    Text(entry.byteSize.formatted(.byteCount(style: .file)))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
            }

            Spacer(minLength: 8)

            Text(algorithm.title)
                .font(.caption2.monospaced().weight(.semibold))
                .foregroundStyle(Self.accentColor)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(Self.accentColor.opacity(0.12), in: Capsule())

            Button {
                StudioHaptics.selection()
                model.copyDigest(entry.hexDigest)
                studioToast?.show("Digest copied", systemImage: "doc.on.doc", tint: Self.accentColor)
            } label: {
                Image(systemName: "doc.on.doc")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Copy full digest")
            .accessibilityLabel("Copy full digest for \(entry.relativePath)")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, density.rowVerticalPadding)
        .contentShape(Rectangle())
    }

    private func verificationItemRow(_ item: ChecksumVerificationItem) -> some View {
        let tint = Self.statusColor(for: item.status)
        return HStack(spacing: 10) {
            Image(systemName: item.status.systemImage)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(tint)
                .frame(width: 20)

            VStack(alignment: .leading, spacing: 2) {
                Text(item.relativePath)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                digestDetailLine(for: item)
            }

            Spacer(minLength: 8)

            if let size = item.byteSize {
                Text(size.formatted(.byteCount(style: .file)))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            Text(item.status.title)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(tint)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(tint.opacity(0.14), in: Capsule())
        }
        .padding(.horizontal, 10)
        .padding(.vertical, density.rowVerticalPadding)
        .background(
            item.status == .verified ? Color.clear : tint.opacity(0.06),
            in: RoundedRectangle(cornerRadius: 9, style: .continuous)
        )
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private func digestDetailLine(for item: ChecksumVerificationItem) -> some View {
        switch item.status {
        case .verified:
            if let digest = item.actualDigest {
                Text(Self.abbreviateDigest(digest))
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            }
        case .modified:
            let expected = item.expectedDigest.map(Self.abbreviateDigest) ?? "-"
            let actual = item.actualDigest.map(Self.abbreviateDigest) ?? "-"
            Text("Expected \(expected) · Actual \(actual)")
                .font(.caption.monospaced())
                .foregroundStyle(.orange)
                .lineLimit(1)
                .truncationMode(.middle)
        case .missing:
            if let expected = item.expectedDigest {
                Text("Expected \(Self.abbreviateDigest(expected)) · File missing on disk")
                    .font(.caption.monospaced())
                    .foregroundStyle(.red)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        case .extra:
            if let actual = item.actualDigest {
                Text("Unlisted · \(Self.abbreviateDigest(actual))")
                    .font(.caption.monospaced())
                    .foregroundStyle(.blue)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
    }

    // MARK: - Inspector Form

    private var inspectorForm: some View {
        Form {
            Section("Hashing Options") {
                Picker("Algorithm", selection: $model.algorithm) {
                    ForEach(ChecksumManifestAlgorithm.allCases) { alg in
                        Text(alg.title).tag(alg)
                    }
                }
                .disabled(model.isWorking || model.mode == .verify)

                Toggle(isOn: $model.skipMacOSJunk) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Skip .DS_Store / __MACOSX")
                        Text("Ignore Finder clutter and AppleDouble files during scans.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .disabled(model.isWorking)
            }

            Section("Manifest & Verification") {
                Button {
                    StudioHaptics.lightImpact()
                    model.mode = .generate
                    model.generate()
                } label: {
                    Label("Generate Manifest", systemImage: "checkmark.shield.fill")
                        .fontWeight(.semibold)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(Self.accentColor)
                .controlSize(.large)
                .disabled(!model.canGenerate)

                Button {
                    StudioHaptics.selection()
                    isPickingManifest = true
                } label: {
                    Label("Choose .sha256 Manifest…", systemImage: "doc.text")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(model.isWorking)

                if model.manifestURL != nil {
                    Button {
                        StudioHaptics.lightImpact()
                        model.mode = .verify
                        model.verify()
                    } label: {
                        Label("Verify Folder", systemImage: "magnifyingglass.circle.fill")
                            .fontWeight(.semibold)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Self.accentColor)
                    .controlSize(.large)
                    .disabled(!model.canVerify)
                }
            }

            Section("Export & Clipboard") {
                Button {
                    StudioHaptics.lightImpact()
                    #if os(macOS)
                        isPickingOutputFolder = true
                    #else
                        model.exportManifestToTemporaryDirectory()
                    #endif
                } label: {
                    Label("Save Manifest File…", systemImage: "square.and.arrow.down")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(!model.canExportManifest)

                Button {
                    StudioHaptics.selection()
                    model.copyManifestText()
                    studioToast?.show(
                        "Manifest copied to clipboard",
                        systemImage: "doc.on.doc",
                        tint: Self.accentColor
                    )
                } label: {
                    Label("Copy Manifest", systemImage: "doc.on.doc")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(model.manifestReport == nil || model.isWorking)

                Button {
                    StudioHaptics.selection()
                    model.copyVerificationMarkdown()
                    studioToast?.show(
                        "Audit Markdown copied",
                        systemImage: "doc.plaintext",
                        tint: Self.accentColor
                    )
                } label: {
                    Label("Copy Audit Markdown", systemImage: "doc.plaintext")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(model.verificationReport == nil || model.isWorking)

                Text(
                    "Files are streamed in 1 MB chunks off the main thread and saved atomically "
                        + "without overwriting existing manifests."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .tint(Self.accentColor)
    }

    // MARK: - Bottom Bar, Result & Error Chrome

    private var workingBottomBar: some View {
        HStack(spacing: 12) {
            ProgressView()
                .controlSize(.small)
            Text(model.statusText ?? "Working…")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer()
            Button("Cancel", role: .cancel) {
                model.cancelWork()
            }
            .keyboardShortcut(.cancelAction)
            .help("Cancel checksum operation")
            .accessibilityLabel("Cancel checksum operation")
        }
        .padding(.horizontal, density.cardPadding)
        .padding(.vertical, density.rowVerticalPadding + 4)
    }

    private func exportResultBar(_ exportURL: URL) -> some View {
        let count = model.manifestReport?.fileCount ?? 0
        let subtitle = count == 1 ? "1 file checksummed" : "\(count) files checksummed"
        return StudioResultBar(
            title: exportURL.lastPathComponent,
            subtitle: subtitle,
            tint: .green,
            outputURLs: [exportURL]
        ) {
            #if os(macOS)
                Button("Reveal in Finder", systemImage: "folder") {
                    NSWorkspace.shared.activateFileViewerSelecting([exportURL])
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .help("Reveal manifest in Finder")
                .accessibilityLabel("Reveal manifest in Finder")

                ShareLink(item: exportURL) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Share manifest file")
                .accessibilityLabel("Share manifest file")
            #else
                ShareLink(item: exportURL) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .accessibilityLabel("Share manifest file")
            #endif
        }
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "xmark.octagon.fill")
                .foregroundStyle(.red)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                model.error = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss error")
        }
        .padding(density.cardPadding)
        .studioGlassSurface(cornerRadius: density.cardCornerRadius, tint: .red)
    }

    // MARK: - Helpers

    private func handleDroppedURLs(_ urls: [URL]) -> Bool {
        if let folder = urls.first(where: Self.isDirectoryURL) {
            model.selectFolder(folder)
            return true
        }
        if model.folderURL != nil, let manifest = urls.first(where: Self.isLikelyManifestURL) {
            model.selectManifest(manifest)
            return true
        }
        return false
    }

    private static func isDirectoryURL(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
    }

    private static func isLikelyManifestURL(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        if ext == "sha256" || ext == "sha512" || ext == "txt" {
            return true
        }
        let name = url.lastPathComponent.lowercased()
        return name.contains("sha256") || name.contains("sha512") || name.contains("checksum")
    }

    private static func statusColor(for status: ChecksumVerificationStatus) -> Color {
        switch status {
        case .verified: .green
        case .modified: .orange
        case .missing: .red
        case .extra: .blue
        }
    }

    private static func abbreviateDigest(_ hex: String) -> String {
        guard hex.count > 20 else { return hex }
        return "\(hex.prefix(12))…\(hex.suffix(8))"
    }
}
