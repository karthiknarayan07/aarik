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
    private let report: StorageBreakdownReport
    @Binding private var selectedCategory: StorageCategory?
    private let markedForTrashIDs: Set<String>
    private let onToggleMark: (String) -> Void
    private let onPreview: (URL) -> Void

    public init(
        report: StorageBreakdownReport,
        selectedCategory: Binding<StorageCategory?>,
        markedForTrashIDs: Set<String>,
        onToggleMark: @escaping (String) -> Void,
        onPreview: @escaping (URL) -> Void
    ) {
        self.report = report
        self._selectedCategory = selectedCategory
        self.markedForTrashIDs = markedForTrashIDs
        self.onToggleMark = onToggleMark
        self.onPreview = onPreview
    }

    public var body: some View {
        Form {
            StorageBreakdownSections(
                report: report,
                selectedCategory: $selectedCategory,
                markedForTrashIDs: markedForTrashIDs,
                onToggleMark: onToggleMark,
                onPreview: onPreview)
        }
        .formStyle(.grouped)
    }
}

/// Grouped form sections displaying the stacked storage bar, top subfolders, and filterable largest files.
struct StorageBreakdownSections: View {
    let report: StorageBreakdownReport
    @Binding var selectedCategory: StorageCategory?
    let markedForTrashIDs: Set<String>
    let onToggleMark: (String) -> Void
    let onPreview: (URL) -> Void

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
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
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
                            selectedCategory = nil
                        }
                        .font(.caption.weight(.medium))
                        .buttonStyle(.borderless)
                    }
                }

                stackedBar

                if !report.categories.isEmpty {
                    legendGrid
                }
            }
            .padding(.vertical, 4)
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
                    selectedCategory = nil
                }

                ForEach(StorageCategory.allCases) { category in
                    filterPill(
                        title: category.filterTitle,
                        symbol: category.systemImage,
                        tint: category.tintColor,
                        isSelected: selectedCategory == category
                    ) {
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
