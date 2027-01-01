import Foundation
import Observation
import SwiftUI
import UniformTypeIdentifiers

#if os(iOS)
    import PhotosUI
    import UIKit
#endif

/// Determines which input sources (Photo Library, Files, Recent Outputs, Clipboard) are valid for a picker request.
public struct ImportSourceCapabilities: Equatable, Sendable {
    public let isFolderOnly: Bool
    public let acceptsImages: Bool
    public let acceptsVideos: Bool

    public init(allowedContentTypes: [UTType]) {
        let folderOnly = !allowedContentTypes.isEmpty && allowedContentTypes.allSatisfy { $0 == .folder }
        self.isFolderOnly = folderOnly
        if folderOnly {
            self.acceptsImages = false
            self.acceptsVideos = false
        } else {
            self.acceptsImages = allowedContentTypes.contains {
                $0.conforms(to: .image) || UTType.image.conforms(to: $0)
            }
            self.acceptsVideos = allowedContentTypes.contains {
                $0.conforms(to: .movie) || $0.conforms(to: .video) || UTType.movie.conforms(to: $0)
            }
        }
    }

    public var supportsPhotoLibrary: Bool {
        acceptsImages || acceptsVideos
    }

    public var photoLibraryButtonTitle: String {
        if acceptsImages && acceptsVideos {
            return "Photos & Videos"
        }
        if acceptsVideos {
            return "Video Library"
        }
        return "Photo Library"
    }

    /// Filters candidate file URLs to those that exist on disk and match at least one allowed content type.
    public static func compatibleURLs(
        from candidates: [URL],
        allowedContentTypes: [UTType],
        fileManager: FileManager = .default
    ) -> [URL] {
        guard !allowedContentTypes.isEmpty else { return [] }
        let folderOnly = allowedContentTypes.allSatisfy { $0 == .folder }
        var seen: Set<String> = []
        var matched: [URL] = []

        for url in candidates where url.isFileURL {
            let normalized = url.standardizedFileURL.path(percentEncoded: false)
            guard seen.insert(normalized).inserted else { continue }
            var isDir: ObjCBool = false
            guard fileManager.fileExists(atPath: normalized, isDirectory: &isDir) else { continue }
            if folderOnly {
                if isDir.boolValue { matched.append(url) }
                continue
            }
            if isDir.boolValue {
                if allowedContentTypes.contains(where: { $0 == .folder || $0 == .directory }) {
                    matched.append(url)
                }
                continue
            }
            let fileType =
                UTType(filenameExtension: url.pathExtension.lowercased())
                ?? (try? url.resourceValues(forKeys: [.contentTypeKey]).contentType)
            if let fileType {
                if allowedContentTypes.contains(where: { allowed in
                    fileType.conforms(to: allowed) || allowed == .item || allowed == .data
                }) {
                    matched.append(url)
                }
            } else if allowedContentTypes.contains(where: { $0 == .item || $0 == .data }) {
                matched.append(url)
            }
        }
        return matched
    }
}

/// Coordinates file and media importer presentations through a single root host on iOS.
///
/// SwiftUI on iOS silently overwrites earlier sibling `.fileImporter(...)` modifiers attached to the same view.
/// Hosting one coordinator at the root view and routing per-screen pickers through `studioFileImporter(...)`
/// keeps multiple file, photo, recent-output, and folder pickers working reliably across every tool.
@MainActor
@Observable
public final class FileImporterCoordinator {
    /// Active UI presentation stage on iOS.
    public enum PresentationStage: Equatable, Sendable {
        case idle
        case choosingSource
        case transitioningToFiles
        case files
        case loadingMedia
    }

    /// A single pending file-import presentation request.
    public struct Request: Identifiable {
        public let id: UUID
        public let allowedContentTypes: [UTType]
        public let allowsMultipleSelection: Bool
        public let onCompletion: @MainActor (Result<[URL], any Error>) -> Void
        public let onDismiss: @MainActor () -> Void

