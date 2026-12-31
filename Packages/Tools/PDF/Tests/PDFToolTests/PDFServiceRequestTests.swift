import Foundation
import Testing

@testable import PDFTool

private func scratch() throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

struct PDFServiceRequestTests {
    @Test func keepsOnlyPDFsInOrder() throws {
        let dir = try scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let first = dir.appending(path: "a.pdf")
        let second = dir.appending(path: "B.PDF")
        let text = dir.appending(path: "notes.txt")
        let folder = dir.appending(path: "Folder.pdf", directoryHint: .isDirectory)
        for url in [first, second, text] { try Data("x".utf8).write(to: url) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let result = PDFServiceRequest.make(urls: [text, second, folder, first], userData: "merge")
        #expect(try result.get() == PDFServiceRequest(action: .merge, urls: [second, first]))
    }

    @Test func singleFileActionsKeepTheFirstPDF() throws {
        let urls = [URL(filePath: "/tmp/one.pdf"), URL(filePath: "/tmp/two.pdf")]
        for action in PDFAction.allCases where !action.takesSeveralFiles && action != .docToPDF {
            let request = try PDFServiceRequest.make(urls: urls, userData: action.rawValue).get()
            #expect(request.action == action)
            #expect(request.urls == [urls[0]])
        }
        let docURLs = [URL(filePath: "/tmp/notes.md"), URL(filePath: "/tmp/two.md")]
        let docReq = try PDFServiceRequest.make(urls: docURLs, userData: PDFAction.docToPDF.rawValue).get()
        #expect(docReq.action == .docToPDF)
        #expect(docReq.urls == [docURLs[0]])
    }

    @Test func failsWithoutPDFsOrWithAnUnknownAction() {
        let pdf = URL(filePath: "/tmp/one.pdf")
        #expect(PDFServiceRequest.make(urls: [URL(filePath: "/tmp/a.txt")], userData: "lock") == .failure(.noPDFs))
        #expect(PDFServiceRequest.make(urls: [], userData: "lock") == .failure(.noPDFs))
        #expect(PDFServiceRequest.make(urls: [pdf], userData: nil) == .failure(.unknownAction))
        #expect(PDFServiceRequest.make(urls: [pdf], userData: "shred") == .failure(.unknownAction))
        #expect(!PDFServiceRequest.Failure.noPDFs.message.isEmpty)
    }

    @Test func ignoresNonFileURLs() throws {
        let web = try #require(URL(string: "https://example.com/a.pdf"))
        #expect(PDFServiceRequest.pdfs(in: [web]).isEmpty)
    }

    @MainActor @Test func workspaceHandsFilesToTheActionsScreen() throws {
        let dir = try scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let defaults = try #require(UserDefaults(suiteName: "PDFToolTests-\(UUID().uuidString)"))
        let workspace = PDFWorkspace(
            coordinator: PDFWorkCoordinator(),
            session: PDFOutputSession(store: PDFTemporaryStore(root: dir.appending(path: "work"))),
            consent: PDFConsent(defaults: defaults))
        let url = dir.appending(path: "missing.pdf")
        workspace.receive(PDFServiceRequest(action: .lock, urls: [url]))
        #expect(workspace.model(for: .lock).documents.map(\.url) == [url])
        #expect(workspace.model(for: .unlock).documents.isEmpty)
    }
}

#if os(macOS)
    /// The Info.plist's Services entries and `PDFAction` must not drift apart: one entry per action, on by default.
    struct PDFServicesPlistTests {
        private func entries() throws -> [[String: Any]] {
            // Packages/Tools/PDF/Tests/PDFToolTests/<this file>, six levels below the repository root.
            var root = URL(filePath: #filePath)
            for _ in 0..<6 { root.deleteLastPathComponent() }
            let data = try Data(contentsOf: root.appending(path: "Apps/macOS/Info.plist"))
            let plist = try #require(
                try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
            return try #require(plist["NSServices"] as? [[String: Any]])
        }

        @Test func everyActionHasOneServiceEntry() throws {
            let services = try entries().filter { ($0["NSMessage"] as? String) == "performPDFAction" }
            for action in PDFAction.allCases {
                let matches = services.filter { ($0["NSUserData"] as? String) == action.rawValue }
                #expect(matches.count == 1, "\(action) needs exactly one Services entry")
                let entry = try #require(matches.first)
                let menu = entry["NSMenuItem"] as? [String: String]
                #expect(menu?["default"] == action.serviceTitle)
                let expectedTypes: [String] =
                    switch action {
                    case .imagesToPDF: ["public.image"]
                    case .docToPDF: ["public.plain-text", "public.rtf", "public.html"]
                    case .batchOCR: ["com.adobe.pdf", "public.image"]
                    default: ["com.adobe.pdf"]
                    }
                #expect(entry["NSSendFileTypes"] as? [String] == expectedTypes)
                #expect((entry["NSRequiredContext"] as? [String: Any])?.isEmpty == true)
                #expect(entry["NSPortName"] as? String == "$(PRODUCT_NAME)")
            }
            #expect(services.count == PDFAction.allCases.count)
        }
    }
#endif
