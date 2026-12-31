import AppCore
import Foundation
import SwiftUI
import UniformTypeIdentifiers

#if os(macOS)
    import AppKit
#endif

/// Cross-platform Mac and iOS interface for offline local-network Continuity Drop transfers.
public struct LocalContinuityDropView: View {
    private let model: LocalContinuityDropModel
    private let onDismiss: (() -> Void)?

    @State private var isImportingFiles = false
    @State private var isDropTargeted = false

    public init(model: LocalContinuityDropModel, onDismiss: (() -> Void)? = nil) {
        self.model = model
        self.onDismiss = onDismiss
    }

    public var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()
            mainContent
            Divider()
            privacyFooter
        }
        #if os(macOS)
            .frame(minWidth: 640, minHeight: 520)
        #endif
        .studioFileImporter(
            isPresented: $isImportingFiles,
            allowedContentTypes: [.item],
            allowsMultipleSelection: true
        ) { result in
            switch result {
            case .success(let urls):
                model.addFiles(urls)
            case .failure(let error):
                if (error as? CocoaError)?.code != .userCancelled {
                    model.error = error.localizedDescription
                }
            }
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 10) {
                Label("Local Continuity Drop", systemImage: "wave.3.right.circle")
                    .font(.headline)
                    .lineLimit(1)

                peerCountBadge

                Spacer(minLength: 8)

                if let onDismiss {
                    Button("Done", action: onDismiss)
                        .buttonStyle(.borderedProminent)
                        #if os(macOS)
                            .controlSize(.small)
                            .keyboardShortcut(.cancelAction)
                        #endif
                        .accessibilityIdentifier("continuity.done")
                }
            }

            Toggle(isOn: activeBinding) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Discoverable on Local Network")
                        .font(.callout.weight(.medium))
                    Text(
                        model.isActive
                            ? "Advertising encrypted peer-to-peer service for nearby devices."
                            : "Turn on to discover nearby Mac, iPhone, and iPad devices over Wi-Fi."
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
            .toggleStyle(.switch)
            .accessibilityIdentifier("continuity.activeToggle")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var peerCountBadge: some View {
        let count = model.peers.count
        let connectedCount = model.peers.filter(\.isConnected).count
        let label = count == 1 ? "1 device" : "\(count) devices"
        let dotColor: Color =
            if !model.isActive {
                .secondary
            } else if connectedCount > 0 {
                .green
            } else {
                .orange
            }

        return HStack(spacing: 5) {
            Circle()
                .fill(dotColor)
                .frame(width: 7, height: 7)
            Text(label)
                .font(.caption.weight(.medium))
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(.quaternary.opacity(0.75), in: .capsule)
        .accessibilityIdentifier("continuity.peerCountBadge")
    }

    // MARK: - Main Content

    private var mainContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let errorMessage = model.error, !errorMessage.isEmpty {
                    errorBanner(errorMessage)
                }
                nearbyDevicesCard
                filesToSendCard
                transfersCard
                receivedInboxCard
            }
            .padding(16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .font(.callout)
            Text(message)
                .font(.callout)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button {
                model.error = nil
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Dismiss error")
        }
        .padding(12)
        .background(Color.orange.opacity(0.12), in: .rect(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(Color.orange.opacity(0.3), lineWidth: 0.75)
        }
        .accessibilityIdentifier("continuity.errorBanner")
    }

    // MARK: - Nearby Devices

    private var nearbyDevicesCard: some View {
        sectionCard(title: "Nearby Devices", systemImage: "laptopcomputer.and.iphone") {
            if !model.isActive {
                StatusLabel(
                    "Turn on Discoverable on Local Network to find nearby devices.",
                    systemImage: "wifi.slash",
                    tint: .secondary
                )
                .font(.callout)
            } else if model.peers.isEmpty {
                HStack(spacing: 10) {
                    ProgressView()
                        #if os(macOS)
                            .controlSize(.small)
                        #endif
                    Text("Searching local network for nearby Mac, iPhone, or iPad…")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            } else {
                VStack(spacing: 8) {
                    ForEach(model.peers) { peer in
                        peerRow(peer)
                    }
                }
            }
        }
    }

    private func peerRow(_ peer: ContinuityPeer) -> some View {
        HStack(spacing: 12) {
            Image(systemName: peer.deviceKind.systemImage)
                .font(.title3)
                .foregroundStyle(peer.isConnected ? Color.accentColor : Color.secondary)
                .frame(width: 28)

            VStack(alignment: .leading, spacing: 2) {
                Text(peer.displayName)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                Text(peer.isConnected ? "Connected · Encrypted" : "Connecting…")
                    .font(.caption)
                    .foregroundStyle(peer.isConnected ? Color.green : Color.secondary)
            }

            Spacer(minLength: 8)

            if !model.queuedFiles.isEmpty {
                let count = model.queuedFiles.count
                let buttonTitle = count == 1 ? "Send 1 File" : "Send \(count) Files"
                Button {
                    model.sendQueuedFiles(to: peer)
                } label: {
                    Label(buttonTitle, systemImage: "paperplane.fill")
                }
                .buttonStyle(.borderedProminent)
                #if os(macOS)
                    .controlSize(.small)
                #endif
                .disabled(!peer.isConnected)
                .accessibilityIdentifier("continuity.sendToPeer.\(peer.id)")
            } else {
                Text(peer.isConnected ? "Ready" : "Waiting")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(.quaternary.opacity(0.75), in: .capsule)
            }
        }
        .padding(10)
        .background(.quaternary.opacity(0.35), in: .rect(cornerRadius: 10))
    }

    // MARK: - Files to Send

    private var filesToSendCard: some View {
        sectionCard(
            title: "Files to Send",
            systemImage: "doc.badge.arrow.up",
            trailing: {
                HStack(spacing: 8) {
                    if !model.queuedFiles.isEmpty {
                        Button("Clear") {
                            model.clearQueuedFiles()
                        }
                        .buttonStyle(.bordered)
                        #if os(macOS)
                            .controlSize(.small)
                        #endif
                    }
                    Button {
                        isImportingFiles = true
                    } label: {
                        Label("Add Files…", systemImage: "plus")
                    }
                    .buttonStyle(.bordered)
                    #if os(macOS)
                        .controlSize(.small)
                    #endif
                    .accessibilityIdentifier("continuity.addFiles")
                }
            }
        ) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Text("Target Tool Hint")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    Picker("Target Tool Hint", selection: targetHintBinding) {
                        ForEach(ContinuityTargetHint.allCases) { hint in
                            Label(hint.title, systemImage: hint.systemImage).tag(hint)
                        }
                    }
                    .labelsHidden()
                    #if os(macOS)
                        .pickerStyle(.menu)
                        .frame(maxWidth: 220)
                    #endif
                    .accessibilityIdentifier("continuity.targetHintPicker")
                }

                if model.queuedFiles.isEmpty {
                    VStack(spacing: 6) {
                        Image(systemName: "arrow.down.doc")
                            .font(.title2)
                            .foregroundStyle(isDropTargeted ? Color.accentColor : Color.secondary)
                        Text("Drop files here or tap Add Files… to queue items for transfer.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 20)
                    .padding(.horizontal, 12)
                    .background(
                        (isDropTargeted ? Color.accentColor.opacity(0.1) : Color.secondary.opacity(0.06)),
                        in: .rect(cornerRadius: 10)
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 10)
                            .strokeBorder(
                                isDropTargeted ? Color.accentColor : Color.secondary.opacity(0.25),
                                style: StrokeStyle(lineWidth: 1, dash: [6, 4])
                            )
                    }
                } else {
                    VStack(spacing: 6) {
                        ForEach(Array(model.queuedFiles.enumerated()), id: \.element) { index, url in
                            queuedFileRow(url: url, index: index)
                        }
                    }
                }
            }
        }
        .overlay {
            if isDropTargeted && !model.queuedFiles.isEmpty {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(Color.accentColor, lineWidth: 2)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            model.addFiles(urls)
            return !urls.isEmpty
        } isTargeted: { targeted in
            isDropTargeted = targeted
        }
    }

    private func queuedFileRow(url: URL, index: Int) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "doc")
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(url.lastPathComponent)
                    .font(.callout)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let byteSize = Self.fileSize(for: url) {
                    Text(ByteFormat.string(byteSize))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            Button {
                model.removeQueuedFile(at: index)
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Remove \(url.lastPathComponent)")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(.quaternary.opacity(0.3), in: .rect(cornerRadius: 8))
    }

    // MARK: - Transfers

    @ViewBuilder
    private var transfersCard: some View {
        if !model.transfers.isEmpty {
            let hasFinished = model.transfers.contains { $0.isFinished }
            sectionCard(
                title: "Transfers",
                systemImage: "arrow.left.arrow.right.circle",
                trailing: {
                    if hasFinished {
                        Button("Clear Completed") {
                            model.clearCompletedTransfers()
                        }
                        .buttonStyle(.bordered)
                        #if os(macOS)
                            .controlSize(.small)
                        #endif
                        .accessibilityIdentifier("continuity.clearCompleted")
                    }
                }
            ) {
                VStack(spacing: 8) {
                    ForEach(model.transfers) { item in
                        transferRow(item)
                    }
                }
            }
        }
    }

    private func transferRow(_ item: ContinuityTransferItem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Image(systemName: item.direction == .outgoing ? "arrow.up.circle.fill" : "arrow.down.circle.fill")
                    .foregroundStyle(item.direction == .outgoing ? Color.accentColor : Color.green)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.fileName)
                        .font(.callout.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    HStack(spacing: 6) {
                        Text(item.direction == .outgoing ? "To \(item.peerName)" : "From \(item.peerName)")
                        if item.byteSize > 0 {
                            Text("·")
                            Text(ByteFormat.string(item.byteSize))
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                transferStatusBadge(item.status)
            }

            if case .transferring(let fraction) = item.status {
                ProgressView(value: min(1, max(0, fraction)))
                    .progressViewStyle(.linear)
            }
        }
        .padding(10)
        .background(.quaternary.opacity(0.3), in: .rect(cornerRadius: 8))
    }

    @ViewBuilder
    private func transferStatusBadge(_ status: ContinuityTransferItem.Status) -> some View {
        switch status {
        case .preparing:
            HStack(spacing: 5) {
                ProgressView()
                    .controlSize(.small)
                Text("Hashing…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        case .transferring(let fraction):
            Text("\(Int((min(1, max(0, fraction)) * 100).rounded()))%")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        case .verifying:
            HStack(spacing: 5) {
                ProgressView()
                    .controlSize(.small)
                Text("Verifying…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        case .completed:
            Label("Verified", systemImage: "checkmark.circle.fill")
                .font(.caption.weight(.medium))
                .foregroundStyle(.green)
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(.orange)
                .lineLimit(1)
        case .cancelled:
            Text("Cancelled")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Received Inbox

    private var receivedInboxCard: some View {
        sectionCard(title: "Received Inbox", systemImage: "tray.and.arrow.down") {
            if model.receivedFiles.isEmpty {
                StatusLabel(
                    "Verified files received from nearby devices will appear here.",
                    systemImage: "checkmark.shield",
                    tint: .secondary
                )
                .font(.callout)
            } else {
                VStack(spacing: 10) {
                    ForEach(model.receivedFiles) { file in
                        receivedFileRow(file)
                    }
                }
            }
        }
    }

    private func receivedFileRow(_ file: ContinuityReceivedFile) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: file.targetHint.systemImage)
                    .foregroundStyle(.tint)
                    .font(.title3)
                    .frame(width: 24)

                VStack(alignment: .leading, spacing: 3) {
                    Text(file.fileName)
                        .font(.callout.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    HStack(spacing: 6) {
                        Text("From \(file.senderName)")
                        Text("·")
                        Text(ByteFormat.string(file.byteSize))
                        if file.targetHint != .auto {
                            Text("·")
                            Text(file.targetHint.title)
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }

                Spacer(minLength: 8)

                sha256VerifiedBadge
            }

            HStack(spacing: 8) {
                Button {
                    model.openReceived(file)
                } label: {
                    Label("Open in Tool", systemImage: "arrow.up.forward.app")
                }
                .buttonStyle(.borderedProminent)
                #if os(macOS)
                    .controlSize(.small)
                #endif
                .accessibilityIdentifier("continuity.openReceived.\(file.id.uuidString)")

                #if os(macOS)
                    Button {
                        NSWorkspace.shared.activateFileViewerSelecting([file.url])
                    } label: {
                        Label("Reveal in Finder", systemImage: "folder")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                #elseif os(iOS)
                    ShareLink(item: file.url) {
                        Label("Share", systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(.bordered)
                #endif

                Spacer(minLength: 0)
            }
        }
        .padding(12)
        .background(.quaternary.opacity(0.35), in: .rect(cornerRadius: 10))
    }

    private var sha256VerifiedBadge: some View {
        Label("SHA-256 Verified", systemImage: "checkmark.shield.fill")
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.green)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Color.green.opacity(0.14), in: .capsule)
    }

    // MARK: - Footer

    private var privacyFooter: some View {
        StatusLabel(
            "Peer-to-peer local Wi-Fi only · Required encryption & SHA-256 integrity · Zero cloud upload.",
            systemImage: "lock.shield",
            tint: .green
        )
        .font(.caption)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    // MARK: - Helpers

    private func sectionCard<Content: View>(
        title: String,
        systemImage: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        sectionCard(title: title, systemImage: systemImage, trailing: { EmptyView() }, content: content)
    }

    private func sectionCard<Trailing: View, Content: View>(
        title: String,
        systemImage: String,
        @ViewBuilder trailing: () -> Trailing,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 8) {
                Label(title, systemImage: systemImage)
                    .font(.subheadline.weight(.semibold))
                Spacer(minLength: 8)
                trailing()
            }
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.22), in: .rect(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
        }
    }

    private var activeBinding: Binding<Bool> {
        Binding(
            get: { model.isActive },
            set: { model.setActive($0) }
        )
    }

    private var targetHintBinding: Binding<ContinuityTargetHint> {
        Binding(
            get: { model.selectedTargetHint },
            set: { model.selectedTargetHint = $0 }
        )
    }

    private static func fileSize(for url: URL) -> Int64? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer {
            if scoped {
                url.stopAccessingSecurityScopedResource()
            }
        }
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey]), let size = values.fileSize else {
            return nil
        }
        return Int64(size)
    }
}
