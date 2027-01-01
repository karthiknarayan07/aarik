import AppCore
#if os(macOS)
    import AppKit
#endif
import Foundation
import SwiftUI

extension StorageCategory {
    var tintColor: Color {
        switch self {
        case .video: .blue
        case .image: .orange
        case .document: .purple
        case .archive: .indigo
        case .other: .gray
        }
    }
}

/// Standalone visual storage breakdown view wrapping `StorageBreakdownSections` in a grouped form.
public struct StorageBreakdownView: View {
    private let report: StorageBreakdownReport?
    private let isLoading: Bool
    @Binding private var selectedCategory: StorageCategory?
    private let markedForTrashIDs: Set<String>
    private let onToggleMark: (String) -> Void
    private let onPreview: (URL) -> Void

    @Environment(\.studioDensity) private var density
    @Environment(\.studioToast) private var studioToast

    public init(
        report: StorageBreakdownReport,
        selectedCategory: Binding<StorageCategory?>,
        markedForTrashIDs: Set<String>,
        onToggleMark: @escaping (String) -> Void,
        onPreview: @escaping (URL) -> Void
    ) {
        self.report = report
        self.isLoading = false
        self._selectedCategory = selectedCategory
        self.markedForTrashIDs = markedForTrashIDs
        self.onToggleMark = onToggleMark
        self.onPreview = onPreview
    }

    public init(
        report: StorageBreakdownReport?,
        isLoading: Bool,
        selectedCategory: Binding<StorageCategory?>,
        markedForTrashIDs: Set<String>,
        onToggleMark: @escaping (String) -> Void,
        onPreview: @escaping (URL) -> Void
    ) {
        self.report = report
        self.isLoading = isLoading
        self._selectedCategory = selectedCategory
        self.markedForTrashIDs = markedForTrashIDs
        self.onToggleMark = onToggleMark
        self.onPreview = onPreview
    }

