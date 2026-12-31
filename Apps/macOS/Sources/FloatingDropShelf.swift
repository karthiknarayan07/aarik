import AppCore
import AppKit
import AppServices
import AppUI
import AudioTool
import Convert
import FileLabTool
import MetadataTool
import Observation
import PDFTool
import SwiftUI
import UniformTypeIdentifiers

/// Floating always-on-top staging basket and instant action shelf for dragging files from any app.
@MainActor
final class FloatingDropShelfController: NSObject, NSWindowDelegate {
    private static let defaultSize = NSSize(width: 312, height: 400)
    private static let minSize = NSSize(width: 288, height: 340)
    private static let maxSize = NSSize(width: 440, height: 640)

    private var panel: OverlayPanel?
    private let shell: MacShell
    private let state = FloatingDropShelfState()

    init(shell: MacShell) {
        self.shell = shell
        super.init()
    }

    var isVisible: Bool { panel?.isVisible == true }

    func toggle() {
        if isVisible {
            hide()
        } else {
            show()
        }
    }

    func hide() {
        panel?.orderOut(nil)
        state.clear()
        shell.isDropShelfVisible = false
    }

    func show() {
        if panel == nil {
            let newPanel = OverlayPanel(
                contentRect: NSRect(origin: .zero, size: Self.defaultSize),
                styleMask: [.titled, .closable, .nonactivatingPanel, .utilityWindow, .resizable],
                backing: .buffered,
                defer: false
            )
            newPanel.title = "\(AppInfo.displayName) Shelf"
            newPanel.isFloatingPanel = true
            newPanel.level = .floating
            newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
            newPanel.isMovableByWindowBackground = true
            newPanel.hidesOnDeactivate = false
            newPanel.minSize = Self.minSize
            newPanel.maxSize = Self.maxSize
            newPanel.delegate = self
            newPanel.contentView = NSHostingView(rootView: FloatingDropShelfView(shell: shell, state: state))

            if let screen = NSScreen.main ?? NSScreen.screens.first {
                let frame = screen.visibleFrame
                let origin = NSPoint(
                    x: frame.maxX - Self.defaultSize.width - 20,
                    y: frame.midY - (Self.defaultSize.height / 2)
                )
                newPanel.setFrameOrigin(origin)
            }
            newPanel.setFrameAutosaveName("drop-shelf")
            panel = newPanel
        }
        panel?.orderFrontRegardless()
        shell.isDropShelfVisible = true
    }

    func windowWillClose(_ notification: Notification) {
        state.clear()
        shell.isDropShelfVisible = false
    }
}

private enum ShelfFileCategory: Equatable, Sendable {
    case video
    case image
    case pdf
    case audio
    case archive
    case folder
    case document

    var symbolName: String {
        switch self {
        case .video: "film.fill"
        case .image: "photo.fill"
        case .pdf: "doc.richtext.fill"
        case .audio: "waveform"
        case .archive: "archivebox.fill"
        case .folder: "folder.fill"
        case .document: "doc.fill"
        }
    }

    var tint: Color {
        switch self {
        case .video: .blue
        case .image: .cyan
        case .pdf: .orange
        case .audio: .teal
        case .archive: .indigo
        case .folder: .secondary
        case .document: .secondary
        }
    }
}

private struct StagedShelfItem: Identifiable, Equatable, Sendable {
    let url: URL
    let canonicalPath: String
    let displayName: String
    let byteSize: Int64
    let formattedSize: String
    let category: ShelfFileCategory

    var id: String { canonicalPath }
}

private struct BasketAnalysis: Sendable {
    let items: [StagedShelfItem]
    let cache: [String: StagedShelfItem]
    let partition: UniversalDropPartition
    let totalByteCount: Int64
    let formattedTotalSize: String
}

private struct ShelfActionChip: Identifiable {
    let id: String
    let title: String
    let systemImage: String
    let tint: Color
    let action: @MainActor () -> Void
}

@MainActor
@Observable
private final class FloatingDropShelfState {
    private static let knownAudioExtensions: Set<String> = [
        "m4a", "mp3", "wav", "aiff", "aif", "caf", "flac", "aac", "opus", "ogg",
    ]
    private static let knownArchiveExtensions: Set<String> = [
        "zip", "aar", "tar", "gz", "tgz", "7z", "rar",
    ]

