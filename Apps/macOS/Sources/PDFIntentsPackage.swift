import AppIntents
import AudioTool
import PDFTool

struct AppPDFIntentsPackage: AppIntentsPackage {
    static var includedPackages: [any AppIntentsPackage.Type] { [PDFIntentsPackage.self, AudioIntentsPackage.self] }
}
