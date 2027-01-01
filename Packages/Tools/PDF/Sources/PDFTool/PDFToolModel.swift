import AppCore
import Foundation
import Observation

/// One chosen file: shown at once, filled in when it has been read.
struct PDFDocumentItem: Identifiable, Equatable {
    let id: UUID
    let url: URL
    var info: PDFDocumentInfo?
    var name: String { url.lastPathComponent }
}

/// A finished, verified copy waiting to be saved or shared.
struct PDFResult: Equatable {
    let url: URL
    let pageCount: Int?
    let byteSize: Int64
    var originalByteSize: Int64? = nil
    var extractedText: String? = nil
    var replacementEvidence: PDFReplacementEvidence? = nil
    var extraURLs: [URL] = []
    var batchDirectory: URL? = nil

    var allURLs: [URL] { extraURLs.isEmpty ? [url] : extraURLs }
}

struct PDFOrganizeSlot: Identifiable, Equatable, Sendable {
    let id: UUID
    let sourceIndex: Int
    var turn: Int = 0
    var isRemoved: Bool = false
}

struct PDFReplacementEvidence: Equatable, Sendable {
    let sourceIdentities: [PDFSourceIdentity?]
    let sourceDigests: [PDFReplacement.Digest]
    let outputDigest: PDFReplacement.Digest
}

/// A plain statement above the content: why the chosen file can't be used, or what went wrong.
struct PDFNotice: Equatable {
    enum Kind { case warning, failure }
    let kind: Kind
    let text: String
    var symbol: String { kind == .warning ? "exclamationmark.triangle.fill" : "xmark.octagon.fill" }
}

enum PDFPasswordCheck: Equatable {
    case idle, checking, accepted, rejected
}

/// All five actions, owned by the app shell for its lifetime: switching screens never cancels work or loses a
/// result. One model per action keeps each action's files and options while the others are used.
@MainActor
@Observable
public final class PDFWorkspace {
    public let consent: PDFConsent
    let thumbnails = PDFThumbnailCache()
    @ObservationIgnored let coordinator: PDFWorkCoordinator
    @ObservationIgnored let organizerModel: PDFPageOrganizerViewModel
    @ObservationIgnored let compareModel: PDFCompareViewModel
    @ObservationIgnored let formFillerModel: PDFFormFillerViewModel
    @ObservationIgnored let batchOCRModel: BatchVisionOCRViewModel
    @ObservationIgnored let tableExtractorModel: PDFTableExtractorViewModel
    @ObservationIgnored let outlineEditorModel: PDFOutlineEditorViewModel
    @ObservationIgnored let pageLayoutModel: PDFPageLayoutStudioViewModel
    @ObservationIgnored private let recentOutputs: RecentOutputsStore?
    @ObservationIgnored private var models: [PDFAction: PDFToolModel] = [:]

    public init(
        relaunchGate: RelaunchGate? = nil,
        defaults: UserDefaults = .standard,
        recentOutputs: RecentOutputsStore? = nil
    ) {
        self.consent = PDFConsent(defaults: defaults)
        let coordinator = PDFWorkCoordinator(relaunchGate: relaunchGate)
        self.coordinator = coordinator
        self.recentOutputs = recentOutputs
        self.organizerModel = PDFPageOrganizerViewModel(coordinator: coordinator, recentOutputs: recentOutputs)
        self.compareModel = PDFCompareViewModel(coordinator: coordinator)
        self.formFillerModel = PDFFormFillerViewModel(coordinator: coordinator, recentOutputs: recentOutputs)
        self.batchOCRModel = BatchVisionOCRViewModel(coordinator: coordinator, recentOutputs: recentOutputs)
        self.tableExtractorModel = PDFTableExtractorViewModel(
            coordinator: coordinator, recentOutputs: recentOutputs)
        self.outlineEditorModel = PDFOutlineEditorViewModel(
            coordinator: coordinator, recentOutputs: recentOutputs)
        self.pageLayoutModel = PDFPageLayoutStudioViewModel(
            coordinator: coordinator, recentOutputs: recentOutputs)
        self.session = PDFOutputSession.shared
        build()
    }

    init(
        coordinator: PDFWorkCoordinator,
        session: PDFOutputSession,
        consent: PDFConsent,
        recentOutputs: RecentOutputsStore? = nil
    ) {
        self.consent = consent
        self.coordinator = coordinator
        self.recentOutputs = recentOutputs
        self.organizerModel = PDFPageOrganizerViewModel(coordinator: coordinator, recentOutputs: recentOutputs)
        self.compareModel = PDFCompareViewModel(coordinator: coordinator)
        self.formFillerModel = PDFFormFillerViewModel(coordinator: coordinator, recentOutputs: recentOutputs)
        self.batchOCRModel = BatchVisionOCRViewModel(coordinator: coordinator, recentOutputs: recentOutputs)
        self.tableExtractorModel = PDFTableExtractorViewModel(
            coordinator: coordinator, recentOutputs: recentOutputs)
        self.outlineEditorModel = PDFOutlineEditorViewModel(
            coordinator: coordinator, recentOutputs: recentOutputs)
        self.pageLayoutModel = PDFPageLayoutStudioViewModel(
            coordinator: coordinator, recentOutputs: recentOutputs)
        self.session = session
        build()
    }

    @ObservationIgnored private let session: PDFOutputSession

    private func build() {
        for action in PDFAction.allCases {
            models[action] = PDFToolModel(
                action: action, coordinator: coordinator, session: session, consent: consent, thumbnails: thumbnails,
                recentOutputs: recentOutputs)
        }
    }

    public var hasWork: Bool { coordinator.hasWork }