        public init(
            id: UUID = UUID(),
            allowedContentTypes: [UTType],
            allowsMultipleSelection: Bool = false,
            onCompletion: @escaping @MainActor (Result<[URL], any Error>) -> Void,
            onDismiss: @escaping @MainActor () -> Void = {}
        ) {
            self.id = id
            self.allowedContentTypes = allowedContentTypes
            self.allowsMultipleSelection = allowsMultipleSelection
            self.onCompletion = onCompletion
            self.onDismiss = onDismiss
        }
    }

    public var activeRequest: Request?
    public private(set) var stage: PresentationStage = .idle
    public private(set) var activeCapabilities = ImportSourceCapabilities(allowedContentTypes: [])
    public private(set) var compatibleRecentOutputs: [URL] = []
    public private(set) var hasClipboardOption = false

    /// Optional provider supplying existing recent output URLs (e.g. from Outputs Vault & Continuity Drop).
    @ObservationIgnored
    public var recentOutputsProvider: (@MainActor () -> [URL])?

    @ObservationIgnored
    private var pendingCompletionRequest: Request?
    @ObservationIgnored
    private var transitionTask: Task<Void, Never>?
    @ObservationIgnored
    private var mediaLoadTask: Task<Void, Never>?

    public init(recentOutputsProvider: (@MainActor () -> [URL])? = nil) {
        self.recentOutputsProvider = recentOutputsProvider
    }

    public var isPresented: Bool {
        get { activeRequest != nil && stage == .files }
        set {
            guard !newValue, stage == .files, let dismissed = activeRequest else { return }
            stage = .idle
            activeRequest = nil
            pendingCompletionRequest = dismissed
            dismissed.onDismiss()
        }
    }

    public var isChoosingSource: Bool {
        get { activeRequest != nil && stage == .choosingSource }
        set {
            guard !newValue, stage == .choosingSource else { return }
            handleCancellation()
        }
    }

    public var isLoadingMedia: Bool {
        stage == .loadingMedia
    }

    #if os(iOS)
        public var photosPickerFilter: PHPickerFilter? {
            if activeCapabilities.acceptsImages && activeCapabilities.acceptsVideos {
                return .any(of: [.images, .videos])
            }
            if activeCapabilities.acceptsImages {
                return .images
            }
            if activeCapabilities.acceptsVideos {
                return .videos
            }
            return nil
        }
    #endif

    public func present(
        allowedContentTypes: [UTType],
        allowsMultipleSelection: Bool = false,
        onCompletion: @escaping @MainActor (Result<[URL], any Error>) -> Void,
        onDismiss: @escaping @MainActor () -> Void = {}
    ) {
        transitionTask?.cancel()
        transitionTask = nil
        mediaLoadTask?.cancel()
        mediaLoadTask = nil
        pendingCompletionRequest = nil

        if let previous = activeRequest {
            activeRequest = nil
            stage = .idle
            previous.onDismiss()
        }

        let request = Request(
            allowedContentTypes: allowedContentTypes,
            allowsMultipleSelection: allowsMultipleSelection,
            onCompletion: onCompletion,
            onDismiss: onDismiss
        )
        let capabilities = ImportSourceCapabilities(allowedContentTypes: allowedContentTypes)
        let recentCandidates = recentOutputsProvider?() ?? []
        let compatibleOutputs = ImportSourceCapabilities.compatibleURLs(
            from: recentCandidates,
            allowedContentTypes: allowedContentTypes
        )

        activeRequest = request
        activeCapabilities = capabilities
        compatibleRecentOutputs = compatibleOutputs

        #if os(iOS)
            let clipboardHasImage = capabilities.acceptsImages && UIPasteboard.general.hasImages
            let clipboardHasURLs = !capabilities.isFolderOnly && UIPasteboard.general.hasURLs
            hasClipboardOption = clipboardHasImage || clipboardHasURLs
            let hasMultipleSources =
                !capabilities.isFolderOnly
                && (capabilities.supportsPhotoLibrary || !compatibleOutputs.isEmpty || hasClipboardOption)
            stage = hasMultipleSources ? .choosingSource : .files
        #else
            hasClipboardOption = false
            stage = .files
        #endif
    }

    public func selectFilesSource() {
        guard activeRequest != nil else { return }
        transitionTask?.cancel()
        stage = .transitioningToFiles
        transitionTask = Task { @MainActor [weak self] in
            // Allow the source chooser sheet to complete its dismiss animation before presenting Files.
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled, let self, self.activeRequest != nil else { return }
            self.transitionTask = nil
            self.stage = .files
        }
    }

