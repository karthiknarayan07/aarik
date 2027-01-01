import AppCore
import SwiftUI
import UniformTypeIdentifiers

/// The PDF actions organized as a visual Bento gallery, with direct drag-and-drop routing on macOS.
public struct PDFOverviewView: View {
    private let open: (PDFAction) -> Void
    private let onDropFiles: (([URL]) -> Void)?

    @Environment(\.studioDensity) private var density
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @State private var isDropTargeted = false
    @State private var searchText = ""
    @State private var selectedCategory: Category = .all
    @FocusState private var isSearchFocused: Bool

    #if os(macOS)
        @State private var isShowingImporter = false
    #endif

    /// `open` is how the Mac window selects an action; on iPhone each tile pushes its own screen.
    public init(open: @escaping (PDFAction) -> Void = { _ in }, onDropFiles: (([URL]) -> Void)? = nil) {
        self.open = open
        self.onDropFiles = onDropFiles
    }

    private enum Category: String, CaseIterable, Identifiable, Sendable {
        case all = "All"
        case inspectOrganize = "Inspect & Organize"
        case combineSplit = "Combine & Split"
        case convert = "Convert"
        case protectMark = "Protect & Mark"

        var id: String { rawValue }

        var actions: [PDFAction] {
            switch self {
            case .all:
                Self.groupedSections.flatMap(\.actions)
            case .inspectOrganize:
                [.compare, .organize, .outlineEditor, .compress, .ocr, .batchOCR, .extractTables, .extract]
            case .combineSplit:
                [.merge, .split, .rotate, .pageLayout]
            case .convert:
                [.imagesToPDF, .pdfToImages, .docToPDF]
            case .protectMark:
                [.lock, .unlock, .fillForm, .sign, .watermark, .pageNumbers, .redact]
            }
        }

        static let groupedSections: [Category] = [
            .inspectOrganize,
            .combineSplit,
            .convert,
            .protectMark,
        ]
    }

    #if os(macOS)
        private static var importTypes: [UTType] {
            var types: [UTType] = [.pdf, .image, .plainText, .rtf, .html]
            if let markdown = UTType(filenameExtension: "md") {
                types.append(markdown)
            }
            return types
        }
    #endif

    private static let actionsByID: [String: PDFAction] = Dictionary(
        uniqueKeysWithValues: PDFAction.allCases.map { ($0.id, $0) }
    )

    private static let searchIndex: StudioCatalogSearchIndex = StudioCatalogSearchIndex(
        entries: Category.groupedSections.flatMap { category in
            category.actions.map { action in
                StudioCatalogEntry(
                    id: action.id,
                    title: action.title,
                    subtitle: action.summary,
                    keywords: Self.keywords(for: action),
                    category: category.rawValue
                )
            }
        }
    )

