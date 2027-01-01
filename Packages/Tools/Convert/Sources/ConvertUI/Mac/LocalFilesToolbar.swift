import Convert
import LocalLibrary
import SwiftUI

/// Primary conversion actions shown on every Convert page.
struct ConvertPrimaryToolbar: ToolbarContent {
    let model: ConvertModel

    var body: some ToolbarContent {
        if !model.queuedJobs.isEmpty, model.selection != .queue {
            ToolbarItem(id: "convert.queueStatus", placement: .primaryAction) {
                Button {
                    model.showQueue()
                } label: {
                    HStack(spacing: 6) {
                        if let progress = model.activeRunningProgress {
                            ProgressView(value: progress)
                                .progressViewStyle(.circular)
                                .controlSize(.mini)
                            Text("\(Int((progress * 100).rounded()))%")
                                .font(.caption.weight(.semibold))
                                .monospacedDigit()
                        } else if model.isQueuePaused || model.queuePause.isPaused {
                            Image(systemName: "pause.circle.fill")
                                .foregroundStyle(.orange)
                            Text("\(model.queuedJobs.count)")
                                .font(.caption.weight(.semibold))
                                .monospacedDigit()
                        } else {
                            Image(systemName: "clock.fill")
                                .foregroundStyle(.blue)
                            Text("Queue \(model.queuedJobs.count)")
                                .font(.caption.weight(.semibold))
                                .monospacedDigit()
                        }
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                }
                .buttonStyle(.bordered)
                .help(model.activeQueueSummaryText ?? "Open Queue")
                .accessibilityLabel(model.activeQueueSummaryText ?? "Open Queue")
            }
        }
        ToolbarItem(id: "convert.compress", placement: .primaryAction) {
            Button("Compress…", systemImage: "rectangle.compress.vertical") {
                model.presentCompress()
            }
            .disabled(!model.canAddSelectionToQueue || model.videoActionOptions.mode != .convert)
            .help("Compress the selected videos without changing resolution")
        }
        // The inspector's main action sits in the toolbar, as Xcode and Photos put theirs. ⌘⏎ belongs to the
        // Queue menu's item of the same name.
        ToolbarItem(id: "convert.addToQueue", placement: .primaryAction) {
            Button {
                model.requestAddSelectionToQueue()
            } label: {
                if model.isPreparingToQueue {
                    HStack(spacing: 6) {
                        ProgressView()
                            .controlSize(.small)
                        Text("Preparing…")
                    }
                } else {
                    Label(model.toolbarAddToQueueTitle, systemImage: "plus")
                }
            }
            .buttonStyle(.glassProminent)
            .disabled(!model.canAddSelectionToQueue || model.isPreparingToQueue)
            .help(
                model.isPreparingToQueue
                    ? "Checking selected items before adding to the queue"
                    : "Add the selected videos to the queue (⌘⏎)"
            )
        }
    }
}

/// Page-specific Convert toolbar items, kept in one flat builder under the root window toolbar.
struct ConvertPageToolbar: ToolbarContent {
    let model: ConvertModel
    let destination: VideoPage?

    var body: some ToolbarContent {
        if destination == .photosVideos {
            PhotosPageToolbar(model: model)
        } else if destination?.showsLibrary == true {
            LocalFilesPageToolbar(model: model)
        } else if destination == .queue {
            QueuePageToolbar(model: model)
        } else if destination == .failed {
            FailedPageToolbar(model: model)
        }
    }
}

private struct PhotosPageToolbar: ToolbarContent {
    let model: ConvertModel

    var body: some ToolbarContent {
        if model.photos.authorization.allowsReading {
            GridToolbar(browser: model.photosBrowser, scope: "photos")
            if model.assistant.photosSearch.isVisible {
                ToolbarItem(id: "convert.photos.ask", placement: .primaryAction) {
                    AskInPlainWordsButton(
                        search: model.assistant.photosSearch, browser: model.photosBrowser,
                        sidebarBadge: nil, shrunkIDs: nil)
                }
            }
        }
    }
}

private struct LocalFilesPageToolbar: ToolbarContent {
    let model: ConvertModel

