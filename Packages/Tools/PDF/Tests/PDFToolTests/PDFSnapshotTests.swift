#if os(macOS)
    import AppKit
    import Foundation
    import SwiftUI
    import Testing
    @testable import PDFTool

    /// Renders the Mac screens to PNGs for a visual check, without showing a window. Runs only when
    /// `PDF_SNAPSHOT_DIR` names a folder: `PDF_SNAPSHOT_DIR=/tmp/shots swift test --filter PDFSnapshotTests`.
    @MainActor
    struct PDFSnapshotTests {
        private static func makeFixture(at url: URL, pages: Int, hue: Double) throws {
            var box = CGRect(x: 0, y: 0, width: 420, height: 560)
            let context = try #require(CGContext(url as CFURL, mediaBox: &box, nil))
            for index in 0..<pages {
                context.beginPDFPage(nil)
                let color = NSColor(
                    hue: (hue + Double(index) * 0.07).truncatingRemainder(dividingBy: 1), saturation: 0.45,
                    brightness: 0.95, alpha: 1)
                context.setFillColor(color.cgColor)
                context.fill(CGRect(x: 0, y: 380, width: 420, height: 180))
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
                ("Page \(index + 1)" as NSString).draw(
                    at: CGPoint(x: 36, y: 440),
                    withAttributes: [.font: NSFont.boldSystemFont(ofSize: 44), .foregroundColor: NSColor.white])
                for line in 0..<9 {
                    NSColor.lightGray.setFill()
                    CGRect(x: 36, y: 330 - CGFloat(line) * 28, width: line % 3 == 2 ? 200 : 340, height: 8).fill()
                }
                NSGraphicsContext.restoreGraphicsState()
                context.endPDFPage()
            }
            context.closePDF()
        }

        private func snapshot<Content: View>(_ view: Content, size: CGSize, to url: URL, dark: Bool = false)
            async throws
        {
            let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
            host.frame = CGRect(origin: .zero, size: size)
            host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
            window.appearance = host.appearance
            window.contentView = host
            for _ in 0..<12 {
                host.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(150))
            }
            let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            let png = try #require(rep.representation(using: .png, properties: [:]))
            try png.write(to: url)
        }

        @Test func rendersTheMacScreens() async throws {
            guard let folder = ProcessInfo.processInfo.environment["PDF_SNAPSHOT_DIR"] else { return }
            let out = URL(filePath: folder, directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
            let work = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: work) }
            let report = work.appending(path: "Quarterly Report.pdf")
            let appendix = work.appending(path: "Appendix.pdf")
            try Self.makeFixture(at: report, pages: 12, hue: 0.58)
            try Self.makeFixture(at: appendix, pages: 4, hue: 0.05)
            let defaults = UserDefaults(suiteName: "PDFSnapshot-\(UUID().uuidString)")!
            let consent = PDFConsent(defaults: defaults)
            consent.acknowledge()
            let workspace = PDFWorkspace(
                coordinator: PDFWorkCoordinator(),
                session: PDFOutputSession(store: PDFTemporaryStore(root: work.appending(path: "copies"))),
                consent: consent)
            let size = CGSize(width: 820, height: 640)

            try await snapshot(PDFOverviewView(), size: size, to: out.appending(path: "mac-overview.png"))
            try await snapshot(
                PDFActionView(workspace: workspace, action: .extract), size: size,
                to: out.appending(path: "mac-empty.png"))

            let extract = workspace.model(for: .extract)
            extract.add([report])
            for _ in 0..<100 where extract.isReading { try await Task.sleep(for: .milliseconds(30)) }
            for index in [1, 2, 3, 7] { extract.click(index, command: true, shift: false) }
            try await snapshot(
                PDFActionView(workspace: workspace, action: .extract), size: size,
                to: out.appending(path: "mac-extract.png"))

            let rotate = workspace.model(for: .rotate)
            rotate.add([report])
            for _ in 0..<100 where rotate.isReading { try await Task.sleep(for: .milliseconds(30)) }
            rotate.click(0, command: false, shift: false)
            rotate.click(2, command: false, shift: true)
            rotate.turn(90)
            try await snapshot(
                PDFActionView(workspace: workspace, action: .rotate), size: size,
                to: out.appending(path: "mac-rotate.png"))

            let merge = workspace.model(for: .merge)
            merge.add([report, appendix])
            for _ in 0..<100 where merge.isReading { try await Task.sleep(for: .milliseconds(30)) }
            try await snapshot(
                PDFActionView(workspace: workspace, action: .merge), size: size,
                to: out.appending(path: "mac-merge.png"))

            let lock = workspace.model(for: .lock)
            lock.add([report])
            for _ in 0..<100 where lock.isReading { try await Task.sleep(for: .milliseconds(30)) }
            lock.password = "open sesame"
            lock.confirmation = "open sesame"
            try await snapshot(
                PDFActionView(workspace: workspace, action: .lock), size: size,
                to: out.appending(path: "mac-lock.png"))
            lock.start()
            for _ in 0..<200 where lock.result == nil { try await Task.sleep(for: .milliseconds(30)) }
            try await snapshot(
                PDFActionView(workspace: workspace, action: .lock), size: size,
                to: out.appending(path: "mac-result.png"))
            await workspace.cancelAllAndWait()
        }
    }
#endif