    private static func keywords(for action: PDFAction) -> [String] {
        switch action {
        case .compare:
            ["diff", "changes", "redline", "side by side", "versions", "revisions", "contract"]
        case .organize:
            ["reorder", "rearrange", "delete", "pages", "thumbnails", "sort", "remove"]
        case .outlineEditor:
            [
                "bookmark", "bookmarks", "toc", "table of contents",
                "chapter", "chapters", "split", "headings", "markdown", "navigation",
            ]
        case .compress:
            ["shrink", "smaller", "reduce", "size", "email", "optimize", "kb", "mb", "lightweight"]
        case .ocr:
            ["scan", "scanned", "searchable", "recognize", "vision", "copy text", "transcript"]
        case .batchOCR:
            ["scan", "text", "vision", "receipt", "invoice", "searchable", "bulk", "entities", "extract"]
        case .extractTables:
            [
                "csv", "tsv", "excel", "numbers", "invoice", "receipt",
                "spreadsheet", "json", "markdown", "rows", "columns",
            ]
        case .extract:
            ["pull", "subset", "range", "export pages", "keep", "select"]
        case .merge:
            ["combine", "join", "concat", "append", "stitch", "binder", "unite"]
        case .split:
            ["divide", "break", "separate", "ranges", "burst", "chunk", "slice"]
        case .rotate:
            ["turn", "flip", "orientation", "landscape", "portrait", "sideways", "upside down", "90"]
        case .pageLayout:
            [
                "nup", "n-up", "2-up", "4-up", "6-up", "handout", "booklet",
                "crop", "margins", "trim", "header", "footer", "print", "slides",
            ]
        case .imagesToPDF:
            ["jpg", "jpeg", "png", "heic", "photos", "pictures", "a4", "letter", "combine", "album"]
        case .pdfToImages:
            ["png", "jpg", "jpeg", "render", "rasterize", "export", "screenshots", "slides"]
        case .docToPDF:
            ["markdown", "md", "html", "rtf", "txt", "plain text", "webpage", "convert", "print"]
        case .lock:
            ["password", "encrypt", "protect", "secure", "aes", "restrict"]
        case .unlock:
            ["decrypt", "unprotect", "remove password", "open"]
        case .fillForm:
            ["acroform", "fields", "checkbox", "flatten", "application", "tax", "w9", "interactive"]
        case .sign:
            ["signature", "initial", "initials", "date", "stamp", "approve", "contract", "autograph"]
        case .watermark:
            ["stamp", "draft", "confidential", "diagonal", "overlay", "brand", "copyright"]
        case .pageNumbers:
            ["bates", "folio", "header", "footer", "numbering", "legal", "exhibit"]
        case .redact:
            ["blackout", "black out", "censor", "hide", "sanitize", "ssn", "pii", "erase", "privacy"]
        }
    }

    private var gridColumns: [GridItem] {
        [GridItem(.adaptive(minimum: 220), spacing: density.gridSpacing)]
    }

    private var trimmedQuery: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var visibleSections: [(title: String, actions: [PDFAction])] {
        let query = trimmedQuery
        if query.isEmpty {
            if selectedCategory == .all {
                return Category.groupedSections.map { ($0.rawValue, $0.actions) }
            }
            return [(selectedCategory.rawValue, selectedCategory.actions)]
        }

        let categoryFilter = selectedCategory == .all ? nil : selectedCategory.rawValue
        let rankedActions = Self.searchIndex
            .search(query, category: categoryFilter)
            .compactMap { Self.actionsByID[$0] }
        guard !rankedActions.isEmpty else { return [] }
        let sectionTitle = selectedCategory == .all ? "Best Matches" : selectedCategory.rawValue
        return [(sectionTitle, rankedActions)]
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: density.sectionSpacing) {
                #if os(iOS)
                    quickCaptureSection
                #else
                    if onDropFiles != nil {
                        StudioHeroDropCanvas(
                            title: "Drop PDFs or Images to Start",
                            subtitle: "One PDF compresses, multiple PDFs merge, and images combine into a PDF.",
                            systemImage: "arrow.down.doc.fill",
                            tint: .orange,
                            badges: ["PDF", "PNG", "HEIC", "MD"],
                            primaryButtonTitle: "Choose Files…",
                            isTargeted: isDropTargeted,
                            onPrimaryAction: { isShowingImporter = true }
                        )
                    }
                #endif

                filterBar

                if visibleSections.isEmpty {
                    emptyFilterView
                } else {
                    ForEach(visibleSections, id: \.title) { section in
                        VStack(alignment: .leading, spacing: density.gridSpacing) {
                            sectionHeader(title: section.title, count: section.actions.count)
                            LazyVGrid(columns: gridColumns, spacing: density.gridSpacing) {
                                ForEach(section.actions) { action in
                                    actionTile(action)
                                }
                            }
                        }
                    }
                }

                safetyFooter
            }
            .padding(density.cardPadding)
            .frame(maxWidth: 1120, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        #if os(iOS)
            .navigationTitle("PDF")
        #endif
        .dropDestination(for: URL.self) { urls, _ in
            guard let onDropFiles, !urls.isEmpty else { return false }
            onDropFiles(urls)
            return true
        } isTargeted: { targeted in
            isDropTargeted = targeted
        }
        #if os(macOS)
            .studioFileImporter(
                isPresented: $isShowingImporter,
                allowedContentTypes: Self.importTypes,
                allowsMultipleSelection: true
            ) { result in
                guard case .success(let urls) = result, !urls.isEmpty else { return }
                onDropFiles?(urls)
            }
        #endif
    }

