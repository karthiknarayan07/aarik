import AppKit
import PDFTool
import QuickRunService

/// The Services menu items (`NSServices` in Info.plist). "Shrink Media" (message `shrinkVideos`) converts the movies
/// and images on the service pasteboard in the background, like a Dock drop on a windowless app. The PDF items
/// (message `performPDFAction`, the action in `NSUserData`) bring the window forward on that action's page.
@MainActor
final class ServiceProvider: NSObject {
    private let receive: ([URL]) -> Void
    private let receivePDF: (PDFServiceRequest) -> Void

    /// `receive` gets the media and `receivePDF` the PDF request; the delegate holds them until launch finishes when
    /// the service started the app.
    init(receive: @escaping ([URL]) -> Void, receivePDF: @escaping (PDFServiceRequest) -> Void) {
        self.receive = receive
        self.receivePDF = receivePDF
    }

    @objc func shrinkVideos(
        _ pasteboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>
    ) {
        let media = MovieDropFilter.media(on: pasteboard)
        guard !media.isEmpty else {
            error.pointee = "No supported videos or images were selected." as NSString
            return
        }
        receive(media)
    }

    @objc func performPDFAction(
        _ pasteboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>
    ) {
        let urls =
            pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        switch PDFServiceRequest.make(urls: urls, userData: userData) {
        case .success(let request): receivePDF(request)
        case .failure(let failure): error.pointee = failure.message as NSString
        }
    }
}