    #if os(iOS)
        public func pasteFromClipboard() {
            guard let request = activeRequest else { return }
            transitionTask?.cancel()
            transitionTask = nil
            stage = .loadingMedia

            let allowedTypes = request.allowedContentTypes
            let allowsMultiple = request.allowsMultipleSelection
            let capabilities = activeCapabilities
            let pasteboard = UIPasteboard.general

            var fileURLs: [URL] = []
            if pasteboard.hasURLs {
                let raw = pasteboard.urls ?? (pasteboard.url.map { [$0] } ?? [])
                fileURLs = ImportSourceCapabilities.compatibleURLs(
                    from: raw.filter(\.isFileURL),
                    allowedContentTypes: allowedTypes
                )
            }

            if !fileURLs.isEmpty {
                let selected = allowsMultiple ? fileURLs : Array(fileURLs.prefix(1))
                handleCompletion(.success(selected))
                return
            }

            if capabilities.acceptsImages, pasteboard.hasImages, let image = pasteboard.image {
                let pngData = image.pngData()
                mediaLoadTask = Task { [weak self] in
                    let stagedURL: URL? = await Task.detached(priority: .userInitiated) {
                        guard let pngData else { return nil }
                        let dir = FileManager.default.temporaryDirectory.appending(
                            path: "studio-clipboard-imports", directoryHint: .isDirectory
                        )
                        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                        let dest = dir.appending(path: "clipboard-\(UUID().uuidString).png")
                        do {
                            try pngData.write(to: dest, options: .atomic)
                            return dest
                        } catch {
                            return nil
                        }
                    }.value
                    guard !Task.isCancelled, let self else { return }
                    if let stagedURL {
                        self.handleCompletion(.success([stagedURL]))
                    } else {
                        self.handleCancellation()
                    }
                }
                return
            }

            handleCancellation()
        }

        public func handlePhotosSelection(_ items: [PhotosPickerItem]) {
            transitionTask?.cancel()
            transitionTask = nil
            guard !items.isEmpty else {
                handleCancellation()
                return
            }
            guard let request = activeRequest else { return }
            stage = .loadingMedia
            let limited = request.allowsMultipleSelection ? items : Array(items.prefix(1))

            mediaLoadTask?.cancel()
            mediaLoadTask = Task { [weak self] in
                var urls: [URL] = []
                for item in limited {
                    if Task.isCancelled { return }
                    if let imported = try? await item.loadTransferable(type: ImportedPhotoLibraryFile.self) {
                        urls.append(imported.url)
                    }
                }
                guard !Task.isCancelled, let self else { return }
                if urls.isEmpty {
                    self.handleCancellation()
                } else {
                    self.handleCompletion(.success(urls))
                }
            }
        }
    #endif

    public func handleCompletion(_ result: Result<[URL], any Error>) {
        transitionTask?.cancel()
        transitionTask = nil
        mediaLoadTask?.cancel()
        mediaLoadTask = nil
        let wasActive = activeRequest != nil
        guard let request = activeRequest ?? pendingCompletionRequest else {
            stage = .idle
            return
        }
        stage = .idle
        activeRequest = nil
        pendingCompletionRequest = nil
        compatibleRecentOutputs = []
        hasClipboardOption = false
        if wasActive {
            request.onDismiss()
        }
        request.onCompletion(result)
    }

    public func handleCancellation() {
        transitionTask?.cancel()
        transitionTask = nil
        mediaLoadTask?.cancel()
        mediaLoadTask = nil
        stage = .idle
        pendingCompletionRequest = nil
        compatibleRecentOutputs = []
        hasClipboardOption = false
        guard let request = activeRequest else { return }
        activeRequest = nil
        request.onDismiss()
    }

    public func cancelRequest(id: UUID) {
        guard activeRequest?.id == id else { return }
        handleCancellation()
    }
}

