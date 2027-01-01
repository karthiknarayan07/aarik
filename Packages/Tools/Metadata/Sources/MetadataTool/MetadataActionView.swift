import AppCore
#if os(macOS)
    import AppKit
#endif
import Foundation
import MediaEngine
import SwiftUI
import UniformTypeIdentifiers

/// Main workspace view shared across Mac and iPhone for each Privacy & Files action.
public struct MetadataActionView: View {
    private let workspace: MetadataWorkspace
    private let action: MetadataAction
    private let onOpenAction: ((MetadataAction) -> Void)?

    public init(
        workspace: MetadataWorkspace,
        action: MetadataAction,
        onOpenAction: ((MetadataAction) -> Void)? = nil
    ) {
        self.workspace = workspace
        self.action = action
        self.onOpenAction = onOpenAction
    }

    public var body: some View {
        if action == .specMatrix {
            MediaSpecMatrixView(model: workspace.model(for: action))
        } else {
            MetadataActionContent(
                workspace: workspace,
                model: workspace.model(for: action),
                onOpenAction: onOpenAction
            )
        }
    }
}

private struct MetadataActionContent: View {
    let workspace: MetadataWorkspace
    @Bindable var model: MetadataToolModel
    let onOpenAction: ((MetadataAction) -> Void)?
    @Environment(\.studioDensity) private var density
    @Environment(\.studioToast) private var studioToast
    #if os(iOS)
        @Environment(\.openToolRoute) private var openToolRoute
    #endif
    @State private var isImporting = false
    @State private var isImportingSecondCompare = false
    @State private var exportURLs: [URL] = []
    @State private var isExportingFolder = false
    @State private var isConfirmingDateFix = false
    @State private var isConfirmingRename = false
    @State private var exportStatusMessage: String?
    @State private var isTargeted = false

    private var isEmpty: Bool { model.inputURLs.isEmpty }

