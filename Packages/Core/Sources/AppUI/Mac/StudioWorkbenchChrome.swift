#if os(macOS)
    import AppCore
    import AppKit
    import Foundation
    import QuickLook
    import SwiftUI

    /// Horizontal scrollable Liquid Glass tab strip for multi-tool workbench sessions.
    public struct StudioTabBar: View {
        public let store: StudioWorkspaceTabStore
        public let onSelectTab: (StudioWorkspaceTab) -> Void
        public let onNewTab: () -> Void
        public let onDropOnTab: ((StudioWorkspaceTab, [URL]) -> Bool)?

        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
        @Environment(\.colorScheme) private var colorScheme
        @Namespace private var tabSelectionNamespace
        @State private var hoveredTabID: UUID?
        @State private var dropTargetedTabID: UUID?
        @State private var isNewTabHovered = false

        public init(
            store: StudioWorkspaceTabStore,
            onSelectTab: @escaping (StudioWorkspaceTab) -> Void,
            onNewTab: @escaping () -> Void,
            onDropOnTab: ((StudioWorkspaceTab, [URL]) -> Bool)? = nil
        ) {
            self.store = store
            self.onSelectTab = onSelectTab
            self.onNewTab = onNewTab
            self.onDropOnTab = onDropOnTab
        }

        private var hairlineOpacity: Double {
            colorScheme == .dark ? 0.14 : 0.08
        }

        public var body: some View {
            HStack(spacing: 6) {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 4) {
                            ForEach(Array(store.tabs.enumerated()), id: \.element.id) { index, tab in
                                tabPill(tab, index: index)
                                    .id(tab.id)
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .animation(
                            Motion.animation(
                                .spring(response: 0.28, dampingFraction: 0.84),
                                reduceMotion: reduceMotion
                            ),
                            value: store.activeTabID
                        )
                    }
                    .onChange(of: store.activeTabID) { _, newID in
                        if reduceMotion {
                            proxy.scrollTo(newID, anchor: .center)
                        } else {
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                                proxy.scrollTo(newID, anchor: .center)
                            }
                        }
                    }
                }

                newTabButton
                    .padding(.trailing, 8)
            }
            .frame(height: 38)
            .background {
                if reduceTransparency {
                    Color(nsColor: .windowBackgroundColor)
                } else {
                    Rectangle().fill(.ultraThinMaterial)
                }
            }
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(Color.primary.opacity(hairlineOpacity))
                    .frame(height: 1)
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Workspace Tabs")
        }

        @ViewBuilder
        private func tabPill(_ tab: StudioWorkspaceTab, index: Int) -> some View {
            let isActive = tab.id == store.activeTabID
            let isHovered = hoveredTabID == tab.id
            let isDropTargeted = dropTargetedTabID == tab.id
            let canClose = store.tabs.count > 1 && !(tab.destination == .home && tab.isPinned)
            let hasClosableOtherTabs = store.tabs.contains {
                $0.id != tab.id && !$0.isPinned && $0.destination != .home
            }
            let tintColor = tab.tint.color
            let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
            let shortcutHint = tabShortcutHint(forIndex: index)
            let tooltipText = shortcutHint.map { "\(tab.title) (\($0))" } ?? tab.title
            let tabAccessibilityLabel = tab.isPinned ? "\(tab.title), Pinned" : tab.title

            let pill = HStack(spacing: 6) {
                Button {
                    selectTab(tab)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: tab.systemImage)
                            .symbolRenderingMode(.hierarchical)
                            .font(.system(size: 12, weight: isActive ? .semibold : .medium))
                            .foregroundStyle(isActive || isDropTargeted ? tintColor : Color.secondary)
                            .accessibilityHidden(true)

                        Text(tab.title)
                            .font(.caption.weight(isActive ? .semibold : .medium))
                            .foregroundStyle(isActive ? Color.primary : Color.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)

                        if tab.isPinned {
                            Image(systemName: "pin.fill")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(isActive ? tintColor : Color.secondary)
                                .accessibilityHidden(true)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(tooltipText)
                .accessibilityLabel(tabAccessibilityLabel)
                .accessibilityHint(isActive ? "Active workspace tab" : "Switches to \(tab.title)")
                .accessibilityAddTraits(isActive ? .isSelected : [])

                if canClose && (isHovered || isActive) {
                    Button {
                        closeTab(tab)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(.secondary)
                            .frame(width: 16, height: 16)
                            .background(Color.primary.opacity(isHovered ? 0.1 : 0.05), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .help("Close Tab (⌘W)")
                    .accessibilityLabel("Close \(tab.title)")
                    .accessibilityHint("Closes this workspace tab")
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .frame(minWidth: tab.isPinned ? 78 : 96, maxWidth: 210)
            .background {
                if isActive {
                    shape
                        .fill(tintColor.opacity(reduceTransparency ? 0.22 : 0.14))
                        .overlay {
                            shape.strokeBorder(tintColor.opacity(0.42), lineWidth: 1)
                        }
                        .matchedGeometryEffect(id: "studio.tabbar.active", in: tabSelectionNamespace)
                } else if isHovered {
                    shape.fill(Color.primary.opacity(colorScheme == .dark ? 0.1 : 0.06))
                }
            }
            .overlay {
                if isDropTargeted {
                    shape
                        .fill(tintColor.opacity(reduceTransparency ? 0.26 : 0.18))
                        .overlay {
                            shape.strokeBorder(tintColor, lineWidth: 1.75)
                        }
                }
            }
            .contentShape(shape)
            .onHover { hovering in
                withAnimation(Motion.animation(.easeOut(duration: 0.14), reduceMotion: reduceMotion)) {
                    hoveredTabID = hovering ? tab.id : (hoveredTabID == tab.id ? nil : hoveredTabID)
                }
            }
            .contextMenu {
                if tab.destination != .home {
                    Button {
                        store.togglePin(id: tab.id)
                    } label: {
                        Label(
                            tab.isPinned ? "Unpin Tab" : "Pin Tab",
                            systemImage: tab.isPinned ? "pin.slash" : "pin"
                        )
                    }
                }

                if canClose {
                    Button {
                        closeTab(tab)
                    } label: {
                        Label("Close Tab", systemImage: "xmark")
                    }
                }

                Button {
                    closeOtherTabs(keeping: tab)
                } label: {
                    Label("Close Other Tabs", systemImage: "xmark.square")
                }
                .disabled(!hasClosableOtherTabs)

                Divider()

                Button {
                    reopenLastClosedTab()
                } label: {
                    Label("Reopen Closed Tab", systemImage: "arrow.uturn.backward")
                }
                .disabled(!store.canReopenClosedTab)
            }
            .accessibilityElement(children: .contain)

            if let onDropOnTab {
                pill.dropDestination(for: URL.self) { urls, _ in
                    guard !urls.isEmpty else { return false }
                    return onDropOnTab(tab, urls)
                } isTargeted: { targeted in
                    withAnimation(Motion.animation(.snappy(duration: 0.2), reduceMotion: reduceMotion)) {
                        if targeted {
                            dropTargetedTabID = tab.id
                        } else if dropTargetedTabID == tab.id {
                            dropTargetedTabID = nil
                        }
                    }
                }
            } else {
                pill
            }
        }

        private func tabShortcutHint(forIndex index: Int) -> String? {
            if index < 8 {
                return "⌘\(index + 1)"
            }
            if index == store.tabs.count - 1 {
                return "⌘9"
            }
            return nil
        }

        private var newTabButton: some View {
            let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
            return Button(action: onNewTab) {
                Image(systemName: "plus")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(isNewTabHovered ? Color.primary : Color.secondary)
                    .frame(width: 26, height: 26)
                    .background {
                        if isNewTabHovered {
                            shape.fill(Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.08))
                        }
                    }
                    .contentShape(shape)
            }
            .buttonStyle(.plain)
            .onHover { hovering in
                withAnimation(Motion.animation(.easeOut(duration: 0.14), reduceMotion: reduceMotion)) {
                    isNewTabHovered = hovering
                }
            }
            .help("New Tab (⌘T)")
            .accessibilityLabel("New Tab")
        }

        private func selectTab(_ tab: StudioWorkspaceTab) {
            withAnimation(
                Motion.animation(.spring(response: 0.28, dampingFraction: 0.84), reduceMotion: reduceMotion)
            ) {
                store.selectTab(id: tab.id)
            }
            onSelectTab(tab)
        }

        private func closeTab(_ tab: StudioWorkspaceTab) {
            let wasActive = store.activeTabID == tab.id
            withAnimation(Motion.animation(.snappy(duration: 0.24), reduceMotion: reduceMotion)) {
                store.closeTab(id: tab.id)
            }
            if wasActive {
                onSelectTab(store.activeTab)
            }
        }

        private func closeOtherTabs(keeping tab: StudioWorkspaceTab) {
            let previousActiveID = store.activeTabID
            withAnimation(Motion.animation(.snappy(duration: 0.24), reduceMotion: reduceMotion)) {
                store.closeOtherTabs(keeping: tab.id)
            }
            if store.activeTabID != previousActiveID {
                onSelectTab(store.activeTab)
            }
        }

        private func reopenLastClosedTab() {
            let reopened = withAnimation(Motion.animation(.snappy(duration: 0.24), reduceMotion: reduceMotion)) {
                store.reopenLastClosedTab()
            }
            if let reopened {
                onSelectTab(reopened)
            }
        }
    }

    /// Dockable bottom Liquid Glass tray showcasing outputs produced during the current studio session.
    public struct StudioSessionOutputsTray: View {
        public let entries: [RecentOutputRecord]
        @Binding public var isExpanded: Bool
        public let onReveal: ([URL]) -> Void
        public let onClear: () -> Void

        @Environment(\.studioDensity) private var density
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
        @Environment(\.studioChainOutput) private var chainOutput
        @Environment(\.studioToast) private var toast
        @State private var quickLookURL: URL?
        @State private var quickLookItems: [URL] = []

        public init(
            entries: [RecentOutputRecord],
            isExpanded: Binding<Bool>,
            onReveal: @escaping ([URL]) -> Void,
            onClear: @escaping () -> Void
        ) {
            self.entries = entries
            self._isExpanded = isExpanded
            self.onReveal = onReveal
            self.onClear = onClear
        }

        public var body: some View {
            Group {
                if !entries.isEmpty || isExpanded {
                    if isExpanded {
                        expandedTray
                            .transition(trayTransition)
                    } else {
                        collapsedPillBar
                            .transition(trayTransition)
                    }
                }
            }
            .animation(
                Motion.animation(.spring(response: 0.3, dampingFraction: 0.84), reduceMotion: reduceMotion),
                value: isExpanded
            )
            .quickLookPreview($quickLookURL, in: quickLookItems)
        }

        private var trayTransition: AnyTransition {
            if reduceMotion {
                return .opacity
            }
            return .move(edge: .bottom).combined(with: .opacity)
        }

        private var collapsedPillBar: some View {
            Button {
                withAnimation(
                    Motion.animation(.spring(response: 0.3, dampingFraction: 0.84), reduceMotion: reduceMotion)
                ) {
                    isExpanded = true
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "tray.full.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                        .accessibilityHidden(true)

                    Text("Session Outputs (\(entries.count))")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)

                    if let latestName = entries.first?.outputURLs.first?.lastPathComponent {
                        Text("·")
                            .foregroundStyle(.tertiary)
                        Text(latestName)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(maxWidth: 220, alignment: .leading)
                    }

                    Image(systemName: "chevron.up")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .studioGlassSurface(cornerRadius: 999, interactive: true)
                .shadow(color: .black.opacity(reduceTransparency ? 0.08 : 0.14), radius: 10, y: 3)
            }
            .buttonStyle(.plain)
            .help("Show Session Outputs")
            .accessibilityLabel("Session Outputs, \(entries.count)")
            .accessibilityHint("Expands the session outputs tray")
        }

        private var expandedTray: some View {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Label("Session Outputs (\(entries.count))", systemImage: "tray.full.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)

                    Spacer(minLength: 8)

                    if !entries.isEmpty {
                        Button("Clear", action: onClear)
                            .buttonStyle(.borderless)
                            .controlSize(.small)
                            .foregroundStyle(.secondary)
                            .help("Clear session outputs")
                    }

                    Button {
                        withAnimation(
                            Motion.animation(.spring(response: 0.3, dampingFraction: 0.84), reduceMotion: reduceMotion)
                        ) {
                            isExpanded = false
                        }
                    } label: {
                        Image(systemName: "chevron.down")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 24, height: 24)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help("Collapse Session Outputs")
                    .accessibilityLabel("Collapse Session Outputs")
                }

                if entries.isEmpty {
                    Text("Finished files from this session appear here for quick preview, drag, and chaining.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 6)
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(spacing: 10) {
                            ForEach(entries) { record in
                                outputCard(for: record)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
            .padding(.horizontal, density.cardPadding)
            .padding(.vertical, density.rowVerticalPadding + 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .studioGlassSurface(cornerRadius: density.cardCornerRadius)
            .shadow(color: .black.opacity(reduceTransparency ? 0.08 : 0.16), radius: 14, y: 4)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Session Outputs")
        }

        @ViewBuilder
        private func outputCard(for record: RecentOutputRecord) -> some View {
            let urls = record.outputURLs
            let firstURL = urls.first

            let card = VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: Self.symbolName(for: firstURL))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 26, height: 26)
                        .background(Color.accentColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 7))
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 1) {
                        Text(record.actionTitle)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)

                        Text(Self.subtitle(for: urls))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }

                    Spacer(minLength: 4)

                    if record.bytesSaved > 0 {
                        Text("−\(ByteFormat.string(record.bytesSaved))")
                            .font(.caption2.monospacedDigit().weight(.semibold))
                            .foregroundStyle(.green)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.green.opacity(0.14), in: Capsule())
                    }
                }

                HStack(spacing: 6) {
                    if let firstURL {
                        Button {
                            quickLookItems = urls
                            quickLookURL = firstURL
                        } label: {
                            Label("Quick Look", systemImage: "eye")
                                .labelStyle(.iconOnly)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help("Quick Look")
                        .accessibilityLabel("Quick Look \(firstURL.lastPathComponent)")
                    }

                    Button {
                        onReveal(urls)
                    } label: {
                        Label("Reveal", systemImage: "folder")
                            .labelStyle(.iconOnly)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(urls.isEmpty)
                    .help("Reveal in Finder")
                    .accessibilityLabel("Reveal in Finder")

                    if let chainOutput, !urls.isEmpty {
                        continueInMenu(urls: urls, chainOutput: chainOutput)
                    }
                }
            }
            .padding(10)
            .frame(width: 260, alignment: .leading)
            .studioGlassSurface(cornerRadius: 12, interactive: firstURL != nil)

            if let firstURL {
                card.draggable(firstURL) {
                    dragPreviewPill(for: firstURL)
                }
            } else {
                card
            }
        }

        private func continueInMenu(
            urls: [URL],
            chainOutput: StudioOutputChainAction
        ) -> some View {
            Menu {
                ForEach(StudioOutputChainTarget.targets(for: urls)) { target in
                    Button {
                        StudioHaptics.selection()
                        chainOutput(urls, target: target)
                        toast?.show(
                            "Sent to \(target.title)",
                            systemImage: target.systemImage,
                            tint: target.tint
                        )
                    } label: {
                        Label(target.title, systemImage: target.systemImage)
                    }
                }
            } label: {
                Label("Continue in…", systemImage: "arrow.triangle.branch")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("Continue with this output in another studio suite")
        }

        private func dragPreviewPill(for url: URL) -> some View {
            HStack(spacing: 6) {
                Image(systemName: "arrow.up.forward.square")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                Text(url.lastPathComponent)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .studioGlassSurface(cornerRadius: 999)
        }

        private static func subtitle(for urls: [URL]) -> String {
            guard let first = urls.first else { return "No output files" }
            if urls.count == 1 {
                return first.lastPathComponent
            }
            return "\(first.lastPathComponent) +\(urls.count - 1)"
        }

        private static func symbolName(for url: URL?) -> String {
            guard let ext = url?.pathExtension.lowercased(), !ext.isEmpty else {
                return "doc.fill"
            }
            switch ext {
            case "mov", "mp4", "m4v", "mkv", "webm":
                return "film.fill"
            case "png", "jpg", "jpeg", "heic", "heif", "webp", "tiff", "gif":
                return "photo.fill"
            case "pdf":
                return "doc.richtext.fill"
            case "m4a", "mp3", "wav", "aiff", "flac", "aac":
                return "waveform"
            case "zip", "aar":
                return "archivebox.fill"
            default:
                return "doc.fill"
            }
        }
    }

    /// Descriptor for one contextual routing tile shown in `StudioUniversalDropLens`.
    public struct StudioDropLensActionItem: Identifiable, Equatable, Sendable {
        public let id: String
        public let title: String
        public let subtitle: String
        public let systemImage: String
        public let tint: Color

        public init(
            id: String,
            title: String,
            subtitle: String,
            systemImage: String,
            tint: Color
        ) {
            self.id = id
            self.title = title
            self.subtitle = subtitle
            self.systemImage = systemImage
            self.tint = tint
        }
    }

    /// Floating Liquid Glass contextual drop-action lens centered over the workbench window.
    public struct StudioUniversalDropLens: View {
        public let fileCount: Int
        public let summary: String
        public let actions: [StudioDropLensActionItem]
        public let onPick: (StudioDropLensActionItem) -> Void
        public let onDismiss: () -> Void

        @Environment(\.studioDensity) private var density
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
        @State private var hoveredActionID: String?
        @FocusState private var isLensFocused: Bool

        private let gridColumns = [
            GridItem(.flexible(), spacing: 10),
            GridItem(.flexible(), spacing: 10),
        ]

        public init(
            fileCount: Int,
            summary: String,
            actions: [StudioDropLensActionItem],
            onPick: @escaping (StudioDropLensActionItem) -> Void,
            onDismiss: @escaping () -> Void
        ) {
            self.fileCount = fileCount
            self.summary = summary
            self.actions = actions
            self.onPick = onPick
            self.onDismiss = onDismiss
        }

        private var fileBadgeText: String {
            fileCount == 1 ? "1 File" : "\(fileCount) Files"
        }

        public var body: some View {
            ZStack {
                Color.black.opacity(reduceTransparency ? 0.46 : 0.28)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture(perform: onDismiss)
                    .accessibilityHidden(true)

                lensCard
                    .padding(24)
                    .transition(lensTransition)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .focusable()
            .focusEffectDisabled()
            .focused($isLensFocused)
            .onAppear {
                isLensFocused = true
            }
            .onKeyPress(.escape) {
                onDismiss()
                return .handled
            }
            .accessibilityAddTraits(.isModal)
        }

        private var lensTransition: AnyTransition {
            if reduceMotion {
                return .opacity
            }
            return .opacity.combined(with: .scale(scale: 0.95))
        }

        private var lensCard: some View {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .center, spacing: 10) {
                    Label(fileBadgeText, systemImage: "doc.on.doc.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Color.accentColor.opacity(0.14), in: Capsule())

                    Text(summary)
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    Spacer(minLength: 8)

                    Button(action: onDismiss) {
                        Image(systemName: "xmark")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.secondary)
                            .frame(width: 24, height: 24)
                            .background(Color.primary.opacity(0.08), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.cancelAction)
                    .help("Dismiss (Esc)")
                    .accessibilityLabel("Dismiss")
                }

                LazyVGrid(columns: gridColumns, spacing: 10) {
                    ForEach(actions) { action in
                        actionTile(action)
                    }
                }

                HStack {
                    Text("Choose a destination or press Esc to dismiss")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
            }
            .padding(density.cardPadding + 4)
            .frame(maxWidth: 540)
            .studioGlassSurface(cornerRadius: 20)
            .shadow(color: .black.opacity(reduceTransparency ? 0.16 : 0.28), radius: 28, y: 12)
        }

        private func actionTile(_ action: StudioDropLensActionItem) -> some View {
            let isHovered = hoveredActionID == action.id
            let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)

            return Button {
                onPick(action)
            } label: {
                HStack(alignment: .top, spacing: 10) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [action.tint, action.tint.opacity(0.75)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                        Image(systemName: action.systemImage)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                    .frame(width: 34, height: 34)
                    .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(action.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)

                        Text(action.subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }

                    Spacer(minLength: 0)
                }
                .padding(11)
                .frame(maxWidth: .infinity, alignment: .leading)
                .studioGlassSurface(cornerRadius: 13, tint: isHovered ? action.tint : nil, interactive: true)
                .overlay {
                    if isHovered {
                        shape.strokeBorder(action.tint.opacity(0.55), lineWidth: 1.25)
                    }
                }
                .scaleEffect(isHovered && !reduceMotion ? 1.015 : 1.0)
                .contentShape(shape)
            }
            .buttonStyle(.plain)
            .onHover { hovering in
                withAnimation(Motion.animation(.easeOut(duration: 0.14), reduceMotion: reduceMotion)) {
                    hoveredActionID = hovering ? action.id : (hoveredActionID == action.id ? nil : hoveredActionID)
                }
            }
            .accessibilityElement(children: .combine)
        }
    }
#endif