    var stagedURLs: [URL] = []
    var items: [StagedShelfItem] = []
    var partition: UniversalDropPartition?
    var totalByteCount: Int64 = 0
    var formattedTotalSize = ""
    var isAnalyzing = false

    var isRunningRecipe = false
    var activeRecipeName: String?
    var recipeStatusText: String?
    var recipeErrorMessage: String?
    var lastRecipeOutputs: [URL] = []

    @ObservationIgnored private var itemCache: [String: StagedShelfItem] = [:]
    @ObservationIgnored private var analysisTask: Task<Void, Never>?
    @ObservationIgnored private var analysisRevision = 0
    @ObservationIgnored private var recipeTask: Task<Void, Never>?
    @ObservationIgnored private var activeRunID: UUID?

    var showsRecipeBanner: Bool {
        isRunningRecipe || !lastRecipeOutputs.isEmpty || recipeErrorMessage != nil || recipeStatusText != nil
    }

    func append(urls: [URL]) {
        var existingPaths = Set(stagedURLs.map(Self.canonicalPath(for:)))
        var didAdd = false
        for url in urls where url.isFileURL {
            let key = Self.canonicalPath(for: url)
            if existingPaths.insert(key).inserted {
                stagedURLs.append(url)
                items.append(
                    itemCache[key]
                        ?? StagedShelfItem(
                            url: url,
                            canonicalPath: key,
                            displayName: url.lastPathComponent,
                            byteSize: 0,
                            formattedSize: "",
                            category: .document
                        )
                )
                didAdd = true
            }
        }
        guard didAdd else { return }
        if !isRunningRecipe {
            recipeErrorMessage = nil
        }
        scheduleAnalysis()
    }

    func remove(id: String) {
        guard !isRunningRecipe else { return }
        stagedURLs.removeAll { Self.canonicalPath(for: $0) == id }
        items.removeAll { $0.id == id }
        itemCache.removeValue(forKey: id)
        if stagedURLs.isEmpty {
            analysisTask?.cancel()
            analysisTask = nil
            analysisRevision += 1
            partition = nil
            totalByteCount = 0
            formattedTotalSize = ""
            isAnalyzing = false
            return
        }
        scheduleAnalysis()
    }

    func clear() {
        analysisTask?.cancel()
        analysisTask = nil
        analysisRevision += 1
        activeRunID = nil
        recipeTask?.cancel()
        recipeTask = nil
        stagedURLs = []
        items = []
        itemCache = [:]
        partition = nil
        totalByteCount = 0
        formattedTotalSize = ""
        isAnalyzing = false
        isRunningRecipe = false
        activeRecipeName = nil
        recipeStatusText = nil
        recipeErrorMessage = nil
        lastRecipeOutputs = []
    }

    func runRecipe(
        _ recipe: WorkflowRecipe,
        relaunchGate: RelaunchGate,
        recentOutputs: RecentOutputsStore
    ) {
        guard !isRunningRecipe, !stagedURLs.isEmpty else { return }
        let inputs = stagedURLs
        let recipeName = recipe.name
        let runID = UUID()

        activeRunID = runID
        isRunningRecipe = true
        activeRecipeName = recipeName
        recipeStatusText = "Starting “\(recipeName)”…"
        recipeErrorMessage = nil
        lastRecipeOutputs = []

        let gateToken = relaunchGate.beginIndependentWork()

        recipeTask = Task { [weak self] in
            defer {
                relaunchGate.endIndependentWork(gateToken)
                if let self, self.activeRunID == runID {
                    self.isRunningRecipe = false
                    self.recipeTask = nil
                }
            }
            do {
                let outputDirectory = await Task.detached(priority: .userInitiated) {
                    Self.resolveOutputDirectory(for: inputs)
                }.value

                let scopedOutput = outputDirectory.startAccessingSecurityScopedResource()
                let scopedInputs = inputs.map { ($0, $0.startAccessingSecurityScopedResource()) }
                defer {
                    if scopedOutput { outputDirectory.stopAccessingSecurityScopedResource() }
                    for (url, started) in scopedInputs where started {
                        url.stopAccessingSecurityScopedResource()
                    }
                }

                let result = try await RecipeExecutor.run(
                    recipe: recipe,
                    inputs: inputs,
                    outputDirectory: outputDirectory
                ) { [weak self] status in
                    Task { @MainActor in
                        guard let self, self.activeRunID == runID else { return }
                        self.recipeStatusText = status
                    }
                }

                guard let self, self.activeRunID == runID else { return }
                self.lastRecipeOutputs = result.outputURLs
                if result.log.isEmpty {
                    let count = result.outputURLs.count
                    self.recipeStatusText = count == 1 ? "Created 1 output file" : "Created \(count) output files"
                } else {
                    self.recipeStatusText = result.log.joined(separator: " · ")
                }

                if !result.outputURLs.isEmpty {
                    recentOutputs.record(
                        toolID: "recipes",
                        actionTitle: recipeName,
                        outputs: result.outputURLs,
                        inputCount: inputs.count
                    )
                }
            } catch is CancellationError {
                guard let self, self.activeRunID == runID else { return }
                self.recipeStatusText = "Cancelled “\(recipeName)”."
            } catch {
                guard let self, self.activeRunID == runID else { return }
                self.recipeErrorMessage = error.localizedDescription
                self.recipeStatusText = nil
            }
        }
    }