    /// A PDF already selected in this workspace, preferring the organize screen first.
    var preferredDocumentURL: URL? {
        if let own = models[.organize]?.documents.first?.url { return own }
        for action in PDFAction.allCases where action != .organize {
            if let url = models[action]?.documents.first?.url { return url }
        }
        return nil
    }

    /// Starts a Finder Services request: the PDFs go to the action's screen. A screen that is busy or showing a
    /// finished copy keeps what it has and says so, so files are never dropped silently.
    public func receive(_ request: PDFServiceRequest) {
        if request.action == .compare {
            compareModel.loadPair(request.urls)
            return
        }
        if request.action == .fillForm {
            if let firstPDF = request.urls.first {
                formFillerModel.loadPDF(firstPDF)
            }
            return
        }
        if request.action == .batchOCR {
            batchOCRModel.addInputs(request.urls)
            return
        }
        if request.action == .extractTables {
            if let firstPDF = request.urls.first {
                tableExtractorModel.loadPDF(firstPDF)
            }
            return
        }
        if request.action == .outlineEditor {
            if let firstPDF = request.urls.first {
                outlineEditorModel.loadPDF(firstPDF)
            }
            return
        }
        if request.action == .pageLayout {
            if let firstPDF = request.urls.first {
                pageLayoutModel.loadPDF(firstPDF)
            }
            return
        }
        let model = model(for: request.action)
        if !model.isWorking && model.result != nil {
            model.prepareForNextRun()
        }
        guard model.canTakeFiles else {
            model.error = "Start over or wait for this PDF to finish, then choose the files again."
            return
        }
        model.add(request.urls)
        if request.action == .organize, let firstPDF = request.urls.first, !organizerModel.isExporting {
            organizerModel.loadPDF(firstPDF)
        }
    }

    /// Resets transient UI state for a specific PDF action page when navigating back on iOS, preserving any finished
    /// output files recorded in `recentOutputs`.
    public func reset(page: String?) {
        guard let page, let action = PDFAction(rawValue: page) else { return }
        switch action {
        case .organize:
            organizerModel.resetForReentry()
            models[.organize]?.resetForReentry()
        case .compare:
            compareModel.resetForReentry()
        case .fillForm:
            formFillerModel.resetForReentry()
        case .batchOCR:
            batchOCRModel.resetForReentry()
        case .extractTables:
            tableExtractorModel.clear()
        case .outlineEditor:
            outlineEditorModel.clear()
        case .pageLayout:
            pageLayoutModel.clear()
        default:
            models[action]?.resetForReentry()
        }
    }

    func model(for action: PDFAction) -> PDFToolModel {
        guard let model = models[action] else { preconditionFailure("No model for \(action)") }
        return model
    }

    /// Quit and relaunch: stop accepting work, wait for running work to clean up, and remove finished copies.
    public func cancelAllAndWait() async {
        for model in models.values { model.stopReading() }
        organizerModel.cancelAndCleanUp()
        compareModel.cancelAndCleanUp()
        formFillerModel.cancelAndCleanUp()
        batchOCRModel.cancelAndCleanUp()
        tableExtractorModel.cancelAndCleanUp()
        outlineEditorModel.cancelAndCleanUp()
        pageLayoutModel.cancelAndCleanUp()
        await coordinator.cancelAllAndWait()
        for model in models.values { await model.removeResult() }
    }
}

/// The state and work of one PDF action.
@MainActor
@Observable
final class PDFToolModel {
    let action: PDFAction
    private(set) var documents: [PDFDocumentItem] = []
    var password = "" { didSet { passwordChanged() } }
    var confirmation = ""
    private(set) var selection = PDFPageSelection()
    /// Page index to the extra turn in degrees (90, 180 or 270); a page that is back to its start has no entry.
    private(set) var turns: [Int: Int] = [:]
    var compressionPreset: PDFCompressionPreset = .balanced
    var compressionTargetMB: Double? = nil
    var keepSearchableText = true
    var ocrAccuracy: PDFOCRAccuracy = .accurate
    var watermarkText = "CONFIDENTIAL"
    var watermarkOpacity = 0.28
    var watermarkColor: PDFWatermarkColor = .gray
    var pageNumberStyle: PDFPageNumberStyle = .pageOfTotal
    var pageNumberPosition: PDFPageNumberPosition = .bottomCenter
    var pageNumberStart = 1
    var pageNumberBatesPrefix = "DOC-"
    var pageNumberColor: PDFWatermarkColor = .gray
    var signStrokes: [[PDFNormalizedPoint]] = []
    var signTypedText = ""
    var signStampLabel = ""
    var signIncludeDate = true
    var signPlacement: PDFStampPlacement = .bottomRight
    var signPageScope: PDFStampPageScope = .lastPage
    var signScale = 1.0
    var flattenUnsupportedCopy = false
    var docInputURL: URL?
    var docPageSize: PDFImagePageSize = .letter
    var redactTermsText = ""
    var redactEmails = false
    var redactPhones = false
    var redactCaseSensitive = false
    var splitEveryPagesMode = true
    var splitEveryNPages = 1
    var splitRangesText = "1-2"
    private(set) var imageInputs: [URL] = []
    var imagePageSize: PDFImagePageSize = .fitImage
    var pdfToImageFormat: PDFImageExportFormat = .png
    var pdfToImageDPI: Double = 150
    private(set) var organizedSlots: [PDFOrganizeSlot] = []
    private(set) var organizedSelection: Set<UUID> = []
    @ObservationIgnored private var organizedAnchorID: UUID?
    private(set) var progress: PDFProgress?
    private(set) var result: PDFResult?
    private(set) var replacedOriginal: String?
    private(set) var isWorking = false
    private(set) var isReplacing = false
    private(set) var passwordCheck = PDFPasswordCheck.idle
    var error: String?
    var isShowingConsent = false
    private(set) var startsAfterConsent = false

