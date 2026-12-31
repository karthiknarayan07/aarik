#if os(macOS)
    import AppCore
    import AppUI
    import Assistant
    import Convert
    import PhotosLibrary
    import SwiftUI

    /// A titled studio group: a header with an optional tonal icon badge over a Liquid Glass card.
    struct OverviewGroup<Content: View>: View {
        let title: String
        let systemImage: String?
        let tint: Color
        private let content: Content

        @Environment(\.studioDensity) private var density
        @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

        init(
            title: String,
            systemImage: String? = nil,
            tint: Color = .blue,
            @ViewBuilder content: () -> Content
        ) {
            self.title = title
            self.systemImage = systemImage
            self.tint = tint
            self.content = content()
        }

        var body: some View {
            VStack(alignment: .leading, spacing: density == .compact ? 8 : 10) {
                HStack(spacing: 8) {
                    if let systemImage {
                        Image(systemName: systemImage)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(tint)
                            .frame(width: 24, height: 24)
                            .background(
                                tint.opacity(reduceTransparency ? 0.24 : 0.14),
                                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                            )
                            .overlay {
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .strokeBorder(tint.opacity(0.28), lineWidth: 1)
                            }
                            .accessibilityHidden(true)
                    }

                    Text(title)
                        .font(.headline)
                        .accessibilityAddTraits(.isHeader)
                }

                content
                    .padding(density.cardPadding)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .studioGlassSurface(cornerRadius: density.cardCornerRadius)
            }
        }
    }

    /// Shared description and optional action for Photos permission states shown on Home.
    private struct PhotosPermissionPrompt {
        let message: String
        let buttonTitle: String?
        let action: (() -> Void)?

        @MainActor
        static func make(model: ConvertModel, emptyMessage: String) -> PhotosPermissionPrompt? {
            guard model.photos.isAuthorizationKnown else { return nil }
            switch model.photos.authorization {
            case .notDetermined:
                return PhotosPermissionPrompt(
                    message: "Include the videos in your Photos library.",
                    buttonTitle: "Allow Access to Photos…",
                    action: { model.allowPhotos() })
            case .denied:
                return PhotosPermissionPrompt(
                    message: emptyMessage,
                    buttonTitle: "Open System Settings…",
                    action: { PrivacySettings.open(PrivacySettings.photos) })
            case .restricted:
                return PhotosPermissionPrompt(
                    message: "Access to Photos is restricted on this Mac, so its videos can't be included.",
                    buttonTitle: nil,
                    action: nil)
            case .authorized, .limited:
                return nil
            }
        }
    }

    /// Where the videos come from: the Photos access prompt (or its state) and Local Files, as two compact rows
    /// under the charts. The totals themselves are in the cards above.
    struct SourcesGroup: View {
        let model: ConvertModel
        let summary: OverviewSummary

        @Environment(\.studioDensity) private var density
        @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

        var body: some View {
            OverviewGroup(title: "Sources", systemImage: "externaldrive", tint: .blue) {
                VStack(alignment: .leading, spacing: density.rowVerticalPadding + 4) {
                    photosRow
                    Divider()
                    localFilesRow
                }
            }
        }

        @ViewBuilder private var photosRow: some View {
            if !model.photos.isAuthorizationKnown {
                HStack(spacing: 10) {
                    sourceBadge(systemImage: "photo.on.rectangle", tint: .blue)
                    Text("Photos")
                        .font(.subheadline.weight(.medium))
                    Spacer(minLength: 8)
                    ProgressView()
                        .controlSize(.small)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Checking access to Photos")
            } else if let prompt = PhotosPermissionPrompt.make(
                model: model, emptyMessage: "Access to Photos is off, so its videos aren't included.")
            {
                HStack(spacing: 10) {
                    sourceBadge(systemImage: "photo.on.rectangle", tint: .blue)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Photos")
                            .font(.subheadline.weight(.medium))
                        Text(prompt.message)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    if let buttonTitle = prompt.buttonTitle, let action = prompt.action {
                        Button {
                            StudioHaptics.selection()
                            action()
                        } label: {
                            Text(buttonTitle)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help(
                            model.photos.authorization == .notDetermined
                                ? "Allow reading videos and photos from your Photos library"
                                : "Open Privacy settings for Photos access"
                        )
                        .accessibilityHint(
                            model.photos.authorization == .notDetermined
                                ? "Shows the system prompt to allow access to your Photos library" : "")
                    }
                }
                .accessibilityElement(children: .contain)
            } else {
                let detailText = Self.detail(summary.videos)
                HStack(spacing: 10) {
                    sourceBadge(systemImage: "photo.on.rectangle", tint: .blue)
                    Text("Photos")
                        .font(.subheadline.weight(.medium))
                    Spacer(minLength: 8)
                    metricPill(detailText)
                }
                .help("Photos library: \(detailText)")
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Photos, \(detailText)")
            }
        }

        @ViewBuilder private var localFilesRow: some View {
            if summary.localFiles.count == 0 {
                HStack(spacing: 10) {
                    sourceBadge(systemImage: "folder", tint: .indigo)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Local Files")
                            .font(.subheadline.weight(.medium))
                        Text("Add videos or folders from this Mac.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    Button {
                        StudioHaptics.selection()
                        model.selection = .localFiles
                        model.isImporterPresented = true
                    } label: {
                        Text("Add Local Files…")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Choose videos, images, or folders from your Mac")
                    .accessibilityLabel("Add local files")
                    .accessibilityHint("Opens Local Files to pick videos or folders from this Mac")
                }
                .accessibilityElement(children: .contain)
            } else {
                let detailText = Self.detail(summary.localFiles)
                HStack(spacing: 10) {
                    sourceBadge(systemImage: "folder", tint: .indigo)
                    Text("Local Files")
                        .font(.subheadline.weight(.medium))
                    Spacer(minLength: 8)
                    metricPill(detailText)
                }
                .help("Local files: \(detailText)")
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Local Files, \(detailText)")
            }
        }

        private func sourceBadge(systemImage: String, tint: Color) -> some View {
            Image(systemName: systemImage)
                .font(.caption.weight(.semibold))
                .foregroundStyle(tint)
                .frame(width: 26, height: 26)
                .background(
                    tint.opacity(reduceTransparency ? 0.22 : 0.14),
                    in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                )
                .accessibilityHidden(true)
        }

        private func metricPill(_ text: String) -> some View {
            Text(text)
                .font(.caption.weight(.medium))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(
                    Color.primary.opacity(reduceTransparency ? 0.10 : 0.06),
                    in: Capsule()
                )
        }

        private static func detail(_ totals: OverviewSummary.Totals) -> String {
            let items = totals.count == 1 ? "1 item" : "\(totals.count.formatted()) items"
            return "\(items) · \(ByteFormat.string(totals.bytes))"
        }
    }

    // MARK: - Smart picks

    /// Where to start: with the on-device model, up to three groups of videos worth shrinking first, each with a
    /// reason, Show and Add These to the Queue. Without it (unavailable, or no usable answer) the same place lists the
    /// biggest groups as plain rows, with no mention of the model.
    struct SmartPicksGroup: View {
        let model: ConvertModel

        @Environment(\.studioDensity) private var density
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        private var store: SmartPicksStore { model.assistant.smartPicks }

        var body: some View {
            if !store.buckets.isEmpty {
                Group {
                    if case .picks(let picks) = store.state {
                        OverviewGroup(title: "Smart Picks", systemImage: "sparkles", tint: .purple) {
                            VStack(alignment: .leading, spacing: density.rowVerticalPadding + 4) {
                                ForEach(Array(picks.enumerated()), id: \.element.id) { index, pick in
                                    if index > 0 { Divider() }
                                    SmartPickRow(
                                        pick: pick,
                                        canAdd: model.canAddToQueue(pick.bucket),
                                        show: { model.show(pick.bucket) },
                                        add: { model.addToQueue(pick.bucket) })
                                }
                                Divider()
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("Suggested on this Mac. Nothing is added until you choose.")
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                    UndatedNote(count: store.undatedCount)
                                }
                            }
                        }
                    } else if store.isShowingPicks, store.state == .loading {
                        OverviewGroup(title: "Smart Picks", systemImage: "sparkles", tint: .purple) {
                            HStack(spacing: 10) {
                                ProgressView()
                                    .controlSize(.small)
                                Text("Finding where to start…")
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    } else {
                        OverviewGroup(title: "Biggest Groups", systemImage: "rectangle.stack.fill", tint: .blue) {
                            VStack(alignment: .leading, spacing: density.rowVerticalPadding + 4) {
                                ForEach(
                                    Array(store.buckets.prefix(Self.listedGroups).enumerated()),
                                    id: \.element.identity
                                ) { index, bucket in
                                    if index > 0 { Divider() }
                                    BiggestGroupRow(bucket: bucket) { model.show(bucket) }
                                }
                                UndatedNote(count: store.undatedCount)
                            }
                        }
                    }
                }
                .animation(
                    Motion.animation(.smooth(duration: 0.25), reduceMotion: reduceMotion),
                    value: store.state == .loading)
            }
        }

        private static let listedGroups = 5
    }

    /// Videos left out of every group for want of a capture date; nothing when there are none.
    private struct UndatedNote: View {
        let count: Int

        var body: some View {
            if count > 0 {
                Text(
                    count == 1
                        ? "1 video without a capture date isn't in any group."
                        : "\(count.formatted()) videos without a capture date aren't in any group."
                )
                .font(.footnote)
                .foregroundStyle(.secondary)
                .monospacedDigit()
            }
        }
    }

    private struct SmartPickRow: View {
        let pick: SmartPick
        let canAdd: Bool
        let show: () -> Void
        let add: () -> Void

        @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

        var body: some View {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text(pick.title)
                        .font(.subheadline.weight(.semibold))
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 8)
                    Text(pick.bucket.sourceName)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(
                            Color.primary.opacity(reduceTransparency ? 0.10 : 0.06),
                            in: Capsule()
                        )
                }

                Text(pick.why)
                    .font(.callout)
                    .foregroundStyle(.secondary)

                Text(pick.bucket.detail)
                    .font(.caption.weight(.medium))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)

                HStack(spacing: 8) {
                    Button {
                        StudioHaptics.selection()
                        show()
                    } label: {
                        Text("Show")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Show these videos in \(pick.bucket.sourceName)")
                    .accessibilityLabel("Show \(pick.bucket.title)")
                    .accessibilityHint("Opens \(pick.bucket.sourceName) with filters for these videos")

                    Button {
                        StudioHaptics.selection()
                        add()
                    } label: {
                        Text("Add These to the Queue…")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(!canAdd)
                    .help(
                        canAdd
                            ? "Select these videos and add them to the queue"
                            : "Choose where to save copies first"
                    )
                    .accessibilityLabel("Add \(pick.bucket.title) to the queue")
                    .accessibilityHint("Selects these videos and adds them to the queue after the usual checks")
                }
                .padding(.top, 2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("\(pick.title). \(pick.why). \(pick.bucket.detail)")
        }
    }

    private struct BiggestGroupRow: View {
        let bucket: SavingsBucket
        let show: () -> Void

        @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

        var body: some View {
            HStack(spacing: 10) {
                Image(systemName: "film.stack")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.blue)
                    .frame(width: 26, height: 26)
                    .background(
                        Color.blue.opacity(reduceTransparency ? 0.22 : 0.14),
                        in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                    )
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(bucket.title)
                        .font(.subheadline.weight(.semibold))
                    Text(bucket.detail)
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 8)

                Button {
                    StudioHaptics.selection()
                    show()
                } label: {
                    Text("Show")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Show these videos in \(bucket.sourceName)")
                .accessibilityLabel("Show \(bucket.title)")
                .accessibilityHint("Opens \(bucket.sourceName) with filters for these videos")
            }
            .accessibilityElement(children: .contain)
        }
    }

    // MARK: - Empty state

    /// Nothing to total yet: a centered Liquid Glass studio card with a row for each source to start from
    /// and a clear offline safety promise underneath.
    struct OverviewEmptyState: View {
        let model: ConvertModel

        @Environment(\.studioDensity) private var density
        @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

        var body: some View {
            let photosPrompt = PhotosPermissionPrompt.make(
                model: model, emptyMessage: "Access to Photos is off, so its videos aren't included.")
            ScrollView {
                VStack(alignment: .leading, spacing: density.sectionSpacing) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 10) {
                            Image(systemName: "film.stack.fill")
                                .font(.title3.weight(.semibold))
                                .foregroundStyle(.blue)
                                .frame(width: 38, height: 38)
                                .background(
                                    Color.blue.opacity(reduceTransparency ? 0.24 : 0.15),
                                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                )
                                .overlay {
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(Color.blue.opacity(0.28), lineWidth: 1)
                                }
                                .accessibilityHidden(true)

                            VStack(alignment: .leading, spacing: 2) {
                                Text("Choose Where to Look")
                                    .font(.title3.weight(.semibold))
                                    .accessibilityAddTraits(.isHeader)
                                Text("Connect Photos or add local folders to preview potential space savings.")
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: density.rowVerticalPadding + 6) {
                        if let photosPrompt {
                            HStack(spacing: 10) {
                                Image(systemName: "photo.on.rectangle")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.blue)
                                    .frame(width: 28, height: 28)
                                    .background(
                                        Color.blue.opacity(reduceTransparency ? 0.22 : 0.14),
                                        in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    )
                                    .accessibilityHidden(true)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Photos")
                                        .font(.subheadline.weight(.semibold))
                                    Text(photosPrompt.message)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 8)
                                if let buttonTitle = photosPrompt.buttonTitle, let action = photosPrompt.action {
                                    Button {
                                        StudioHaptics.selection()
                                        action()
                                    } label: {
                                        Text(buttonTitle)
                                    }
                                    .buttonStyle(.bordered)
                                    .help("Grant read access to scan videos and images in Photos")
                                }
                            }
                            .accessibilityElement(children: .contain)

                            Divider()
                        }

                        HStack(spacing: 10) {
                            Image(systemName: "folder")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.indigo)
                                .frame(width: 28, height: 28)
                                .background(
                                    Color.indigo.opacity(reduceTransparency ? 0.22 : 0.14),
                                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                                )
                                .accessibilityHidden(true)

                            VStack(alignment: .leading, spacing: 2) {
                                Text("Local Files")
                                    .font(.subheadline.weight(.semibold))
                                Text("Choose videos or folders on this Mac.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 8)
                            Button {
                                StudioHaptics.selection()
                                model.selection = .localFiles
                                model.isImporterPresented = true
                            } label: {
                                Text("Add Local Files…")
                            }
                            .buttonStyle(.borderedProminent)
                            .help("Open Local Files and pick videos, images, or folders")
                            .accessibilityLabel("Add local files")
                        }
                        .accessibilityElement(children: .contain)
                    }
                    .padding(density.cardPadding + 2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .studioGlassSurface(cornerRadius: density.cardCornerRadius)

                    Text(
                        "\(AppInfo.displayName) shows how much space your videos take and keeps smaller copies that "
                            + "look the same. Nothing changes until you add videos to the queue, copies keep the date, "
                            + "location and camera details, and an original is only replaced when you choose it."
                    )
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
                .padding(density.cardPadding + 8)
                .frame(maxWidth: 600, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
        }
    }
#endif