    func cancelRecipe() {
        recipeTask?.cancel()
    }

    func dismissRecipeBanner() {
        guard !isRunningRecipe else { return }
        activeRecipeName = nil
        recipeStatusText = nil
        recipeErrorMessage = nil
        lastRecipeOutputs = []
    }

    private func scheduleAnalysis() {
        analysisTask?.cancel()
        analysisRevision += 1
        let revision = analysisRevision
        let snapshotURLs = stagedURLs
        let existingCache = itemCache
        isAnalyzing = true

        analysisTask = Task { [weak self] in
            let analysis = await Task.detached(priority: .userInitiated) {
                Self.analyzeBasket(urls: snapshotURLs, cached: existingCache)
            }.value
            guard !Task.isCancelled, let self, self.analysisRevision == revision else { return }
            self.items = analysis.items
            self.itemCache = analysis.cache
            self.partition = analysis.partition
            self.totalByteCount = analysis.totalByteCount
            self.formattedTotalSize = analysis.formattedTotalSize
            self.isAnalyzing = false
        }
    }

    nonisolated private static func canonicalPath(for url: URL) -> String {
        url.standardizedFileURL.path(percentEncoded: false)
    }

    nonisolated private static func analyzeBasket(
        urls: [URL],
        cached: [String: StagedShelfItem]
    ) -> BasketAnalysis {
        let scoped = urls.map { ($0, $0.startAccessingSecurityScopedResource()) }
        defer {
            for (url, started) in scoped where started {
                url.stopAccessingSecurityScopedResource()
            }
        }

        var nextCache = cached
        var resolvedItems: [StagedShelfItem] = []
        resolvedItems.reserveCapacity(urls.count)
        var totalBytes: Int64 = 0

        for url in urls {
            let key = canonicalPath(for: url)
            let item: StagedShelfItem
            if let cachedItem = nextCache[key] {
                item = cachedItem
            } else {
                item = inspectItem(url, canonicalPath: key)
                nextCache[key] = item
            }
            resolvedItems.append(item)
            totalBytes += item.byteSize
        }

        let partition = UniversalDropClassifier.partition(urls)
        let formattedTotal = ByteFormat.string(totalBytes)
        return BasketAnalysis(
            items: resolvedItems,
            cache: nextCache,
            partition: partition,
            totalByteCount: totalBytes,
            formattedTotalSize: formattedTotal
        )
    }

