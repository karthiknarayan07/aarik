import AppCore
import CoreGraphics
import Foundation
import Testing

@Suite("StudioBeforeAfter")
struct StudioBeforeAfterTests {
    @Test func clampedFractionEnforcesDefaultAndCustomBounds() {
        #expect(StudioBeforeAfterMath.clampedFraction(0.5) == 0.5)
        #expect(StudioBeforeAfterMath.clampedFraction(0.04) == 0.04)
        #expect(StudioBeforeAfterMath.clampedFraction(0.96) == 0.96)

        #expect(StudioBeforeAfterMath.clampedFraction(0.0) == 0.04)
        #expect(StudioBeforeAfterMath.clampedFraction(-0.5) == 0.04)
        #expect(StudioBeforeAfterMath.clampedFraction(1.0) == 0.96)
        #expect(StudioBeforeAfterMath.clampedFraction(1.75) == 0.96)

        #expect(StudioBeforeAfterMath.clampedFraction(0.02, min: 0.1, max: 0.9) == 0.1)
        #expect(StudioBeforeAfterMath.clampedFraction(0.98, min: 0.1, max: 0.9) == 0.9)
        #expect(StudioBeforeAfterMath.clampedFraction(0.5, min: 0.8, max: 0.2) == 0.5)

        #expect(StudioBeforeAfterMath.clampedFraction(.nan) == 0.5)
        #expect(StudioBeforeAfterMath.clampedFraction(.infinity) == 0.96)
        #expect(StudioBeforeAfterMath.clampedFraction(-.infinity) == 0.04)
    }

    @Test func fractionForDragXHandlesValidZeroNegativeAndOverflowValues() {
        #expect(StudioBeforeAfterMath.fraction(forDragX: 100, totalWidth: 200) == 0.5)
        #expect(StudioBeforeAfterMath.fraction(forDragX: 50, totalWidth: 200) == 0.25)

        #expect(StudioBeforeAfterMath.fraction(forDragX: 50, totalWidth: 0) == 0.5)
        #expect(StudioBeforeAfterMath.fraction(forDragX: 50, totalWidth: -200) == 0.5)

        #expect(StudioBeforeAfterMath.fraction(forDragX: -40, totalWidth: 200) == 0.04)
        #expect(StudioBeforeAfterMath.fraction(forDragX: 300, totalWidth: 200) == 0.96)

        #expect(StudioBeforeAfterMath.fraction(forDragX: .nan, totalWidth: 200) == 0.5)
        #expect(StudioBeforeAfterMath.fraction(forDragX: 100, totalWidth: .infinity) == 0.5)
    }

    @Test func steppedFractionAppliesDeltaAndClamps() {
        #expect(abs(StudioBeforeAfterMath.steppedFraction(from: 0.5, delta: 0.05) - 0.55) < 0.000_001)
        #expect(abs(StudioBeforeAfterMath.steppedFraction(from: 0.5, delta: -0.05) - 0.45) < 0.000_001)
        #expect(StudioBeforeAfterMath.steppedFraction(from: 0.95, delta: 0.05) == 0.96)
        #expect(StudioBeforeAfterMath.steppedFraction(from: 0.05, delta: -0.05) == 0.04)
        #expect(StudioBeforeAfterMath.steppedFraction(from: .nan, delta: 0.05) == 0.5)
        #expect(StudioBeforeAfterMath.steppedFraction(from: 0.5, delta: .nan) == 0.5)
    }

    @Test func zoomScaleClampsToSupportedRange() {
        #expect(StudioBeforeAfterMath.zoomScale(clamping: 0.25) == 1.0)
        #expect(StudioBeforeAfterMath.zoomScale(clamping: 1.0) == 1.0)
        #expect(StudioBeforeAfterMath.zoomScale(clamping: 2.0) == 2.0)
        #expect(StudioBeforeAfterMath.zoomScale(clamping: 3.5) == 3.5)
        #expect(StudioBeforeAfterMath.zoomScale(clamping: 4.0) == 4.0)
        #expect(StudioBeforeAfterMath.zoomScale(clamping: 8.0) == 4.0)
        #expect(StudioBeforeAfterMath.zoomScale(clamping: .nan) == 1.0)
        #expect(StudioBeforeAfterMath.zoomScale(clamping: .infinity) == 1.0)
    }

