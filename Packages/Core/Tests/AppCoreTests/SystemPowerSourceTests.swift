#if os(macOS)
    import CoreFoundation
    import Testing
    @testable import AppCore

    @Suite @MainActor struct SystemPowerSourceTests {
        @Test func deallocationInvalidatesTheRunLoopSource() throws {
            var power: SystemPowerSource? = SystemPowerSource()
            weak var weakPower: SystemPowerSource?
            weakPower = power
            power?.observe {}
            let source = try #require(power?.notificationSource)
            #expect(CFRunLoopSourceIsValid(source))
            power = nil
            #expect(weakPower == nil)
            #expect(!CFRunLoopSourceIsValid(source))
        }
    }
#endif