    let consent: PDFConsent
    let thumbnails: PDFThumbnailCache
    @ObservationIgnored private let coordinator: PDFWorkCoordinator
    @ObservationIgnored private let session: PDFOutputSession
    @ObservationIgnored private let recentOutputs: RecentOutputsStore?
    @ObservationIgnored private var processingID: UUID? {
        didSet {
            let working = processingID != nil
            if isWorking != working {
                isWorking = working
            }
        }
    }
    @ObservationIgnored private var readTasks: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var checkTask: Task<Void, Never>?
    @ObservationIgnored private var signatureLoadTask: Task<Void, Never>?

    init(
        action: PDFAction, coordinator: PDFWorkCoordinator, session: PDFOutputSession, consent: PDFConsent,
        thumbnails: PDFThumbnailCache, recentOutputs: RecentOutputsStore? = nil
    ) {
        self.action = action
        self.coordinator = coordinator
        self.session = session
        self.consent = consent
        self.thumbnails = thumbnails
        self.recentOutputs = recentOutputs
        if action == .sign {
            signatureLoadTask = Task { [weak self] in
                let loaded = await Task.detached(priority: .utility) { () -> ([[PDFNormalizedPoint]], String) in
                    let sigStore = PDFSignatureStore()
                    return (sigStore.loadStrokes(), sigStore.loadTypedSignature())
                }.value
                guard !Task.isCancelled, let self else { return }
                if self.signStrokes.isEmpty {
                    self.signStrokes = loaded.0
                }
                if self.signTypedText.isEmpty {
                    self.signTypedText = loaded.1
                }
                self.signatureLoadTask = nil
            }
        }
    }

    // MARK: Derived state

    var document: PDFDocumentItem? { documents.first }
    var pageCount: Int { document?.info?.pageCount ?? 0 }
    var isReading: Bool { documents.contains { $0.info == nil } }

    var hasUnsupportedFeatures: Bool {
        documents.contains { infoItem in
            guard let info = infoItem.info else { return false }
            return !info.isLocked && !info.unsupported.isEmpty
        }
    }

    /// The reason the chosen files can't be used, if any, in the words the banner shows.
    var blocker: PDFNotice? {
        for item in documents {
            guard let info = item.info else { continue }
            let name = documents.count > 1 ? "“\(item.name)”" : "This PDF"
            if info.isLocked && action != .unlock {
                return PDFNotice(kind: .warning, text: "\(name) is locked. Unlock it first, then come back.")
            }
            if !info.isEncrypted && action == .unlock {
                return PDFNotice(kind: .warning, text: "\(name) has no password to remove.")
            }
            if !info.unsupported.isEmpty, !flattenUnsupportedCopy {
                let features = PDFFeature.sentence(info.unsupported)
                return PDFNotice(
                    kind: .warning, text: "\(name) has \(features) that a copy could lose, so no copy is made.")
            }
        }
        return nil
    }

    /// What the banner shows: a failure of the last run, else the reason the files can't be used.
    var notice: PDFNotice? { error.map { PDFNotice(kind: .failure, text: $0) } ?? blocker }

    /// The count the prominent button names.
    var unitCount: Int {
        switch action {
        case .rotate: turns.count
        case .organize: keptOrganizedCount
        default: selection.count
        }
    }

    var primaryTitle: String {
        let count = action == .imagesToPDF ? imageInputs.count : documents.count
        return action.primaryTitle(documents: count, pages: unitCount)
    }

    var redactionOptions: PDFRedactionOptions {
        let terms =
            redactTermsText
            .split { $0 == "\n" || $0 == "," }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return PDFRedactionOptions(
            terms: terms,
            redactEmails: redactEmails,
            redactPhoneNumbers: redactPhones,
            caseSensitive: redactCaseSensitive)
    }

    var passwordsMatch: Bool { !confirmation.isEmpty && password == confirmation }
    var passwordIsAllowed: Bool { PDFPasswordPolicy.isValid(password) }

    var keptOrganizedCount: Int { organizedSlots.count(where: { !$0.isRemoved }) }
    var turnedOrganizedCount: Int { organizedSlots.count(where: { !$0.isRemoved && $0.turn != 0 }) }
    var hasRemovedOrganizedPages: Bool { organizedSlots.contains(where: \.isRemoved) }
    var hasOrganizeChanges: Bool {
        guard pageCount > 0, !organizedSlots.isEmpty else { return false }
        return organizedSlots.contains { $0.isRemoved || $0.turn != 0 }
            || organizedSlots.map(\.sourceIndex) != Array(0..<pageCount)
    }

    var organizedPlan: [PDFPagePlan] {
        organizedSlots
            .filter { !$0.isRemoved }
            .map { PDFPagePlan(sourceIndex: $0.sourceIndex, rotation: $0.turn) }
    }

    var signOptions: PDFSignOptions {
        PDFSignOptions(
            strokes: signStrokes,
            typedSignature: signTypedText,
            stampLabel: signStampLabel,
            includeDate: signIncludeDate,
            placement: signPlacement,
            pageScope: signPageScope,
            scale: signScale
        )
    }

    var pageNumberOptions: PDFPageNumberOptions {
        PDFPageNumberOptions(
            style: pageNumberStyle,
            position: pageNumberPosition,
            startNumber: pageNumberStart,
            batesPrefix: pageNumberBatesPrefix,
            color: pageNumberColor
        )
    }

    func saveLocalSignature() {
        let strokes = signStrokes
        let typed = signTypedText
        Task.detached(priority: .utility) {
            let store = PDFSignatureStore()
            store.saveStrokes(strokes)
            store.saveTypedSignature(typed)
        }
    }

    func clearSignatureCanvas() {
        signStrokes = []
    }

