import CoreGraphics
import Foundation
import PDFKit

// Generated two-page PDF used only by the Simulator's document-picker tests.
let destination = URL(filePath: CommandLine.arguments[1])
let password = CommandLine.arguments.dropFirst(2).first
var bounds = CGRect(x: 0, y: 0, width: 200, height: 200)
guard let context = CGContext(destination as CFURL, mediaBox: &bounds, nil) else {
    fatalError("Could not create the PDF fixture")
}
for index in 0..<2 {
    context.beginPDFPage(nil)
    context.setFillColor(
        CGColor(red: index == 0 ? 0.2 : 0.8, green: 0.4, blue: index == 0 ? 0.8 : 0.2, alpha: 1))
    context.fill(CGRect(x: 20, y: 20, width: 120, height: 120))
    context.endPDFPage()
}
context.closePDF()

if let password, !password.isEmpty {
    guard let doc = PDFDocument(url: destination),
        doc.write(to: destination, withOptions: [.userPasswordOption: password, .ownerPasswordOption: password])
    else {
        fatalError("Could not encrypt the PDF fixture")
    }
}
