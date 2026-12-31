import Convert
import Foundation
import Testing

/// Tests for `ImageCompareMetrics` byte savings math and split/zoom clamping.
@Suite struct ImageCompareMetricsTests {
    @Test func smallerOutputReportsPositiveSavings() {
        let metrics = ImageCompareMetrics(originalBytes: 1_000_000, compressedBytes: 280_000)
        #expect(metrics.originalBytes == 1_000_000)
        #expect(metrics.compressedBytes == 280_000)
        #expect(metrics.savedBytes == 720_000)
        #expect(metrics.savingsPercent == 72)
        #expect(metrics.isSmaller)
        #expect(metrics.formattedDeltaPercent == "\u{2212}72%")

        let largeShrink = ImageCompareMetrics(originalBytes: 4_200_000, compressedBytes: 410_000)
        #expect(largeShrink.savedBytes == 3_790_000)
        #expect(largeShrink.savingsPercent == 90)
        #expect(largeShrink.isSmaller)
        #expect(largeShrink.formattedDeltaPercent == "\u{2212}90%")
    }

    @Test func equalSizeReportsZeroSavings() {
        let metrics = ImageCompareMetrics(originalBytes: 500_000, compressedBytes: 500_000)
        #expect(metrics.savedBytes == 0)
        #expect(metrics.savingsPercent == 0)
        #expect(!metrics.isSmaller)
        #expect(metrics.formattedDeltaPercent == "0%")
    }

    @Test func largerOutputReportsNegativeSavingsAndZeroSavedBytes() {
        let metrics = ImageCompareMetrics(originalBytes: 1_000_000, compressedBytes: 1_050_000)
        #expect(metrics.savedBytes == 0)
        #expect(metrics.savingsPercent == -5)
        #expect(!metrics.isSmaller)
        #expect(metrics.formattedDeltaPercent == "+5%")
    }

    @Test func zeroOriginalBytesAvoidsDivisionByZero() {
        let zeroToNonZero = ImageCompareMetrics(originalBytes: 0, compressedBytes: 410_000)
        #expect(zeroToNonZero.savedBytes == 0)
        #expect(zeroToNonZero.savingsPercent == 0)
        #expect(!zeroToNonZero.isSmaller)
        #expect(zeroToNonZero.formattedDeltaPercent == "0%")

        let zeroToZero = ImageCompareMetrics(originalBytes: 0, compressedBytes: 0)
        #expect(zeroToZero.savedBytes == 0)
        #expect(zeroToZero.savingsPercent == 0)
        #expect(!zeroToZero.isSmaller)
        #expect(zeroToZero.formattedDeltaPercent == "0%")
    }

    @Test func clampSplitBoundsValuesToReachableRange() {
        #expect(ImageCompareMetrics.clampSplit(-1.0) == 0.05)
        #expect(ImageCompareMetrics.clampSplit(0.0) == 0.05)
        #expect(ImageCompareMetrics.clampSplit(0.05) == 0.05)
        #expect(ImageCompareMetrics.clampSplit(0.5) == 0.5)
        #expect(ImageCompareMetrics.clampSplit(0.95) == 0.95)
        #expect(ImageCompareMetrics.clampSplit(1.0) == 0.95)
        #expect(ImageCompareMetrics.clampSplit(5.0) == 0.95)
        #expect(ImageCompareMetrics.clampSplit(-.infinity) == 0.05)
        #expect(ImageCompareMetrics.clampSplit(.infinity) == 0.95)
        #expect(ImageCompareMetrics.clampSplit(.nan) == 0.5)
    }

    @Test func clampZoomBoundsValuesToLoupeRange() {
        #expect(ImageCompareMetrics.clampZoom(-2.0) == 1.0)
        #expect(ImageCompareMetrics.clampZoom(0.5) == 1.0)
        #expect(ImageCompareMetrics.clampZoom(1.0) == 1.0)
        #expect(ImageCompareMetrics.clampZoom(2.0) == 2.0)
        #expect(ImageCompareMetrics.clampZoom(4.0) == 4.0)
        #expect(ImageCompareMetrics.clampZoom(8.0) == 4.0)
        #expect(ImageCompareMetrics.clampZoom(-.infinity) == 1.0)
        #expect(ImageCompareMetrics.clampZoom(.infinity) == 4.0)
        #expect(ImageCompareMetrics.clampZoom(.nan) == 1.0)
    }

    @Test func equatableComparesOriginalAndCompressedBytes() {
        let first = ImageCompareMetrics(originalBytes: 2_000, compressedBytes: 800)
        let second = ImageCompareMetrics(originalBytes: 2_000, compressedBytes: 800)
        let different = ImageCompareMetrics(originalBytes: 2_000, compressedBytes: 900)
        #expect(first == second)
        #expect(first != different)
    }
}
