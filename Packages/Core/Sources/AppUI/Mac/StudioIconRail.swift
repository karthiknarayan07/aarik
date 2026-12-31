#if os(macOS)
    import AppCore
    import AppKit
    import Foundation
    import SwiftUI

    /// Descriptor for one suite emblem entry displayed in `StudioIconRail`.
    public struct StudioRailItem: Identifiable, Equatable, Sendable {
        public let id: String
        public let title: String
        public let systemImage: String
        public let tint: SidebarTint
        public let destination: StudioTabDestination
        public let badgeCount: Int
        public let isActiveWork: Bool

        public init(
            id: String,
            title: String,
            systemImage: String,
            tint: SidebarTint,
            destination: StudioTabDestination,
            badgeCount: Int = 0,
            isActiveWork: Bool = false
        ) {
            self.id = id
            self.title = title
            self.systemImage = systemImage
            self.tint = tint
            self.destination = destination
            self.badgeCount = badgeCount
            self.isActiveWork = isActiveWork
        }
    }

    /// Compact 64pt vertical Liquid Glass Creator Studio icon rail with file-drop routing.
    public struct StudioIconRail: View {
        public let items: [StudioRailItem]
        public let activeDestination: StudioTabDestination
        public let onSelect: (StudioRailItem) -> Void
        public let onDropFiles: ((StudioRailItem, [URL]) -> Bool)?
        public let onOpenQuickLauncher: () -> Void
        public let onSwitchToClassicSidebar: () -> Void
        public let onOpenSettings: () -> Void

        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
        @Environment(\.colorScheme) private var colorScheme
        @Namespace private var activeRailNamespace
        @State private var hoveredItemID: String?
        @State private var dropTargetedItemID: String?
        @State private var isLauncherHovered = false
        @State private var isSidebarToggleHovered = false
        @State private var isSettingsHovered = false

        public init(
            items: [StudioRailItem],
            activeDestination: StudioTabDestination,
            onSelect: @escaping (StudioRailItem) -> Void,
            onDropFiles: ((StudioRailItem, [URL]) -> Bool)? = nil,
            onOpenQuickLauncher: @escaping () -> Void,
            onSwitchToClassicSidebar: @escaping () -> Void,
            onOpenSettings: @escaping () -> Void
        ) {
            self.items = items
            self.activeDestination = activeDestination
            self.onSelect = onSelect
            self.onDropFiles = onDropFiles
            self.onOpenQuickLauncher = onOpenQuickLauncher
            self.onSwitchToClassicSidebar = onSwitchToClassicSidebar
            self.onOpenSettings = onOpenSettings
        }

        private var activeRailItemID: String? {
            if let exact = items.first(where: { $0.destination == activeDestination }) {
                return exact.id
            }
            return items.first { item in
                switch (item.destination, activeDestination) {
                case (.media(nil), .media):
                    true
                case (.suite(let itemToolID, nil), .suite(let activeToolID, _)):
                    itemToolID == activeToolID
                default:
                    false
                }
            }?.id
        }

        private var dividerOpacity: Double {
            colorScheme == .dark ? 0.14 : 0.09
        }

        public var body: some View {
            VStack(spacing: 10) {
                quickLauncherButton
                    .padding(.top, 10)

                railSeparator

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 6) {
                        ForEach(items) { item in
                            railItemRow(item)
                        }
                    }
                    .padding(.vertical, 2)
                }
                .animation(
                    Motion.animation(.spring(response: 0.3, dampingFraction: 0.82), reduceMotion: reduceMotion),
                    value: activeRailItemID
                )

                Spacer(minLength: 4)

                railSeparator

                VStack(spacing: 6) {
                    utilityButton(
                        systemImage: "sidebar.leading",
                        label: "Switch to Classic Sidebar",
                        helpText: "Switch to Classic Sidebar",
                        isHovered: $isSidebarToggleHovered,
                        action: onSwitchToClassicSidebar
                    )

                    utilityButton(
                        systemImage: "gearshape",
                        label: "Settings",
                        helpText: "Settings (⌘,)",
                        isHovered: $isSettingsHovered,
                        action: onOpenSettings
                    )
                }
                .padding(.bottom, 12)
            }
            .frame(width: 64)
            .frame(maxHeight: .infinity)
            .background {
                railBackground
            }
            .overlay(alignment: .trailing) {
                Rectangle()
                    .fill(Color.primary.opacity(dividerOpacity))
                    .frame(width: 1)
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Studio Rail")
        }

        @ViewBuilder
        private var railBackground: some View {
            if reduceTransparency {
                Color(nsColor: .windowBackgroundColor)
            } else {
                Rectangle()
                    .fill(.ultraThinMaterial)
            }
        }

        private var railSeparator: some View {
            Capsule()
                .fill(Color.primary.opacity(dividerOpacity))
                .frame(width: 28, height: 1)
        }

        private var quickLauncherButton: some View {
            Button(action: onOpenQuickLauncher) {
                VStack(spacing: 2) {
                    Image(systemName: "command")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(isLauncherHovered ? Color.accentColor : Color.primary)
                    Text("⌘K")
                        .font(.system(size: 9, weight: .semibold, design: .rounded))
                        .foregroundStyle(.secondary)
                }
                .frame(width: 42, height: 40)
                .studioGlassSurface(
                    cornerRadius: 12,
                    tint: isLauncherHovered ? .accentColor : nil,
                    interactive: true
                )
            }
            .buttonStyle(.plain)
            .onHover { hovering in
                withAnimation(Motion.animation(.easeOut(duration: 0.14), reduceMotion: reduceMotion)) {
                    isLauncherHovered = hovering
                }
            }
            .help("Quick Launcher (⌘K)")
            .accessibilityLabel("Quick Launcher")
        }

        @ViewBuilder
        private func railItemRow(_ item: StudioRailItem) -> some View {
            let isActive = activeRailItemID == item.id
            let isHovered = hoveredItemID == item.id
            let isDropTargeted = dropTargetedItemID == item.id

            let button = ZStack(alignment: .leading) {
                if isActive {
                    Capsule()
                        .fill(item.tint.color)
                        .frame(width: 3.5, height: 22)
                        .shadow(
                            color: reduceTransparency ? .clear : item.tint.color.opacity(0.55),
                            radius: 5,
                            x: 1
                        )
                        .matchedGeometryEffect(id: "studio.rail.activeIndicator", in: activeRailNamespace)
                        .padding(.leading, 2)
                }

                Button {
                    onSelect(item)
                } label: {
                    railEmblem(
                        item: item,
                        isActive: isActive,
                        isHovered: isHovered,
                        isDropTargeted: isDropTargeted
                    )
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity)
            }
            .frame(width: 64, height: 46)
            .onHover { hovering in
                withAnimation(Motion.animation(.easeOut(duration: 0.14), reduceMotion: reduceMotion)) {
                    hoveredItemID = hovering ? item.id : (hoveredItemID == item.id ? nil : hoveredItemID)
                }
            }
            .help(item.title)
            .accessibilityLabel(item.title)
            .accessibilityValue(accessibilityValue(for: item))
            .accessibilityAddTraits(isActive ? .isSelected : [])

            if let onDropFiles {
                button.dropDestination(for: URL.self) { urls, _ in
                    guard !urls.isEmpty else { return false }
                    return onDropFiles(item, urls)
                } isTargeted: { targeted in
                    withAnimation(Motion.animation(.snappy(duration: 0.2), reduceMotion: reduceMotion)) {
                        if targeted {
                            dropTargetedItemID = item.id
                        } else if dropTargetedItemID == item.id {
                            dropTargetedItemID = nil
                        }
                    }
                }
            } else {
                button
            }
        }

        private func railEmblem(
            item: StudioRailItem,
            isActive: Bool,
            isHovered: Bool,
            isDropTargeted: Bool
        ) -> some View {
            let tintColor = item.tint.color
            let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)

            return ZStack {
                if isDropTargeted {
                    shape
                        .fill(tintColor.opacity(reduceTransparency ? 0.28 : 0.22))
                        .overlay {
                            shape.strokeBorder(tintColor, lineWidth: 2)
                        }
                } else if isActive {
                    shape
                        .fill(tintColor.opacity(reduceTransparency ? 0.24 : 0.16))
                        .overlay {
                            shape.strokeBorder(tintColor.opacity(0.45), lineWidth: 1)
                        }
                } else if isHovered {
                    shape
                        .fill(Color.primary.opacity(colorScheme == .dark ? 0.11 : 0.07))
                }

                Image(systemName: item.systemImage)
                    .symbolRenderingMode(.hierarchical)
                    .font(.system(size: 18, weight: isActive || isDropTargeted ? .semibold : .medium))
                    .foregroundStyle(
                        isActive || isDropTargeted ? tintColor : (isHovered ? Color.primary : Color.secondary)
                    )
            }
            .frame(width: 42, height: 42)
            .overlay(alignment: .topTrailing) {
                if item.badgeCount > 0 {
                    badgeDot(count: item.badgeCount, tint: tintColor)
                        .offset(x: 4, y: -4)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if item.isActiveWork {
                    activeWorkRing(tint: tintColor)
                        .offset(x: 3, y: 3)
                }
            }
            .shadow(
                color: (isActive || isDropTargeted) && !reduceTransparency ? tintColor.opacity(0.24) : .clear,
                radius: 8,
                y: 2
            )
            .scaleEffect(isDropTargeted && !reduceMotion ? 1.07 : 1.0)
            .contentShape(shape)
        }

        private func badgeDot(count: Int, tint: Color) -> some View {
            Text(count > 99 ? "99+" : "\(count)")
                .font(.system(size: 9, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white)
                .padding(.horizontal, count > 9 ? 4.5 : 0)
                .frame(minWidth: 16, minHeight: 16)
                .background(tint, in: Capsule())
                .overlay {
                    Capsule().strokeBorder(Color(nsColor: .windowBackgroundColor), lineWidth: 1.5)
                }
                .accessibilityHidden(true)
        }

        private func activeWorkRing(tint: Color) -> some View {
            ZStack {
                Circle()
                    .fill(Color(nsColor: .windowBackgroundColor))
                    .frame(width: 16, height: 16)
                ProgressView()
                    .progressViewStyle(.circular)
                    .controlSize(.mini)
                    .scaleEffect(0.7)
                    .tint(tint)
            }
            .accessibilityHidden(true)
        }

        private func utilityButton(
            systemImage: String,
            label: String,
            helpText: String,
            isHovered: Binding<Bool>,
            action: @escaping () -> Void
        ) -> some View {
            let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
            return Button(action: action) {
                Image(systemName: systemImage)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(isHovered.wrappedValue ? Color.primary : Color.secondary)
                    .frame(width: 38, height: 34)
                    .background {
                        if isHovered.wrappedValue {
                            shape.fill(Color.primary.opacity(colorScheme == .dark ? 0.11 : 0.07))
                        }
                    }
                    .contentShape(shape)
            }
            .buttonStyle(.plain)
            .onHover { hovering in
                withAnimation(Motion.animation(.easeOut(duration: 0.14), reduceMotion: reduceMotion)) {
                    isHovered.wrappedValue = hovering
                }
            }
            .help(helpText)
            .accessibilityLabel(label)
        }

        private func accessibilityValue(for item: StudioRailItem) -> String {
            var parts: [String] = []
            if item.badgeCount > 0 {
                parts.append("\(item.badgeCount)")
            }
            if item.isActiveWork {
                parts.append("In progress")
            }
            return parts.joined(separator: ", ")
        }
    }
#endif
