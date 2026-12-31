import AppCore
import Testing

@Suite("UpdateReminderPolicy")
struct UpdateReminderPolicyTests {
    @Test func userInitiatedChecksAlwaysPresentImmediately() {
        #expect(
            UpdateReminderPolicy.presentationMode(
                userInitiated: true, appIsActive: true, windowOnScreen: true
            ) == .presentWindowImmediately
        )
        #expect(
            UpdateReminderPolicy.presentationMode(
                userInitiated: true, appIsActive: true, windowOnScreen: false
            ) == .presentWindowImmediately
        )
        #expect(
            UpdateReminderPolicy.presentationMode(
                userInitiated: true, appIsActive: false, windowOnScreen: true
            ) == .presentWindowImmediately
        )
        #expect(
            UpdateReminderPolicy.presentationMode(
                userInitiated: true, appIsActive: false, windowOnScreen: false
            ) == .presentWindowImmediately
        )
    }

    @Test func scheduledCheckPresentsImmediatelyOnlyWhenActiveAndVisible() {
        #expect(
            UpdateReminderPolicy.presentationMode(
                userInitiated: false, appIsActive: true, windowOnScreen: true
            ) == .presentWindowImmediately
        )
        #expect(
            UpdateReminderPolicy.presentationMode(
                userInitiated: false, appIsActive: true, windowOnScreen: false
            ) == .postGentleNotification
        )
        #expect(
            UpdateReminderPolicy.presentationMode(
                userInitiated: false, appIsActive: false, windowOnScreen: true
            ) == .postGentleNotification
        )
        #expect(
            UpdateReminderPolicy.presentationMode(
                userInitiated: false, appIsActive: false, windowOnScreen: false
            ) == .postGentleNotification
        )
    }

    @Test func updateNoticeExposesExpectedConstants() {
        #expect(UpdateNotice.category == "app.update.available")
        #expect(UpdateNotice.notificationIdentifier == "app.update.reminder")
        #expect(UpdateNotice.viewAction == "app.update.view")
        #expect(UpdateNotice.viewActionTitle == "View Update")
    }
}