    nonisolated private static func inspectItem(_ url: URL, canonicalPath: String) -> StagedShelfItem {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isDirectoryKey, .contentTypeKey])
        let isDirectory = values?.isDirectory == true
        let byteSize = measureByteSize(for: url, isDirectory: isDirectory, knownFileSize: values?.fileSize)
        let category = detectCategory(for: url, contentType: values?.contentType, isDirectory: isDirectory)
        let formatted = byteSize > 0 ? ByteFormat.string(byteSize) : ""
        return StagedShelfItem(
            url: url,
            canonicalPath: canonicalPath,
            displayName: url.lastPathComponent,
            byteSize: byteSize,
            formattedSize: formatted,
            category: category
        )
    }

    nonisolated private static func measureByteSize(
        for url: URL,
        isDirectory: Bool,
        knownFileSize: Int?
    ) -> Int64 {
        if !isDirectory {
            return Int64(knownFileSize ?? 0)
        }
        guard
            let enumerator = FileManager.default.enumerator(
                at: url,
                includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey],
                options: [.skipsHiddenFiles]
            )
        else { return 0 }

        var total: Int64 = 0
        var visited = 0
        let maxEntries = 2_000
        while let child = enumerator.nextObject() as? URL {
            visited += 1
            if visited > maxEntries { break }
            let values = try? child.resourceValues(
                forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
            )
            if values?.isSymbolicLink == true { continue }
            if values?.isRegularFile == true {
                total += Int64(values?.fileSize ?? 0)
            }
        }
        return total
    }

    nonisolated private static func detectCategory(
        for url: URL,
        contentType: UTType?,
        isDirectory: Bool
    ) -> ShelfFileCategory {
        if isDirectory { return .folder }
        let ext = url.pathExtension.lowercased()
        if contentType?.conforms(to: .pdf) == true || ext == "pdf" { return .pdf }
        if contentType?.conforms(to: .movie) == true { return .video }
        if contentType?.conforms(to: .image) == true { return .image }
        if contentType?.conforms(to: .audio) == true || knownAudioExtensions.contains(ext) { return .audio }
        if contentType?.conforms(to: .archive) == true || knownArchiveExtensions.contains(ext) { return .archive }
        return .document
    }

    nonisolated private static func resolveOutputDirectory(for inputs: [URL]) -> URL {
        if let first = inputs.first {
            let accessed = first.startAccessingSecurityScopedResource()
            defer { if accessed { first.stopAccessingSecurityScopedResource() } }
            let parent = first.deletingLastPathComponent()
            if FileManager.default.isWritableFile(atPath: parent.path) {
                return parent
            }
        }
        return FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? URL.temporaryDirectory
    }
}

private struct FloatingDropShelfView: View {
    let shell: MacShell
    @Bindable var state: FloatingDropShelfState
    @State private var isTargeted = false
    @State private var isRecipeMenuHovered = false
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var density: StudioDensity { shell.density }

    private var fileCountText: String {
        let count = state.stagedURLs.count
        return count == 1 ? "1 File" : "\(count) Files"
    }

    private var subtitleText: String {
        if let partition = state.partition, partition.hasAnySupported {
            return partition.summaryText
        }
        return state.isAnalyzing ? "Inspecting staged files…" : "Ready for Clean ZIP or SHA-256"
    }