    var canStart: Bool {
        if action == .imagesToPDF {
            return !imageInputs.isEmpty && !isWorking && result == nil
        }
        if action == .docToPDF {
            return docInputURL != nil && !isWorking && result == nil
        }
        guard
            PDFCopyPolicy.canStart(
                inputCount: documents.count, isMerge: action == .merge, isWorking: isWorking, hasResult: result != nil,
                inputsReady: !isReading && blocker == nil)
        else { return false }
        switch action {
        case .lock: return passwordIsAllowed && password == confirmation
        case .unlock: return !password.isEmpty
        case .merge, .compress, .ocr, .pdfToImages, .pageNumbers: return true
        case .extract: return !selection.isEmpty
        case .rotate: return !turns.isEmpty
        case .organize: return keptOrganizedCount > 0 && hasOrganizeChanges
        case .watermark: return !watermarkText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .sign: return signOptions.hasSignatureContent
        case .redact: return redactionOptions.hasAnyRule
        case .split:
            return splitEveryPagesMode
                ? splitEveryNPages >= 1 : !splitRangesText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .imagesToPDF, .docToPDF: return true
        case .compare: return documents.count >= 2
        case .fillForm, .batchOCR, .extractTables, .outlineEditor, .pageLayout: return !documents.isEmpty
        }
    }

    // MARK: Choosing

    var canTakeFiles: Bool { result == nil && !isWorking }

    /// Merge & Images to PDF add to the list; every other action takes the first PDF.
    func add(_ urls: [URL]) {
        guard result == nil, !isWorking else { return }
        if action == .imagesToPDF {
            let images = urls.filter(PDFImageConverter.isSupportedImage)
            guard !images.isEmpty else { return }
            error = nil
            var seen = Set(imageInputs.map { $0.standardizedFileURL.path })
            for url in images {
                let path = url.standardizedFileURL.path
                if seen.insert(path).inserted {
                    imageInputs.append(url)
                }
            }
            return
        }
        if action == .docToPDF {
            guard let doc = urls.first(where: PDFDocumentConverter.isSupportedDocument) else { return }
            error = nil
            docInputURL = doc
            return
        }
        let pdfs = urls.filter { $0.pathExtension.lowercased() == "pdf" }
        guard !pdfs.isEmpty else { return }
        error = nil
        flattenUnsupportedCopy = false
        if !action.takesSeveralFiles { removeAll() }
        for url in (action.takesSeveralFiles ? pdfs : [pdfs[0]]) {
            let item = PDFDocumentItem(id: UUID(), url: url)
            documents.append(item)
            read(item)
        }
    }

    func removeImage(at offsets: IndexSet) {
        guard !isWorking else { return }
        if result != nil { prepareForNextRun() }
        imageInputs.remove(atOffsets: offsets)
    }

    func moveImages(from source: IndexSet, to destination: Int) {
        guard !isWorking else { return }
        if result != nil { prepareForNextRun() }
        imageInputs.move(fromOffsets: source, toOffset: destination)
    }

    func remove(at offsets: IndexSet) {
        guard !isWorking, result == nil else { return }
        for index in offsets.sorted(by: >) where documents.indices.contains(index) { forget(documents[index]) }
        documents.remove(atOffsets: offsets)
    }

    func remove(_ item: PDFDocumentItem) {
        guard let index = documents.firstIndex(of: item) else { return }
        remove(at: IndexSet(integer: index))
    }

    func move(from source: IndexSet, to destination: Int) {
        guard !isWorking else { return }
        if result != nil { prepareForNextRun() }
        documents.move(fromOffsets: source, toOffset: destination)
    }

    private func read(_ item: PDFDocumentItem) {
        readTasks[item.id] = Task { [weak self] in
            let url = item.url
            let outcome = await Task.detached(priority: .userInitiated) {
                Result { try PDFDocumentInspector.inspect(url) }
            }.value
            guard !Task.isCancelled, let self else { return }
            readTasks[item.id] = nil
            guard let index = documents.firstIndex(where: { $0.id == item.id }) else { return }
            switch outcome {
            case .success(let info):
                documents[index].info = info
                if action.usesPages { selection.clear() }
                if action == .organize { resetOrganizedSlots(pageCount: info.isUsable ? info.pageCount : 0) }
            case .failure(let failure):
                documents.remove(at: index)
                error = failure.localizedDescription
                await thumbnails.drop(url)
            }
        }
    }

    private func forget(_ item: PDFDocumentItem) {
        readTasks[item.id]?.cancel()
        readTasks[item.id] = nil
        let thumbnails = thumbnails
        let url = item.url
        let stillUsed = documents.contains { $0.id != item.id && $0.url == url }
        if !stillUsed { Task { await thumbnails.drop(url) } }
    }

    private func removeAll() {
        for item in documents { forget(item) }
        documents = []
        imageInputs = []
        docInputURL = nil
        flattenUnsupportedCopy = false
        selection.clear()
        turns = [:]
        organizedSlots = []
        organizedSelection = []
        organizedAnchorID = nil
        clearSecrets()
        passwordCheck = .idle
    }

    // MARK: Pages

    func click(_ index: Int, command: Bool, shift: Bool) {
        guard !isWorking, (0..<pageCount).contains(index) else { return }
        selection.click(index, command: command, shift: shift)
    }

    func toggle(_ index: Int) {
        guard !isWorking, (0..<pageCount).contains(index) else { return }
        selection.toggle(index)
    }

    func selectAll() { if !isWorking { selection.selectAll(count: pageCount) } }
    func selectNone() { if !isWorking { selection.clear() } }
    func invertSelection() { if !isWorking { selection.invert(count: pageCount) } }
    func selectAlternating(odd: Bool) {
        if !isWorking { selection.selectAlternating(count: pageCount, odd: odd) }
    }