    @Test func badgeOpacitySoftensNearDividerAndDetectsCenterDetent() {
        #expect(StudioBeforeAfterMath.leadingBadgeOpacity(forSplitFraction: 0.5) == 1.0)
        #expect(StudioBeforeAfterMath.leadingBadgeOpacity(forSplitFraction: 0.04) < 0.5)
        #expect(StudioBeforeAfterMath.leadingBadgeOpacity(forSplitFraction: 0.15) < 1.0)

        #expect(StudioBeforeAfterMath.trailingBadgeOpacity(forSplitFraction: 0.5) == 1.0)
        #expect(StudioBeforeAfterMath.trailingBadgeOpacity(forSplitFraction: 0.96) < 0.5)
        #expect(StudioBeforeAfterMath.trailingBadgeOpacity(forSplitFraction: 0.85) < 1.0)

        #expect(StudioBeforeAfterMath.crossedCenterDetent(from: 0.48, to: 0.51))
        #expect(StudioBeforeAfterMath.crossedCenterDetent(from: 0.52, to: 0.49))
        #expect(!StudioBeforeAfterMath.crossedCenterDetent(from: 0.2, to: 0.45))
        #expect(!StudioBeforeAfterMath.crossedCenterDetent(from: 0.55, to: 0.8))
    }

    @Test func metricsComputesReductionSavingsAndSummary() throws {
        let metrics = StudioBeforeAfterMetrics(
            beforeLabel: "Original",
            afterLabel: "Optimized",
            beforeByteSize: 10_000,
            afterByteSize: 2_500,
            beforeDimensions: "3840×2160",
            afterDimensions: "1920×1080"
        )

        #expect(metrics.savingsBytes == 7_500)
        #expect(metrics.savingsPercent == -75)
        #expect(metrics.isReduction)

        let summary = try #require(metrics.deltaSummaryText)
        #expect(summary.contains("→"))
        #expect(summary.contains("(−75%)"))
    }

    @Test func metricsComputesExpansionAsPositiveDeltaAndNotReduction() throws {
        let metrics = StudioBeforeAfterMetrics(
            beforeByteSize: 1_000,
            afterByteSize: 1_500
        )

        #expect(metrics.beforeLabel == "Before")
        #expect(metrics.afterLabel == "After")
        #expect(metrics.savingsBytes == -500)
        #expect(metrics.savingsPercent == 50)
        #expect(!metrics.isReduction)

        let summary = try #require(metrics.deltaSummaryText)
        #expect(summary.contains("→"))
        #expect(summary.contains("(+50%)"))
    }

    @Test func metricsComputesEqualSizesAsZeroPercent() throws {
        let metrics = StudioBeforeAfterMetrics(
            beforeByteSize: 4_096,
            afterByteSize: 4_096
        )

        #expect(metrics.savingsBytes == 0)
        #expect(metrics.savingsPercent == 0)
        #expect(!metrics.isReduction)

        let summary = try #require(metrics.deltaSummaryText)
        #expect(summary.contains("→"))
        #expect(summary.contains("(0%)"))
    }

    @Test func metricsHandlesZeroMissingAndNegativeSizesSafely() {
        let zeroBefore = StudioBeforeAfterMetrics(beforeByteSize: 0, afterByteSize: 500)
        let bothZero = StudioBeforeAfterMetrics(beforeByteSize: 0, afterByteSize: 0)
        let missingBefore = StudioBeforeAfterMetrics(beforeByteSize: nil, afterByteSize: 500)
        let missingAfter = StudioBeforeAfterMetrics(beforeByteSize: 500, afterByteSize: nil)
        let bothMissing = StudioBeforeAfterMetrics()
        let negativeAfter = StudioBeforeAfterMetrics(beforeByteSize: 500, afterByteSize: -10)

        for sample in [zeroBefore, bothZero, missingBefore, missingAfter, bothMissing, negativeAfter] {
            #expect(sample.savingsBytes == nil)
            #expect(sample.savingsPercent == nil)
            #expect(!sample.isReduction)
            #expect(sample.deltaSummaryText == nil)
        }
    }

    @Test func metricsFallsBackToDimensionsSummaryWhenSizesAbsent() {
        let metrics = StudioBeforeAfterMetrics(
            beforeDimensions: "3840×2160",
            afterDimensions: "1920×1080"
        )

        #expect(metrics.savingsBytes == nil)
        #expect(metrics.savingsPercent == nil)
        #expect(!metrics.isReduction)
        #expect(metrics.deltaSummaryText == "3840×2160 → 1920×1080")
    }
}
