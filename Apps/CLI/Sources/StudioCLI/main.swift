import Foundation
import StudioCLIKit

@main
struct StudioCLIApp {
    static func main() async {
        do {
            let command = try CLIParser.parse(Array(CommandLine.arguments.dropFirst()))
            let output = try await CLIRunner.execute(command)
            print(output)
        } catch {
            FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
            exit(1)
        }
    }
}