    func turn(_ degrees: Int) {
        guard action == .rotate, !isWorking else { return }
        for index in selection.selected {
            let net = ((turns[index, default: 0] + degrees) % 360 + 360) % 360
            turns[index] = net == 0 ? nil : net
        }
    }

    var canResetSelectedRotations: Bool {
        action == .rotate && !isWorking && selection.selected.contains { turns[$0] != nil }
    }

    func resetSelectedRotations() {
        guard canResetSelectedRotations else { return }
        for index in selection.selected { turns[index] = nil }
    }

    func turn(of index: Int) -> Int { turns[index, default: 0] }

    /// "Page 3, selected, rotated 90° clockwise", for VoiceOver.
    func pageDescription(_ index: Int) -> String {
        var parts = ["Page \(index + 1)"]
        if selection.contains(index) { parts.append("selected") }
        switch turn(of: index) {
        case 90: parts.append("rotated 90° clockwise")
        case 180: parts.append("rotated 180°")
        case 270: parts.append("rotated 90° counterclockwise")
        default: break
        }
        return parts.joined(separator: ", ")
    }

    // MARK: Organize

    private func resetOrganizedSlots(pageCount: Int) {
        organizedSlots = (0..<pageCount).map { PDFOrganizeSlot(id: UUID(), sourceIndex: $0) }
        organizedSelection = []
        organizedAnchorID = nil
    }

    func clickOrganized(_ id: UUID, command: Bool, shift: Bool) {
        guard !isWorking, let index = organizedSlots.firstIndex(where: { $0.id == id }) else { return }
        if shift, let anchorID = organizedAnchorID,
            let anchorIndex = organizedSlots.firstIndex(where: { $0.id == anchorID })
        {
            let range = min(anchorIndex, index)...max(anchorIndex, index)
            if !command { organizedSelection.removeAll() }
            for idx in range { organizedSelection.insert(organizedSlots[idx].id) }
            return
        }
        if command {
            if organizedSelection.contains(id) {
                organizedSelection.remove(id)
            } else {
                organizedSelection.insert(id)
            }
            organizedAnchorID = id
            return
        }
        organizedSelection = [id]
        organizedAnchorID = id
    }

    func toggleOrganizedSelection(_ id: UUID) {
        guard !isWorking, organizedSlots.contains(where: { $0.id == id }) else { return }
        if organizedSelection.contains(id) {
            organizedSelection.remove(id)
        } else {
            organizedSelection.insert(id)
        }
        organizedAnchorID = id
    }

    func selectAllOrganized() {
        guard !isWorking else { return }
        organizedSelection = Set(organizedSlots.map(\.id))
    }

    func selectNoOrganized() {
        guard !isWorking else { return }
        organizedSelection = []
    }

    func moveOrganized(from source: IndexSet, to destination: Int) {
        guard action == .organize, !isWorking, result == nil else { return }
        organizedSlots.move(fromOffsets: source, toOffset: destination)
    }

    func moveOrganizedSlot(_ id: UUID, before targetID: UUID) {
        guard action == .organize, !isWorking, result == nil, id != targetID,
            let sourceIndex = organizedSlots.firstIndex(where: { $0.id == id }),
            let targetIndex = organizedSlots.firstIndex(where: { $0.id == targetID })
        else { return }
        let slot = organizedSlots.remove(at: sourceIndex)
        let insertionIndex = sourceIndex < targetIndex ? targetIndex - 1 : targetIndex
        organizedSlots.insert(slot, at: insertionIndex)
    }

    var canMoveSelectedOrganizedEarlier: Bool {
        guard action == .organize, !isWorking, !organizedSelection.isEmpty else { return false }
        return organizedSlots.first.map { !organizedSelection.contains($0.id) } ?? false
    }

    var canMoveSelectedOrganizedLater: Bool {
        guard action == .organize, !isWorking, !organizedSelection.isEmpty else { return false }
        return organizedSlots.last.map { !organizedSelection.contains($0.id) } ?? false
    }

    func moveSelectedOrganized(by offset: Int) {
        guard action == .organize, !isWorking, !organizedSelection.isEmpty else { return }
        if offset < 0 {
            for index in 1..<organizedSlots.count {
                if organizedSelection.contains(organizedSlots[index].id),
                    !organizedSelection.contains(organizedSlots[index - 1].id)
                {
                    organizedSlots.swapAt(index, index - 1)
                }
            }
        } else if offset > 0 {
            for index in stride(from: organizedSlots.count - 2, through: 0, by: -1) {
                if organizedSelection.contains(organizedSlots[index].id),
                    !organizedSelection.contains(organizedSlots[index + 1].id)
                {
                    organizedSlots.swapAt(index, index + 1)
                }
            }
        }
    }

    func rotateSelectedOrganized(_ degrees: Int) {
        guard action == .organize, !isWorking else { return }
        for index in organizedSlots.indices where organizedSelection.contains(organizedSlots[index].id) {
            let net = ((organizedSlots[index].turn + degrees) % 360 + 360) % 360
            organizedSlots[index].turn = net
        }
    }

    func toggleRemoveOrganized(_ id: UUID) {
        guard action == .organize, !isWorking,
            let index = organizedSlots.firstIndex(where: { $0.id == id })
        else { return }
        organizedSlots[index].isRemoved.toggle()
    }

    func removeSelectedOrganized() {
        guard action == .organize, !isWorking else { return }
        for index in organizedSlots.indices where organizedSelection.contains(organizedSlots[index].id) {
            organizedSlots[index].isRemoved = true
        }
    }

    func restoreAllOrganized() {
        guard action == .organize, !isWorking else { return }
        for index in organizedSlots.indices {
            organizedSlots[index].isRemoved = false
            organizedSlots[index].turn = 0
        }
        organizedSlots.sort { $0.sourceIndex < $1.sourceIndex }
    }

