import AppCore
import SwiftUI
import WidgetKit

struct StudioQuickLaunchEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot
}

struct StudioQuickLaunchProvider: TimelineProvider {
    private static let previewSnapshot = WidgetSnapshot(
        savedBytes: 2_400_000_000,
        queueCount: 3,
        completedCount: 8,
        isPaused: false
    )

    func placeholder(in context: Context) -> StudioQuickLaunchEntry {
        StudioQuickLaunchEntry(date: .now, snapshot: Self.previewSnapshot)
    }

    func getSnapshot(in context: Context, completion: @escaping @Sendable (StudioQuickLaunchEntry) -> Void) {
        let stored = WidgetSnapshotStore()?.load()
        let snapshot = stored ?? (context.isPreview ? Self.previewSnapshot : .empty)
        completion(StudioQuickLaunchEntry(date: .now, snapshot: snapshot))
    }

    func getTimeline(
        in context: Context,
        completion: @escaping @Sendable (Timeline<StudioQuickLaunchEntry>) -> Void
    ) {
        let snapshot = WidgetSnapshotStore()?.loadOrEmpty() ?? .empty
        let entry = StudioQuickLaunchEntry(date: .now, snapshot: snapshot)
        completion(Timeline(entries: [entry], policy: .never))
    }
}