    private var contextualActions: [ShelfActionChip] {
        guard !state.stagedURLs.isEmpty else { return [] }
        let partition = state.partition ?? UniversalDropPartition()
        let allURLs = state.stagedURLs
        let scrubbable = partition.convertibleMedia + partition.pdfs + partition.audio
        var chips: [ShelfActionChip] = []
        var addedStripMetadata = false

        if !partition.convertibleMedia.isEmpty {
            let urls = partition.convertibleMedia
            chips.append(
                ShelfActionChip(
                    id: "shrink",
                    title: "Shrink",
                    systemImage: "arrow.down.circle.fill",
                    tint: .blue
                ) {
                    state.clear()
                    shell.toolUsage.recordLaunch(toolID: shell.convert.tool.id)
                    shell.runFromMenuBar(urls)
                }
            )
            chips.append(stripMetadataChip(urls: scrubbable))
            addedStripMetadata = true
        }

        if !partition.images.isEmpty {
            let urls = partition.images
            chips.append(
                ShelfActionChip(
                    id: "images-to-pdf",
                    title: "Images → PDF",
                    systemImage: "photo.on.rectangle.angled",
                    tint: .blue
                ) {
                    state.clear()
                    shell.toolUsage.recordLaunch(toolID: DocumentTool().id, page: PDFAction.imagesToPDF.id)
                    shell.openPDF(PDFServiceRequest(action: .imagesToPDF, urls: urls))
                }
            )
        }

        if !partition.pdfs.isEmpty {
            let urls = partition.pdfs
            chips.append(
                ShelfActionChip(
                    id: "pdf-organize",
                    title: "Organize",
                    systemImage: "rectangle.grid.2x2",
                    tint: .red
                ) {
                    state.clear()
                    shell.toolUsage.recordLaunch(toolID: DocumentTool().id, page: PDFAction.organize.id)
                    shell.openPDF(PDFServiceRequest(action: .organize, urls: urls))
                }
            )
            chips.append(
                ShelfActionChip(
                    id: "pdf-compress",
                    title: "Compress",
                    systemImage: "arrow.down.doc.fill",
                    tint: .orange
                ) {
                    state.clear()
                    shell.toolUsage.recordLaunch(toolID: DocumentTool().id, page: PDFAction.compress.id)
                    shell.openPDF(PDFServiceRequest(action: .compress, urls: urls))
                }
            )
            if urls.count >= 2 {
                chips.append(
                    ShelfActionChip(
                        id: "pdf-merge",
                        title: "Merge All",
                        systemImage: "doc.on.doc.fill",
                        tint: .orange
                    ) {
                        state.clear()
                        shell.toolUsage.recordLaunch(toolID: DocumentTool().id, page: PDFAction.merge.id)
                        shell.openPDF(PDFServiceRequest(action: .merge, urls: urls))
                    }
                )
            }
            chips.append(
                ShelfActionChip(
                    id: "pdf-ocr",
                    title: "OCR",
                    systemImage: "doc.text.viewfinder",
                    tint: .indigo
                ) {
                    state.clear()
                    shell.toolUsage.recordLaunch(toolID: DocumentTool().id, page: PDFAction.ocr.id)
                    shell.openPDF(PDFServiceRequest(action: .ocr, urls: urls))
                }
            )
        }

        if !partition.audioCapable.isEmpty {
            let urls = partition.audioCapable
            chips.append(
                ShelfActionChip(
                    id: "audio-transcribe",
                    title: "Transcribe",
                    systemImage: "waveform",
                    tint: .teal
                ) {
                    routeAudio(urls, action: .transcribe)
                }
            )
            chips.append(
                ShelfActionChip(
                    id: "audio-convert",
                    title: "Convert",
                    systemImage: "arrow.triangle.2.circlepath",
                    tint: .blue
                ) {
                    routeAudio(urls, action: .convert)
                }
            )
        }

        if !addedStripMetadata, !scrubbable.isEmpty {
            chips.append(stripMetadataChip(urls: scrubbable))
        }

        chips.append(
            ShelfActionChip(
                id: "clean-zip",
                title: "Clean ZIP",
                systemImage: "archivebox.fill",
                tint: .indigo
            ) {
                state.clear()
                shell.toolUsage.recordLaunch(toolID: FileLabTool().id, page: FileLabAction.archive.id)
                shell.routeToFileLab(urls: allURLs, action: .archive)
            }
        )
        chips.append(
            ShelfActionChip(
                id: "sha-256",
                title: "SHA-256",
                systemImage: "checkmark.seal.fill",
                tint: .green
            ) {
                state.clear()
                shell.toolUsage.recordLaunch(toolID: FileLabTool().id, page: FileLabAction.checksum.id)
                shell.routeToFileLab(urls: allURLs, action: .checksum)
            }
        )

        return chips
    }

