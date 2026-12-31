/// Typed, brand-neutral accessibility identifiers shared across macOS, iOS, and UI tests.
public enum StudioAccessibilityID: Sendable {
    public enum Root: Sendable {
        public static let container = "root"
        public static let shareExtension = "shareRoot"
        public static let jobAccessory = "jobAccessory"

        public static func tool(_ id: String) -> String { "tool.\(id)" }
        public static func recent(_ id: String) -> String { "recent.\(id)" }
    }

    public enum Home: Sendable {
        public static let settings = "home.settings"
        public static let continueAction = "home.continue"
        public static let ready = "home.ready"
        public static let whatsNewRoot = "whatsNew.root"
        public static let whatsNewClose = "whatsNew.close"
        public static let whatsNewContinue = "whatsNew.continue"
    }

    public enum Browse: Sendable {
        public static let settings = "browse.settings"
        public static let quickImport = "browse.quickImport"
        public static let selectToggle = "selectToggle"
    }

    public enum Settings: Sendable {
        public static let root = "settings"
        public static let done = "settings.done"
        public static let appearance = "settings.appearance"
        public static let exportBackup = "settings.export"
        public static let importBackup = "settings.import"
        public static let reset = "settings.reset"
        public static let clearCaches = "settings.clearCaches"
        public static let openSystemSettings = "settings.openSystemSettings"
        public static let copyDiagnostics = "settings.copyDiagnostics"
        public static let shareDiagnostics = "settings.shareDiagnostics"
        public static let clearDiagnostics = "settings.clearDiagnostics"
        public static let whatsNew = "settings.whatsNew"
        public static let searchField = "settings.search"
        public static let sidebar = "settings.sidebar"

        public static func category(_ id: String) -> String { "settings.category.\(id)" }
        public static func preset(_ id: String) -> String { "settings.preset.\(id)" }
        public static func tool(_ id: String) -> String { "settings.tool.\(id)" }
    }

    public enum Diagnostics: Sendable {
        public static let copy = Settings.copyDiagnostics
        public static let share = Settings.shareDiagnostics
        public static let clear = Settings.clearDiagnostics
        public static let exportBundle = "diagnostics.exportBundle"
        public static let errorLog = "diagnostics.errorLog"
    }

    public enum Recipes: Sendable {
        public static let root = "recipes.root"
        public static let newRecipe = "recipes.new"
        public static let runRecipe = "recipes.run"
        public static let importRecipe = "recipes.import"
        public static let exportRecipe = "recipes.export"

        public static func recipe(_ id: String) -> String { "recipes.item.\(id)" }
    }

    public enum QuickLauncher: Sendable {
        public static let root = "quickLauncher.root"
        public static let searchField = "quickLauncher.search"
        public static let resultsList = "quickLauncher.results"
        public static let dropShelf = "quickLauncher.dropShelf"
        public static let instantHUD = "quickLauncher.instantHUD"

        public static func result(_ id: String) -> String { "quickLauncher.result.\(id)" }
    }
}
