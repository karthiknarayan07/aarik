/// Identifiers and copy for the gentle scheduled update notification.
public enum UpdateNotice: Sendable {
    public static let category = "app.update.available"
    public static let notificationIdentifier = "app.update.reminder"
    public static let viewAction = "app.update.view"
    public static let viewActionTitle = "View Update"
}

/// How an available update should be surfaced to the user.
public enum UpdatePresentationMode: Equatable, Sendable {
    case presentWindowImmediately
    case postGentleNotification
}

/// Decides whether Sparkle should present its update alert immediately or defer to a gentle user notification.
public enum UpdateReminderPolicy: Sendable {
    /// User-initiated checks and active, visible windows present the update window immediately; background or
    /// windowless scheduled checks post a gentle notification instead of interrupting the user.
    public static func presentationMode(
        userInitiated: Bool,
        appIsActive: Bool,
        windowOnScreen: Bool
    ) -> UpdatePresentationMode {
        if userInitiated || (appIsActive && windowOnScreen) {
            return .presentWindowImmediately
        }
        return .postGentleNotification
    }
}