#if os(iOS)
    /// Memory-safe file transferable copying picked Photos Library assets to a temporary directory off the main actor.
    private struct ImportedPhotoLibraryFile: Transferable, Sendable {
        let url: URL

        static var transferRepresentation: some TransferRepresentation {
            FileRepresentation(importedContentType: .movie) { received in
                try Self.copyToStaging(received.file, fallbackExtension: "mov")
            }
            FileRepresentation(importedContentType: .image) { received in
                try Self.copyToStaging(received.file, fallbackExtension: "heic")
            }
            FileRepresentation(importedContentType: .item) { received in
                try Self.copyToStaging(received.file, fallbackExtension: "")
            }
        }

        private static func copyToStaging(_ source: URL, fallbackExtension: String) throws -> ImportedPhotoLibraryFile {
            let dir = FileManager.default.temporaryDirectory.appending(
                path: "studio-photo-imports", directoryHint: .isDirectory
            )
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let ext = source.pathExtension.isEmpty ? fallbackExtension : source.pathExtension
            let rawStem = source.deletingPathExtension().lastPathComponent
            let stem = rawStem.isEmpty ? "media" : rawStem
            let fileName =
                ext.isEmpty
                ? "\(stem)-\(UUID().uuidString)"
                : "\(stem)-\(UUID().uuidString).\(ext)"
            let destination = dir.appending(path: fileName)
            try FileManager.default.copyItem(at: source, to: destination)
            return ImportedPhotoLibraryFile(url: destination)
        }
    }
#endif

extension EnvironmentValues {
    @Entry public var fileImporterCoordinator: FileImporterCoordinator? = nil
}

extension View {
    /// Injects a shared file-importer coordinator and, on iOS, attaches the single root picker host.
    @MainActor
    public func studioFileImporterHost(_ coordinator: FileImporterCoordinator) -> some View {
        modifier(StudioFileImporterHostModifier(coordinator: coordinator))
    }

    /// Presents a file/media importer using the shared root coordinator on iOS, or native `.fileImporter` on macOS.
    @MainActor
    public func studioFileImporter(
        isPresented: Binding<Bool>,
        allowedContentTypes: [UTType],
        allowsMultipleSelection: Bool,
        onCompletion: @escaping @MainActor (Result<[URL], any Error>) -> Void
    ) -> some View {
        #if os(iOS)
            modifier(
                StudioFileImporterModifier(
                    isPresented: isPresented,
                    allowedContentTypes: allowedContentTypes,
                    allowsMultipleSelection: allowsMultipleSelection,
                    onCompletion: onCompletion
                )
            )
        #else
            fileImporter(
                isPresented: isPresented,
                allowedContentTypes: allowedContentTypes,
                allowsMultipleSelection: allowsMultipleSelection
            ) { result in
                onCompletion(result)
            }
        #endif
    }

    /// Presents a single-item file/media importer using the shared root coordinator on iOS, or native `.fileImporter`
    /// on macOS.
    @MainActor
    public func studioFileImporter(
        isPresented: Binding<Bool>,
        allowedContentTypes: [UTType],
        onCompletion: @escaping @MainActor (Result<URL, any Error>) -> Void
    ) -> some View {
        #if os(iOS)
            studioFileImporter(
                isPresented: isPresented,
                allowedContentTypes: allowedContentTypes,
                allowsMultipleSelection: false
            ) { result in
                switch result {
                case .success(let urls):
                    if let first = urls.first {
                        onCompletion(.success(first))
                    } else {
                        onCompletion(.failure(CocoaError(.userCancelled)))
                    }
                case .failure(let error):
                    onCompletion(.failure(error))
                }
            }
        #else
            fileImporter(
                isPresented: isPresented,
                allowedContentTypes: allowedContentTypes
            ) { result in
                onCompletion(result)
            }
        #endif
    }
}

private struct StudioFileImporterHostModifier: ViewModifier {
    let coordinator: FileImporterCoordinator

