import Convert
import Testing

@Suite struct VideoShareTargetTests {
    @Test func presetsAndCustomSizeReachThePersistedSpec() throws {
        var options = AdvancedOptions()
        options.isEnabled = true
        options.shareTarget = .discord
        #expect(try #require(options.spec).targetByteSize == 10_000_000)
        options.shareTarget = .whatsApp
        #expect(try #require(options.spec).targetByteSize == 16_000_000)
        options.shareTarget = .email
        #expect(try #require(options.spec).targetByteSize == 25_000_000)
        options.shareTarget = .custom
        options.customTargetMB = 2.5
        let spec = try #require(options.spec)
        #expect(spec.targetByteSize == 2_500_000)
        let restored = AdvancedOptions(from: spec)
        #expect(restored.shareTarget == .custom)
        #expect(restored.customTargetMB == 2.5)
    }

    @Test func invalidCustomSizesCannotSilentlyBecomeUnlimited() throws {
        var options = AdvancedOptions()
        options.isEnabled = true
        options.shareTarget = .custom
        options.customTargetMB = .nan
        #expect(try #require(options.spec).targetByteSize == 0)
        options.customTargetMB = -1
        #expect(try #require(options.spec).targetByteSize == 0)
        options.customTargetMB = .greatestFiniteMagnitude
        #expect(try #require(options.spec).targetByteSize == 0)
    }
}