    public var body: some View {
        Form {
            if isLoading && report == nil {
                Section {
                    HStack(spacing: 12) {
                        ProgressView()
                            .controlSize(.small)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Auditing storage breakdown…")
                                .font(.callout.weight(.semibold))
                            Text("Measuring subfolders and ranking largest files locally.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(density.cardPadding)
                    .studioGlassSurface(cornerRadius: density.cardCornerRadius, tint: .orange)
                    .listRowInsets(EdgeInsets(top: 6, leading: 6, bottom: 6, trailing: 6))
                    .listRowBackground(Color.clear)
                }
            } else if let report {
                StorageBreakdownSections(
                    report: report,
                    isLoading: isLoading,
                    selectedCategory: $selectedCategory,
                    markedForTrashIDs: markedForTrashIDs,
                    onToggleMark: onToggleMark,
                    onPreview: onPreview)
            } else {
                Section {
                    ContentUnavailableView(
                        "No Storage Audit Yet",
                        systemImage: "externaldrive",
                        description: Text("Choose a folder and run an audit to inspect storage usage.")
                    )
                }
            }
        }
        .formStyle(.grouped)
        .onChange(of: report) { oldReport, newReport in
            guard oldReport == nil, let newReport else { return }
            if newReport.totalFileCount == 0 {
                studioToast?.show(
                    "Audit complete · Folder is empty",
                    systemImage: "checkmark.circle.fill",
                    tint: .green
                )
            }
        }
    }
}

/// Grouped form sections displaying the stacked storage bar, top subfolders, and filterable largest files.
struct StorageBreakdownSections: View {
    let report: StorageBreakdownReport
    let isLoading: Bool
    @Binding var selectedCategory: StorageCategory?
    let markedForTrashIDs: Set<String>
    let onToggleMark: (String) -> Void
    let onPreview: (URL) -> Void

    @Environment(\.studioDensity) private var density
    @Environment(\.studioToast) private var studioToast

    init(
        report: StorageBreakdownReport,
        isLoading: Bool = false,
        selectedCategory: Binding<StorageCategory?>,
        markedForTrashIDs: Set<String>,
        onToggleMark: @escaping (String) -> Void,
        onPreview: @escaping (URL) -> Void
    ) {
        self.report = report
        self.isLoading = isLoading
        self._selectedCategory = selectedCategory
        self.markedForTrashIDs = markedForTrashIDs
        self.onToggleMark = onToggleMark
        self.onPreview = onPreview
    }

    private var filteredFiles: [StorageFileEntry] {
        report.largestFiles(for: selectedCategory)
    }

    private var nonEmptyBuckets: [StorageCategoryBucket] {
        report.categories.filter { $0.totalBytes > 0 }
    }

    var body: some View {
        breakdownSection

        if !report.topFolders.isEmpty {
            topFoldersSection
        }

        if !report.largestFiles.isEmpty {
            largestFilesSection
        }
    }

    // MARK: - Stacked Storage Bar & Legend

    private var breakdownSection: some View {
        Section("Storage Breakdown") {
            VStack(alignment: .leading, spacing: density == .compact ? 8 : 12) {
                if isLoading {
                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                        Text("Refreshing storage breakdown…")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .studioGlassSurface(cornerRadius: 10, tint: .orange)
                }

                if report.totalFileCount == 0 {
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: "folder.badge.checkmark")
                            .font(.title2)
                            .foregroundStyle(.green)
                            .accessibilityHidden(true)

                        VStack(alignment: .leading, spacing: 4) {
                            Text("Folder Is Empty")
                                .font(.headline)
                            Text(
                                "No regular files were found in \(report.rootURL.lastPathComponent). "
                                    + "Hidden files and symlinks are skipped for safety."
                            )
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(density.cardPadding)
                    .studioGlassSurface(cornerRadius: density.cardCornerRadius, tint: .green)
                    .accessibilityElement(children: .combine)
                } else {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(ByteCountFormatter.string(fromByteCount: report.totalBytes, countStyle: .file))
                                .font(.title2.weight(.semibold).monospacedDigit())
                            let fileWord = report.totalFileCount == 1 ? "file" : "files"
                            Text("\(report.totalFileCount) \(fileWord) in \(report.rootURL.lastPathComponent)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if selectedCategory != nil {
                            Button("Show All") {
                                StudioHaptics.selection()
                                selectedCategory = nil
                            }
                            .font(.caption.weight(.medium))
                            .buttonStyle(.borderless)
                        }
                        Button {
                            copyBreakdownSummary()
                        } label: {
                            Label("Copy Summary", systemImage: "doc.on.doc")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        #if os(macOS)
                            .help("Copy storage breakdown summary")
                        #endif
                    }

                    stackedBar

                    if !report.categories.isEmpty {
                        legendGrid
                    }
                }
            }
            .padding(.vertical, density.rowVerticalPadding / 2)
        }
    }

    private var stackedBar: some View {
        GeometryReader { geo in
            let spacing: CGFloat = 2
            let widths = segmentWidths(
                buckets: nonEmptyBuckets,
                totalBytes: report.totalBytes,
                availableWidth: geo.size.width,
                spacing: spacing)

            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 6)
                    .fill(Color.secondary.opacity(0.14))

                if !widths.isEmpty {
                    HStack(spacing: spacing) {
                        ForEach(Array(nonEmptyBuckets.enumerated()), id: \.element.id) { index, bucket in
                            let isDimmed = selectedCategory != nil && selectedCategory != bucket.category
                            let formatted = ByteCountFormatter.string(
                                fromByteCount: bucket.totalBytes, countStyle: .file)
                            Button {
                                StudioHaptics.selection()
                                selectedCategory = selectedCategory == bucket.category ? nil : bucket.category
                            } label: {
                                Rectangle()
                                    .fill(bucket.category.tintColor.opacity(isDimmed ? 0.25 : 1.0))
                                    .frame(width: widths[index], height: geo.size.height)
                            }
                            .buttonStyle(.plain)
                            .help("\(bucket.category.title): \(formatted)")
                            .accessibilityLabel("\(bucket.category.title), \(formatted)")
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                }
            }
        }
        .frame(height: 18)
    }

    private var legendGrid: some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 155), spacing: 8)],
            alignment: .leading,
            spacing: 8
        ) {
            ForEach(report.categories) { bucket in
                let isSelected = selectedCategory == bucket.category
                let formatted = ByteCountFormatter.string(fromByteCount: bucket.totalBytes, countStyle: .file)
                let countWord = bucket.fileCount == 1 ? "file" : "files"
                Button {
                    StudioHaptics.selection()
                    selectedCategory = isSelected ? nil : bucket.category
                } label: {
                    HStack(spacing: 8) {
                        Circle()
                            .fill(bucket.category.tintColor)
                            .frame(width: 9, height: 9)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(bucket.category.title)
                                .font(.caption.weight(.medium))
                                .lineLimit(1)
                            Text("\(bucket.fileCount) \(countWord) · \(formatted)")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 8)
                            .fill(isSelected ? bucket.category.tintColor.opacity(0.16) : Color.secondary.opacity(0.08))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(
                                isSelected ? bucket.category.tintColor.opacity(0.65) : Color.clear,
                                lineWidth: 1)
                    )
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - Top Subfolders

    private var topFoldersSection: some View {
        let maxFolderBytes = max(Int64(1), report.topFolders.first?.totalBytes ?? 1)
        return Section("Largest Subfolders (\(report.topFolders.count))") {
            ForEach(report.topFolders) { folder in
                let fraction = Double(folder.totalBytes) / Double(maxFolderBytes)
                let formatted = ByteCountFormatter.string(fromByteCount: folder.totalBytes, countStyle: .file)
                let fileWord = folder.fileCount == 1 ? "file" : "files"
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Image(systemName: "folder.fill")
                            .foregroundStyle(.orange)
                        Text(folder.name)
                            .font(.callout.weight(.medium))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Text("\(folder.fileCount) \(fileWord)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(formatted)
                            .font(.callout.monospacedDigit())
                            .foregroundStyle(.secondary)

                        #if os(macOS)
                            Button {
                                NSWorkspace.shared.activateFileViewerSelecting([folder.folderURL])
                                StudioHaptics.selection()
                                studioToast?.show(
                                    "Revealed \(folder.name) in Finder",
                                    systemImage: "folder",
                                    tint: .secondary
                                )
                            } label: {
                                Image(systemName: "folder")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.borderless)
                            .help("Reveal in Finder")
                            .accessibilityLabel("Reveal \(folder.name) in Finder")
                        #endif
                    }

                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(Color.secondary.opacity(0.14))
                            Capsule()
                                .fill(Color.orange.gradient)
                                .frame(width: min(geo.size.width, max(4, geo.size.width * CGFloat(fraction))))
                        }
                    }
                    .frame(height: 6)
                }
                .padding(.vertical, 2)
            }
        }
    }

    // MARK: - Largest Files with Category Filter Pills

    private var largestFilesSection: some View {
        Section("Largest Files (\(filteredFiles.count))") {
            categoryFilterPills

            if filteredFiles.isEmpty, let activeCategory = selectedCategory {
                Text("No files in \(activeCategory.title).")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 4)
            } else {
                ForEach(filteredFiles) { file in
                    largestFileRow(file)
                }
            }
        }
    }

    private var categoryFilterPills: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                filterPill(
                    title: "All",
                    symbol: nil,
                    tint: .orange,
                    isSelected: selectedCategory == nil
                ) {
                    StudioHaptics.selection()
                    selectedCategory = nil
                }

                ForEach(StorageCategory.allCases) { category in
                    filterPill(
                        title: category.filterTitle,
                        symbol: category.systemImage,
                        tint: category.tintColor,
                        isSelected: selectedCategory == category
                    ) {
                        StudioHaptics.selection()
                        selectedCategory = category
                    }
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func filterPill(
        title: String,
        symbol: String?,
        tint: Color,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.caption2)
                }
                Text(title)
                    .font(.caption.weight(isSelected ? .semibold : .medium))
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
    }

    private func largestFileRow(_ file: StorageFileEntry) -> some View {
        let marked = markedForTrashIDs.contains(file.id)
        return HStack(spacing: 10) {
            Button {
                StudioHaptics.selection()
                onToggleMark(file.id)
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: marked ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(marked ? Color.orange : Color.secondary)
                    Image(systemName: file.category.systemImage)
                        .foregroundStyle(file.category.tintColor)
                        .frame(width: 20)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(file.name)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Text(fileSubtitle(file))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(ByteCountFormatter.string(fromByteCount: file.byteSize, countStyle: .file))
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)

            Button {
                onPreview(file.url)
            } label: {
                Image(systemName: "eye")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .help("Quick Look")
            .accessibilityLabel("Quick Look \(file.name)")

            #if os(macOS)
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([file.url])
                    StudioHaptics.selection()
                    studioToast?.show(
                        "Revealed \(file.name) in Finder",
                        systemImage: "folder",
                        tint: .secondary
                    )
                } label: {
                    Image(systemName: "folder")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .help("Reveal in Finder")
                .accessibilityLabel("Reveal \(file.name) in Finder")
            #endif
        }
    }

    private func copyBreakdownSummary() {
        let totalSize = ByteCountFormatter.string(fromByteCount: report.totalBytes, countStyle: .file)
        let fileWord = report.totalFileCount == 1 ? "file" : "files"
        var lines: [String] = [
            "Storage Breakdown — \(report.rootURL.lastPathComponent)",
            "Total: \(totalSize) across \(report.totalFileCount) \(fileWord)",
        ]
        if !nonEmptyBuckets.isEmpty {
            lines.append("")
            lines.append("Categories:")
            for bucket in nonEmptyBuckets {
                let size = ByteCountFormatter.string(fromByteCount: bucket.totalBytes, countStyle: .file)
                let countWord = bucket.fileCount == 1 ? "file" : "files"
                lines.append("- \(bucket.category.title): \(size) (\(bucket.fileCount) \(countWord))")
            }
        }
        if !report.topFolders.isEmpty {
            lines.append("")
            lines.append("Largest Subfolders:")
            for folder in report.topFolders.prefix(5) {
                let size = ByteCountFormatter.string(fromByteCount: folder.totalBytes, countStyle: .file)
                lines.append("- \(folder.name): \(size)")
            }
        }
        SystemPasteboard().copy(text: lines.joined(separator: "\n"))
        StudioHaptics.selection()
        studioToast?.show(
            "Copied storage summary",
            systemImage: "doc.on.doc.fill",
            tint: .green
        )
    }

    private func fileSubtitle(_ file: StorageFileEntry) -> String {
        if let modifiedDate = file.modifiedDate {
            let dateText = modifiedDate.formatted(date: .abbreviated, time: .omitted)
            return "\(file.category.title) · \(dateText)"
        }
        return file.category.title
    }

    private func segmentWidths(
        buckets: [StorageCategoryBucket],
        totalBytes: Int64,
        availableWidth: CGFloat,
        spacing: CGFloat
    ) -> [CGFloat] {
        guard !buckets.isEmpty, totalBytes > 0, availableWidth > 0 else { return [] }
        let totalSpacing = spacing * CGFloat(max(0, buckets.count - 1))
        let usableWidth = max(0, availableWidth - totalSpacing)
        guard usableWidth > 0 else { return buckets.map { _ in 0 } }

        let minSegment: CGFloat = min(6, usableWidth / CGFloat(buckets.count))
        let rawWidths = buckets.map { bucket -> CGFloat in
            let fraction = CGFloat(bucket.totalBytes) / CGFloat(totalBytes)
            return max(minSegment, usableWidth * fraction)
        }
        let sum = rawWidths.reduce(0, +)
        guard sum > usableWidth, sum > 0 else { return rawWidths }
        let scale = usableWidth / sum
        return rawWidths.map { $0 * scale }
    }
}
