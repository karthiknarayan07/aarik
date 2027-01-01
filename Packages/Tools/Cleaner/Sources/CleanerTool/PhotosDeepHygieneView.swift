import AppCore
import CoreGraphics
import Foundation
import Observation
import PhotosLibrary
import SwiftUI

#if os(iOS)
    import UIKit
#endif

/// Observable `@MainActor` state for scanning the Photos library for blurry, dark/pocket, overexposed, and old
/// screenshot photos, and moving user-confirmed selections to Recently Deleted.
@MainActor
@Observable
public final class PhotosDeepHygieneViewModel {
    private static let previewThumbnailSize = CGSize(width: 120, height: 120)

    @ObservationIgnored private let photoStore: any PhotoStore
    @ObservationIgnored private let relaunchGate: RelaunchGate?
    @ObservationIgnored private var currentTask: Task<Void, Never>?
    @ObservationIgnored private var thumbnailTasks: [String: Task<Void, Never>] = [:]

    public var options = PhotosDeepScanOptions()
    public private(set) var report: PhotosDeepHygieneReport?
    public var selectedFilter: PhotosDeepIssueKind?
    public private(set) var markedIDs: Set<String> = []
    public private(set) var thumbnails: [String: CGImage] = [:]
    public private(set) var isWorking = false
    public private(set) var progress: PhotosDeepScanProgress?
    public private(set) var statusText: String?
    public private(set) var photosAuthorizationNeeded = false
    public private(set) var lastDeletedCount: Int?
    private(set) var lastDeletedBytes: Int64 = 0
    private(set) var lastCompletedScanID: UUID?
    public var error: String?

    public init(
        photoStore: any PhotoStore = PhotoKitStore(),
        relaunchGate: RelaunchGate? = nil
    ) {
        self.photoStore = photoStore
        self.relaunchGate = relaunchGate
    }

    public var visibleFindings: [PhotosDeepHygieneFinding] {
        report?.findings(for: selectedFilter) ?? []
    }

    public var markedFindings: [PhotosDeepHygieneFinding] {
        report?.findings.filter { markedIDs.contains($0.id) } ?? []
    }

    public var markedTotalBytes: Int64 {
        markedFindings.reduce(0) { $0 + $1.byteSize }
    }

    public var canScan: Bool {
        !isWorking && options.hasAnyCategoryEnabled
    }

    public var allVisibleMarked: Bool {
        !visibleFindings.isEmpty && visibleFindings.allSatisfy { markedIDs.contains($0.id) }
    }

    // MARK: - Scanning

    public func startScan(referenceDate: Date = Date()) {
        guard !isWorking else { return }
        guard options.hasAnyCategoryEnabled else {
            error = "Enable at least one issue category before scanning."
            return
        }

        error = nil
        lastDeletedCount = nil
        lastDeletedBytes = 0
        photosAuthorizationNeeded = false
        progress = nil
        statusText = "Checking Photos access…"
        isWorking = true

        let store = photoStore
        let scanOptions = options
        let gate = relaunchGate
        let token = gate?.beginIndependentWork()

        currentTask = Task { [weak self] in
            defer {
                if let token {
                    gate?.endIndependentWork(token)
                }
            }

            var auth = await store.authorization()
            if auth == .notDetermined {
                auth = await store.requestAuthorization()
            }
            guard !Task.isCancelled else {
                self?.finishWorkingState()
                return
            }
            guard auth.allowsReading else {
                self?.photosAuthorizationNeeded = true
                self?.finishWorkingState()
                return
            }

            self?.statusText = "Inspecting Photos thumbnails…"
            do {
                let nextReport = try await PhotosDeepHygieneScanner.scan(
                    store: store,
                    options: scanOptions,
                    referenceDate: referenceDate
                ) { [weak self] update in
                    Task { @MainActor [weak self] in
                        guard let self, self.isWorking else { return }
                        self.progress = update
                        self.statusText = "Inspected \(update.completed) of \(update.total) photos…"
                    }
                }
                try Task.checkCancellation()
                guard let self else { return }
                self.report = nextReport
                let validIDs = Set(nextReport.findings.map(\.id))
                self.markedIDs = self.markedIDs.intersection(validIDs)
                self.thumbnails = self.thumbnails.filter { validIDs.contains($0.key) }
                self.lastCompletedScanID = UUID()
                self.finishWorkingState()
            } catch is CancellationError {
                self?.finishWorkingState()
            } catch PhotoStoreError.notAuthorized {
                self?.photosAuthorizationNeeded = true
                self?.finishWorkingState()
            } catch {
                self?.error = error.localizedDescription
                self?.finishWorkingState()
            }
        }
    }