    var body: some ToolbarContent {
        LocalFilesToolbar(model: model)
        if model.assistant.localSearch.isVisible {
            ToolbarItem(id: "convert.local.ask", placement: .primaryAction) {
                AskInPlainWordsButton(
                    search: model.assistant.localSearch, browser: model.browser,
                    sidebarBadge: model.badgeFilter, shrunkIDs: { model.shrunkIDs(in: model.browser) })
            }
        }
    }
}

private struct QueuePageToolbar: ToolbarContent {
    let model: ConvertModel

    var body: some ToolbarContent {
        ToolbarItem(id: "convert.queue.pauseResume", placement: .primaryAction) { PauseResumeButton(model: model) }
        ToolbarItem(id: "convert.queue.cancelAll", placement: .primaryAction) {
            Button("Cancel All…", systemImage: "xmark.circle") { model.isConfirmingCancelAll = true }
                .disabled(model.queuedJobs.isEmpty)
                .help("Empty the queue and stop the current conversion")
        }
    }
}

private struct FailedPageToolbar: ToolbarContent {
    let model: ConvertModel

    var body: some ToolbarContent {
        ToolbarItem(id: "convert.failed.retryAll", placement: .primaryAction) {
            Button("Retry All", systemImage: "arrow.clockwise") { model.retryAllFailed() }
                .disabled(model.failedJobs.isEmpty)
                .help("Put every failed video back in the queue")
        }
    }
}

/// The Local Files toolbar: Group By, Share, Filter and Sort, then Add Files.
struct LocalFilesToolbar: ToolbarContent {
    let model: ConvertModel
    @Bindable private var browser: LibraryBrowser

    init(model: ConvertModel) {
        self.model = model
        self.browser = model.browser
    }

    var body: some ToolbarContent {
        GridToolbar(browser: browser, shareURLs: model.shareURLs, scope: "local")
        ToolbarItem(id: "convert.local.addFiles", placement: .primaryAction) {
            Button {
                model.isImporterPresented = true
            } label: {
                Label("Add Files…", systemImage: "plus")
            }
            .help("Add videos or folders (⌘O)")
        }
    }
}

/// Group By, Share (files only), Filter and Sort, shared by both libraries' grids, grouped at the trailing edge.
struct GridToolbar: ToolbarContent {
    @Bindable var browser: LibraryBrowser
    /// The files Share sends; nil for a library whose videos aren't files, which has no Share button.
    var shareURLs: [URL]?
    var scope: String = "grid"

    var body: some ToolbarContent {
        ToolbarItem(id: "convert.\(scope).groupBy", placement: .primaryAction) {
            // A menu, like Finder's Group By, instead of a segmented bar in the middle of the title bar.
            Picker(selection: $browser.grouping) {
                Text("Years").tag(Grouping.year)
                Text("Months").tag(Grouping.month)
                Text("All").tag(Grouping.none)
            } label: {
                Label("Group By", systemImage: "rectangle.3.group")
            }
            .pickerStyle(.menu)
            .help("Group videos by year or month, or show them all")
        }
        ToolbarItem(id: "convert.\(scope).filter", placement: .primaryAction) {
            LibraryFilterMenu(browser: browser)
        }
        ToolbarItem(id: "convert.\(scope).sort", placement: .primaryAction) {
            Picker(selection: $browser.sort) {
                Text("Biggest First").tag(Sort.biggestFirst)
                Text("Newest First").tag(Sort.newestFirst)
            } label: {
                Label("Sort", systemImage: "arrow.up.arrow.down")
            }
            .pickerStyle(.menu)
            .help("Sort order")
        }
        if let shareURLs {
            ToolbarItem(id: "convert.\(scope).share", placement: .primaryAction) {
                ShareLink(items: shareURLs) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
                .disabled(shareURLs.isEmpty)
                .help("Share the selected videos")
            }
        }
    }
}
