import AppCore
import AppUI
import SwiftUI

@main
struct MainApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        Settings {
            SettingsView(shell: delegate.shell, updater: delegate.updater)
        }
        // The main window is AppKit's (`MainWindowController`); its menu commands ride on this scene.
        .commands {
            UpdateCommands(updater: delegate.updater)
            WorkbenchTabCommands(shell: delegate.shell)
            EditCommands(shell: delegate.shell)
            ViewCommands(shell: delegate.shell)
            ToolsCommands(shell: delegate.shell)
            delegate.shell.scene.commands
            HelpCommands(shell: delegate.shell)
        }
    }
}

/// App menu → Check for Updates…, below About.
private struct UpdateCommands: Commands {
    let updater: Updater

    var body: some Commands {
        CommandGroup(after: .appInfo) {
            Button("Check for Updates…") { updater.checkForUpdates() }
                .disabled(!updater.canCheckForUpdates)
        }
    }
}

/// File menu → New Tool Tab… (⌘T), Reopen Closed Tab (⇧⌘T), and Close Tab (⌘W).
private struct WorkbenchTabCommands: Commands {
    let shell: MacShell

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Tool Tab…") {
                shell.openCommandPalette()
            }
            .keyboardShortcut("t", modifiers: .command)
            Button("Reopen Closed Tab") {
                shell.reopenLastClosedTab()
            }
            .keyboardShortcut("t", modifiers: [.command, .shift])
            .disabled(!shell.workspaceTabs.canReopenClosedTab)
            Button("Close Tab") {
                shell.closeActiveTab()
            }
            .keyboardShortcut("w", modifiers: .command)
            .disabled(shell.workspaceTabs.tabs.count <= 1)
        }
    }
}

/// Edit menu → Smart Paste… (⇧⌘V), below standard pasteboard commands.
private struct EditCommands: Commands {
    let shell: MacShell

    var body: some Commands {
        CommandGroup(after: .pasteboard) {
            Divider()
            Button("Smart Paste…") {
                shell.smartPasteFromClipboard()
            }
            .keyboardShortcut("v", modifiers: [.command, .shift])
        }
    }
}

/// View → Icon Rail, Sidebar (⌃⌘S), Inspector (⌥⌘I), Session Outputs Tray (⇧⌘O), Tabs, Back/Forward, Density, HUDs.
private struct ViewCommands: Commands {
    let shell: MacShell
    @AppStorage("sidebar.showSubTools") private var showSubTools = false

