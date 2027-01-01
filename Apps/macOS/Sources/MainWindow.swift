import AppCore
import AppKit
import AppUI
import AudioTool
import CleanerTool
import ConvertUI
import FileLabTool
import MetadataTool
import PDFTool
import QuickRunService
import SwiftUI

/// The window's content: the shell, with the sidebar's visibility kept for the View menu.
private struct MainWindowContent: View {
    @Bindable var shell: MacShell

    private var extraTools: [MacExtraTool] {
        var entries: [MacExtraTool] = []
        if let pdfTool = shell.visibleTools.first(where: { $0.id == DocumentTool().id }) {
            entries.append(
                MacExtraTool(
                    tool: pdfTool, tint: .orange, pages: PDFAction.allCases.map(\.sidebarPage)
                ) { [pdf = shell.pdf] page, open in
                    AnyView(PDFMacPage(workspace: pdf, page: page, open: open))
                })
        }
        if let audioTool = shell.visibleTools.first(where: { $0.id == AudioTool().id }) {
            entries.append(
                MacExtraTool(
                    tool: audioTool, tint: .teal, pages: AudioAction.allCases.map(\.sidebarPage)
                ) { [audio = shell.audio] page, open in
                    AnyView(AudioMacPage(workspace: audio, page: page, open: open))
                })
        }
        if let metadataTool = shell.visibleTools.first(where: { $0.id == MetadataTool().id }) {
            entries.append(
                MacExtraTool(
                    tool: metadataTool, tint: .green, pages: MetadataAction.allCases.map(\.sidebarPage)
                ) { [metadata = shell.metadata] page, open in
                    AnyView(MetadataMacPage(workspace: metadata, page: page, open: open))
                })
        }
        if let cleanerTool = shell.visibleTools.first(where: { $0.id == CleanerTool().id }) {
            entries.append(
                MacExtraTool(
                    tool: cleanerTool, tint: .pink, pages: CleanerAction.allCases.map(\.sidebarPage)
                ) { [cleaner = shell.cleaner] page, open in
                    AnyView(CleanerMacPage(workspace: cleaner, page: page, open: open))
                })
        }
        if let fileLabTool = shell.visibleTools.first(where: { $0.id == FileLabTool().id }) {
            entries.append(
                MacExtraTool(
                    tool: fileLabTool, tint: .indigo, pages: FileLabAction.allCases.map(\.sidebarPage)
                ) { [fileLab = shell.fileLab] page, open in
                    AnyView(FileLabMacPage(workspace: fileLab, page: page, open: open))
                })
        }
        return entries
    }

