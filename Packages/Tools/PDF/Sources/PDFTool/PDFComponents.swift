import AppCore
import SwiftUI

#if canImport(AppKit)
    import AppKit
#endif

/// A short line under a file's name: "12 pages · 1.4 MB".
func pdfDetail(pageCount: Int?, byteSize: Int64) -> String {
    var parts: [String] = []
    if let pageCount, pageCount > 0 { parts.append(pageCount == 1 ? "1 page" : "\(pageCount) pages") }
    parts.append(byteSize.formatted(.byteCount(style: .file)))
    return parts.joined(separator: " · ")
}

/// A symbol and one plain sentence in a tinted rounded box: why a file can't be used, or what went wrong.
struct PDFNoticeBanner: View {
    let notice: PDFNotice

    var body: some View {
        let tint: Color = notice.kind == .warning ? .orange : .red
        Label {
            Text(notice.text).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: notice.symbol).foregroundStyle(tint)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(tint.opacity(0.12), in: .rect(cornerRadius: 12))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("pdf.notice")
    }
}

/// The chosen file: its first page, name, page count and size, with a button to pick another.
struct PDFDocumentHeader: View {
    let model: PDFToolModel
    let item: PDFDocumentItem
    var replace: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            PDFThumbnailView(
                cache: model.thumbnails, url: item.url, side: 64,
                symbol: item.info?.isLocked == true ? "lock.doc" : "doc.richtext")
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).font(.headline).lineLimit(2)
                if let info = item.info {
                    Text(pdfDetail(pageCount: info.pageCount, byteSize: info.byteSize))
                        .font(.subheadline).foregroundStyle(.secondary)
                } else {
                    Text("Reading…").font(.subheadline).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            Button("Replace…", action: replace)
                .keyboardShortcut("o")
                .disabled(model.isWorking)
        }
        .accessibilityElement(children: .contain)
    }
}

/// "About PDF Copies…", the small note at the foot of each screen.
struct PDFAboutNote: View {
    let model: PDFToolModel

    var body: some View {
        Button {
            model.showAbout()
        } label: {
            Label("About PDF Copies…", systemImage: "info.circle")
        }
        .buttonStyle(.borderless)
        .font(.footnote)
    }
}

/// One page of the grid: the thumbnail, a ring and a checkmark when picked, a badge when turned.
struct PDFPageCell: View {
    let model: PDFToolModel
    let url: URL
    let index: Int
    let side: CGFloat

    var body: some View {
        let selected = model.selection.contains(index)
        let turn = model.turn(of: index)
        let tint = model.action.color
        Button {
            #if os(macOS)
                let flags = NSEvent.modifierFlags
                model.click(index, command: flags.contains(.command), shift: flags.contains(.shift))
            #else
                model.toggle(index)
            #endif
        } label: {
            VStack(spacing: 6) {
                PDFThumbnailView(cache: model.thumbnails, url: url, page: index, side: side, turn: turn)
                    .padding(8)
                    .background(selected ? tint.opacity(0.16) : Color.clear, in: .rect(cornerRadius: 12))
                    .overlay {
                        if selected { RoundedRectangle(cornerRadius: 12).strokeBorder(tint, lineWidth: 3) }
                    }
                    .overlay(alignment: .topTrailing) {
                        if selected {
                            Image(systemName: "checkmark.circle.fill")
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(.white, tint)
                                .font(.title3)
                                .padding(4)
                        }
                    }
                    .overlay(alignment: .bottomLeading) {
                        if turn != 0 {
                            Label("\(turn)°", systemImage: "rotate.right")
                                .font(.caption2.bold())
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(.regularMaterial, in: .capsule)
                                .padding(6)
                        }
                    }
                Text("\(index + 1)").font(.caption).foregroundStyle(.secondary)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(model.pageDescription(index))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("pdf.page.\(index + 1)")
    }
}

/// The grid of pages for Extract and Rotate.
struct PDFPageGrid: View {
    let model: PDFToolModel
    let item: PDFDocumentItem
    #if os(macOS)
        private let side: CGFloat = 112
    #else
        @ScaledMetric(relativeTo: .body) private var side: CGFloat = 92
    #endif

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: side + 24), spacing: 12)], spacing: 12) {
            ForEach(0..<model.pageCount, id: \.self) { index in
                PDFPageCell(model: model, url: item.url, index: index, side: side)
            }
        }
        .accessibilityIdentifier("pdf.pages")
    }
}

/// Rotate Left and Rotate Right for the picked pages.
struct PDFRotateButtons: View {
    let model: PDFToolModel