    func body(content: Content) -> some View {
        #if os(iOS)
            content
                .environment(\.fileImporterCoordinator, coordinator)
                .sheet(
                    isPresented: Binding(
                        get: { coordinator.isChoosingSource },
                        set: { coordinator.isChoosingSource = $0 }
                    )
                ) {
                    ImportSourceChooserSheet(coordinator: coordinator)
                        .presentationDetents([.medium, .large])
                        .presentationDragIndicator(.visible)
                }
                .fileImporter(
                    isPresented: Binding(
                        get: { coordinator.isPresented },
                        set: { coordinator.isPresented = $0 }
                    ),
                    allowedContentTypes: coordinator.activeRequest?.allowedContentTypes ?? [.item],
                    allowsMultipleSelection: coordinator.activeRequest?.allowsMultipleSelection ?? false,
                    onCompletion: { result in
                        coordinator.handleCompletion(result)
                    },
                    onCancellation: {
                        coordinator.handleCancellation()
                    }
                )
                .overlay {
                    if coordinator.isLoadingMedia {
                        ZStack {
                            Color.black.opacity(0.25)
                                .ignoresSafeArea()
                            VStack(spacing: 12) {
                                ProgressView()
                                    .controlSize(.large)
                                Text("Importing Media…")
                                    .font(.subheadline.weight(.semibold))
                            }
                            .padding(.horizontal, 24)
                            .padding(.vertical, 18)
                            .studioGlassSurface(cornerRadius: 16)
                        }
                    }
                }
        #else
            content
                .environment(\.fileImporterCoordinator, coordinator)
        #endif
    }
}