    var body: some View {
        workbenchLayout
            .dropDestination(for: URL.self) { urls, _ in
                guard !urls.isEmpty else { return false }
                shell.presentUniversalDropLens(for: urls)
                return true
            }
            .onChange(of: shell.scene.selection) { _, selection in
                shell.syncTabForSceneSelection(selection)
            }
            .onAppear {
                shell.syncWorkspaceActivity()
            }
            .onChange(of: shell.pdf.hasWork) { _, _ in
                shell.syncWorkspaceActivity()
            }
            .onChange(of: shell.audio.hasWork) { _, _ in
                shell.syncWorkspaceActivity()
            }
            .onChange(of: shell.fileLab.hasWork) { _, _ in
                shell.syncWorkspaceActivity()
            }
            .onChange(of: shell.cleaner.hasWork) { _, _ in
                shell.syncWorkspaceActivity()
            }
            .onChange(of: shell.metadata.hasWork) { _, _ in
                shell.syncWorkspaceActivity()
            }
            .onChange(of: shell.continuityDrop.transfers) { _, _ in
                shell.syncWorkspaceActivity()
            }
            .preferredColorScheme(shell.appearance.preferredColorScheme)
            .environment(\.studioDensity, shell.density)
            .environment(\.studioToast, shell.toast)
            .environment(
                \.studioChainOutput,
                StudioOutputChainAction { [weak shell = self.shell] urls, target in
                    shell?.chainOutputs(urls, to: target)
                }
            )
            .sheet(isPresented: $shell.isShowingCommandPalette) {
                CommandPaletteView(shell: shell, isPresented: $shell.isShowingCommandPalette)
            }
            .sheet(isPresented: $shell.isShowingRecipesStudio) {
                RecipesStudioView(shell: shell) {
                    shell.isShowingRecipesStudio = false
                }
            }
            .sheet(isPresented: $shell.isShowingShortcutsSheet) {
                KeyboardShortcutsView(shell: shell) {
                    shell.isShowingShortcutsSheet = false
                }
            }
            .sheet(isPresented: $shell.isShowingWelcomeSetup) {
                StudioWelcomeSetupView(
                    selectedPreset: $shell.selectedWelcomePreset,
                    appearance: $shell.appearance,
                    density: $shell.density,
                    onFinish: { shell.finishWelcomeSetup() }
                )
                .frame(minWidth: 560, minHeight: 540)
            }
            .sheet(isPresented: $shell.isShowingWhatsNew) {
                WhatsNewView {
                    shell.isShowingWhatsNew = false
                }
            }
            .sheet(isPresented: $shell.isShowingDiagnostics) {
                DiagnosticsConsoleView(
                    errorLog: shell.services.errorLog,
                    activityLog: shell.services.activityLog,
                    buildReport: { redact in
                        await shell.buildDiagnosticsReport(redactUserPaths: redact)
                    }
                ) {
                    shell.isShowingDiagnostics = false
                }
                .frame(minWidth: 560, minHeight: 460)
            }
            .sheet(isPresented: $shell.isShowingContinuityDrop) {
                LocalContinuityDropView(model: shell.continuityDrop) {
                    shell.isShowingContinuityDrop = false
                }
                .frame(minWidth: 540, minHeight: 500)
            }
            .overlay(alignment: .bottomTrailing) {
                StudioActivityDrawerPill(
                    model: shell.globalActivity,
                    fallbackEntry: shell.services.activityLog.activeBannerEntry,
                    onTogglePause: {
                        shell.services.toggleQueuePaused()
                        shell.syncGlobalActivity(jobs: shell.services.jobs)
                    },
                    onOpenQueue: {
                        shell.showQueue()
                    },
                    onOpenDiagnostics: {
                        shell.openDiagnostics()
                    },
                    onRevealURL: { url in
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    }
                )
                .padding(.trailing, 16)
                .padding(.bottom, activityPillBottomPadding)
            }
            .overlay(alignment: .top) {
                StudioToastOverlay(center: shell.toast)
                    .padding(.top, 12)
                    .allowsHitTesting(shell.toast.currentToast?.actionLabel != nil)
            }
            .overlay {
                if let lens = shell.pendingDropLens {
                    StudioUniversalDropLens(
                        fileCount: lens.plan.fileCount,
                        summary: lens.plan.summary,
                        actions: lens.plan.suggestions.map { suggestion in
                            StudioDropLensActionItem(
                                id: suggestion.id,
                                title: suggestion.title,
                                subtitle: suggestion.subtitle,
                                systemImage: suggestion.systemImage,
                                tint: suggestion.tint
                            )
                        },
                        onPick: { item in
                            if let kind = StudioLensActionKind(rawValue: item.id) {
                                shell.executeDropLensAction(kind)
                            } else if let match = lens.plan.suggestions.first(where: { $0.id == item.id }) {
                                shell.executeDropLensAction(match.kind)
                            }
                        },
                        onDismiss: {
                            shell.dismissUniversalDropLens()
                        }
                    )
                }
            }
    }

    private var activityPillBottomPadding: CGFloat {
        if shell.isSessionTrayExpanded {
            return 136
        }
        return shell.recentOutputs.entries.isEmpty ? 16 : 56
    }

