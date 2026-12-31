#if os(iOS)
    import AVFoundation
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
        var error: String?
        private let session: PDFOutputSession
        @ObservationIgnored private var task: Task<Void, Never>?

        init(session: PDFOutputSession = .shared) { self.session = session }

        func accept(_ scan: VNDocumentCameraScan) {
            guard !isWorking, result == nil else { return }
            isWorking = true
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
                task = nil
            }
        }

        func cancel() { task?.cancel() }

        func discard() {
            guard let result, !isWorking else { return }
            self.result = nil
            Task { await session.discard(result.url) }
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
        @State private var showCamera = false
        @State private var showExport = false
        @State private var showDiscard = false
        @State private var preview: URL?

        var body: some View {
            Group {
                if let result = model.result {
                    VStack(alignment: .leading, spacing: 16) {
                        Label("Scan ready", systemImage: "checkmark.circle.fill").font(.headline)
                        Text(pdfDetail(pageCount: result.pageCount, byteSize: result.byteSize))
                            .foregroundStyle(.secondary)
                        Button("Save…", systemImage: "square.and.arrow.down") { showExport = true }
                            .buttonStyle(.borderedProminent)
                        ShareLink(item: result.url)
                        Button("Quick Look", systemImage: "eye") { preview = result.url }
                        Button("Discard Scan", systemImage: "trash", role: .destructive) { showDiscard = true }
                        if let error = model.error { Text(error).foregroundStyle(.red) }
                    }
                    .padding()
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                } else if model.isWorking {
                    VStack(spacing: 16) {
                        ProgressView("Preparing PDF…")
                        Button("Cancel") { model.cancel() }
                    }
                } else {
                    ContentUnavailableView {
                        Label("Scan a Document", systemImage: "doc.viewfinder")
                    } description: {
                        Text("Scan paper pages and save them as a PDF on this device.")
                    } actions: {
                        Button("Scan Document") { openCamera() }.buttonStyle(.borderedProminent)
                        if let error = model.error { Text(error).foregroundStyle(.red) }
                    }
                }
            }
            .navigationTitle("Scan Document")
            .sheet(isPresented: $showCamera) {
                PDFDocumentCamera(
                    completed: { scan in
                        showCamera = false; model.accept(scan)
                    },
                    cancelled: { showCamera = false },
                    failed: {
                        showCamera = false; model.error = "The scanner couldn’t open. Please try again."
                    }
                )
                .ignoresSafeArea()
            }
            .fileExporter(
                isPresented: $showExport, document: PDFCopyDocument(url: model.result?.url), contentType: .pdf,
                defaultFilename: "Scan"
            ) { result in
                if case .failure(let error) = result, (error as? CocoaError)?.code != .userCancelled {
                    model.error = "The scan could not be saved: \(error.localizedDescription)"
                }
            }
            .quickLookPreview($preview)
            .confirmationDialog("Discard this scan?", isPresented: $showDiscard) {
                Button("Discard Scan", role: .destructive) { model.discard() }
                Button("Keep Scan", role: .cancel) {}
            } message: {
                Text("Save or share the scan first if you want to keep it.")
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