struct StudioQuickLaunchWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let snapshot: WidgetSnapshot

    private static let smallTargets: [StudioQuickLaunchTarget] = [
        .scanDocument,
        .continuityDrop,
        .photosHygiene,
        .recipes,
    ]

    private static let mediumTargets: [StudioQuickLaunchTarget] = [
        .scanDocument,
        .continuityDrop,
        .photosHygiene,
        .videoCrop,
    ]

    private static let largeTargets: [StudioQuickLaunchTarget] = StudioQuickLaunchTarget.allCases

    private var savedText: String {
        snapshot.savedBytes > 0 ? snapshot.savedBytes.formatted(.byteCount(style: .file)) : "0 MB"
    }

    private var compactSavedBadge: String {
        if snapshot.savedBytes > 0 {
            return snapshot.savedBytes.formatted(.byteCount(style: .file))
        }
        return snapshot.queueCount > 0 ? "\(snapshot.queueCount) left" : "Scan"
    }

    private var queueSummaryText: String {
        WidgetSummaryText(snapshot: snapshot).queue
    }

    private var statusTitle: String {
        if snapshot.isPaused { return "Paused" }
        return snapshot.queueCount > 0 ? "Active" : "Ready"
    }

    private var statusSymbol: String {
        if snapshot.isPaused { return "pause.circle.fill" }
        return snapshot.queueCount > 0 ? "sparkles.rectangle.stack.fill" : "checkmark.circle.fill"
    }

    private var statusTint: Color {
        if snapshot.isPaused { return .orange }
        return snapshot.queueCount > 0 ? .accentColor : .green
    }

    private var activityRingProgress: Double {
        if snapshot.queueCount > 0 {
            let total = snapshot.queueCount + snapshot.completedCount
            guard total > 0 else { return 0.15 }
            return min(1.0, max(0.15, Double(snapshot.completedCount) / Double(total)))
        }
        if snapshot.completedCount > 0 || snapshot.savedBytes > 0 {
            return 1.0
        }
        return 0.18
    }

    private var accessoryStatusLine: String {
        if snapshot.isPaused || snapshot.queueCount > 0 {
            return queueSummaryText
        }
        if snapshot.savedBytes > 0 {
            return "\(savedText) saved"
        }
        return "Ready to save space"
    }

    var body: some View {
        switch family {
        case .systemSmall:
            smallBody
        case .systemMedium:
            mediumBody
        case .systemLarge:
            largeBody
        case .accessoryCircular:
            accessoryCircularBody
        case .accessoryRectangular:
            accessoryRectangularBody
        default:
            smallBody
        }
    }

    // MARK: - Home Screen Families

    private var smallBody: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Storage Saved")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    Text(savedText)
                        .font(.headline.weight(.semibold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }

                Spacer(minLength: 2)

                Image(systemName: statusSymbol)
                    .font(.caption)
                    .foregroundStyle(statusTint)
                    .widgetAccentable()
            }
            .accessibilityElement(children: .combine)

            VStack(spacing: 6) {
                HStack(spacing: 6) {
                    smallTile(for: Self.smallTargets[0])
                    smallTile(for: Self.smallTargets[1])
                }
                HStack(spacing: 6) {
                    smallTile(for: Self.smallTargets[2])
                    smallTile(for: Self.smallTargets[3])
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var mediumBody: some View {
        HStack(spacing: 12) {
            VStack(spacing: 6) {
                ZStack {
                    Circle()
                        .stroke(Color.secondary.opacity(0.2), lineWidth: 6)

                    Circle()
                        .trim(from: 0, to: activityRingProgress)
                        .stroke(statusTint, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .widgetAccentable()

                    Image(systemName: statusSymbol)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(statusTint)
                        .widgetAccentable()
                }
                .frame(width: 44, height: 44)

                VStack(spacing: 1) {
                    Text(savedText)
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)

                    Text("Storage Saved")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    Text(queueSummaryText)
                        .font(.caption2)
                        .foregroundStyle(snapshot.isPaused ? Color.orange : Color.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
            .frame(width: 102)
            .frame(maxHeight: .infinity)
            .padding(.horizontal, 6)
            .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .accessibilityElement(children: .combine)
            .accessibilityLabel(
                "Storage saved \(savedText), \(WidgetSummaryText(snapshot: snapshot).accessibilityQueue)"
            )

            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    mediumTile(for: Self.mediumTargets[0])
                    mediumTile(for: Self.mediumTargets[1])
                }
                HStack(spacing: 8) {
                    mediumTile(for: Self.mediumTargets[2])
                    mediumTile(for: Self.mediumTargets[3])
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var largeBody: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Label("Studio", systemImage: "sparkles.rectangle.stack.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    Text(savedText)
                        .font(.title2.weight(.semibold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)

                    Text("Storage Saved")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                VStack(alignment: .trailing, spacing: 4) {
                    Label(statusTitle, systemImage: statusSymbol)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(statusTint)
                        .widgetAccentable()
                        .lineLimit(1)

                    Text(queueSummaryText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(
                "Studio, storage saved \(savedText), \(WidgetSummaryText(snapshot: snapshot).accessibilityQueue)"
            )

            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    largeTile(for: Self.largeTargets[0])
                    largeTile(for: Self.largeTargets[1])
                }
                HStack(spacing: 8) {
                    largeTile(for: Self.largeTargets[2])
                    largeTile(for: Self.largeTargets[3])
                }
                HStack(spacing: 8) {
                    largeTile(for: Self.largeTargets[4])
                    largeTile(for: Self.largeTargets[5])
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: - Lock Screen Accessory Families

    private var accessoryCircularBody: some View {
        ZStack {
            AccessoryWidgetBackground()

            VStack(spacing: 2) {
                Image(systemName: "sparkles.rectangle.stack.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .widgetAccentable()

                Text(compactSavedBadge)
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            .padding(.horizontal, 4)
        }
        .widgetURL(StudioQuickLaunchTarget.scanDocument.url)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Studio, \(compactSavedBadge), open Scan")
    }

    private var accessoryRectangularBody: some View {
        VStack(alignment: .leading, spacing: 2) {
            Label("Studio", systemImage: "sparkles.rectangle.stack.fill")
                .font(.headline)
                .widgetAccentable()
                .lineLimit(1)

            Text(accessoryStatusLine)
                .font(.caption.weight(.medium))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.8)

            Text("Tap to Scan")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .widgetURL(StudioQuickLaunchTarget.scanDocument.url)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Studio, \(accessoryStatusLine). Tap to Scan.")
    }

    // MARK: - Tiles & Labels

    private func smallTile(for target: StudioQuickLaunchTarget) -> some View {
        let accent = tint(for: target)
        return Link(destination: target.url) {
            VStack(spacing: 3) {
                Image(systemName: target.symbol)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(accent)
                    .widgetAccentable()

                Text(target.title)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.vertical, 4)
            .padding(.horizontal, 2)
            .background(accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .accessibilityLabel("Open \(mediumTitle(for: target))")
    }

    private func mediumTile(for target: StudioQuickLaunchTarget) -> some View {
        let accent = tint(for: target)
        let title = mediumTitle(for: target)
        return Link(destination: target.url) {
            VStack(alignment: .leading, spacing: 4) {
                Image(systemName: target.symbol)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(accent)
                    .widgetAccentable()

                Spacer(minLength: 0)

                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.leading)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .padding(8)
            .background(accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .accessibilityLabel("Open \(title)")
    }

    private func largeTile(for target: StudioQuickLaunchTarget) -> some View {
        let accent = tint(for: target)
        let title = largeTitle(for: target)
        return Link(destination: target.url) {
            HStack(spacing: 10) {
                Image(systemName: target.symbol)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(accent)
                    .widgetAccentable()
                    .frame(width: 30, height: 30)
                    .background(accent.opacity(0.16), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)

                    Text(subtitle(for: target))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .accessibilityLabel("Open \(title)")
    }

    private func mediumTitle(for target: StudioQuickLaunchTarget) -> String {
        switch target {
        case .scanDocument: "Scan Document"
        case .continuityDrop: "Continuity Drop"
        case .photosHygiene: "Photos Hygiene"
        case .videoCrop: "Video Crop"
        case .recipes: "Recipes"
        case .pdfOCR: "Batch OCR"
        }
    }

    private func largeTitle(for target: StudioQuickLaunchTarget) -> String {
        switch target {
        case .scanDocument: "Scan"
        case .continuityDrop: "Nearby"
        case .photosHygiene: "Photos"
        case .videoCrop: "Video Crop"
        case .recipes: "Recipes"
        case .pdfOCR: "Batch OCR"
        }
    }

    private func subtitle(for target: StudioQuickLaunchTarget) -> String {
        switch target {
        case .scanDocument: "Document scanner"
        case .continuityDrop: "Local transfer"
        case .photosHygiene: "Clean up library"
        case .videoCrop: "Frame & aspect"
        case .recipes: "Saved workflows"
        case .pdfOCR: "Searchable PDF"
        }
    }

    private func tint(for target: StudioQuickLaunchTarget) -> Color {
        switch target {
        case .scanDocument: .blue
        case .continuityDrop: .teal
        case .photosHygiene: .purple
        case .videoCrop: .orange
        case .recipes: .indigo
        case .pdfOCR: .mint
        }
    }
}

/// Home Screen and Lock Screen widget for Studio quick launches and saved storage tracking.
struct StudioQuickLaunchWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(
            kind: WidgetKinds.studioQuickLaunchWidget,
            provider: StudioQuickLaunchProvider()
        ) { entry in
            StudioQuickLaunchWidgetView(snapshot: entry.snapshot)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Studio Quick Launch")
        .description(
            "Jump straight to Scan, Nearby Continuity Drop, Photos Hygiene, or Recipes, and track saved storage."
        )
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryCircular, .accessoryRectangular])
    }
}