    @ViewBuilder
    private var workbenchLayout: some View {
        if shell.useIconRail {
            HStack(spacing: 0) {
                StudioIconRail(
                    items: shell.railItems,
                    activeDestination: shell.workspaceTabs.activeTab.destination,
                    onSelect: { item in
                        shell.openRailItem(item)
                    },
                    onDropFiles: { item, urls in
                        shell.deliverDroppedFiles(urls, to: item.destination)
                    },
                    onOpenQuickLauncher: { shell.openCommandPalette() },
                    onSwitchToClassicSidebar: { shell.toggleIconRail() },
                    onOpenSettings: { shell.openSettings() }
                )

                Divider()

                VStack(spacing: 0) {
                    tabBar
                    Divider()
                    rootWorkspace(sidebarVisibility: .constant(.detailOnly))
                    sessionOutputsTray
                }
            }
        } else {
            VStack(spacing: 0) {
                tabBar
                Divider()
                rootWorkspace(sidebarVisibility: $shell.sidebarVisibility)
                sessionOutputsTray
            }
        }
    }

    private var tabBar: some View {
        StudioTabBar(
            store: shell.workspaceTabs,
            onSelectTab: { shell.activateTab($0) },
            onNewTab: { shell.openCommandPalette() },
            onDropOnTab: { tab, urls in
                shell.deliverDroppedFiles(urls, to: tab.destination)
            }
        )
    }

    @ViewBuilder
    private var sessionOutputsTray: some View {
        if shell.isSessionTrayExpanded || !shell.recentOutputs.entries.isEmpty {
            StudioSessionOutputsTray(
                entries: shell.recentOutputs.entries,
                isExpanded: $shell.isSessionTrayExpanded,
                onReveal: { NSWorkspace.shared.activateFileViewerSelecting($0) },
                onClear: { shell.recentOutputs.clear() }
            )
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
    }

    private func rootWorkspace(sidebarVisibility: Binding<NavigationSplitViewVisibility>) -> some View {
        MacRootView(
            module: shell.scene,
            services: shell.services,
            sidebarVisibility: sidebarVisibility,
            extraTools: extraTools,
            requestedToolRoute: $shell.requestedToolRoute,
            onOpenCommandPalette: { shell.openCommandPalette() },
            studioHome: { AnyView(MacStudioHomeView(shell: shell)) },
            canGoBack: shell.navHistory.canGoBack,
            canGoForward: shell.navHistory.canGoForward,
            onGoBack: { shell.navigateBack() },
            onGoForward: { shell.navigateForward() },
            onRouteChanged: { shell.persistSessionRoute(toolID: $0, page: $1) }
        )
    }
}

/// The main window, owned by AppKit: one window for the life of the process. Closing it only orders it out, so
/// the app can decide at launch whether to show it, and an open event never makes a second one.
@MainActor
final class MainWindowController {
    let window: NSWindow

    init(shell: MacShell) {
        let hosting = MainWindowLayout.makeHostingController(rootView: MainWindowContent(shell: shell))
        let window = NSWindow(contentViewController: hosting)
        window.title = AppInfo.displayName
        window.isReleasedWhenClosed = false
        // As in Apple's apps: green button and View > Enter Full Screen work; one window, so no tab bar.
        window.collectionBehavior.insert(.fullScreenPrimary)
        window.tabbingMode = .disallowed
        MainWindowLayout.configure(window)
        window.center()
        // Overrides the default size and position when a saved frame exists.
        window.setFrameAutosaveName("main")
        self.window = window
        shell.mainWindow = window
    }
}

extension MacShell {
    /// On screen: shown, not minimized to the Dock, and the app isn't hidden.
    var isMainWindowVisible: Bool {
        guard let mainWindow else { return false }
        return WindowVisibility.isOnScreen(
            isWindowVisible: mainWindow.isVisible, isMiniaturized: mainWindow.isMiniaturized,
            isAppHidden: NSApp.isHidden)
    }

    /// Brings the main window to the front, showing it first when it was closed, minimized or the app hidden.
    func showMainWindow() {
        NSApp.unhide(nil)
        NSApp.activate()
        guard let window = mainWindow else { return }
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
    }
}