    public func cancelScan() {
        currentTask?.cancel()
        currentTask = nil
        finishWorkingState()
    }

    public func cancelAndWait() async {
        currentTask?.cancel()
        await currentTask?.value
        currentTask = nil
        cancelThumbnailTasks()
        finishWorkingState()
    }

    func waitForCurrentTask() async {
        await currentTask?.value
    }

    // MARK: - Selection & Thumbnails

    public func toggleMark(id: String) {
        if markedIDs.contains(id) {
            markedIDs.remove(id)
        } else {
            markedIDs.insert(id)
        }
    }

    public func markAllVisible() {
        markedIDs.formUnion(visibleFindings.map(\.id))
    }

    public func unmarkAll() {
        markedIDs.removeAll()
    }

    public func loadThumbnailIfNeeded(for id: String) {
        guard thumbnails[id] == nil, thumbnailTasks[id] == nil else { return }
        let store = photoStore
        let size = Self.previewThumbnailSize
        thumbnailTasks[id] = Task { [weak self] in
            let image = await store.thumbnail(for: id, size: size)
            guard let self else { return }
            self.thumbnailTasks.removeValue(forKey: id)
            guard !Task.isCancelled, let image else { return }
            self.thumbnails[id] = image
        }
    }

    // MARK: - Deletion (Recently Deleted Confirmation Required)

    public func deleteMarkedToRecentlyDeleted() {
        let ids = Array(markedIDs)
        guard !isWorking, !ids.isEmpty else { return }

        let deletedBytes = markedTotalBytes
        error = nil
        lastDeletedCount = nil
        lastDeletedBytes = 0
        statusText = "Moving to Recently Deleted…"
        isWorking = true

        let store = photoStore
        let gate = relaunchGate
        let token = gate?.beginIndependentWork()

        currentTask = Task { [weak self] in
            defer {
                if let token {
                    gate?.endIndependentWork(token)
                }
            }
            do {
                try await PhotosDeepHygieneScanner.deleteSelected(ids: ids, store: store)
                guard let self else { return }
                let deletedSet = Set(ids)
                if let existing = self.report {
                    let remaining = existing.findings.filter { !deletedSet.contains($0.id) }
                    self.report = PhotosDeepHygieneReport(
                        totalAssetsInLibrary: max(0, existing.totalAssetsInLibrary - deletedSet.count),
                        inspectedPhotoCount: max(0, existing.inspectedPhotoCount - deletedSet.count),
                        skippedFavoritesCount: existing.skippedFavoritesCount,
                        findings: remaining
                    )
                }
                self.markedIDs.subtract(deletedSet)
                for id in deletedSet {
                    self.thumbnails.removeValue(forKey: id)
                    self.thumbnailTasks[id]?.cancel()
                    self.thumbnailTasks.removeValue(forKey: id)
                }
                self.lastDeletedBytes = deletedBytes
                self.lastDeletedCount = deletedSet.count
                self.finishWorkingState()
            } catch is CancellationError {
                self?.finishWorkingState()
            } catch PhotoStoreError.notAuthorized {
                self?.photosAuthorizationNeeded = true
                self?.finishWorkingState()
            } catch {
                self?.error = error.localizedDescription
                self?.finishWorkingState()
            }
        }
    }

    public func clear() {
        currentTask?.cancel()
        currentTask = nil
        cancelThumbnailTasks()
        report = nil
        selectedFilter = nil
        markedIDs = []
        thumbnails = [:]
        photosAuthorizationNeeded = false
        lastDeletedCount = nil
        lastDeletedBytes = 0
        lastCompletedScanID = nil
        error = nil
        finishWorkingState()
    }