    var body: some View {
        Group {
            if isEmpty {
                emptyState
            } else {
                mainForm
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .tint(model.action.color)
        .safeAreaBar(edge: .bottom) {
            if !isEmpty { bottomBar.padding(.horizontal, density.cardPadding).padding(.vertical, 12) }
        }
        .overlay { dropHighlight }
        .dropDestination(for: URL.self) { urls, _ in
            let valid = urls.filter(MetadataWorkspace.isSupported)
            guard !valid.isEmpty else { return false }
            model.addFiles(valid)
            return true
        } isTargeted: {
            isTargeted = $0
        }
        #if os(iOS)
            .navigationTitle(model.action.title)
        #endif
        .studioFileImporter(
            isPresented: $isImporting,
            allowedContentTypes: MetadataAction.allowedContentTypes,
            allowsMultipleSelection: model.action != .inspect
        ) { result in
            if case .success(let urls) = result {
                model.addFiles(urls)
            }
        }
        .studioFileImporter(
            isPresented: $isImportingSecondCompare,
            allowedContentTypes: MetadataAction.allowedContentTypes
        ) { result in
            if case .success(let url) = result {
                model.setSecondComparisonFile(url)
            }
        }
        .studioFileImporter(
            isPresented: $isExportingFolder,
            allowedContentTypes: [.folder]
        ) { result in
            if case .success(let folder) = result {
                copyExportFiles(to: folder)
            }
        }
        .confirmationDialog("Apply Capture Date Changes?", isPresented: $isConfirmingDateFix, titleVisibility: .visible)
        {
            Button("Apply Date Changes") { model.applyDateFixes() }
            Button("Cancel", role: .cancel) {}
        } message: {
            let count = model.datePreviews.count
            let fileWord = count == 1 ? "file" : "files"
            Text("Updates timestamps on \(count) \(fileWord) in place. You can undo right afterward.")
        }
        .confirmationDialog("Rename Selected Files?", isPresented: $isConfirmingRename, titleVisibility: .visible) {
            let count = model.renamePlan.filter(\.needsRename).count
            let fileWord = count == 1 ? "File" : "Files"
            Button("Rename \(count) \(fileWord)") { model.applyBatchRename() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Renames the matched files in place using the previewed names. You can undo right afterward.")
        }
        .onChange(of: model.scrubResults) { oldValue, newValue in
            guard !newValue.isEmpty, newValue != oldValue else { return }
            let count = newValue.count
            let word = count == 1 ? "clean copy" : "clean copies"
            StudioHaptics.success()
            studioToast?.show("Created \(count) \(word)", systemImage: "checkmark.shield.fill", tint: .green)
        }
        .onChange(of: model.lastDateUndoReceipt) { oldValue, newValue in
            if let receipt = newValue {
                StudioHaptics.success()
                studioToast?.show(
                    receipt.appliedDateDescription,
                    systemImage: "calendar.badge.checkmark",
                    tint: .green
                )
            } else if oldValue != nil {
                StudioHaptics.success()
                studioToast?.show(
                    "Restored previous file dates",
                    systemImage: "arrow.uturn.backward.circle.fill",
                    tint: .green
                )
            }
        }
        .onChange(of: model.lastRenameUndoReceipt) { oldValue, newValue in
            if let receipt = newValue {
                let count = receipt.moves.count
                let message = count == 1 ? "Renamed 1 file" : "Renamed \(count) files"
                StudioHaptics.success()
                studioToast?.show(message, systemImage: "checkmark.circle.fill", tint: .green)
            } else if oldValue != nil {
                StudioHaptics.success()
                studioToast?.show(
                    "Restored original filenames",
                    systemImage: "arrow.uturn.backward.circle.fill",
                    tint: .green
                )
            }
        }
    }

    private var emptyState: some View {
        VStack {
            Spacer(minLength: 16)
            VStack(spacing: density.sectionSpacing) {
                StudioHeroDropCanvas(
                    title: model.action.title,
                    subtitle: model.action.summary,
                    systemImage: model.action.systemImage,
                    tint: model.action.color,
                    badges: ["EXIF", "GPS", "PDF", "MP4"],
                    primaryButtonTitle: "Choose Photos or Files…",
                    isTargeted: isTargeted,
                    onPrimaryAction: { isImporting = true }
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

    private var mainForm: some View {
        Form {
            filesSection

            switch model.action {
            case .scrub:
                scrubRiskSection
                scrubOptionsSection
                if !model.scrubResults.isEmpty {
                    scrubResultBarSection
                    scrubResultsSection
                }
            case .inspect:
                if let report = model.inspectedAuditReport {
                    inspectAuditSection(report)
                }
                inspectSection
                if let comparison = model.comparison {
                    compareDiffSection(comparison)
                }
            case .specMatrix:
                EmptyView()
            case .fixDates:
                dateOptionsSection
                if let receipt = model.lastDateUndoReceipt, !receipt.entries.isEmpty {
                    dateFixResultBarSection(receipt)
                }
                if !model.datePreviews.isEmpty {
                    datePreviewSection
                }
            case .rename:
                renameOptionsSection
                if let receipt = model.lastRenameUndoReceipt, !receipt.moves.isEmpty {
                    renameResultBarSection(receipt)
                }
                if !model.renamePlan.isEmpty {
                    renamePreviewSection
                }
            }

            if let error = model.error {
                Section {
                    errorBanner(error)
                }
            }
        }
        .formStyle(.grouped)
    }

    private var filesSection: some View {
        Section("Selected Files (\(model.inputURLs.count))") {
            ForEach(model.inputURLs, id: \.standardizedFileURL.path) { url in
                HStack {
                    Image(systemName: iconName(for: url))
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    Text(url.lastPathComponent)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                }
            }
            .onDelete { model.removeFile(at: $0) }

            HStack {
                Button("Add Files…") { isImporting = true }
                Spacer()
                Button("Clear", role: .destructive) { model.clearAll() }
            }
        }
    }

    // MARK: - Scrub

    @ViewBuilder private var scrubRiskSection: some View {
        if let report = model.scrubAuditReport {
            Section("Privacy Risk") {
                privacyRiskBadge(report)
            }
        } else if model.isAuditingScrubInputs {
            Section("Privacy Risk") {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Checking privacy risk…")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var scrubOptionsSection: some View {
        Section("What to Remove") {
            VStack(alignment: .leading, spacing: 8) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(MetadataPrivacyProfile.allCases) { profile in
                            let isSelected = model.activePrivacyProfile == profile
                            Button {
                                StudioHaptics.selection()
                                model.applyPrivacyProfile(profile)
                            } label: {
                                Label(profile.title, systemImage: profile.systemImage)
                                    .font(.caption.weight(.semibold))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(
                                        isSelected ? model.action.color : Color.secondary.opacity(0.14),
                                        in: .capsule
                                    )
                                    .foregroundStyle(isSelected ? Color.white : Color.primary)
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(isSelected ? .isSelected : [])
                            .accessibilityIdentifier("metadata.profile.\(profile.id)")
                        }
                    }
                    .padding(.vertical, 2)
                }
                Text(model.activePrivacyProfile?.subtitle ?? "Custom tag selection")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Toggle("GPS & Location Coordinates", isOn: $model.scrubOptions.stripLocation)
            Toggle("Camera Model, Serial & Maker Notes", isOn: $model.scrubOptions.stripCameraAndDevice)
            Toggle("Author, Creator App & Keywords", isOn: $model.scrubOptions.stripAuthorAndDocument)
            Toggle("Creation & Capture Timestamps", isOn: $model.scrubOptions.stripDates)
        }
    }

    private var scrubResultBarSection: some View {
        let outputURLs = model.scrubResults.map(\.outputURL)
        let count = outputURLs.count
        let totalStripped = model.scrubResults.reduce(0) { $0 + $1.removedItems.count }
        let tagWord = totalStripped == 1 ? "tag" : "tags"
        let title = count == 1 ? outputURLs[0].lastPathComponent : "\(count) Clean Copies Ready"
        let subtitle = "\(totalStripped) \(tagWord) stripped · Originals unchanged"

        return Section {
            StudioResultBar(
                title: title,
                subtitle: subtitle,
                tint: .green,
                outputURLs: outputURLs
            ) {
                Button("Save All…", systemImage: "folder.badge.plus") {
                    exportURLs = outputURLs
                    isExportingFolder = true
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                #if os(macOS)
                    Button("Reveal", systemImage: "folder") {
                        NSWorkspace.shared.activateFileViewerSelecting(outputURLs)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                #else
                    ShareLink(items: outputURLs) {
                        Label("Share", systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                #endif
            }
        }
        .listRowBackground(Color.clear)
        .listRowInsets(.init())
    }

    private var scrubResultsSection: some View {
        Section("Verified Clean Copies") {
            ForEach(model.scrubResults, id: \.outputURL.standardizedFileURL.path) { item in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Label(item.outputURL.lastPathComponent, systemImage: "checkmark.shield.fill")
                            .foregroundStyle(.green)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        Text("\(item.removedItems.count) tags stripped")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    HStack(spacing: 12) {
                        #if os(macOS)
                            Button("Reveal in Finder") {
                                NSWorkspace.shared.activateFileViewerSelecting([item.outputURL])
                            }
                            .buttonStyle(.borderless)
                        #else
                            ShareLink(item: item.outputURL) {
                                Label("Share Clean Copy", systemImage: "square.and.arrow.up")
                            }
                        #endif
                    }
                    .font(.caption)
                }
            }

            Button {
                exportURLs = model.scrubResults.map(\.outputURL)
                isExportingFolder = true
            } label: {
                Label("Save All Clean Copies to Folder…", systemImage: "folder.badge.plus")
            }
            if let exportStatusMessage {
                Text(exportStatusMessage)
                    .font(.caption)
                    .foregroundStyle(.green)
            }
        }
    }

    // MARK: - Inspect & Compare

    private func inspectAuditSection(_ report: PrivacyAuditReport) -> some View {
        Section("Privacy Risk Audit") {
            VStack(alignment: .leading, spacing: 10) {
                privacyRiskBadge(report, showInlineGPS: false)

                if report.gpsSummary != nil || report.deviceSummary != nil || report.authorSummary != nil {
                    VStack(alignment: .leading, spacing: 6) {
                        if let gps = report.gpsSummary {
                            auditCallout(icon: "location.fill", color: .red, label: "GPS", value: gps)
                        }
                        if let device = report.deviceSummary {
                            auditCallout(icon: "camera.fill", color: .orange, label: "Device", value: device)
                        }
                        if let author = report.authorSummary {
                            auditCallout(icon: "person.fill", color: .orange, label: "Author", value: author)
                        }
                    }
                } else if let dateFinding = report.findings.first(where: { $0.id == "dates" }) {
                    auditCallout(icon: "calendar", color: .blue, label: "Dates", value: dateFinding.detail)
                }

                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        scrubInspectedButton
                        copyExportButtons
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        scrubInspectedButton
                        HStack(spacing: 8) {
                            copyExportButtons
                        }
                    }
                }
                .controlSize(.small)
            }
            .padding(.vertical, density.rowVerticalPadding / 2)
        }
    }

    @ViewBuilder private var scrubInspectedButton: some View {
        if let firstURL = model.inputURLs.first {
            Button {
                openScrub(for: firstURL)
            } label: {
                Label("Scrub This File", systemImage: "shield.checkered")
            }
            .buttonStyle(.borderedProminent)
            .tint(.green)
            .accessibilityIdentifier("metadata.inspect.scrubFile")
        }
    }

    @ViewBuilder private var copyExportButtons: some View {
        Button {
            model.copyInspectedMetadata(as: .json)
            StudioHaptics.selection()
            studioToast?.show("Copied JSON metadata", systemImage: "curlybraces", tint: .green)
        } label: {
            let copied = model.copiedExportFormat == .json
            Label(copied ? "Copied JSON" : "Copy JSON", systemImage: copied ? "checkmark" : "curlybraces")
        }
        .buttonStyle(.bordered)
        .tint(model.copiedExportFormat == .json ? .green : model.action.color)
        .accessibilityIdentifier("metadata.inspect.copyJSON")

        Button {
            model.copyInspectedMetadata(as: .csv)
            StudioHaptics.selection()
            studioToast?.show("Copied CSV metadata", systemImage: "tablecells", tint: .green)
        } label: {
            let copied = model.copiedExportFormat == .csv
            Label(copied ? "Copied CSV" : "Copy CSV", systemImage: copied ? "checkmark" : "tablecells")
        }
        .buttonStyle(.bordered)
        .tint(model.copiedExportFormat == .csv ? .green : model.action.color)
        .accessibilityIdentifier("metadata.inspect.copyCSV")
    }

    private func privacyRiskBadge(_ report: PrivacyAuditReport, showInlineGPS: Bool = true) -> some View {
        let color = riskColor(report.riskLevel)
        let subtitle = showInlineGPS ? (report.gpsSummary ?? report.riskLevel.summary) : report.riskLevel.summary
        return HStack(alignment: .top, spacing: 10) {
            Image(systemName: report.riskLevel.systemImage)
                .font(.title3)
                .foregroundStyle(color)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(report.badgeSummary)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(color)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(density.cardPadding - 4)
        .background(color.opacity(0.12), in: .rect(cornerRadius: 10))
        .accessibilityElement(children: .combine)
    }

    private func auditCallout(icon: String, color: Color, label: String, value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: icon)
                .font(.caption)
                .foregroundStyle(color)
                .frame(width: 16)
                .accessibilityHidden(true)
            Text(label)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.caption)
                .foregroundStyle(.primary)
                .textSelection(.enabled)
            Spacer(minLength: 4)
            Button {
                copyMetadataValue(value, label: label, tint: color)
            } label: {
                Image(systemName: "doc.on.doc")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .help("Copy \(label)")
            .accessibilityLabel("Copy \(label)")
        }
    }

    private func copyMetadataValue(_ value: String, label: String, tint: Color) {
        SystemPasteboard().copy(text: value)
        StudioHaptics.selection()
        studioToast?.show("Copied \(label)", systemImage: "doc.on.doc.fill", tint: tint)
    }

    private func riskColor(_ level: PrivacyRiskLevel) -> Color {
        switch level {
        case .clean: .green
        case .low: .blue
        case .medium: .orange
        case .high: .red
        }
    }

    private func openScrub(for url: URL) {
        workspace.sendToScrub(url)
        if let onOpenAction {
            onOpenAction(.scrub)
        } else {
            #if os(iOS)
                openToolRoute(ToolRoute(toolID: MetadataTool().id, page: MetadataAction.scrub.id))
            #endif
        }
    }

    private var inspectSection: some View {
        Section {
            if let inventory = model.inspectedInventory {
                ForEach(inventory.items, id: \.key) { item in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(item.displayName).font(.callout.weight(.medium))
                                if MetadataInspectorService.isPrivacySensitive(item) {
                                    Text("Private")
                                        .font(.caption2.weight(.semibold))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(.orange.opacity(0.18), in: .capsule)
                                        .foregroundStyle(.orange)
                                }
                            }
                            Text(item.key).font(.caption2).foregroundStyle(.tertiary)
                        }
                        Spacer()
                        Text(item.value)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.trailing)
                            .textSelection(.enabled)
                        Button {
                            copyMetadataValue(item.value, label: item.displayName, tint: model.action.color)
                        } label: {
                            Image(systemName: "doc.on.doc")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.borderless)
                        .help("Copy \(item.displayName)")
                        .accessibilityLabel("Copy \(item.displayName)")
                    }
                    .contextMenu {
                        Button("Copy Value", systemImage: "doc.on.doc") {
                            copyMetadataValue(item.value, label: item.displayName, tint: model.action.color)
                        }
                    }
                }
            } else if model.isWorking {
                ProgressView("Reading metadata…")
            }

            Button(model.compareSecondURL == nil ? "Compare With Another File…" : "Change Second File…") {
                isImportingSecondCompare = true
            }
        } header: {
            Text("Metadata Inventory")
        }
    }

    private func compareDiffSection(_ comparison: MetadataComparisonResult) -> some View {
        Section("Compare vs. \(comparison.secondURL.lastPathComponent)") {
            if comparison.diff.lost.isEmpty && comparison.diff.changed.isEmpty && comparison.addedItems.isEmpty {
                Text("All inspected metadata tags match.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(comparison.diff.lost, id: \.key) { item in
                    LabeledContent("- \(item.displayName)", value: item.value)
                        .foregroundStyle(.red)
                }
                ForEach(comparison.diff.changed, id: \.key) { change in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(change.displayName).font(.callout.weight(.medium))
                        Text("\(change.from) → \(change.to)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                ForEach(comparison.addedItems, id: \.key) { item in
                    LabeledContent("+ \(item.displayName)", value: item.value)
                        .foregroundStyle(.green)
                }
            }
        }
    }

    // MARK: - Fix Capture Dates

    private var dateOptionsSection: some View {
        Section("Timestamp Mode") {
            Toggle("Shift Timestamps Instead of Syncing", isOn: $model.useShiftHours)
            if model.useShiftHours {
                Stepper(
                    value: $model.shiftHours,
                    in: -24...24,
                    step: 0.5
                ) {
                    Text("Shift: \(model.shiftHours, specifier: "%+.1f") hours")
                        .monospacedDigit()
                }
            } else {
                Text("Aligns file creation & modified timestamps to embedded EXIF/QuickTime capture dates.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let status = model.dateStatusMessage {
                Text(status).font(.caption).foregroundStyle(.green)
            }
            if model.lastDateUndoReceipt != nil {
                Button("Undo Last Date Fix") { model.undoLastDateFix() }
            }
        }
    }

    private func dateFixResultBarSection(_ receipt: CaptureDateUndoReceipt) -> some View {
        let updatedURLs = receipt.entries.map(\.url)
        let count = updatedURLs.count
        let title = count == 1 ? updatedURLs[0].lastPathComponent : "\(count) Dates Updated"

        return Section {
            StudioResultBar(
                title: title,
                subtitle: receipt.appliedDateDescription,
                tint: .green,
                outputURLs: updatedURLs
            ) {
                #if os(macOS)
                    Button("Reveal", systemImage: "folder") {
                        NSWorkspace.shared.activateFileViewerSelecting(updatedURLs)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                #else
                    ShareLink(items: updatedURLs) {
                        Label("Share", systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                #endif

                Button("Undo", systemImage: "arrow.uturn.backward") {
                    model.undoLastDateFix()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .listRowBackground(Color.clear)
        .listRowInsets(.init())
    }

    private var datePreviewSection: some View {
        Section("Date Preview") {
            ForEach(model.datePreviews) { item in
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.url.lastPathComponent).font(.callout.weight(.medium))
                    HStack {
                        Text(item.origin.rawValue).font(.caption2).foregroundStyle(.secondary)
                        Spacer()
                        Text(item.proposedDate, format: .dateTime.year().month().day().hour().minute())
                            .font(.caption.monospacedDigit())
                    }
                }
            }
        }
    }

    // MARK: - Batch Rename

    private var renameOptionsSection: some View {
        Section("Naming Pattern") {
            Picker("Recipe", selection: $model.renamePreset) {
                ForEach(RenamePreset.allCases) { preset in
                    Text(preset.title).tag(preset)
                }
            }
            TextField("Pattern", text: $model.customTemplate)
                .font(.system(.body, design: .monospaced))
            Text("Tokens: {Date}, {Year}, {Month}, {Day}, {Name}, {CleanName}, {Counter}, {Resolution}")
                .font(.caption2)
                .foregroundStyle(.secondary)
            Stepper(value: $model.startingCounter, in: 1...9999) {
                Text("Start Counter at \(model.startingCounter)")
                    .monospacedDigit()
            }
            Picker("Letter Case", selection: $model.caseStyle) {
                ForEach(RenameCaseStyle.allCases) { style in
                    Text(style.title).tag(style)
                }
            }
            if let status = model.renameStatusMessage {
                Text(status).font(.caption).foregroundStyle(.green)
            }
            if model.canSuggestSmartNames {
                HStack {
                    Button("Suggest Smart Names", systemImage: "sparkles") {
                        model.suggestSmartNames()
                    }
                    if !model.smartStemOverrides.isEmpty {
                        Button("Reset to Pattern") { model.clearSmartNames() }
                            .foregroundStyle(.secondary)
                    }
                }
            }
            if model.lastRenameUndoReceipt != nil {
                Button("Undo Last Rename") { model.undoLastRename() }
            }
        }
    }

    private func renameResultBarSection(_ receipt: RenameUndoReceipt) -> some View {
        let renamedURLs = receipt.moves.map(\.toURL)
        let count = renamedURLs.count
        let title = count == 1 ? renamedURLs[0].lastPathComponent : "\(count) Files Renamed"
        let subtitle = model.renameStatusMessage ?? (count == 1 ? "Renamed 1 file." : "Renamed \(count) files.")

        return Section {
            StudioResultBar(
                title: title,
                subtitle: subtitle,
                tint: .green,
                outputURLs: renamedURLs
            ) {
                #if os(macOS)
                    Button("Reveal", systemImage: "folder") {
                        NSWorkspace.shared.activateFileViewerSelecting(renamedURLs)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                #else
                    ShareLink(items: renamedURLs) {
                        Label("Share", systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                #endif

                Button("Undo", systemImage: "arrow.uturn.backward") {
                    model.undoLastRename()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .listRowBackground(Color.clear)
        .listRowInsets(.init())
    }

    private var renamePreviewSection: some View {
        Section("Dry-Run Preview") {
            ForEach(model.renamePlan) { item in
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.originalName)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .strikethrough(item.needsRename)
                    HStack {
                        Text(item.proposedName)
                            .font(.callout.weight(.medium))
                            .foregroundStyle(item.needsRename ? .primary : .secondary)
                        Spacer()
                        if item.status == .collisionResolved {
                            Text("Unique suffix")
                                .font(.caption2)
                                .foregroundStyle(.orange)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Bottom Action Bar & Helpers

    @ViewBuilder private var bottomBar: some View {
        HStack {
            if model.isWorking {
                ProgressView().controlSize(.small)
                Text("Working…").font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("Cancel", role: .cancel) { model.cancelWork() }
                    .keyboardShortcut(.cancelAction)
            } else {
                Spacer()
                switch model.action {
                case .scrub:
                    Button("Create Clean Copies") { model.runScrub() }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.return, modifiers: .command)
                        #if os(macOS)
                            .help("Create clean copies (⌘↩)")
                        #endif
                        .disabled(model.inputURLs.isEmpty)
                case .inspect:
                    Button("Compare File…") { isImportingSecondCompare = true }
                        .buttonStyle(.bordered)
                        .keyboardShortcut(.return, modifiers: .command)
                        #if os(macOS)
                            .help("Compare with another file (⌘↩)")
                        #endif
                case .specMatrix:
                    EmptyView()
                case .fixDates:
                    Button("Apply Date Changes…") { isConfirmingDateFix = true }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.return, modifiers: .command)
                        #if os(macOS)
                            .help("Review and apply date changes (⌘↩)")
                        #endif
                        .disabled(model.datePreviews.isEmpty)
                case .rename:
                    let renameCount = model.renamePlan.filter(\.needsRename).count
                    let fileWord = renameCount == 1 ? "File" : "Files"
                    Button("Rename \(renameCount) \(fileWord)…") {
                        isConfirmingRename = true
                    }
                    .monospacedDigit()
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.return, modifiers: .command)
                    #if os(macOS)
                        .help("Review and rename matched files (⌘↩)")
                    #endif
                    .disabled(renameCount == 0)
                }
            }
        }
    }

    @ViewBuilder private var dropHighlight: some View {
        if isTargeted && !isEmpty {
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(model.action.color, lineWidth: 3)
                .padding(8)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private func copyExportFiles(to folder: URL) {
        let urls = exportURLs
        exportStatusMessage = nil
        Task {
            do {
                let saved = try await MetadataExportCopier.copyFiles(urls, to: folder)
                let word = saved.count == 1 ? "copy" : "copies"
                let message = "Saved \(saved.count) clean \(word) to \(folder.lastPathComponent)."
                exportStatusMessage = message
                StudioHaptics.success()
                studioToast?.show(message, systemImage: "checkmark.circle.fill", tint: .green)
                #if os(macOS)
                    if !saved.isEmpty {
                        NSWorkspace.shared.activateFileViewerSelecting(saved)
                    }
                #endif
            } catch is CancellationError {
                return
            } catch {
                model.error = "Could not save clean copies: \(error.localizedDescription)"
            }
        }
    }

    private func iconName(for url: URL) -> String {
        switch MetadataFileKind.detect(for: url) {
        case .image: "photo"
        case .video: "film"
        case .audio: "waveform"
        case .pdf: "doc.richtext"
        case .other: "doc"
        }
    }
}

/// Copies scrubbed metadata outputs into a user-selected folder off `@MainActor` using hidden sibling partials and
/// `AtomicOutput.moveWithoutReplacing`, so existing files are never overwritten and partial copies are never exposed.
enum MetadataExportCopier: Sendable {
    private static let maxCollisionAttempts = 10_000

    @concurrent
    static func copyFiles(_ urls: [URL], to folder: URL) async throws -> [URL] {
        try Task.checkCancellation()
        let folderAccessed = folder.startAccessingSecurityScopedResource()
        defer { if folderAccessed { folder.stopAccessingSecurityScopedResource() } }

        var written: [URL] = []
        written.reserveCapacity(urls.count)
        for url in urls {
            try Task.checkCancellation()
            let saved = try copyOneFileAtomically(url, to: folder)
            written.append(saved)
        }
        return written
    }

    private static func copyOneFileAtomically(_ file: URL, to folder: URL) throws -> URL {
        let fileAccessed = file.startAccessingSecurityScopedResource()
        defer { if fileAccessed { file.stopAccessingSecurityScopedResource() } }

        let fileName = file.lastPathComponent
        let stem = file.deletingPathExtension().lastPathComponent
        let ext = file.pathExtension
        let partialURL = folder.appending(path: ".\(fileName).partial-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: partialURL) }

        try FileManager.default.copyItem(at: file, to: partialURL)

        for suffix in 1...maxCollisionAttempts {
            try Task.checkCancellation()
            let candidateName: String
            if suffix == 1 {
                candidateName = fileName
            } else if ext.isEmpty {
                candidateName = "\(stem)-\(suffix)"
            } else {
                candidateName = "\(stem)-\(suffix).\(ext)"
            }
            let candidateURL = folder.appending(path: candidateName)
            do {
                try AtomicOutput.moveWithoutReplacing(partialURL, to: candidateURL)
                return candidateURL
            } catch let error as POSIXError where error.code == .EEXIST {
                continue
            }
        }
        throw POSIXError(.EEXIST)
    }
}
