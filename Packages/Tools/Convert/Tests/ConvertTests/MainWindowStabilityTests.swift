#if os(macOS)
    import AppCore
    import AppKit
    import AppServices
    import AppUI
    import Assistant
    import Foundation
    import LocalLibrary
    import MediaTestSupport
    import PhotosLibrary
    import SwiftUI
    import Testing

    @testable import Convert
    @testable import ConvertUI

    /// The main window keeps its frame while the sidebar selection changes, on every page and with the inspector
    /// shown or hidden. The window is the real one: the same hosting controller setup and root view as the app, with the
    /// real Convert scene, shown at zero opacity.
    @MainActor
    @Suite(.serialized) struct MainWindowStabilityTests {
        private final class Box<Value> {
            var value: Value
            init(_ value: Value) { self.value = value }
        }

        @MainActor private struct Harness {
            let window: NSWindow
            let model: ConvertModel
            let scene: ConvertMacScene
            let services: AppServices
            let client: ScriptedChatClient
            let directory: URL
            let visibility: Box<NavigationSplitViewVisibility>

            func tearDown() {
                window.close()
                try? FileManager.default.removeItem(at: directory)
            }
        }

        private static func pump(_ seconds: TimeInterval = 0.25) {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds))
        }

        private struct FakeExtraTool: Tool {
            var id: String { "extra" }
            var title: String { "Extra" }
            var systemImage: String { "doc" }
        }

        private static func makeHarness(
            askAvailable: Bool = false, photoAssets: [PhotoAsset] = [], includeExtraTool: Bool = false
        ) throws -> Harness? {
            guard !NSScreen.screens.isEmpty else { return nil }
            _ = NSApplication.shared
            let directory = URL.temporaryDirectory.appending(
                path: "window-stability-\(UUID().uuidString)", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let defaults = UserDefaults(suiteName: "MainWindowStabilityTests-\(UUID().uuidString)")!
            // A scripted model stands in for Apple Intelligence, so the Ask page is in the sidebar when asked for.
            let client = ScriptedChatClient(isAvailable: askAvailable, reason: .notEnabled) { _ in [] }
            let services = AppServices(
                directory: directory, defaults: defaults, photoStore: FakePhotoStore(assets: photoAssets),
                assistantClient: client)
            let model = ConvertModel(services: services)
            let scene = ConvertMacScene(model: model)
            scene.selection = .home
            let visibility = Box(NavigationSplitViewVisibility.automatic)
            let hosting = MainWindowLayout.makeHostingController(
                rootView: MacRootView(
                    module: scene, services: services,
                    sidebarVisibility: Binding {
                        visibility.value
                    } set: {
                        visibility.value = $0
                    },
                    extraTool: includeExtraTool ? FakeExtraTool() : nil,
                    extraToolView: includeExtraTool ? { _, _ in AnyView(Text("Extra")) } : nil))
            let window = NSWindow(contentViewController: hosting)
            window.title = AppInfo.displayName
            MainWindowLayout.configure(window)
            window.isReleasedWhenClosed = false
            window.alphaValue = 0
            window.ignoresMouseEvents = true
            window.orderFrontRegardless()
            pump(0.6)
            return Harness(
                window: window, model: model, scene: scene, services: services, client: client, directory: directory,
                visibility: visibility)
        }

        @Test func switchingPagesNeverChangesTheWindowFrame() throws {
            guard let harness = try Self.makeHarness() else { return }
            defer { harness.tearDown() }
            let initial = harness.window.frame
            var changes: [String] = []
            for round in 0..<2 {
                // Home and Ask belong to the shell; the rest are the tool's pages.
                let pages = [MacShellPage<VideoPage>.home] + harness.scene.selectableDestinations.map { .page($0) }
                for page in pages {
                    harness.scene.selection = page
                    Self.pump()
                    if harness.window.frame != initial {
                        changes.append("\(page) (round \(round)): \(harness.window.frame) vs \(initial)")
                    }
                }
            }
            #expect(changes.isEmpty, "The window frame changed on navigation: \(changes)")
        }

        @Test func theAskPageKeepsTheWindowFrameToo() throws {
            guard let harness = try Self.makeHarness(askAvailable: true) else { return }
            defer { harness.tearDown() }
            let initial = harness.window.frame
            for page in [MacShellPage<VideoPage>.page(.localFiles), .ask, .page(.queue), .ask, .home] {
                harness.scene.selection = page
                Self.pump()
                #expect(harness.window.frame == initial, "\(page)")
            }
            harness.scene.selection = .ask
            for _ in 0..<2 {
                harness.scene.isInspectorPresented.toggle()
                Self.pump()
                #expect(harness.window.frame == initial)
            }
        }

        @Test func togglingTheInspectorNeverChangesTheWindowFrame() throws {
            guard let harness = try Self.makeHarness() else { return }
            defer { harness.tearDown() }
            harness.scene.selection = .page(.localFiles)
            Self.pump()
            let initial = harness.window.frame
            for _ in 0..<2 {
                harness.scene.isInspectorPresented.toggle()
                Self.pump()
                #expect(harness.window.frame == initial)
            }
        }

        @Test func windowLayoutNeverLetsSwiftUIDriveTheSize() {
            #expect(MainWindowLayout.sizingOptions.isEmpty)
            let hosting = MainWindowLayout.makeHostingController(rootView: EmptyView())
            #expect(hosting.sizingOptions.isEmpty)
            #expect(hosting.sceneBridgingOptions == .all)
            _ = NSApplication.shared
            let window = NSWindow(contentViewController: hosting)
            window.title = AppInfo.displayName
            MainWindowLayout.configure(window)
            #expect(window.contentMinSize == MainWindowLayout.minimumContentSize)
            #expect(window.styleMask.contains(.resizable))
        }

        @Test func windowTitleStaysAppNameAcrossAllPages() throws {
            guard let harness = try Self.makeHarness(askAvailable: true) else { return }
            defer { harness.tearDown() }
            let appName = AppInfo.displayName

            harness.scene.selection = .home
            Self.pump()
            #expect(harness.window.title == appName)

            for destination in harness.scene.selectableDestinations {
                harness.scene.selection = .page(destination)
                Self.pump()
                #expect(harness.window.title == appName, "\(destination)")
            }

            harness.scene.selection = .ask
            Self.pump()
            #expect(harness.window.title == appName)

            harness.scene.selection = nil
            Self.pump()
            #expect(harness.window.title == appName)
        }

        @Test func toolbarTransitionsAcrossAllPagesAndSearchDoNotCrash() async throws {
            let photoAsset = PhotoAsset(
                id: "asset-1", creationDate: Date(timeIntervalSince1970: 1_750_000_000),
                pixelSize: CGSize(width: 3840, height: 2160), duration: 10, originalFileName: "IMG_0001.MOV",
                originalByteSize: 2_000_000, modificationDate: Date(timeIntervalSince1970: 1_750_000_000))
            guard
                let harness = try Self.makeHarness(
                    askAvailable: true, photoAssets: [photoAsset], includeExtraTool: true)
            else { return }
            defer { harness.tearDown() }

            let imageURL = try ImageFixtureFactory.makeImage()
            defer { try? FileManager.default.removeItem(at: imageURL.deletingLastPathComponent()) }
            await harness.model.photos.start()
            harness.model.addFiles([imageURL])
            await harness.model.library.waitUntilIdle()
            Self.pump(0.1)
            #expect(!harness.model.library.items.isEmpty)

            let initial = harness.window.frame
            let assertToolbarHealthy: (String) -> Void = { step in
                #expect(harness.window.frame == initial, "\(step): frame changed")
                #expect(harness.window.title == AppInfo.displayName, "\(step): title changed")
                let toolbar = harness.window.toolbar
                #expect(toolbar != nil, "\(step): toolbar missing")
                if let items = toolbar?.items {
                    let identifiers = items.map(\.itemIdentifier)
                    #expect(!identifiers.isEmpty, "\(step): toolbar items empty")
                    #expect(
                        Set(identifiers).count == identifiers.count,
                        "\(step): duplicate NSToolbarItem identifiers: \(identifiers)")
                }
            }

            let sequence: [MacShellPage<VideoPage>] = [
                .home, .page(.localFiles), .page(.photosVideos), .page(.localFiles),
                .page(.mediaType(.k4)), .page(.queue), .page(.localFiles), .ask,
                .page(.completed), .page(.photosVideos), .page(.failed), .home,
                .page(.localFiles), .page(.keptAsIs), .page(.photosVideos),
            ]
            for page in sequence {
                harness.scene.selection = page
                Self.pump(0.1)
                assertToolbarHealthy("page \(page)")
            }
            for round in 0..<2 {
                for page in sequence {
                    harness.scene.selection = page
                    Self.pump(0.02)
                    assertToolbarHealthy("rapid \(round) \(page)")
                }
            }

            harness.scene.selection = .page(.localFiles)
            Self.pump(0.1)
            for item in harness.model.library.items {
                harness.model.browser.selection = [item.id]
                Self.pump(0.1)
                assertToolbarHealthy("localFiles selected")
                harness.model.browser.selection = []
                Self.pump(0.1)
                assertToolbarHealthy("localFiles deselected")
            }
            for filter in MediaKindFilter.allCases {
                harness.model.browser.mediaFilter = filter
                Self.pump(0.08)
                assertToolbarHealthy("localFiles filter \(filter)")
            }
            for available in [false, true, false, true] {
                harness.client.setAvailable(available)
                harness.services.assistantAvailability.refresh()
                Self.pump(0.15)
                assertToolbarHealthy("localFiles availability \(available)")
            }

            harness.scene.selection = .page(.photosVideos)
            Self.pump(0.1)
            if let firstPhoto = harness.model.photos.items.first {
                harness.model.photosBrowser.selection = [firstPhoto.id]
                Self.pump(0.1)
                assertToolbarHealthy("photos selected")
                harness.model.photosBrowser.selection = []
                Self.pump(0.1)
                assertToolbarHealthy("photos deselected")
            }
            for available in [false, true, false, true] {
                harness.client.setAvailable(available)
                harness.services.assistantAvailability.refresh()
                Self.pump(0.15)
                assertToolbarHealthy("photos availability \(available)")
            }

            harness.scene.isInspectorPresented.toggle()
            Self.pump(0.1)
            assertToolbarHealthy("inspector toggled")
            harness.visibility.value = .detailOnly
            Self.pump(0.1)
            assertToolbarHealthy("sidebar hidden")
        }

        @Test func macToolbarTitleAndIconContractsHold() throws {
            var root = URL(filePath: #filePath)
            while root.path != "/" {
                root.deleteLastPathComponent()
                if FileManager.default.fileExists(atPath: root.appending(path: "Apps/macOS/Sources").path) { break }
            }
            #expect(FileManager.default.fileExists(atPath: root.appending(path: "Apps/macOS/Sources").path))

            // Only MacRootView may own `.toolbar {` on macOS (AssistantSearchable keeps one inside `#if !os(macOS)`).
            let macDirs = [
                root.appending(path: "Packages/Core/Sources/AppUI/Mac"),
                root.appending(path: "Packages/Tools/Convert/Sources/ConvertUI/Mac"),
            ]
            for dir in macDirs {
                let files = try FileManager.default.contentsOfDirectory(
                    at: dir, includingPropertiesForKeys: nil
                ).filter { $0.pathExtension == "swift" }
                for file in files {
                    let text = try String(contentsOf: file, encoding: .utf8)
                    let name = file.lastPathComponent
                    if name == "MacRootView.swift" {
                        #expect(text.contains(".navigationTitle(AppInfo.displayName)"))
                        #expect(!text.contains("ToolbarSpacer"), "\(name) must not use ToolbarSpacer")
                        continue
                    }
                    #expect(!text.contains(".navigationTitle("), "\(name) must not override MacRootView's window title")
                    #expect(!text.contains("ToolbarSpacer"), "\(name) must not use ToolbarSpacer")
                    if name == "AssistantSearchable.swift" {
                        let beforeIOS = text.components(separatedBy: "#if !os(macOS)").first ?? text
                        #expect(!beforeIOS.contains(".toolbar {"), "\(name) has a Mac .toolbar outside #if !os(macOS)")
                    } else {
                        #expect(
                            !text.contains(".toolbar {"),
                            "\(name) must put toolbar items in ConvertMacScene.toolbar(for:), not a nested .toolbar")
                    }
                }
            }

            // LocalFilesToolbar uses individual ToolbarItems (no ToolbarItemGroup with dynamic children).
            let toolbarSource = try String(
                contentsOf: root.appending(
                    path: "Packages/Tools/Convert/Sources/ConvertUI/Mac/LocalFilesToolbar.swift"),
                encoding: .utf8)
            #expect(!toolbarSource.contains("ToolbarItemGroup"))

            // Both macOS and iOS app icons keep the dark fill as default and dark appearance.
            for iconPath in [
                "Apps/macOS/Resources/AppIcon.icon/icon.json",
                "Apps/iOS/Resources/AppIcon.icon/icon.json",
            ] {
                let data = try Data(contentsOf: root.appending(path: iconPath))
                let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
                let specs = json?["fill-specializations"] as? [[String: Any]] ?? []
                #expect(specs.count >= 2, "\(iconPath) should specify both default and dark fill-specializations")
                #expect(
                    specs.allSatisfy { spec in
                        guard let value = spec["value"] as? [String: Any],
                            let stops = value["linear-gradient"] as? [String],
                            let first = stops.first
                        else { return false }
                        return first.contains("0.11000,0.11500,0.21000")
                    }, "\(iconPath) must keep the dark navy gradient across appearances")
            }
        }
    }
#endif