    var body: some Commands {
        CommandGroup(replacing: .sidebar) {
            Toggle(
                "Use Compact Icon Rail",
                isOn: Binding(
                    get: { shell.useIconRail },
                    set: { shell.useIconRail = $0 }
                )
            )
            Button((shell.useIconRail || shell.sidebarVisibility == .detailOnly) ? "Show Sidebar" : "Hide Sidebar") {
                shell.showMainWindow()
                if shell.useIconRail {
                    shell.useIconRail = false
                    shell.sidebarVisibility = .all
                } else {
                    shell.sidebarVisibility = shell.sidebarVisibility == .detailOnly ? .all : .detailOnly
                }
            }
            .keyboardShortcut("s", modifiers: [.command, .control])
            Toggle("Show Sub-Tools in Sidebar", isOn: $showSubTools)
            Button(shell.scene.isInspectorPresented ? "Hide Inspector" : "Show Inspector") {
                shell.showMainWindow()
                shell.scene.isInspectorPresented.toggle()
            }
            .keyboardShortcut("i", modifiers: [.command, .option])
            .disabled(shell.scene.selection == nil || !shell.scene.hasInspector(on: shell.scene.selection))
            Button(shell.isSessionTrayExpanded ? "Hide Session Outputs Tray" : "Show Session Outputs Tray") {
                shell.showMainWindow()
                shell.toggleSessionOutputsTray()
            }
            .keyboardShortcut("o", modifiers: [.command, .shift])
            Divider()
            Button("Next Tab") {
                shell.selectNextTab()
            }
            .keyboardShortcut(.tab, modifiers: .control)
            .disabled(shell.workspaceTabs.tabs.count <= 1)
            Button("Previous Tab") {
                shell.selectPreviousTab()
            }
            .keyboardShortcut(.tab, modifiers: [.control, .shift])
            .disabled(shell.workspaceTabs.tabs.count <= 1)
            Menu("Select Tab") {
                ForEach(0..<8, id: \.self) { index in
                    let title =
                        index < shell.workspaceTabs.tabs.count
                        ? shell.workspaceTabs.tabs[index].title
                        : "Tab \(index + 1)"
                    Button(title) {
                        shell.selectTab(at: index)
                    }
                    .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command)
                    .disabled(index >= shell.workspaceTabs.tabs.count)
                }
                Divider()
                Button("Last Tab") {
                    shell.selectLastTab()
                }
                .keyboardShortcut("9", modifiers: .command)
                .disabled(shell.workspaceTabs.tabs.count <= 1)
            }
            Divider()
            Button("Back") {
                shell.navigateBack()
            }
            .keyboardShortcut("[", modifiers: .command)
            .disabled(!shell.navHistory.canGoBack)
            Button("Forward") {
                shell.navigateForward()
            }
            .keyboardShortcut("]", modifiers: .command)
            .disabled(!shell.navHistory.canGoForward)
            Divider()
            Picker(
                "Interface Density",
                selection: Binding(
                    get: { shell.density },
                    set: { shell.density = $0 }
                )
            ) {
                ForEach(StudioDensity.allCases) { option in
                    Text(option.title).tag(option)
                }
            }
            Divider()
            Button("Quick Launcher…") {
                shell.toggleQuickLauncher()
            }
            .keyboardShortcut("k", modifiers: .command)
            Button(shell.isDropShelfVisible ? "Hide Drop Shelf" : "Show Drop Shelf") {
                shell.toggleDropShelf()
            }
            .keyboardShortcut("d", modifiers: [.command, .shift])
            Button("Instant Action HUD…") {
                shell.toggleInstantHUD()
            }
            .keyboardShortcut("e", modifiers: [.command, .shift])
            Button("Keyboard Shortcuts…") {
                shell.openKeyboardShortcuts()
            }
            .keyboardShortcut("/", modifiers: .command)
        }
    }
}

private struct ToolMenuItem: Identifiable {
    let id: String
    let title: String
    let shortcut: KeyEquivalent?
}

/// Tools menu for jumping directly to Studio Home (⌥⌘1) or any enabled studio tool (⌥⌘2–⌥⌘7).
private struct ToolsCommands: Commands {
    let shell: MacShell

    private var toolItems: [ToolMenuItem] {
        shell.visibleTools.enumerated().map { index, tool in
            ToolMenuItem(
                id: tool.id,
                title: tool.title,
                shortcut: index < 6 ? KeyEquivalent(Character("\(index + 2)")) : nil
            )
        }
    }

    var body: some Commands {
        CommandMenu("Tools") {
            Button("Studio Home") {
                shell.openSuite(at: 0)
            }
            .keyboardShortcut("1", modifiers: [.command, .option])
            Divider()
            ForEach(toolItems) { item in
                if let shortcut = item.shortcut {
                    Button(item.title) {
                        shell.openTool(id: item.id)
                    }
                    .keyboardShortcut(shortcut, modifiers: [.command, .option])
                } else {
                    Button(item.title) {
                        shell.openTool(id: item.id)
                    }
                }
            }
            Divider()
            Button("Workflow Recipes…") {
                shell.openRecipesStudio()
            }
            .keyboardShortcut("r", modifiers: [.command, .shift])
        }
    }
}

/// Help → What’s New, Welcome Guide, plus links to the project's README, privacy notes, release notes and issues.
private struct HelpCommands: Commands {
    let shell: MacShell
    private let links = HelpMenu.links(
        appName: AppInfo.displayName,
        homepage: Bundle.main.object(forInfoDictionaryKey: HelpMenu.infoKey) as? String)

    var body: some Commands {
        CommandGroup(replacing: .help) {
            Button("What’s New…") {
                shell.openWhatsNew()
            }
            Button("Welcome Guide…") {
                shell.openWelcomeGuide()
            }
            Divider()
            if links.isEmpty {
                Button("\(AppInfo.displayName) Help") {}.disabled(true)
            } else {
                ForEach(links, id: \.url) { link in
                    Link(link.title, destination: link.url)
                }
            }
        }
    }
}
