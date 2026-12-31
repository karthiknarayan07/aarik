import AppCore
import Foundation
import SwiftUI
import Testing

@Suite("AppAppearance")
struct AppAppearanceTests {
    @Test func casesExposeExpectedMetadataAndColorSchemes() {
        #expect(AppAppearance.allCases == [.system, .light, .dark])
        #expect(AppAppearance.defaultsKey == "app.appearance")
        #expect(AppAppearance.fallback == .system)

        #expect(AppAppearance.system.id == "system")
        #expect(AppAppearance.system.title == "System")
        #expect(AppAppearance.system.systemImage == "circle.lefthalf.filled")
        #expect(AppAppearance.system.preferredColorScheme == nil)

        #expect(AppAppearance.light.id == "light")
        #expect(AppAppearance.light.title == "Light")
        #expect(AppAppearance.light.systemImage == "sun.max.fill")
        #expect(AppAppearance.light.preferredColorScheme == .light)

        #expect(AppAppearance.dark.id == "dark")
        #expect(AppAppearance.dark.title == "Dark")
        #expect(AppAppearance.dark.systemImage == "moon.fill")
        #expect(AppAppearance.dark.preferredColorScheme == .dark)
    }

    @Test func sanitizedNormalizesValidValuesAndFallsBackForInvalidInputs() {
        #expect(AppAppearance.sanitized("system") == .system)
        #expect(AppAppearance.sanitized("light") == .light)
        #expect(AppAppearance.sanitized("dark") == .dark)
        #expect(AppAppearance.sanitized("  Dark \n") == .dark)
        #expect(AppAppearance.sanitized("LIGHT") == .light)
        #expect(AppAppearance.sanitized("System") == .system)

        #expect(AppAppearance.sanitized(nil) == .system)
        #expect(AppAppearance.sanitized("") == .system)
        #expect(AppAppearance.sanitized("   ") == .system)
        #expect(AppAppearance.sanitized("midnight") == .system)
    }

    @Test func codableRoundTripPreservesEveryCase() throws {
        for appearance in AppAppearance.allCases {
            let encoded = try JSONEncoder().encode(appearance)
            let decoded = try JSONDecoder().decode(AppAppearance.self, from: encoded)
            #expect(decoded == appearance)
        }
    }
}
