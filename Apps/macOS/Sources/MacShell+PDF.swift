import AppCore
import PDFTool

extension MacShell {
    /// A PDF action from Finder's Services menu: the window comes forward on that action's page with the files
    /// already added.
    func openPDF(_ request: PDFServiceRequest) {
        pdf.receive(request)
        requestedToolRoute = MacToolRoute(toolID: DocumentTool().id, page: request.action.id)
        showMainWindow()
    }
}