    #if os(iOS)
        private var quickCaptureSection: some View {
            VStack(alignment: .leading, spacing: density.gridSpacing) {
                sectionHeader(title: "Quick Capture", count: 1)
                NavigationLink(value: ToolRoute(toolID: DocumentTool().id, page: "scan")) {
                    StudioBentoCard(
                        title: "Scan Document",
                        subtitle: "Capture paper pages into a crisp PDF with your camera.",
                        systemImage: "doc.viewfinder",
                        tint: .orange,
                        badge: "CAMERA"
                    )
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("pdf.action.scan")
            }
        }
    #endif

    private var filterBar: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)

                TextField("Filter PDF tools…", text: $searchText)
                    .textFieldStyle(.plain)
                    .font(.subheadline)
                    .focused($isSearchFocused)
                    .onSubmit {}
                    .onKeyPress(.escape) {
                        guard !searchText.isEmpty || isSearchFocused else { return .ignored }
                        if !searchText.isEmpty {
                            StudioHaptics.selection()
                            searchText = ""
                        } else {
                            isSearchFocused = false
                        }
                        return .handled
                    }

                if !searchText.isEmpty {
                    Button {
                        StudioHaptics.selection()
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear filter")
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, density.rowVerticalPadding + 2)
            .studioGlassSurface(cornerRadius: density.cardCornerRadius)
            #if os(macOS)
                .background {
                    Button("") {
                        isSearchFocused = true
                    }
                    .keyboardShortcut("f", modifiers: .command)
                    .hidden()
                }
            #endif

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Category.allCases) { category in
                        categoryPill(category)
                    }
                }
            }
        }
    }

    private func categoryPill(_ category: Category) -> some View {
        let isSelected = selectedCategory == category
        return Button {
            StudioHaptics.selection()
            withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.82)) {
                selectedCategory = category
            }
        } label: {
            Text(category.rawValue)
                .font(.caption.weight(isSelected ? .semibold : .medium))
                .foregroundStyle(isSelected ? .primary : .secondary)
                .padding(.horizontal, 12)
                .padding(.vertical, density.rowVerticalPadding)
                .background {
                    if isSelected {
                        Capsule()
                            .fill(Color.orange.opacity(reduceTransparency ? 0.24 : 0.16))
                            .overlay {
                                Capsule().strokeBorder(Color.orange.opacity(0.42), lineWidth: 1)
                            }
                    } else {
                        Capsule()
                            .fill(.quaternary.opacity(0.45))
                    }
                }
        }
        .buttonStyle(.plain)
        .contentShape(Capsule())
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func sectionHeader(title: String, count: Int) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.headline)
                .foregroundStyle(.primary)
            Text("\(count)")
                .font(.caption2.monospacedDigit().weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(.quaternary.opacity(0.6), in: Capsule())
        }
    }

    private var emptyFilterView: some View {
        VStack(spacing: 10) {
            Image(systemName: "doc.text.magnifyingglass")
                .font(.title2)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text("No matching PDF tools")
                .font(.headline)
            Text("Try another search term or switch back to All categories.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Button("Show All Tools") {
                StudioHaptics.selection()
                searchText = ""
                selectedCategory = .all
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
        .studioGlassSurface(cornerRadius: density.cardCornerRadius)
    }

    private var safetyFooter: some View {
        HStack(spacing: 8) {
            Image(systemName: "lock.shield")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text("PDFs stay on this device. Each result is a copy; you can choose to replace an original afterward.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(.top, 4)
    }

    @ViewBuilder private func actionTile(_ action: PDFAction) -> some View {
        #if os(iOS)
            NavigationLink(value: ToolRoute(toolID: DocumentTool().id, page: action.id)) {
                StudioBentoCard(
                    title: action.title,
                    subtitle: action.summary,
                    systemImage: action.systemImage,
                    tint: action.color
                )
                .frame(maxHeight: .infinity, alignment: .top)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("pdf.action.\(action.id)")
        #else
            Button {
                StudioHaptics.selection()
                open(action)
            } label: {
                StudioBentoCard(
                    title: action.title,
                    subtitle: action.summary,
                    systemImage: action.systemImage,
                    tint: action.color
                )
                .frame(maxHeight: .infinity, alignment: .top)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("pdf.action.\(action.id)")
        #endif
    }
}

#if os(macOS)
    /// What the Mac window shows for the PDF group: the overview, or one action by the sidebar's page id.
    public struct PDFMacPage: View {
        private let workspace: PDFWorkspace
        private let page: String?
        private let open: (String) -> Void

        @Environment(\.studioDensity) private var density

        public init(workspace: PDFWorkspace, page: String?, open: @escaping (String) -> Void) {
            self.workspace = workspace
            self.page = page
            self.open = open
        }

        private static let subToolItems: [StudioSubToolItem] = PDFAction.allCases.map {
            StudioSubToolItem(id: $0.id, title: $0.title, systemImage: $0.systemImage, tint: $0.color)
        }

        public var body: some View {
            if let page, let action = PDFAction(rawValue: page) {
                VStack(spacing: 0) {
                    StudioSubToolStrip(
                        suiteTitle: "PDF",
                        items: Self.subToolItems,
                        selectedID: action.id,
                        onSelect: { open($0 ?? "") }
                    )
                    .padding(.horizontal, density.cardPadding)
                    .padding(.vertical, density.rowVerticalPadding)
                    Divider()
                    PDFActionView(workspace: workspace, action: action)
                }
            } else {
                PDFOverviewView(
                    open: { open($0.id) },
                    onDropFiles: { urls in
                        let pdfs = urls.filter { $0.pathExtension.lowercased() == "pdf" }
                        if !pdfs.isEmpty {
                            let target: PDFAction = pdfs.count >= 2 ? .merge : .compress
                            workspace.receive(PDFServiceRequest(action: target, urls: pdfs))
                            open(target.id)
                            return
                        }
                        let images = urls.filter {
                            UTType(filenameExtension: $0.pathExtension.lowercased())?.conforms(to: .image) == true
                        }
                        if !images.isEmpty {
                            workspace.model(for: .imagesToPDF).add(images)
                            open(PDFAction.imagesToPDF.id)
                            return
                        }
                        let docs = urls.filter(PDFDocumentConverter.isSupportedDocument)
                        if !docs.isEmpty {
                            workspace.model(for: .docToPDF).add(docs)
                            open(PDFAction.docToPDF.id)
                        }
                    })
            }
        }
    }
#endif

#if os(iOS)
    @MainActor
    public final class PDFIOSScene: IOSToolScene {
        private let workspace: PDFWorkspace
        private let scanner = PDFScanModel()
        public init(workspace: PDFWorkspace = PDFWorkspace()) {
            self.workspace = workspace
        }
        public var tool: any Tool { DocumentTool() }
        @ViewBuilder public func destination(page: String?) -> some View {
            if page == "scan" {
                PDFScanView(model: scanner)
            } else if let page, let action = PDFAction(rawValue: page) {
                PDFActionView(workspace: workspace, action: action)
            } else {
                PDFOverviewView()
            }
        }
        public func summary() -> some View { EmptyView() }
        public func search(query: String) -> some View { EmptyView() }
        public func receive(_ inputs: [MediaInput]) {
            let urls = inputs.compactMap { input -> URL? in
                if case .file(let url) = input { return url }
                return nil
            }
            guard !urls.isEmpty else { return }
            let action: PDFAction = urls.count >= 2 ? .merge : .compress
            workspace.receive(PDFServiceRequest(action: action, urls: urls))
        }
        public func reset(page: String?) {
            if page == "scan" {
                scanner.resetForReentry()
            } else {
                workspace.reset(page: page)
            }
        }
    }
#endif