    private func finishWorkingState() {
        progress = nil
        statusText = nil
        isWorking = false
    }

    private func cancelThumbnailTasks() {
        for task in thumbnailTasks.values {
            task.cancel()
        }
        thumbnailTasks.removeAll()
    }
}

/// Cross-platform SwiftUI view for Photos Deep Hygiene scanning and safe Recently Deleted cleanup.
public struct PhotosDeepHygieneView: View {
    private static let screenshotAgeChoices = [7, 30, 60, 90, 180]

    @Bindable private var model: PhotosDeepHygieneViewModel
    private let tint: Color
    @Environment(\.openURL) private var openURL
    @Environment(\.studioDensity) private var density
    @Environment(\.studioToast) private var studioToast
    @State private var isConfirmingDelete = false
    @State private var searchText = ""
    @FocusState private var isSearchFocused: Bool

    public init(model: PhotosDeepHygieneViewModel, tint: Color = .purple) {
        self.model = model
        self.tint = tint
    }

    private var trimmedQuery: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public var body: some View {
        Form {
            configurationSection

            if model.photosAuthorizationNeeded {
                authorizationSection
            }

            if let deletedCount = model.lastDeletedCount {
                Section {
                    let photoWord = deletedCount == 1 ? "photo" : "photos"
                    Label(
                        "Moved \(deletedCount) \(photoWord) to Recently Deleted (recoverable for 30 days).",
                        systemImage: "checkmark.circle.fill"
                    )
                    .monospacedDigit()
                    .foregroundStyle(.green)
                }
            }

            if let error = model.error {
                Section {
                    errorBanner(error)
                }
            }

            if let report = model.report {
                summarySection(report)
                findingsSection(report)
            } else if model.isWorking {
                scanningProgressSection
            } else if !model.photosAuthorizationNeeded {
                Section {
                    ContentUnavailableView(
                        "Deep Hygiene Photos Scan",
                        systemImage: "sparkles.rectangle.stack",
                        description: Text(
                            "Inspects local thumbnails and metadata to find blurry shots, dark pocket frames, "
                                + "overexposed photos, and old screenshots without downloading from iCloud."
                        )
                    )
                }
            }
        }
        .formStyle(.grouped)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .tint(tint)
        .safeAreaBar(edge: .bottom) {
            bottomBar
                .padding(.horizontal)
                .padding(.vertical, 12)
        }
        #if os(iOS)
            .navigationTitle("Photos Deep Hygiene")
        #endif
        .confirmationDialog(
            "Move Selected Photos to Recently Deleted?",
            isPresented: $isConfirmingDelete,
            titleVisibility: .visible
        ) {
            let count = model.markedIDs.count
            Button("Move \(count) to Recently Deleted", role: .destructive) {
                model.deleteMarkedToRecentlyDeleted()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            let count = model.markedIDs.count
            let itemWord = count == 1 ? "photo" : "photos"
            let size = ByteCountFormatter.string(fromByteCount: model.markedTotalBytes, countStyle: .file)
            Text(
                "Photos will ask you to confirm moving \(count) \(itemWord) (\(size)) to Recently Deleted, "
                    + "where they remain recoverable for 30 days."
            )
        }
        .onChange(of: model.lastCompletedScanID) { _, newID in
            guard newID != nil, let report = model.report else { return }
            StudioHaptics.success()
            if report.findings.isEmpty {
                studioToast?.show(
                    "Scan complete · No hygiene issues",
                    systemImage: "checkmark.circle.fill",
                    tint: .green
                )
            } else {
                let count = report.findings.count
                let itemWord = count == 1 ? "item" : "items"
                studioToast?.show(
                    "Found \(count) \(itemWord) to review",
                    systemImage: "checkmark.circle.fill",
                    tint: tint
                )
            }
        }
        .onChange(of: model.lastDeletedCount) { _, newCount in
            guard let newCount, newCount > 0 else { return }
            let photoWord = newCount == 1 ? "photo" : "photos"
            let message: String
            if model.lastDeletedBytes > 0 {
                let sizeText = ByteCountFormatter.string(
                    fromByteCount: model.lastDeletedBytes, countStyle: .file)
                message = "Moved \(newCount) \(photoWord) (\(sizeText)) to Recently Deleted"
            } else {
                message = "Moved \(newCount) \(photoWord) to Recently Deleted"
            }
            StudioHaptics.success()
            studioToast?.show(
                message,
                systemImage: "trash",
                tint: .orange
            )
        }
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

    // MARK: - Sections

    private var configurationSection: some View {
        Section("Scan Configuration") {
            Toggle("Blurry Shots", isOn: $model.options.includeBlurry)
                .disabled(model.isWorking)
            Toggle("Dark / Pocket Shots", isOn: $model.options.includeDarkPocket)
                .disabled(model.isWorking)
            Toggle("Overexposed Photos", isOn: $model.options.includeOverexposed)
                .disabled(model.isWorking)
            Toggle("Old Screenshots", isOn: $model.options.includeOldScreenshots)
                .disabled(model.isWorking)

            if model.options.includeOldScreenshots {
                Picker("Screenshot Age", selection: $model.options.screenshotMinAgeDays) {
                    ForEach(Self.screenshotAgeChoices, id: \.self) { days in
                        Text("Older than \(days) days").tag(days)
                    }
                }
                .disabled(model.isWorking)
            }

            Toggle("Protect Favorites", isOn: $model.options.excludeFavorites)
                .disabled(model.isWorking)

            HStack {
                Button("Scan Photos Library") {
                    StudioHaptics.lightImpact()
                    model.startScan()
                }
                .buttonStyle(.borderedProminent)
                .disabled(!model.canScan)

                Spacer()

                if model.report != nil && !model.isWorking {
                    Button("Clear", role: .destructive) {
                        StudioHaptics.selection()
                        searchText = ""
                        model.clear()
                    }
                }
            }
        }
    }

    private var scanningProgressSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.small)
                    Text(model.statusText ?? "Inspecting Photos library…")
                        .font(.callout.weight(.semibold).monospacedDigit())
                    Spacer(minLength: 0)
                }