#if os(iOS)
    private struct ImportSourceChooserSheet: View {
        let coordinator: FileImporterCoordinator
        @State private var photosSelection: [PhotosPickerItem] = []

        var body: some View {
            NavigationStack {
                List {
                    Section {
                        if coordinator.activeCapabilities.supportsPhotoLibrary {
                            PhotosPicker(
                                selection: $photosSelection,
                                maxSelectionCount: coordinator.activeRequest?.allowsMultipleSelection == true
                                    ? nil : 1,
                                matching: coordinator.photosPickerFilter,
                                preferredItemEncoding: .current
                            ) {
                                sourceRow(
                                    title: coordinator.activeCapabilities.photoLibraryButtonTitle,
                                    subtitle: photoSubtitle,
                                    systemImage: "photo.on.rectangle.angled",
                                    tint: .blue
                                )
                            }
                            .accessibilityIdentifier("importer.source.photos")
                        }

                        Button {
                            StudioHaptics.selection()
                            coordinator.selectFilesSource()
                        } label: {
                            sourceRow(
                                title: "Browse Files",
                                subtitle: "iCloud Drive, On My iPhone, and external drives",
                                systemImage: "folder.fill",
                                tint: .indigo
                            )
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("importer.source.files")

                        if !coordinator.compatibleRecentOutputs.isEmpty {
                            NavigationLink {
                                RecentOutputsPickerList(
                                    urls: coordinator.compatibleRecentOutputs,
                                    allowsMultipleSelection: coordinator.activeRequest?.allowsMultipleSelection
                                        ?? false,
                                    onSelect: { urls in
                                        coordinator.handleCompletion(.success(urls))
                                    }
                                )
                            } label: {
                                sourceRow(
                                    title: "Recent Outputs (\(coordinator.compatibleRecentOutputs.count))",
                                    subtitle: "Reuse files created in this app",
                                    systemImage: "tray.full.fill",
                                    tint: .teal
                                )
                            }
                            .accessibilityIdentifier("importer.source.recentOutputs")
                        }

                        if coordinator.hasClipboardOption {
                            Button {
                                StudioHaptics.selection()
                                coordinator.pasteFromClipboard()
                            } label: {
                                sourceRow(
                                    title: "Paste from Clipboard",
                                    subtitle: "Import copied image or file",
                                    systemImage: "doc.on.clipboard.fill",
                                    tint: .purple
                                )
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("importer.source.clipboard")
                        }
                    }
                }
                .listStyle(.insetGrouped)
                .navigationTitle("Choose Source")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel", role: .cancel) {
                            coordinator.handleCancellation()
                        }
                    }
                }
                .onChange(of: photosSelection) { _, newItems in
                    guard !newItems.isEmpty else { return }
                    let picked = newItems
                    photosSelection = []
                    coordinator.handlePhotosSelection(picked)
                }
            }
        }

        private var photoSubtitle: String {
            if coordinator.activeCapabilities.acceptsImages && coordinator.activeCapabilities.acceptsVideos {
                return "Pick photos or videos from your library"
            }
            if coordinator.activeCapabilities.acceptsVideos {
                return "Pick videos from your Photos library"
            }
            return "Pick images from your Photos library"
        }

        private func sourceRow(
            title: String,
            subtitle: String,
            systemImage: String,
            tint: Color
        ) -> some View {
            HStack(spacing: 12) {
                Image(systemName: systemImage)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(tint.gradient, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
    }

    private struct RecentOutputsPickerList: View {
        let urls: [URL]
        let allowsMultipleSelection: Bool
        let onSelect: ([URL]) -> Void

        @State private var selectedPaths: Set<String> = []

        private var selectedURLs: [URL] {
            urls.filter { selectedPaths.contains($0.standardizedFileURL.path(percentEncoded: false)) }
        }

        var body: some View {
            List(urls, id: \.absoluteString) { url in
                let path = url.standardizedFileURL.path(percentEncoded: false)
                let isSelected = selectedPaths.contains(path)
                Button {
                    StudioHaptics.selection()
                    if allowsMultipleSelection {
                        if isSelected {
                            selectedPaths.remove(path)
                        } else {
                            selectedPaths.insert(path)
                        }
                    } else {
                        onSelect([url])
                    }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: symbol(for: url))
                            .font(.body.weight(.semibold))
                            .foregroundStyle(.blue)
                            .frame(width: 28, height: 28)
                            .accessibilityHidden(true)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(url.lastPathComponent)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                                .truncationMode(.middle)

                            if let sizeText = fileSizeString(for: url) {
                                Text(sizeText)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }

                        Spacer(minLength: 8)

                        if allowsMultipleSelection {
                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                        }
                    }
                }
                .buttonStyle(.plain)
            }
            .navigationTitle("Recent Outputs")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if allowsMultipleSelection {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Use (\(selectedURLs.count))") {
                            onSelect(selectedURLs)
                        }
                        .disabled(selectedURLs.isEmpty)
                    }
                }
            }
        }

        private func symbol(for url: URL) -> String {
            let ext = url.pathExtension.lowercased()
            if ext == "pdf" { return "doc.richtext.fill" }
            if let type = UTType(filenameExtension: ext) {
                if type.conforms(to: .movie) || type.conforms(to: .video) { return "film.fill" }
                if type.conforms(to: .image) { return "photo.fill" }
                if type.conforms(to: .audio) { return "waveform" }
                if type.conforms(to: .archive) { return "archivebox.fill" }
            }
            return "doc.fill"
        }

        private func fileSizeString(for url: URL) -> String? {
            guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 0 else {
                return nil
            }
            return ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
        }
    }

    private struct StudioFileImporterModifier: ViewModifier {
        @Environment(\.fileImporterCoordinator) private var coordinator
        @Binding var isPresented: Bool
        let allowedContentTypes: [UTType]
        let allowsMultipleSelection: Bool
        let onCompletion: @MainActor (Result<[URL], any Error>) -> Void
        @State private var presentedRequestID: UUID?

        func body(content: Content) -> some View {
            if let coordinator {
                content
                    .onChange(of: isPresented, initial: true) { _, presented in
                        if presented {
                            coordinator.present(
                                allowedContentTypes: allowedContentTypes,
                                allowsMultipleSelection: allowsMultipleSelection,
                                onCompletion: { result in
                                    presentedRequestID = nil
                                    isPresented = false
                                    onCompletion(result)
                                },
                                onDismiss: {
                                    presentedRequestID = nil
                                    isPresented = false
                                }
                            )
                            presentedRequestID = coordinator.activeRequest?.id
                        } else if let requestID = presentedRequestID,
                            coordinator.activeRequest?.id == requestID
                        {
                            presentedRequestID = nil
                            coordinator.cancelRequest(id: requestID)
                        }
                    }
                    .onDisappear {
                        if let requestID = presentedRequestID,
                            coordinator.activeRequest?.id != requestID
                        {
                            presentedRequestID = nil
                            isPresented = false
                        }
                    }
            } else {
                content
                    .fileImporter(
                        isPresented: $isPresented,
                        allowedContentTypes: allowedContentTypes,
                        allowsMultipleSelection: allowsMultipleSelection
                    ) { result in
                        onCompletion(result)
                    }
            }
        }
    }
#endif
