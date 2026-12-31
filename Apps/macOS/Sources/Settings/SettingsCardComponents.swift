import SwiftUI

/// Tinted rounded-square SF Symbol tile used in settings rows, headers, and sidebar entries.
struct SettingsIconTile: View {
    let systemImage: String
    let tint: Color
    var size: CGFloat = 26

    var body: some View {
        let cornerRadius = max(6, (size * 0.27).rounded())
        Image(systemName: systemImage)
            .font(.system(size: size * 0.5, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: size, height: size)
            .background(tint.opacity(0.16), in: .rect(cornerRadius: cornerRadius))
            .accessibilityHidden(true)
    }
}

/// Compact tinted capsule badge used to display status or role tags inside settings rows.
struct SettingsBadge: View {
    let text: String
    let tint: Color

    init(_ text: String, tint: Color = .secondary) {
        self.text = text
        self.tint = tint
    }

    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(tint.opacity(0.14), in: .capsule)
    }
}

/// Compact monospace keycap pill for displaying keyboard shortcuts.
struct SettingsKeyCap: View {
    let keys: String

    init(_ keys: String) {
        self.keys = keys
    }

    var body: some View {
        Text(keys)
            .font(.caption.monospaced().weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(.quaternary.opacity(0.75), in: .rect(cornerRadius: 6))
    }
}

/// Consistent detail-pane header displaying the category icon, title, and concise description.
struct SettingsPageHeader<Trailing: View>: View {
    let systemImage: String
    let tint: Color
    let title: String
    let subtitle: String
    private let trailing: Trailing

    init(
        systemImage: String,
        tint: Color,
        title: String,
        subtitle: String,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.systemImage = systemImage
        self.tint = tint
        self.title = title
        self.subtitle = subtitle
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            SettingsIconTile(systemImage: systemImage, tint: tint, size: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.title3.weight(.semibold))
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)
            trailing
        }
    }
}

extension SettingsPageHeader where Trailing == EmptyView {
    init(systemImage: String, tint: Color, title: String, subtitle: String) {
        self.init(systemImage: systemImage, tint: tint, title: title, subtitle: subtitle) {
            EmptyView()
        }
    }
}

/// Rounded settings card container with an optional headline title and supporting caption.
struct SettingsCard<Content: View>: View {
    let title: String?
    let caption: String?
    private let content: Content

    init(
        title: String? = nil,
        caption: String? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.caption = caption
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if title != nil || caption != nil {
                VStack(alignment: .leading, spacing: 3) {
                    if let title {
                        Text(title)
                            .font(.headline)
                    }
                    if let caption {
                        Text(caption)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            content
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.35), in: .rect(cornerRadius: 14))
    }
}

/// Standard settings row with a 26×26 tinted SF Symbol tile, title, optional badge and caption, and trailing accessory.
struct SettingsRow<Accessory: View>: View {
    let systemImage: String
    let tint: Color
    let title: String
    let badge: String?
    let badgeTint: Color
    let caption: String?
    private let accessory: Accessory

    init(
        systemImage: String,
        tint: Color,
        title: String,
        badge: String? = nil,
        badgeTint: Color = .secondary,
        caption: String? = nil,
        @ViewBuilder accessory: () -> Accessory
    ) {
        self.systemImage = systemImage
        self.tint = tint
        self.title = title
        self.badge = badge
        self.badgeTint = badgeTint
        self.caption = caption
        self.accessory = accessory()
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            SettingsIconTile(systemImage: systemImage, tint: tint, size: 26)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(title)
                        .font(.body.weight(.medium))
                    if let badge {
                        SettingsBadge(badge, tint: badgeTint)
                    }
                }
                if let caption {
                    Text(caption)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 12)
            accessory
        }
    }
}

extension SettingsRow where Accessory == EmptyView {
    init(
        systemImage: String,
        tint: Color,
        title: String,
        badge: String? = nil,
        badgeTint: Color = .secondary,
        caption: String? = nil
    ) {
        self.init(
            systemImage: systemImage,
            tint: tint,
            title: title,
            badge: badge,
            badgeTint: badgeTint,
            caption: caption
        ) {
            EmptyView()
        }
    }
}
