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
                .disabled(model.isWorking || model.result != nil)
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

    private var summary: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                PDFThumbnailView(cache: model.thumbnails, url: result.url, side: 52, symbol: "lock.doc")
                VStack(alignment: .leading, spacing: 2) {
                    Text(result.url.lastPathComponent).font(.headline).lineLimit(2)
                    Text(pdfDetail(pageCount: result.pageCount, byteSize: result.byteSize))
                        .font(.subheadline).foregroundStyle(.secondary)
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
            if model.replacedOriginal == nil, model.replaceableDocuments.count < model.documents.count {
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
            ShareLink(item: result.url) { Label("Share", systemImage: "square.and.arrow.up") }
            Button("Quick Look", systemImage: "eye", action: preview)
            if !model.replaceableDocuments.isEmpty {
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
            Button("Cancel") { model.cancel() }
                .keyboardShortcut(.cancelAction)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("pdf.progress")
    }
}