    var body: some View {
        Button("Rotate Left", systemImage: "rotate.left") { model.turn(-90) }
            .keyboardShortcut("l")
            .disabled(model.selection.isEmpty || model.isWorking)
        Button("Rotate Right", systemImage: "rotate.right") { model.turn(90) }
            .keyboardShortcut("r")
            .disabled(model.selection.isEmpty || model.isWorking)
        Button("Reset Rotation", systemImage: "arrow.uturn.backward") { model.resetSelectedRotations() }
            #if os(iOS)
                .labelStyle(.iconOnly)
            #endif
            .disabled(!model.canResetSelectedRotations)
    }
}

/// Visual page organizer grid: select, drag to reorder, rotate or remove pages.
struct PDFOrganizeGrid: View {
    let model: PDFToolModel
    let item: PDFDocumentItem
    #if os(macOS)
        private let side: CGFloat = 112
    #else
        @ScaledMetric(relativeTo: .body) private var side: CGFloat = 92
    #endif

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: side + 28), spacing: 12)], spacing: 12) {
            ForEach(Array(model.organizedSlots.enumerated()), id: \.element.id) { position, slot in
                PDFOrganizeCell(model: model, url: item.url, slot: slot, position: position, side: side)
            }
        }
        .accessibilityIdentifier("pdf.organize.pages")
    }
}

struct PDFOrganizeCell: View {
    let model: PDFToolModel
    let url: URL
    let slot: PDFOrganizeSlot
    let position: Int
    let side: CGFloat
    @State private var isDropTargeted = false