    func reverseOrganizedOrder() {
        guard action == .organize, !isWorking else { return }
        organizedSlots.reverse()
    }

    func organizedDescription(slot: PDFOrganizeSlot, position: Int) -> String {
        var parts = ["Position \(position + 1), original page \(slot.sourceIndex + 1)"]
        if organizedSelection.contains(slot.id) { parts.append("selected") }
        if slot.isRemoved { parts.append("removed") }
        switch slot.turn {
        case 90: parts.append("rotated 90° clockwise")
        case 180: parts.append("rotated 180°")
        case 270: parts.append("rotated 90° counterclockwise")
        default: break
        }
        return parts.joined(separator: ", ")
    }

    // MARK: Password

    private func passwordChanged() {
        if error != nil, !isWorking { error = nil }
        guard action == .unlock else { return }
        checkTask?.cancel()
        guard !password.isEmpty, let item = document, item.info?.isEncrypted == true else {
            passwordCheck = .idle
            return
        }
        passwordCheck = .checking
        let url = item.url
        let typed = password
        checkTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            let accepted = await Task.detached(priority: .userInitiated) {
                (try? PDFDocumentInspector.accepts(password: typed, for: url)) ?? false
            }.value
            guard !Task.isCancelled, let self else { return }
            passwordCheck = accepted ? .accepted : .rejected
        }
    }

    private func clearSecrets() {
        checkTask?.cancel()
        checkTask = nil
        password = ""
        confirmation = ""
    }

    // MARK: Running

    func cancel() {
        if let processingID { coordinator.cancel(processingID) }
    }

    func stopReading() {
        for task in readTasks.values { task.cancel() }
        readTasks = [:]
        checkTask?.cancel()
        signatureLoadTask?.cancel()
        signatureLoadTask = nil
    }

    /// Removes the finished copy from disk and from the screen.
    func removeResult() async {
        guard let old = result else { return }
        result = nil
        if let batchDir = old.batchDirectory {
            await Task.detached(priority: .utility) {
                try? FileManager.default.removeItem(at: batchDir)
            }.value
        }
        await session.discard(old.url)
    }

    /// Back to an empty screen: the copy is removed, and the chosen files and options are forgotten. The originals are
    /// never touched.
    func startOver() {
        guard !isWorking else { return }
        let old = result
        result = nil
        if let old {
            discardTemporaryOutputs(of: old, preserveRecordedOutputs: true)
        }
        removeAll()
        replacedOriginal = nil
        error = nil
        progress = nil
    }

    /// Clears a finished result so the user can immediately pick new inputs or run again without closing the tool,
    /// keeping any output files already recorded in the Outputs Vault intact on disk.
    func prepareForNextRun() {
        guard !isWorking, let old = result else { return }
        result = nil
        discardTemporaryOutputs(of: old, preserveRecordedOutputs: true)
        replacedOriginal = nil
        error = nil
        progress = nil
    }

    /// Resets transient tool state when navigating back out of a PDF action on iOS, preserving recorded outputs.
    func resetForReentry() {
        cancel()
        stopReading()
        if let old = result {
            result = nil
            discardTemporaryOutputs(of: old, preserveRecordedOutputs: true)
        }
        removeAll()
        replacedOriginal = nil
        error = nil
        progress = nil
        isReplacing = false
        processingID = nil
        isShowingConsent = false
        startsAfterConsent = false
    }

    private func discardTemporaryOutputs(of old: PDFResult, preserveRecordedOutputs: Bool) {
        if let batchDir = old.batchDirectory {
            if !preserveRecordedOutputs || recentOutputs?.containsAnyFile(in: batchDir) != true {
                Task.detached(priority: .utility) {
                    try? FileManager.default.removeItem(at: batchDir)
                }
            }
        }
        if !preserveRecordedOutputs || recentOutputs?.contains(url: old.url) != true {
            let session = session
            Task { await session.discard(old.url) }
        }
    }

    func showAbout() {
        startsAfterConsent = false
        isShowingConsent = true
    }

    func consentContinue() {
        consent.acknowledge()
        isShowingConsent = false
        if startsAfterConsent {
            startsAfterConsent = false
            start()
        }
    }

    func consentCancel() {
        isShowingConsent = false
        startsAfterConsent = false
    }

    func start() {
        guard canStart else { return }
        guard consent.isAcknowledged else {
            startsAfterConsent = true
            isShowingConsent = true
            return
        }
        error = nil
        progress = PDFProgress(completed: 0, total: 1)
        let report: @Sendable (PDFProgress) -> Void = { [weak self] value in
            Task { @MainActor in self?.advance(to: value) }
        }

        if action == .imagesToPDF || action == .split || action == .pdfToImages || action == .docToPDF {
            startWorkbenchAction(report: report)
            return
        }

        let operation: PDFOperation
        switch action {
        case .lock: operation = .protect(password)
        case .unlock: operation = .unlock(password)
        case .merge: operation = .merge
        case .extract: operation = .extract(pages: selection.ordered)
        case .rotate: operation = .rotate(turns)
        case .compress:
            let targetBytes = compressionTargetMB.map { Int64(($0 * 1_000_000).rounded()) }
            operation = .compress(
                PDFCompressOptions(
                    preset: compressionPreset, keepSearchableText: keepSearchableText, targetByteSize: targetBytes))
        case .ocr: operation = .ocr(ocrAccuracy)
        case .organize: operation = .organize(organizedPlan)
        case .watermark:
            operation = .watermark(
                PDFWatermarkOptions(
                    text: watermarkText, opacity: watermarkOpacity, color: watermarkColor))
        case .pageNumbers:
            operation = .pageNumbers(pageNumberOptions)
        case .sign:
            saveLocalSignature()
            operation = .sign(signOptions)
        case .redact:
            operation = .redact(redactionOptions)
        case .split, .imagesToPDF, .pdfToImages, .docToPDF, .compare, .fillForm, .batchOCR,
            .extractTables, .outlineEditor, .pageLayout:
            preconditionFailure("Handled above")
        }
        let inputs = documents.map(\.url)
        let flatten = flattenUnsupportedCopy
        let sourcePages = document?.info?.pageCount
        let sourceBytes = document?.info?.byteSize
        let trackCompressionSize = action == .compress
        let name = PDFOutputName.make(inputs: inputs, operation: operation)
        let session = session
        guard
            let id = coordinator.start({ [weak self] in
                var output: URL?
                var failure: String?
                var finished: PDFResult?
                do {
                    let destination = try await session.makeOutput(named: name)
                    output = destination
                    try Task.checkCancellation()
                    let worker = Task.detached(priority: .userInitiated) { () -> PDFResult in
                        let space = DiskSpaceCheck()
                        let owner = UUID()
                        defer { space.release(owner: owner) }
                        var sourceIdentities = [PDFSourceIdentity?](repeating: nil, count: inputs.count)
                        let staged = try PDFInputStager.stage(
                            inputs, beside: destination, space: space, owner: owner
                        ) { index, identity in sourceIdentities[index] = identity }
                        defer { for input in staged { try? FileManager.default.removeItem(at: input) } }
                        let sourceDigests = try staged.map { try PDFReplacement.digest($0) }
                        let outcome = try PDFProcessor.runWithOutcome(
                            inputs: staged, output: destination, operation: operation,
                            flattenUnsupported: flatten, progress: report)
                        let info = try? PDFDocumentInspector.info(at: destination)
                        let size = Int64((try? destination.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
                        let pages = (info?.isLocked ?? true) ? sourcePages : info?.pageCount
                        let evidence = PDFReplacementEvidence(
                            sourceIdentities: sourceIdentities, sourceDigests: sourceDigests,
                            outputDigest: try PDFReplacement.digest(destination))
                        return PDFResult(
                            url: destination, pageCount: pages, byteSize: size,
                            originalByteSize: trackCompressionSize ? sourceBytes : nil,
                            extractedText: outcome.extractedText, replacementEvidence: evidence)
                    }
                    finished = try await withTaskCancellationHandler {
                        try await worker.value
                    } onCancel: {
                        worker.cancel()
                    }
                    try Task.checkCancellation()
                } catch {
                    finished = nil
                    failure = error is CancellationError ? "Cancelled." : Self.message(for: error)
                }
                if finished == nil, let output { await session.discard(output) }
                guard let self else {
                    if let finished { await session.discard(finished.url) }
                    return
                }
                result = finished
                error = failure
                clearSecrets()
                progress = nil
                processingID = nil
                if let finished {
                    passwordCheck = .idle
                    let saved = max(0, (finished.originalByteSize ?? 0) - finished.byteSize)
                    recentOutputs?.record(
                        toolID: DocumentTool().id,
                        actionTitle: action.title,
                        outputs: finished.allURLs,
                        inputCount: inputs.count,
                        bytesSaved: saved
                    )
                }
            })
        else {
            progress = nil
            error = "The app is closing."
            return
        }
        processingID = id
    }

    private func startWorkbenchAction(report: @escaping @Sendable (PDFProgress) -> Void) {
        let currentAction = action
        let imageURLs = imageInputs
        let pageSize = imagePageSize
        let docInput = docInputURL
        let docSize = docPageSize
        let sourceURL = documents.first?.url
        let flatten = flattenUnsupportedCopy
        let splitMode: PDFSplitMode =
            splitEveryPagesMode
            ? .everyNPages(max(1, splitEveryNPages)) : .customRanges(splitRangesText)
        let imageFormat = pdfToImageFormat
        let dpi = CGFloat(pdfToImageDPI)
        let session = session

        guard
            let id = coordinator.start({ [weak self] in
                var singleOutput: URL?
                var batchDir: URL?
                var failure: String?
                var finished: PDFResult?

                do {
                    switch currentAction {
                    case .imagesToPDF:
                        let stem = PDFOutputName.sanitizedStem(
                            imageURLs.first?.deletingPathExtension().lastPathComponent ?? "")
                        let destination = try await session.makeOutput(named: "\(stem) (Images).pdf")
                        singleOutput = destination
                        let worker = Task.detached(priority: .userInitiated) { () -> PDFResult in
                            try PDFImageConverter.imagesToPDF(
                                images: imageURLs, output: destination, pageSize: pageSize, progress: report)
                            let info = try? PDFDocumentInspector.info(at: destination)
                            let size = Int64(
                                (try? destination.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
                            return PDFResult(url: destination, pageCount: info?.pageCount, byteSize: size)
                        }
                        finished = try await withTaskCancellationHandler {
                            try await worker.value
                        } onCancel: {
                            worker.cancel()
                        }

                    case .docToPDF:
                        guard let docURL = docInput else { throw PDFError.invalidInput }
                        let stem = PDFOutputName.sanitizedStem(docURL.deletingPathExtension().lastPathComponent)
                        let destination = try await session.makeOutput(named: "\(stem).pdf")
                        singleOutput = destination
                        let worker = Task.detached(priority: .userInitiated) { () -> PDFResult in
                            let accessed = docURL.startAccessingSecurityScopedResource()
                            defer { if accessed { docURL.stopAccessingSecurityScopedResource() } }
                            try PDFDocumentConverter.convert(
                                input: docURL, output: destination, pageSize: docSize, progress: report)
                            let info = try? PDFDocumentInspector.info(at: destination)
                            let size = Int64(
                                (try? destination.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
                            return PDFResult(url: destination, pageCount: info?.pageCount, byteSize: size)
                        }
                        finished = try await withTaskCancellationHandler {
                            try await worker.value
                        } onCancel: {
                            worker.cancel()
                        }

                    case .split, .pdfToImages:
                        guard let inputURL = sourceURL else { throw PDFError.invalidInput }
                        let dir = URL.temporaryDirectory.appending(
                            path: "pdf-batch-\(UUID().uuidString)", directoryHint: .isDirectory)
                        batchDir = dir
                        let worker = Task.detached(priority: .userInitiated) { () -> PDFResult in
                            let accessed = inputURL.startAccessingSecurityScopedResource()
                            defer { if accessed { inputURL.stopAccessingSecurityScopedResource() } }
                            let outputs: [URL] =
                                if currentAction == .split {
                                    try PDFSplitter.split(
                                        input: inputURL, outputDirectory: dir, mode: splitMode,
                                        flattenUnsupported: flatten, progress: report)
                                } else {
                                    try PDFImageConverter.pdfToImages(
                                        input: inputURL, outputDirectory: dir, format: imageFormat, dpi: dpi,
                                        progress: report)
                                }
                            guard let first = outputs.first else { throw PDFError.invalidInput }
                            let totalBytes: Int64 = outputs.reduce(0) { sum, url in
                                sum + Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
                            }
                            return PDFResult(
                                url: first,
                                pageCount: currentAction == .split ? nil : outputs.count,
                                byteSize: totalBytes,
                                extraURLs: outputs,
                                batchDirectory: dir)
                        }
                        finished = try await withTaskCancellationHandler {
                            try await worker.value
                        } onCancel: {
                            worker.cancel()
                        }

                    default:
                        preconditionFailure("Unexpected workbench action")
                    }
                    try Task.checkCancellation()
                } catch {
                    finished = nil
                    failure = error is CancellationError ? "Cancelled." : Self.message(for: error)
                }

                if finished == nil {
                    if let singleOutput { await session.discard(singleOutput) }
                    if let batchDir {
                        await Task.detached(priority: .utility) {
                            try? FileManager.default.removeItem(at: batchDir)
                        }.value
                    }
                }
                guard let self else {
                    if let finished {
                        if let batchDir = finished.batchDirectory {
                            await Task.detached(priority: .utility) {
                                try? FileManager.default.removeItem(at: batchDir)
                            }.value
                        } else {
                            await session.discard(finished.url)
                        }
                    }
                    return
                }
                result = finished
                error = failure
                progress = nil
                processingID = nil
                if let finished {
                    recentOutputs?.record(
                        toolID: DocumentTool().id,
                        actionTitle: currentAction.title,
                        outputs: finished.allURLs,
                        inputCount: max(1, imageURLs.count)
                    )
                }
            })
        else {
            progress = nil
            error = "The app is closing."
            return
        }
        processingID = id
    }

    private func advance(to value: PDFProgress) {
        guard isWorking else { return }
        if value.completed >= (progress?.completed ?? 0) || value.total != progress?.total { progress = value }
    }

    var replaceableDocuments: [PDFDocumentItem] {
        guard replacedOriginal == nil, let evidence = result?.replacementEvidence else { return [] }
        return documents.enumerated().compactMap { index, item in
            evidence.sourceIdentities.indices.contains(index) && evidence.sourceIdentities[index] != nil ? item : nil
        }
    }

    func replaceOriginal(_ item: PDFDocumentItem) {
        guard !isWorking, replacedOriginal == nil, let result, let evidence = result.replacementEvidence,
            let index = documents.firstIndex(where: { $0.id == item.id }),
            evidence.sourceDigests.indices.contains(index),
            evidence.sourceIdentities.indices.contains(index), let sourceIdentity = evidence.sourceIdentities[index]
        else { return }
        let sourceDigest = evidence.sourceDigests[index]
        error = nil
        progress = nil
        isReplacing = true
        guard
            let id = coordinator.start({ [weak self] in
                let worker = Task.detached(priority: .userInitiated) {
                    try PDFReplacement.replace(
                        original: item.url, verifiedOutput: result.url, sourceIdentity: sourceIdentity,
                        sourceDigest: sourceDigest,
                        outputDigest: evidence.outputDigest)
                }
                do {
                    try await withTaskCancellationHandler {
                        try await worker.value
                    } onCancel: {
                        worker.cancel()
                    }
                    self?.replacedOriginal = item.name
                } catch {
                    self?.error = error is CancellationError ? "Cancelled." : error.localizedDescription
                }
                self?.isReplacing = false
                self?.processingID = nil
            })
        else {
            isReplacing = false
            error = "The app is closing."
            return
        }
        processingID = id
    }

    nonisolated static func message(for error: any Error) -> String {
        if case PDFError.password = error { return "That password didn’t unlock this PDF." }
        return error.localizedDescription
    }

    /// "Page 3 of 12", or a plain word for work without pages.
    var progressText: String {
        if isReplacing { return "Replacing…" }
        guard let progress else { return "Working…" }
        let step = min(progress.completed + 1, progress.total)
        switch action {
        case .lock: return "Locking…"
        case .compress: return "Compressing page \(step) of \(progress.total)"
        case .ocr: return "Recognizing page \(step) of \(progress.total)"
        case .organize: return "Organizing page \(step) of \(progress.total)"
        case .split: return "Splitting part \(step) of \(progress.total)"
        case .imagesToPDF: return "Adding image \(step) of \(progress.total)"
        case .pdfToImages: return "Rendering page \(step) of \(progress.total)"
        case .docToPDF: return "Converting document…"
        case .watermark: return "Watermarking page \(step) of \(progress.total)"
        case .pageNumbers: return "Numbering page \(step) of \(progress.total)"
        case .sign: return "Signing page \(step) of \(progress.total)"
        case .redact: return "Redacting page \(step) of \(progress.total)"
        default: return "Page \(step) of \(progress.total)"
        }
    }
}