                if let progress = model.progress, progress.total > 0 {
                    ProgressView(value: progress.fraction)
                        .progressViewStyle(.linear)
                }
            }
            .padding(density.cardPadding)
            .studioGlassSurface(cornerRadius: density.cardCornerRadius, tint: tint)
            .listRowInsets(EdgeInsets(top: 6, leading: 6, bottom: 6, trailing: 6))
            .listRowBackground(Color.clear)
        }
    }

    private var authorizationSection: some View {
        Section {
            ContentUnavailableView {
                Label("Photos Access Needed", systemImage: "photo.on.rectangle.angled")
            } description: {
                Text(
                    "Allow Photos access to inspect local thumbnails for blurry shots, exposure issues, "
                        + "and old screenshots without downloading from iCloud."
                )
            } actions: {
                #if os(macOS)
                    Button("Open Privacy Settings") {
                        if let url = URL(
                            string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Photos")
                        {
                            openURL(url)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                #elseif os(iOS)
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            openURL(url)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                #endif
            }
        }
    }

    private func summarySection(_ report: PhotosDeepHygieneReport) -> some View {
        Section("Summary & Categories") {
            VStack(alignment: .leading, spacing: density == .compact ? 8 : 12) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(ByteCountFormatter.string(fromByteCount: report.totalReclaimableBytes, countStyle: .file))
                            .font(.title2.weight(.semibold).monospacedDigit())
                        let issueWord = report.findings.count == 1 ? "issue" : "issues"
                        let inspectedSummary =
                            "\(report.findings.count) \(issueWord) across "
                            + "\(report.inspectedPhotoCount) inspected photos"
                        Text(inspectedSummary)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if report.skippedFavoritesCount > 0 {
                        let favWord = report.skippedFavoritesCount == 1 ? "favorite" : "favorites"
                        Label("\(report.skippedFavoritesCount) \(favWord) protected", systemImage: "heart.fill")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        CategoryFilterPill(
                            title: "All",
                            systemImage: "square.grid.2x2",
                            count: report.findings.count,
                            bytes: report.totalReclaimableBytes,
                            tint: tint,
                            isSelected: model.selectedFilter == nil
                        ) {
                            StudioHaptics.selection()
                            model.selectedFilter = nil
                        }

                        ForEach(PhotosDeepIssueKind.allCases) { kind in
                            CategoryFilterPill(
                                title: kind.shortTitle,
                                systemImage: kind.systemImage,
                                count: report.count(for: kind),
                                bytes: report.bytes(for: kind),
                                tint: kind.tint,
                                isSelected: model.selectedFilter == kind
                            ) {
                                StudioHaptics.selection()
                                model.selectedFilter = (model.selectedFilter == kind) ? nil : kind
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
            .padding(density.cardPadding)
            .studioGlassSurface(cornerRadius: density.cardCornerRadius, tint: tint)
            .listRowInsets(EdgeInsets(top: 6, leading: 6, bottom: 6, trailing: 6))
            .listRowBackground(Color.clear)
        }
    }

    private var findingsFilterField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)

            TextField("Filter findings by filename or reason…", text: $searchText)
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
    private func findingsSection(_ report: PhotosDeepHygieneReport) -> some View {
        let query = trimmedQuery
        let items =
            query.isEmpty
            ? model.visibleFindings
            : model.visibleFindings.filter { finding in
                finding.fileName.localizedCaseInsensitiveContains(query)
                    || finding.reason.localizedCaseInsensitiveContains(query)
                    || finding.kind.title.localizedCaseInsensitiveContains(query)
            }

        if report.findings.isEmpty {
            let photoWord = report.inspectedPhotoCount == 1 ? "photo" : "photos"
            Section {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.title2)
                        .foregroundStyle(.green)
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 4) {
                        Text("Library Looks Clean · Inspected \(report.inspectedPhotoCount) \(photoWord)")
                            .font(.headline.monospacedDigit())
                            .foregroundStyle(.primary)
                        Text("Your inspected photos look sharp, well-exposed, and free of old screenshots.")
                            .font(.callout)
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
        } else if items.isEmpty {
            Section {
                findingsFilterField
                if !query.isEmpty {
                    ContentUnavailableView(
                        "No Matching Findings",
                        systemImage: "magnifyingglass",
                        description: Text("No findings match \"\(query)\".")
                    )
                } else {
                    ContentUnavailableView(
                        "No Items in This Category",
                        systemImage: "line.3.horizontal.decrease.circle",
                        description: Text("Select another category pill above or show all findings.")
                    )
                }
            }
        } else {
            Section {
                findingsFilterField
                ForEach(items) { finding in
                    FindingRow(
                        finding: finding,
                        thumbnail: model.thumbnails[finding.id],
                        isMarked: model.markedIDs.contains(finding.id),
                        onToggle: { model.toggleMark(id: finding.id) },
                        onAppearThumbnail: { model.loadThumbnailIfNeeded(for: finding.id) }
                    )
                }
            } header: {
                HStack {
                    Text(findingsHeaderText(visibleCount: items.count, totalCount: report.findings.count))
                        .monospacedDigit()
                    Spacer()
                    if model.allVisibleMarked {
                        Button("Unmark All") {
                            StudioHaptics.selection()
                            model.unmarkAll()
                        }
                        .font(.caption.weight(.medium))
                        .buttonStyle(.borderless)
                        .disabled(model.isWorking)
                    } else {
                        Button("Mark All Visible") {
                            StudioHaptics.selection()
                            model.markAllVisible()
                        }
                        .font(.caption.weight(.medium))
                        .buttonStyle(.borderless)
                        .disabled(model.isWorking)
                    }
                }
            }
        }
    }

    // MARK: - Bottom Bar

    @ViewBuilder
    private var bottomBar: some View {
        HStack(spacing: 12) {
            if model.isWorking {
                if let progress = model.progress, progress.total > 0 {
                    VStack(alignment: .leading, spacing: 4) {
                        ProgressView(value: progress.fraction)
                            .frame(maxWidth: 220)
                        Text(model.statusText ?? "Scanning…")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                } else {
                    ProgressView()
                        .controlSize(.small)
                    Text(model.statusText ?? "Working…")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Cancel", role: .cancel) {
                    StudioHaptics.selection()
                    model.cancelScan()
                }
                .keyboardShortcut(.cancelAction)
            } else {
                Button(model.report == nil ? "Scan Photos Library" : "Rescan Library") {
                    StudioHaptics.lightImpact()
                    model.startScan()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.return, modifiers: .command)
                #if os(macOS)
                    .help("Scan Photos library (⌘↩)")
                #endif
                .disabled(!model.canScan)

                Spacer()

                if !model.markedIDs.isEmpty {
                    let count = model.markedIDs.count
                    let bytes = ByteCountFormatter.string(fromByteCount: model.markedTotalBytes, countStyle: .file)
                    Button("Move \(count) to Recently Deleted (\(bytes))", role: .destructive) {
                        isConfirmingDelete = true
                    }
                    .monospacedDigit()
                    .buttonStyle(.bordered)
                }
            }
        }
    }

    private func findingsHeaderText(visibleCount: Int, totalCount: Int) -> String {
        if !trimmedQuery.isEmpty {
            return "Matches (\(visibleCount))"
        }
        if let filter = model.selectedFilter {
            return "\(filter.shortTitle) (\(visibleCount))"
        }
        return "Findings (\(totalCount))"
    }
}

private struct CategoryFilterPill: View {
    let title: String
    let systemImage: String
    let count: Int
    let bytes: Int64
    let tint: Color
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: systemImage)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(isSelected ? Color.white : tint)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(title) (\(count))")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(isSelected ? Color.white : Color.primary)
                    Text(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(isSelected ? Color.white.opacity(0.85) : Color.secondary)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                Capsule()
                    .fill(isSelected ? tint : Color.secondary.opacity(0.14))
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct FindingRow: View {
    let finding: PhotosDeepHygieneFinding
    let thumbnail: CGImage?
    let isMarked: Bool
    let onToggle: () -> Void
    let onAppearThumbnail: () -> Void

    var body: some View {
        Button {
            StudioHaptics.selection()
            onToggle()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: isMarked ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isMarked ? finding.kind.tint : Color.secondary)
                    .accessibilityHidden(true)

                thumbnailView
                    .frame(width: 44, height: 44)
                    .clipShape(.rect(cornerRadius: 8))
                    .onAppear(perform: onAppearThumbnail)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(finding.fileName)
                            .lineLimit(1)
                            .truncationMode(.middle)

                        Label(finding.kind.title, systemImage: finding.kind.systemImage)
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(finding.kind.tint.opacity(0.16), in: .capsule)
                            .foregroundStyle(finding.kind.tint)
                            .lineLimit(1)
                    }

                    Text(metadataCaption)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }

                Spacer()

                Text(ByteCountFormatter.string(fromByteCount: finding.byteSize, countStyle: .file))
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isMarked ? .isSelected : [])
    }

    @ViewBuilder
    private var thumbnailView: some View {
        if let thumbnail {
            Image(decorative: thumbnail, scale: 1)
                .resizable()
                .scaledToFill()
        } else {
            Image(systemName: finding.kind.systemImage)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.quaternary.opacity(0.5))
                .accessibilityHidden(true)
        }
    }

    private var metadataCaption: String {
        var parts = [finding.reason]
        if finding.kind != .oldScreenshot {
            let sharpness = String(format: "%.1f", finding.sharpnessScore)
            let brightness = Int((finding.meanLuminance * 100.0).rounded())
            parts.append("Sharpness \(sharpness) · Luma \(brightness)%")
        }
        if finding.pixelWidth > 0 && finding.pixelHeight > 0 {
            parts.append("\(finding.pixelWidth)×\(finding.pixelHeight)")
        }
        return parts.joined(separator: " · ")
    }
}