    var body: some View {
        let selected = model.organizedSelection.contains(slot.id)
        let tint = model.action.color
        VStack(spacing: 6) {
            Button {
                #if os(macOS)
                    let flags = NSEvent.modifierFlags
                    model.clickOrganized(slot.id, command: flags.contains(.command), shift: flags.contains(.shift))
                #else
                    model.toggleOrganizedSelection(slot.id)
                #endif
            } label: {
                PDFThumbnailView(
                    cache: model.thumbnails, url: url, page: slot.sourceIndex, side: side, turn: slot.turn
                )
                .opacity(slot.isRemoved ? 0.3 : 1)
                .padding(8)
                .background(selected ? tint.opacity(0.16) : Color.clear, in: .rect(cornerRadius: 12))
                .overlay {
                    if isDropTargeted {
                        RoundedRectangle(cornerRadius: 12).strokeBorder(
                            .primary, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                    } else if selected {
                        RoundedRectangle(cornerRadius: 12).strokeBorder(tint, lineWidth: 3)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if selected {
                        Image(systemName: "checkmark.circle.fill")
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(.white, tint)
                            .font(.title3)
                            .padding(4)
                    }
                }
                .overlay(alignment: .bottomLeading) {
                    if slot.turn != 0 && !slot.isRemoved {
                        Label("\(slot.turn)°", systemImage: "rotate.right")
                            .font(.caption2.bold())
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(.regularMaterial, in: .capsule)
                            .padding(6)
                    }
                }
                .overlay {
                    if slot.isRemoved {
                        Image(systemName: "trash.slash.fill")
                            .font(.title2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .buttonStyle(.plain)
            .draggable(slot.id.uuidString)
            .dropDestination(for: String.self) { items, _ in
                guard let raw = items.first, let sourceID = UUID(uuidString: raw) else { return false }
                model.moveOrganizedSlot(sourceID, before: slot.id)
                return true
            } isTargeted: {
                isDropTargeted = $0
            }
            .contextMenu {
                Button(
                    slot.isRemoved ? "Restore Page" : "Remove Page",
                    systemImage: slot.isRemoved ? "arrow.uturn.backward" : "trash"
                ) {
                    model.toggleRemoveOrganized(slot.id)
                }
            }

            HStack(spacing: 4) {
                Text(
                    slot.sourceIndex == position
                        ? "\(slot.sourceIndex + 1)" : "\(position + 1) (was \(slot.sourceIndex + 1))"
                )
                .font(.caption)
                .foregroundStyle(slot.isRemoved ? .tertiary : .secondary)
                .strikethrough(slot.isRemoved)
                Button {
                    model.toggleRemoveOrganized(slot.id)
                } label: {
                    Image(systemName: slot.isRemoved ? "arrow.uturn.backward.circle" : "xmark.circle")
                        .font(.caption)
                        .foregroundStyle(slot.isRemoved ? tint : .secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(
                    slot.isRemoved ? "Restore page \(slot.sourceIndex + 1)" : "Remove page \(slot.sourceIndex + 1)")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(model.organizedDescription(slot: slot, position: position))
        .accessibilityIdentifier("pdf.organize.page.\(slot.sourceIndex + 1)")
    }
}

struct PDFOrganizeButtons: View {
    let model: PDFToolModel

    var body: some View {
        Button("Move Earlier", systemImage: "arrow.left") { model.moveSelectedOrganized(by: -1) }
            .disabled(!model.canMoveSelectedOrganizedEarlier)
        Button("Move Later", systemImage: "arrow.right") { model.moveSelectedOrganized(by: 1) }
            .disabled(!model.canMoveSelectedOrganizedLater)
        Button("Rotate Left", systemImage: "rotate.left") { model.rotateSelectedOrganized(-90) }
            .disabled(model.organizedSelection.isEmpty || model.isWorking)
        Button("Rotate Right", systemImage: "rotate.right") { model.rotateSelectedOrganized(90) }
            .disabled(model.organizedSelection.isEmpty || model.isWorking)
        Button("Remove", systemImage: "trash") { model.removeSelectedOrganized() }
            .disabled(model.organizedSelection.isEmpty || model.isWorking)
        Button("Reverse Order", systemImage: "arrow.up.arrow.down") { model.reverseOrganizedOrder() }
            .disabled(model.pageCount < 2 || model.isWorking)
        Button("Restore All", systemImage: "arrow.uturn.backward") { model.restoreAllOrganized() }
            .disabled(!model.hasOrganizeChanges || model.isWorking)
    }
}

/// A row of the Merge list.
struct PDFMergeRow: View {
    let model: PDFToolModel
    let item: PDFDocumentItem

    var body: some View {
        HStack(spacing: 12) {
            PDFThumbnailView(
                cache: model.thumbnails, url: item.url, side: 44,
                symbol: item.info?.isLocked == true ? "lock.doc" : "doc.richtext")
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).lineLimit(1)
                Text(item.info.map { pdfDetail(pageCount: $0.pageCount, byteSize: $0.byteSize) } ?? "Reading…")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// The finished copy: what was made, and what can be done with it.
struct PDFResultCard: View {
    let model: PDFToolModel
    let result: PDFResult
    var save: () -> Void
    var preview: () -> Void
    @State private var replacement: PDFDocumentItem?
    @State private var isConfirmingReplacement = false
    @State private var didCopyText = false

    private var savingsSummary: String? {
        guard let original = result.originalByteSize, original > 0, result.byteSize < original else { return nil }
        let percent = Int(((Double(original - result.byteSize) / Double(original)) * 100).rounded())
        let beforeText = original.formatted(.byteCount(style: .file))
        let afterText = result.byteSize.formatted(.byteCount(style: .file))
        return "\(beforeText) → \(afterText) · \(percent)% smaller"
    }

    private var recognizedWordCount: Int {
        guard let text = result.extractedText, !text.isEmpty else { return 0 }
        return text.split(whereSeparator: \.isWhitespace).count
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                PDFThumbnailView(cache: model.thumbnails, url: result.url, side: 52, symbol: "lock.doc")
                VStack(alignment: .leading, spacing: 2) {
                    if result.extraURLs.count > 1 {
                        Text("\(result.extraURLs.count) Files Ready").font(.headline)
                        Text(result.byteSize.formatted(.byteCount(style: .file)))
                            .font(.subheadline).foregroundStyle(.secondary)
                    } else {
                        Text(result.url.lastPathComponent).font(.headline).lineLimit(2)
                        Text(pdfDetail(pageCount: result.pageCount, byteSize: result.byteSize))
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    if let savingsSummary {
                        Text(savingsSummary)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.teal)
                            .monospacedDigit()
                    }
                    if result.extractedText != nil {
                        Text(
                            recognizedWordCount == 0
                                ? "No text recognized in this PDF."
                                : "\(recognizedWordCount) \(recognizedWordCount == 1 ? "word" : "words") recognized offline"
                        )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                }
            }
            Label(
                model.replacedOriginal.map { "Replaced \($0). The original is in Trash or Recently Deleted." }
                    ?? (model.error == nil ? model.action.resultSentence : "Copy ready."),
                systemImage: "checkmark.circle.fill"
            )
            .symbolRenderingMode(.multicolor)
            .font(.subheadline)
            .fixedSize(horizontal: false, vertical: true)
            if let error = model.error { Text(error).foregroundStyle(.red).font(.footnote) }
            if model.replacedOriginal == nil,
                model.action != .split, model.action != .pdfToImages,
                model.replaceableDocuments.count < model.documents.count
            {
                Text("Some originals cannot be safely identified for replacement. You can save or share the copy.")
                    .foregroundStyle(.secondary).font(.footnote)
            }
        }
    }

    var body: some View {
        Group {
            #if os(macOS)
                HStack(alignment: .center, spacing: 16) {
                    summary
                    Spacer(minLength: 16)
                    HStack {
                        Button("Save…", systemImage: "square.and.arrow.down", action: save)
                            .buttonStyle(.borderedProminent)
                            .keyboardShortcut(.return, modifiers: .command)
                        others(.titleAndIcon)
                    }
                }
            #else
                VStack(alignment: .leading, spacing: 12) {
                    summary
                    Button(action: save) {
                        Label("Save…", systemImage: "square.and.arrow.down").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    ViewThatFits(in: .horizontal) {
                        HStack { others(.titleAndIcon) }
                        HStack { others(.iconOnly) }
                    }
                }
            #endif
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("pdf.result")
        .confirmationDialog("Replace Original?", isPresented: $isConfirmingReplacement, titleVisibility: .visible) {
            Button("Replace Original", role: .destructive) {
                if let replacement { model.replaceOriginal(replacement) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            if let replacement {
                Text("Move \(replacement.name) to Trash or Recently Deleted and put the verified copy in its place?")
            }
        }
    }

    @ViewBuilder private func others<Style: LabelStyle>(_ style: Style) -> some View {
        Group {
            if let text = result.extractedText, !text.isEmpty {
                Button(
                    didCopyText ? "Copied" : "Copy Text", systemImage: didCopyText ? "checkmark" : "doc.on.clipboard"
                ) {
                    SystemPasteboard().copy(text: text)
                    didCopyText = true
                }
            }
            ShareLink(items: result.allURLs) { Label("Share", systemImage: "square.and.arrow.up") }
            if result.extraURLs.count <= 1 {
                Button("Quick Look", systemImage: "eye", action: preview)
            }
            if result.extraURLs.count <= 1, !model.replaceableDocuments.isEmpty {
                if model.replaceableDocuments.count == 1, let original = model.replaceableDocuments.first {
                    Button("Replace Original…", systemImage: "arrow.triangle.2.circlepath") {
                        replacement = original
                        isConfirmingReplacement = true
                    }
                } else {
                    Menu("Replace Original…", systemImage: "arrow.triangle.2.circlepath") {
                        ForEach(model.replaceableDocuments) { original in
                            Button(original.name) {
                                replacement = original
                                isConfirmingReplacement = true
                            }
                        }
                    }
                }
            }
            Button("Start Over", systemImage: "arrow.counterclockwise") { model.startOver() }
        }
        .buttonStyle(.bordered)
        .labelStyle(style)
    }
}

/// While a copy is made: a determinate bar, its words, and Cancel.
struct PDFProgressBar: View {
    let model: PDFToolModel

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text(model.progressText).font(.subheadline)
                ProgressView(
                    value: Double(model.progress?.completed ?? 0), total: Double(max(model.progress?.total ?? 1, 1)))
            }
            Button("Cancel", role: .cancel) { model.cancel() }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .keyboardShortcut(.cancelAction)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("pdf.progress")
    }
}

/// Interactive drawing canvas capturing normalized signature strokes.
struct PDFSignaturePad: View {
    @Binding var strokes: [[PDFNormalizedPoint]]
    @State private var activeStroke: [PDFNormalizedPoint] = []

    var body: some View {
        GeometryReader { geo in
            ZStack {
                RoundedRectangle(cornerRadius: 10)
                    .fill(.background)
                    .overlay(
                        RoundedRectangle(cornerRadius: 10)
                            .strokeBorder(.quaternary, lineWidth: 1)
                    )
                if strokes.isEmpty && activeStroke.isEmpty {
                    Text("Sign here")
                        .font(.subheadline)
                        .foregroundStyle(.tertiary)
                }
                Canvas { context, size in
                    let all = strokes + (activeStroke.isEmpty ? [] : [activeStroke])
                    for stroke in all where stroke.count >= 2 {
                        var path = Path()
                        if let first = stroke.first {
                            path.move(to: CGPoint(x: first.x * size.width, y: first.y * size.height))
                        }
                        for pt in stroke.dropFirst() {
                            path.addLine(to: CGPoint(x: pt.x * size.width, y: pt.y * size.height))
                        }
                        context.stroke(
                            path, with: .color(.primary),
                            style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
                    }
                }
            }
            .contentShape(.rect)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let w = max(geo.size.width, 1)
                        let h = max(geo.size.height, 1)
                        activeStroke.append(PDFNormalizedPoint(x: value.location.x / w, y: value.location.y / h))
                    }
                    .onEnded { _ in
                        if activeStroke.count >= 2 {
                            strokes.append(activeStroke)
                        }
                        activeStroke = []
                    }
            )
        }
    }
}