    var body: some View {
        let basketShape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        ZStack {
            VStack(alignment: .leading, spacing: density == .compact ? 8 : 10) {
                if state.stagedURLs.isEmpty {
                    emptyDropState
                } else {
                    stagedBasketContent
                }
            }
            .padding(density == .compact ? 10 : 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .studioGlassSurface(
                cornerRadius: 18,
                tint: isTargeted ? .accentColor : nil,
                interactive: false
            )
            .overlay {
                if isTargeted {
                    basketShape.strokeBorder(
                        Color.accentColor,
                        style: StrokeStyle(lineWidth: 2, dash: [7, 4])
                    )
                }
            }
            .shadow(
                color: isTargeted && !reduceTransparency ? Color.accentColor.opacity(0.28) : .clear,
                radius: 12,
                y: 3
            )
            .scaleEffect(isTargeted && !reduceMotion ? 1.008 : 1.0)
            .animation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.8), value: isTargeted)

            if isTargeted {
                dropHighlightOverlay
            }
        }
        .padding(6)
        .frame(minWidth: 288, maxWidth: .infinity, minHeight: 340, maxHeight: .infinity, alignment: .topLeading)
        .background {
            if reduceTransparency {
                Color(nsColor: .windowBackgroundColor)
            } else {
                Rectangle().fill(.ultraThinMaterial)
            }
        }
        .environment(\.studioDensity, shell.density)
        .preferredColorScheme(shell.appearance.preferredColorScheme)
        .dropDestination(for: URL.self) { urls, _ in
            guard !urls.isEmpty else { return false }
            state.append(urls: urls)
            return true
        } isTargeted: { targeted in
            if reduceMotion {
                isTargeted = targeted
            } else {
                withAnimation(.snappy(duration: 0.18)) {
                    isTargeted = targeted
                }
            }
        }
    }

    private var emptyDropState: some View {
        VStack(spacing: density == .compact ? 10 : 12) {
            Spacer(minLength: 0)
            VStack(spacing: density == .compact ? 8 : 10) {
                Image(systemName: isTargeted ? "plus.circle.fill" : "tray.and.arrow.down.fill")
                    .font(.system(size: 32, weight: .medium))
                    .foregroundStyle(isTargeted ? Color.accentColor : Color.secondary)
                Text(isTargeted ? "Release to Stage" : "Drop Files Here")
                    .font(.headline)
                Text("Accumulate videos, photos, PDFs, audio, or any files for 1-click actions or recipes.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button(action: chooseFiles) {
                    Label("Add Files…", systemImage: "plus.circle.fill")
                        .font(.callout.weight(.medium))
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .padding(.top, 2)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, density == .compact ? 18 : 22)
            .frame(maxWidth: .infinity)
            .studioGlassSurface(
                cornerRadius: 14,
                tint: isTargeted ? .accentColor : nil,
                interactive: false
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(
                        isTargeted ? Color.accentColor.opacity(0.75) : Color.primary.opacity(0.10),
                        style: StrokeStyle(lineWidth: isTargeted ? 1.5 : 1, dash: [5, 4])
                    )
            )
            if state.showsRecipeBanner {
                recipeStatusBanner
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var stagedBasketContent: some View {
        VStack(alignment: .leading, spacing: density == .compact ? 8 : 10) {
            basketHeader
            stagedFileList
            recipeMenu
            if state.showsRecipeBanner {
                recipeStatusBanner
            }
            contextualActionGrid
        }
    }

    private var basketHeader: some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(fileCountText)
                        .font(.headline)
                    if !state.formattedTotalSize.isEmpty {
                        Text(state.formattedTotalSize)
                            .font(.caption.monospaced().weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(
                                Color.primary.opacity(reduceTransparency ? 0.10 : 0.06),
                                in: Capsule()
                            )
                            .overlay {
                                Capsule().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.75)
                            }
                    }
                }
                .lineLimit(1)

                Text(subtitleText)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            Button(action: chooseFiles) {
                Label("Add Files…", systemImage: "plus")
                    .font(.caption.weight(.medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("Add more files to the shelf")

            Button("Clear") {
                state.clear()
            }
            .buttonStyle(.plain)
            .font(.caption.weight(.medium))
            .foregroundStyle(.secondary)
            .disabled(state.isRunningRecipe)
            .help("Clear all staged files")
            .accessibilityLabel("Clear staged files")
        }
    }

    private var stagedFileList: some View {
        ScrollView {
            LazyVStack(spacing: density == .compact ? 4 : 5) {
                ForEach(state.items) { item in
                    HStack(spacing: 7) {
                        Image(systemName: item.category.symbolName)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(item.category.tint)
                            .frame(width: 15)
                        Text(item.displayName)
                            .font(.caption.weight(.medium))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 4)
                        if !item.formattedSize.isEmpty {
                            Text(item.formattedSize)
                                .font(.caption2.monospaced().weight(.medium))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(
                                    Color.primary.opacity(reduceTransparency ? 0.08 : 0.05),
                                    in: Capsule()
                                )
                        }
                        Button {
                            state.remove(id: item.id)
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(.secondary)
                                .frame(width: 16, height: 16)
                                .background(.quaternary.opacity(0.65), in: .circle)
                        }
                        .buttonStyle(.plain)
                        .disabled(state.isRunningRecipe)
                        .help("Remove \(item.displayName)")
                        .accessibilityLabel("Remove \(item.displayName)")
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, density == .compact ? 4 : 6)
                    .studioGlassSurface(cornerRadius: 9, tint: item.category.tint, interactive: false)
                }
            }
            .padding(density == .compact ? 5 : 6)
        }
        .frame(minHeight: 54, maxHeight: 118)
        .studioGlassSurface(cornerRadius: 12, interactive: false)
    }

    private var recipeMenu: some View {
        let recipes = RecipeStore().allRecipes()
        let custom = recipes.filter { !$0.isBuiltIn }
        let builtIn = recipes.filter(\.isBuiltIn)

        return Menu {
            if !custom.isEmpty {
                Section("Custom Recipes") {
                    ForEach(custom) { recipe in
                        recipeMenuButton(recipe)
                    }
                }
                Section("Built-In Recipes") {
                    ForEach(builtIn) { recipe in
                        recipeMenuButton(recipe)
                    }
                }
            } else {
                ForEach(recipes) { recipe in
                    recipeMenuButton(recipe)
                }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "flowchart.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.purple)
                Text("Run Recipe ▾")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.primary)
                Spacer(minLength: 0)
                Text("\(recipes.count)")
                    .font(.caption2.monospaced().weight(.semibold))
                    .foregroundStyle(.purple)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        Color.purple.opacity(reduceTransparency ? 0.20 : 0.14),
                        in: Capsule()
                    )
                    .overlay {
                        Capsule().strokeBorder(Color.purple.opacity(0.28), lineWidth: 0.75)
                    }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, density == .compact ? 6 : 8)
            .frame(maxWidth: .infinity)
            .contentShape(Capsule())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .studioGlassSurface(cornerRadius: 16, tint: .purple, interactive: true)
        .overlay {
            if isRecipeMenuHovered {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.purple.opacity(0.45), lineWidth: 1)
            }
        }
        .onHover { hovering in
            if reduceMotion {
                isRecipeMenuHovered = hovering
            } else {
                withAnimation(.easeOut(duration: 0.14)) {
                    isRecipeMenuHovered = hovering
                }
            }
        }
        .disabled(state.isRunningRecipe || state.stagedURLs.isEmpty)
        .help("Run a workflow recipe directly in the shelf")
    }

    private func recipeMenuButton(_ recipe: WorkflowRecipe) -> some View {
        Button {
            state.runRecipe(
                recipe,
                relaunchGate: shell.services.relaunchGate,
                recentOutputs: shell.recentOutputs
            )
        } label: {
            Label(recipe.name, systemImage: recipe.steps.first?.systemImage ?? "flowchart")
        }
    }

    private var recipeBannerTint: Color? {
        if !state.lastRecipeOutputs.isEmpty { return .green }
        if state.recipeErrorMessage != nil { return .orange }
        if state.isRunningRecipe { return .accentColor }
        return nil
    }

    private var recipeStatusBanner: some View {
        VStack(alignment: .leading, spacing: 6) {
            if state.isRunningRecipe {
                HStack(spacing: 7) {
                    ProgressView()
                        .controlSize(.small)
                    Text(state.recipeStatusText ?? "Running recipe…")
                        .font(.caption)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button("Cancel") {
                        state.cancelRecipe()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
            } else if !state.lastRecipeOutputs.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    VStack(alignment: .leading, spacing: 1) {
                        if let name = state.activeRecipeName {
                            Text(name)
                                .font(.caption.weight(.semibold))
                                .lineLimit(1)
                        }
                        if let status = state.recipeStatusText {
                            Text(status)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                    }
                    Spacer(minLength: 4)
                    Button {
                        state.dismissRecipeBanner()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Dismiss recipe status")
                }

                Button {
                    NSWorkspace.shared.activateFileViewerSelecting(state.lastRecipeOutputs)
                } label: {
                    Label("Reveal in Finder", systemImage: "folder.fill")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            } else if let error = state.recipeErrorMessage {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text(error)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button {
                        state.dismissRecipeBanner()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Dismiss error")
                }
            } else if let status = state.recipeStatusText {
                HStack(spacing: 6) {
                    Image(systemName: "info.circle.fill")
                        .foregroundStyle(.secondary)
                    Text(status)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button {
                        state.dismissRecipeBanner()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Dismiss status")
                }
            }
        }
        .padding(density == .compact ? 8 : 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .studioGlassSurface(cornerRadius: 12, tint: recipeBannerTint, interactive: false)
    }

    private var contextualActionGrid: some View {
        let chips = contextualActions
        let spacing: CGFloat = density == .compact ? 6 : 7
        let columns = [GridItem(.flexible(), spacing: spacing), GridItem(.flexible(), spacing: spacing)]

        return ScrollView {
            LazyVGrid(columns: columns, spacing: spacing) {
                ForEach(chips) { chip in
                    ShelfActionPillButton(
                        chip: chip,
                        density: density,
                        reduceMotion: reduceMotion
                    )
                    .disabled(state.isRunningRecipe)
                }
            }
            .padding(.vertical, 1)
        }
    }

    private var dropHighlightOverlay: some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        return ZStack {
            if !reduceTransparency {
                RadialGradient(
                    colors: [Color.accentColor.opacity(0.18), Color.accentColor.opacity(0.05)],
                    center: .center,
                    startRadius: 10,
                    endRadius: 220
                )
                .clipShape(shape)
            } else {
                shape.fill(Color.accentColor.opacity(0.12))
            }
            if !state.stagedURLs.isEmpty {
                Label("Drop to Add to Shelf", systemImage: "plus.circle.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color.accentColor, in: Capsule())
                    .shadow(
                        color: reduceTransparency ? .clear : Color.accentColor.opacity(0.32),
                        radius: 8,
                        y: 2
                    )
            }
        }
        .allowsHitTesting(false)
    }

    private func stripMetadataChip(urls: [URL]) -> ShelfActionChip {
        ShelfActionChip(
            id: "strip-metadata",
            title: "Strip Metadata",
            systemImage: "shield.checkered",
            tint: .green
        ) {
            state.clear()
            shell.toolUsage.recordLaunch(toolID: MetadataTool().id, page: MetadataAction.scrub.id)
            shell.routeToMetadata(urls: urls, action: .scrub)
        }
    }

    private func routeAudio(_ urls: [URL], action: AudioAction) {
        state.clear()
        shell.toolUsage.recordLaunch(toolID: AudioTool().id, page: action.id)
        shell.audio.receive(urls: urls, action: action)
        shell.requestedToolRoute = MacToolRoute(toolID: AudioTool().id, page: action.id)
        shell.showMainWindow()
    }

    private func chooseFiles() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.item]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        NSApp.activate()
        panel.begin { response in
            guard response == .OK, !panel.urls.isEmpty else { return }
            let urls = panel.urls
            Task { @MainActor in state.append(urls: urls) }
        }
    }
}

private struct ShelfPillPressButtonStyle: ButtonStyle {
    let reduceMotion: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1.0)
            .opacity(configuration.isPressed ? 0.88 : 1.0)
            .animation(reduceMotion ? nil : .snappy(duration: 0.14), value: configuration.isPressed)
    }
}

private struct ShelfActionPillButton: View {
    let chip: ShelfActionChip
    let density: StudioDensity
    let reduceMotion: Bool

    @State private var isHovered = false

    private var cornerRadius: CGFloat { 15 }

    var body: some View {
        Button(action: chip.action) {
            HStack(spacing: 6) {
                Image(systemName: chip.systemImage)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(chip.tint)
                    .frame(width: 14)
                Text(chip.title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, density == .compact ? 7 : 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .studioGlassSurface(
                cornerRadius: cornerRadius,
                tint: isHovered ? chip.tint : nil,
                interactive: true
            )
            .overlay {
                if isHovered {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(chip.tint.opacity(0.45), lineWidth: 1)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        }
        .buttonStyle(ShelfPillPressButtonStyle(reduceMotion: reduceMotion))
        .onHover { hovering in
            if reduceMotion {
                isHovered = hovering
            } else {
                withAnimation(.easeOut(duration: 0.14)) {
                    isHovered = hovering
                }
            }
        }
    }
}
