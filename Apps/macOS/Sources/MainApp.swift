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

/// View → Show/Hide Sidebar (⌃⌘S), Sub-Tools, Inspector (⌥⌘I), Density, Command Palette (⌘K), and Drop Shelf (⇧⌘D).
private struct ViewCommands: Commands {
    let shell: MacShell
    @AppStorage("sidebar.showSubTools") private var showSubTools = false

    var body: some Commands {
        CommandGroup(replacing: .sidebar) {
            Button(shell.sidebarVisibility == .detailOnly ? "Show Sidebar" : "Hide Sidebar") {
                shell.showMainWindow()
                shell.sidebarVisibility = shell.sidebarVisibility == .detailOnly ? .all : .detailOnly
            }
            .keyboardShortcut("s", modifiers: [.command, .control])
            Toggle("Show Sub-Tools in Sidebar", isOn: $showSubTools)
            Button(shell.scene.isInspectorPresented ? "Hide Inspector" : "Show Inspector") {
                shell.showMainWindow()
                shell.scene.isInspectorPresented.toggle()
            }
            .keyboardShortcut("i", modifiers: [.command, .option])
            .disabled(shell.scene.selection == nil || !shell.scene.hasInspector(on: shell.scene.selection))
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

/// Tools menu for jumping directly to any enabled studio tool.
private struct ToolsCommands: Commands {
    let shell: MacShell

    var body: some Commands {
        CommandMenu("Tools") {
            ForEach(shell.visibleTools, id: \.id) { tool in
                Button(tool.title) {
                    shell.openTool(id: tool.id)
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
