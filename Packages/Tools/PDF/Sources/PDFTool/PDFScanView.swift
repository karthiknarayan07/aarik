#if os(iOS)
    import AVFoundation
    import AppCore
    import ImageIO
    import Observation
    import QuickLook
    import SwiftUI
    import UIKit
    import UniformTypeIdentifiers
    import VisionKit

    @MainActor
    @Observable
    final class PDFScanModel {
        private(set) var result: PDFResult?
        private(set) var isWorking = false
        private(set) var completedPages = 0
        private(set) var totalPages = 0
        var error: String?
        private let session: PDFOutputSession
        @ObservationIgnored private var task: Task<Void, Never>?

        init(session: PDFOutputSession = .shared) { self.session = session }

        var progressFraction: Double {
            guard totalPages > 0 else { return 0 }
            return min(max(Double(completedPages) / Double(totalPages), 0), 1)
        }

        func accept(_ scan: VNDocumentCameraScan) {
            guard !isWorking, result == nil else { return }
            isWorking = true
            completedPages = 0
            totalPages = scan.pageCount
            error = nil
            task = Task {
                var output: URL?
                var writer: PDFScanWriter?
                do {
                    let url = try await session.makeOutput(named: "Scan.pdf")
                    output = url
                    let created = try await Task.detached(priority: .userInitiated) {
                        try PDFScanWriter(output: url)
                    }.value
                    writer = created
                    for index in 0..<scan.pageCount {
                        try Task.checkCancellation()
                        let page = scan.imageOfPage(at: index)
                        guard let image = page.cgImage else { throw PDFScanError.write }
                        try await created.append(image, orientation: page.imageOrientation.pdfOrientation)
                        completedPages = index + 1
                    }
                    try Task.checkCancellation()
                    try await created.finish()
                    try Task.checkCancellation()
                    let size = try await Task.detached(priority: .utility) {
                        try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                    }.value
                    result = PDFResult(url: url, pageCount: scan.pageCount, byteSize: Int64(size))
                } catch {
                    await writer?.cancel()
                    if let output { await session.discard(output) }
                    if !(error is CancellationError) { self.error = "The scan could not be saved. Please try again." }
                }
                isWorking = false
                completedPages = 0
                totalPages = 0
                task = nil
            }
        }

        func cancel() { task?.cancel() }

        func discard() {
            guard let result, !isWorking else { return }
            self.result = nil
            Task { await session.discard(result.url) }
        }

        func resetForReentry() {
            task?.cancel()
            task = nil
            isWorking = false
            completedPages = 0
            totalPages = 0
            error = nil
            if let result {
                self.result = nil
                Task { await session.discard(result.url) }
            }
        }
    }

    private extension UIImage.Orientation {
        var pdfOrientation: CGImagePropertyOrientation {
            switch self {
            case .up: .up
            case .down: .down
            case .left: .left
            case .right: .right
            case .upMirrored: .upMirrored
            case .downMirrored: .downMirrored
            case .leftMirrored: .leftMirrored
            case .rightMirrored: .rightMirrored
            @unknown default: .up
            }
        }
    }

    struct PDFScanView: View {
        @Bindable var model: PDFScanModel
        @Environment(\.studioDensity) private var density
        @Environment(\.studioToast) private var studioToast
        @State private var showCamera = false
        @State private var showExport = false
        @State private var showDiscard = false
        @State private var preview: URL?

        var body: some View {
            Group {
                if let result = model.result {
                    scanReadyView(result)
                } else if model.isWorking {
                    buildingProgressView
                } else {
                    ContentUnavailableView {
                        Label("Scan a Document", systemImage: "doc.viewfinder")
                    } description: {
                        Text("Scan paper pages and save them as a PDF on this device.")
                    } actions: {
                        Button("Scan Document") {
                            StudioHaptics.lightImpact()
                            openCamera()
                        }
                        .buttonStyle(.borderedProminent)
                        if let error = model.error {
                            PDFNoticeBanner(notice: PDFNotice(kind: .failure, text: error))
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle("Scan Document")
            .safeAreaBar(edge: .bottom) {
                if let result = model.result, !model.isWorking {
                    scanResultBar(result)
                        .padding(.horizontal, density.cardPadding)
                        .padding(.vertical, density.rowVerticalPadding + 2)
                }
            }
            .sheet(isPresented: $showCamera) {
                PDFDocumentCamera(
                    completed: { scan in
                        showCamera = false
                        model.accept(scan)
                    },
                    cancelled: { showCamera = false },
                    failed: {
                        showCamera = false
                        model.error = "The scanner couldn’t open. Please try again."
                    }
                )
                .ignoresSafeArea()
            }
            .fileExporter(
                isPresented: $showExport, document: PDFCopyDocument(url: model.result?.url), contentType: .pdf,
                defaultFilename: "Scan"
            ) { result in
                switch result {
                case .success(let url):
                    StudioHaptics.success()
                    studioToast?.show(
                        "Saved \(url.lastPathComponent)",
                        systemImage: "checkmark.circle.fill",
                        tint: .green
                    )
                case .failure(let error):
                    if (error as? CocoaError)?.code != .userCancelled {
                        model.error = "The scan could not be saved: \(error.localizedDescription)"
                    }
                }
            }
            .onChange(of: model.result) { _, newResult in
                guard newResult != nil else { return }
                StudioHaptics.success()
                studioToast?.show("Scanned PDF ready", systemImage: "checkmark.circle.fill", tint: .green)
            }
            .quickLookPreview($preview)
            .confirmationDialog("Discard this scan?", isPresented: $showDiscard) {
                Button("Discard Scan", role: .destructive) {
                    StudioHaptics.selection()
                    model.discard()
                    studioToast?.show("Scan discarded", systemImage: "trash", tint: .secondary)
                }
                Button("Keep Scan", role: .cancel) {}
            } message: {
                Text("Save or share the scan first if you want to keep it.")
            }
        }

        private var buildingProgressView: some View {
            let percent = Int((model.progressFraction * 100).rounded())
            return VStack {
                Spacer(minLength: 16)
                VStack(spacing: 14) {
                    Image(systemName: "doc.viewfinder")
                        .font(.largeTitle)
                        .foregroundStyle(.tint)
                        .accessibilityHidden(true)

                    Text("Building searchable PDF…")
                        .font(.headline)

                    if model.totalPages > 0 {
                        let step = min(model.completedPages + 1, model.totalPages)
                        VStack(spacing: 6) {
                            HStack {
                                Text("Page \(step) of \(model.totalPages)")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Text("\(percent)%")
                                    .font(.caption.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            ProgressView(value: model.progressFraction)
                                .progressViewStyle(.linear)
                        }
                    } else {
                        ProgressView()
                            .progressViewStyle(.linear)
                    }

                    Button("Cancel", role: .cancel) { model.cancel() }
                        .buttonStyle(.bordered)
                }
                .padding(density.cardPadding + 4)
                .frame(maxWidth: 420)
                .studioGlassSurface(cornerRadius: density.cardCornerRadius)
                .padding(density.cardPadding)
                Spacer(minLength: 16)
            }
        }

        private func scanReadyView(_ result: PDFResult) -> some View {
            ScrollView {
                VStack(alignment: .leading, spacing: density.sectionSpacing) {
                    VStack(alignment: .leading, spacing: 10) {
                        Label("Scanned PDF Ready", systemImage: "checkmark.circle.fill")
                            .font(.headline)
                            .foregroundStyle(.green)

                        Text(pdfDetail(pageCount: result.pageCount, byteSize: result.byteSize))
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(.secondary)

                        Text("Save to Files, share, preview with Quick Look, or continue in another tool below.")
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        HStack(spacing: 10) {
                            Button("Quick Look", systemImage: "eye") {
                                StudioHaptics.selection()
                                preview = result.url
                            }
                            .buttonStyle(.bordered)

                            Button("Discard Scan", systemImage: "trash", role: .destructive) {
                                showDiscard = true
                            }
                            .buttonStyle(.bordered)
                        }
                        .controlSize(.small)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(density.cardPadding)
                    .studioGlassSurface(cornerRadius: density.cardCornerRadius, tint: .green)

                    if let error = model.error {
                        PDFNoticeBanner(notice: PDFNotice(kind: .failure, text: error))
                    }
                }
                .padding(density.cardPadding)
            }
        }

        private func scanResultBar(_ result: PDFResult) -> some View {
            StudioResultBar(
                title: result.url.lastPathComponent,
                subtitle: pdfDetail(pageCount: result.pageCount, byteSize: result.byteSize),
                tint: .green,
                outputURLs: [result.url]
            ) {
                Button("Save to Files…", systemImage: "square.and.arrow.down") {
                    StudioHaptics.selection()
                    showExport = true
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                ShareLink(item: result.url) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }

        private func openCamera() {
            guard VNDocumentCameraViewController.isSupported else {
                model.error = "Document scanning is not available on this device."
                return
            }
            Task {
                let allowed = await AVCaptureDevice.requestAccess(for: .video)
                if allowed {
                    showCamera = true
                } else {
                    model.error = "Allow camera access in Settings to scan a document."
                }
            }
        }
    }

    private struct PDFDocumentCamera: UIViewControllerRepresentable {
        let completed: (VNDocumentCameraScan) -> Void
        let cancelled: () -> Void
        let failed: () -> Void

        func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

        func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
            let controller = VNDocumentCameraViewController()
            controller.delegate = context.coordinator
            return controller
        }

        func updateUIViewController(_ controller: VNDocumentCameraViewController, context: Context) {}

        @MainActor
        final class Coordinator: NSObject, @preconcurrency VNDocumentCameraViewControllerDelegate {
            let parent: PDFDocumentCamera
            init(parent: PDFDocumentCamera) { self.parent = parent }
            func documentCameraViewController(
                _ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan
            ) { parent.completed(scan) }
            func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) {
                parent.cancelled()
            }
            func documentCameraViewController(
                _ controller: VNDocumentCameraViewController, didFailWithError error: any Error
            ) { parent.failed() }
        }
    }
#endif
