import AppUI
import Convert
import struct LocalLibrary.LibraryItem
import MediaEngine
import SwiftUI

struct VideoActionSection: View {
    @Binding var options: VideoActionOptions
    let items: [LibraryItem]
    let isPhotos: Bool
    let usesCopyDestination: Bool

    private let speedRates: [Double] = [0.5, 1.5, 2.0, 4.0]
    private let frameCounts: [Int] = [5, 10, 20, 30]

    var body: some View {
        Section("Video Action") {
            Picker("Action", selection: $options.mode) {
                ForEach(VideoActionOptions.Mode.allCases) { Text($0.title).tag($0) }
            }
            .onChange(of: options.mode) { _, mode in
                if mode == .trim, let shortest = items.map(\.duration).filter({ $0 > 0 }).min() {
                    options.startSeconds = 0
                    options.endSeconds = shortest
                }
            }
            if options.mode == .trim {
                TextField("Start (seconds)", value: $options.startSeconds, format: .number)
                TextField("End (seconds)", value: $options.endSeconds, format: .number)
                Text("The copy uses the same compressed video and may need to align to source samples.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if options.mode == .gif {
                Picker("Format", selection: $options.gif.format) {
                    ForEach(GIFOptions.AnimatedFormat.allCases) { Text($0.title).tag($0) }
                }
                Picker("Frame Rate", selection: $options.gif.frameRate) {
                    ForEach(GIFOptions.FrameRate.allCases) { Text($0.title).tag($0) }
                }
                Picker("Maximum Width", selection: $options.gif.width) {
                    ForEach(GIFOptions.Width.allCases) { Text($0.title).tag($0) }
                }
                if items.count == 1, let item = items.first, item.pixelSize.width > 0, item.pixelSize.height > 0,
                    let estimate = options.gif.estimatedBytes(
                        duration: item.duration, sourceWidth: Int(item.pixelSize.width),
                        sourceHeight: Int(item.pixelSize.height))
                {
                    Text("Rough estimate: \(ByteFormat.string(estimate)); actual size varies with the video.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if options.mode == .speed {
                Picker("Speed", selection: $options.speedRate) {
                    ForEach(speedRates, id: \.self) { rate in
                        Text("\(String(format: "%.2gx", rate))").tag(rate)
                    }
                }
            }
            if options.mode == .extractFrames {
                Picker("Frame Count", selection: $options.frameCount) {
                    ForEach(frameCounts, id: \.self) { count in
                        Text("\(count) frames").tag(count)
                    }
                }
                Picker("Image Format", selection: $options.frameFormat) {
                    ForEach(MediaFrameExtractor.ImageFormat.allCases) { Text($0.title).tag($0) }
                }
            }
            if options.mode != .convert {
                Text("Creates a separate copy. \(options.lossDescriptions.joined(separator: ", ")) won't be included.")
                    .font(.caption).foregroundStyle(.secondary)
                if !usesCopyDestination {
                    Text(
                        isPhotos
                            ? "Choose a folder to save this copy." : "Choose a destination other than Replace Original."
                    )
                    .font(.caption).foregroundStyle(.orange)
                }
                if items.contains(where: \.isImage) {
                    Text("Select videos only for this action.")
                        .font(.caption).foregroundStyle(.orange)
                }
                if !options.isValid
                    || (options.mode == .trim && items.contains { $0.duration > 0 && options.endSeconds > $0.duration })
                {
                    Text("Choose a valid range within every selected video.")
                        .font(.caption).foregroundStyle(.orange)
                }
            }
        }
    }
}
