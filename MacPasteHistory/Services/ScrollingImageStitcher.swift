import AppKit
import CoreGraphics
import Foundation

enum ScrollingStitchStepOutcome: Equatable, Sendable {
    case initialized(totalPixelHeight: Int)
    case unchanged
    case appended(addedPixels: Int, totalPixelHeight: Int)
    case overlapLost
    case reachedMaxHeight(totalPixelHeight: Int)
}

/// Pure pixel-level vertical scrolling screenshot stitcher.
/// Automatically strips static top/bottom toolbars (sticky headers/footers) and ignores right-edge scrollbars.
final class ScrollingImageStitcher {
    static let defaultMaxOutputPixelHeight = 24_000
    private static let profileBuckets = 32
    private static let staticRowDiffThreshold: Float = 4.0
    private static let unchangedFrameDiffThreshold: Float = 1.8
    private static let maxAcceptableMatchSAD: Float = 13.5

    private struct RowSignature {
        let buckets: [UInt8]
        let horizontalSpread: Float
    }

    private struct AnalyzedFrame {
        let cgImage: CGImage
        let width: Int
        let height: Int
        let signatures: [RowSignature]
    }

    private struct StripSegment {
        let image: CGImage
    }

    let maxOutputPixelHeight: Int
    private var frameWidth: Int = 0
    private var frameHeight: Int = 0
    private var firstFrame: AnalyzedFrame?
    private var lastAcceptedFrame: AnalyzedFrame?
    private var firstFrameInitialCropBottom: Int = 0
    private var lastStickyBottomRows: Int = 0
    private var middleStrips: [StripSegment] = []
    private(set) var acceptedFrameCount: Int = 0

    init(maxOutputPixelHeight: Int = ScrollingImageStitcher.defaultMaxOutputPixelHeight) {
        self.maxOutputPixelHeight = max(800, maxOutputPixelHeight)
    }

    var currentTotalPixelHeight: Int {
        guard firstFrame != nil else { return 0 }
        let middleHeight = middleStrips.reduce(0) { $0 + $1.image.height }
        if acceptedFrameCount <= 1 {
            return frameHeight
        }
        return firstFrameInitialCropBottom + middleHeight + lastStickyBottomRows
    }

    @discardableResult
    func appendFrame(_ cgImage: CGImage) -> ScrollingStitchStepOutcome {
        guard cgImage.width >= 32, cgImage.height >= 32 else {
            return .unchanged
        }

        guard let analyzed = Self.analyze(cgImage: cgImage) else {
            return .unchanged
        }

        guard let previous = lastAcceptedFrame else {
            frameWidth = analyzed.width
            frameHeight = analyzed.height
            firstFrame = analyzed
            lastAcceptedFrame = analyzed
            firstFrameInitialCropBottom = analyzed.height
            lastStickyBottomRows = 0
            acceptedFrameCount = 1
            return .initialized(totalPixelHeight: analyzed.height)
        }

        guard analyzed.width == frameWidth, analyzed.height == frameHeight else {
            return .unchanged
        }

        if currentTotalPixelHeight >= maxOutputPixelHeight {
            return .reachedMaxHeight(totalPixelHeight: currentTotalPixelHeight)
        }

        let overallDiff = Self.meanRowDifference(
            lhs: previous.signatures,
            lhsStart: 0,
            rhs: analyzed.signatures,
            rhsStart: 0,
            rowCount: frameHeight
        )
        if overallDiff < Self.unchangedFrameDiffThreshold {
            return .unchanged
        }

        let maxStickyRows = frameHeight * 32 / 100
        let stickyTop = Self.detectStaticPrefixRows(
            lhs: previous.signatures,
            rhs: analyzed.signatures,
            maxRows: maxStickyRows
        )
        let stickyBottom = Self.detectStaticSuffixRows(
            lhs: previous.signatures,
            rhs: analyzed.signatures,
            maxRows: maxStickyRows
        )

        let scrollTop = stickyTop
        let scrollBottom = frameHeight - stickyBottom
        let bandHeight = scrollBottom - scrollTop
        guard bandHeight >= 32 else {
            return .unchanged
        }

        let bandDiff = Self.meanRowDifference(
            lhs: previous.signatures,
            lhsStart: scrollTop,
            rhs: analyzed.signatures,
            rhsStart: scrollTop,
            rowCount: bandHeight
        )
        if bandDiff < Self.unchangedFrameDiffThreshold {
            return .unchanged
        }

        // Check if user scrolled upward (reverse direction): candidate's lower part matches previous's upper part.
        if let upwardMatch = Self.findBestDownwardShift(
            older: analyzed.signatures,
            newer: previous.signatures,
            scrollTop: scrollTop,
            scrollBottom: scrollBottom
        ), upwardMatch.meanSAD <= Self.maxAcceptableMatchSAD {
            return .unchanged
        }

        guard let match = Self.findBestDownwardShift(
            older: previous.signatures,
            newer: analyzed.signatures,
            scrollTop: scrollTop,
            scrollBottom: scrollBottom
        ), match.meanSAD <= Self.maxAcceptableMatchSAD else {
            return .overlapLost
        }

        let shift = match.shift
        if acceptedFrameCount == 1 {
            // Lock in the first frame's top + scrollable body (excluding the sticky footer, which goes at the end).
            firstFrameInitialCropBottom = scrollBottom
        } else if stickyBottom != lastStickyBottomRows {
            // Adjust gracefully if sticky footer height stabilized slightly between frames.
            let deltaFooter = lastStickyBottomRows - stickyBottom
            if deltaFooter > 0 {
                // Footer shrank: safe to keep existing strips; new strip covers bottom.
            }
        }

        let stripStartRow = scrollBottom - shift
        let remainingBudget = maxOutputPixelHeight - (firstFrameInitialCropBottom + middleStrips.reduce(0) { $0 + $1.image.height } + stickyBottom)
        guard remainingBudget > 0 else {
            return .reachedMaxHeight(totalPixelHeight: currentTotalPixelHeight)
        }

        let clampedStripHeight = min(shift, remainingBudget)
        let cropRect = CGRect(
            x: 0,
            y: stripStartRow,
            width: frameWidth,
            height: clampedStripHeight
        )
        guard let croppedStrip = cgImage.cropping(to: cropRect) else {
            return .unchanged
        }

        middleStrips.append(StripSegment(image: croppedStrip))
        lastAcceptedFrame = analyzed
        lastStickyBottomRows = stickyBottom
        acceptedFrameCount += 1

        let newTotal = currentTotalPixelHeight
        if clampedStripHeight < shift || newTotal >= maxOutputPixelHeight {
            return .reachedMaxHeight(totalPixelHeight: newTotal)
        }
        return .appended(addedPixels: clampedStripHeight, totalPixelHeight: newTotal)
    }

    func buildStitchedCGImage(maxPixelWidth: Int? = nil) -> CGImage? {
        guard let first = firstFrame else {
            return nil
        }
        if acceptedFrameCount <= 1 || middleStrips.isEmpty {
            return first.cgImage
        }

        let topSegmentHeight = min(max(1, firstFrameInitialCropBottom), frameHeight)
        guard let topCGImage = first.cgImage.cropping(
            to: CGRect(x: 0, y: 0, width: frameWidth, height: topSegmentHeight)
        ) else {
            return first.cgImage
        }

        var footerCGImage: CGImage?
        if lastStickyBottomRows > 0, let last = lastAcceptedFrame {
            footerCGImage = last.cgImage.cropping(
                to: CGRect(
                    x: 0,
                    y: frameHeight - lastStickyBottomRows,
                    width: frameWidth,
                    height: lastStickyBottomRows
                )
            )
        }

        let footerHeight = footerCGImage?.height ?? 0
        let fullTotalHeight = topCGImage.height
            + middleStrips.reduce(0) { $0 + $1.image.height }
            + footerHeight

        let downscaleRatio: CGFloat
        if let maxPixelWidth, maxPixelWidth > 0, frameWidth > maxPixelWidth {
            downscaleRatio = CGFloat(maxPixelWidth) / CGFloat(frameWidth)
        } else {
            downscaleRatio = 1.0
        }

        let targetWidth = max(1, Int((CGFloat(frameWidth) * downscaleRatio).rounded()))
        let targetHeight = max(1, Int((CGFloat(fullTotalHeight) * downscaleRatio).rounded()))

        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil,
            width: targetWidth,
            height: targetHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return first.cgImage
        }

        // CoreGraphics context has bottom-left origin (y = 0 at bottom), so draw from top downward.
        var cursorFromTop: CGFloat = 0
        let totalHeightFloat = CGFloat(targetHeight)
        func drawSegment(_ segment: CGImage) {
            let scaledH = CGFloat(segment.height) * downscaleRatio
            let cgY = totalHeightFloat - cursorFromTop - scaledH
            context.draw(
                segment,
                in: CGRect(x: 0, y: cgY, width: CGFloat(targetWidth), height: scaledH)
            )
            cursorFromTop += scaledH
        }

        drawSegment(topCGImage)
        for strip in middleStrips {
            drawSegment(strip.image)
        }
        if let footerCGImage {
            drawSegment(footerCGImage)
        }

        return context.makeImage()
    }

    func buildPreviewNSImage(pointScale: CGFloat, maxPreviewPixelWidth: Int = 380) -> NSImage? {
        guard let cgImage = buildStitchedCGImage(maxPixelWidth: maxPreviewPixelWidth) else {
            return nil
        }
        let size = NSSize(width: cgImage.width, height: cgImage.height)
        return NSImage(cgImage: cgImage, size: size)
    }

    // MARK: - Row Feature & Overlap Matching

    private static func analyze(cgImage: CGImage) -> AnalyzedFrame? {
        let width = cgImage.width
        let height = cgImage.height
        let bytesPerRow = width * 4
        var rgba = [UInt8](repeating: 0, count: bytesPerRow * height)
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: &rgba,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

        // Ignore narrow side margins so window borders and right-side scrollbars don't skew matching.
        let leftMargin = min(16, width / 12)
        let rightMargin = min(32, width / 8)
        let usableStart = leftMargin
        let usableEnd = max(usableStart + 8, width - rightMargin)
        let usableWidth = usableEnd - usableStart

        var signatures: [RowSignature] = []
        signatures.reserveCapacity(height)

        for row in 0..<height {
            let rowBase = row * bytesPerRow
            var buckets = [UInt8](repeating: 0, count: profileBuckets)
            var minBucket: Float = 255
            var maxBucket: Float = 0

            for b in 0..<profileBuckets {
                let colStart = usableStart + (b * usableWidth) / profileBuckets
                let colEnd = max(colStart + 1, usableStart + ((b + 1) * usableWidth) / profileBuckets)
                var sum: Int = 0
                var count: Int = 0
                var x = colStart
                while x < colEnd {
                    let offset = rowBase + x * 4
                    let r = Int(rgba[offset])
                    let g = Int(rgba[offset + 1])
                    let bl = Int(rgba[offset + 2])
                    // Fast integer BT.601 luma approximation
                    let luma = (r * 77 + g * 150 + bl * 29) >> 8
                    sum += luma
                    count += 1
                    x += 2
                }
                let avg = UInt8(clamping: sum / max(1, count))
                buckets[b] = avg
                let avgFloat = Float(avg)
                if avgFloat < minBucket { minBucket = avgFloat }
                if avgFloat > maxBucket { maxBucket = avgFloat }
            }

            signatures.append(
                RowSignature(
                    buckets: buckets,
                    horizontalSpread: maxBucket - minBucket
                )
            )
        }

        return AnalyzedFrame(
            cgImage: cgImage,
            width: width,
            height: height,
            signatures: signatures
        )
    }

    private static func detectStaticPrefixRows(
        lhs: [RowSignature],
        rhs: [RowSignature],
        maxRows: Int
    ) -> Int {
        let limit = min(maxRows, min(lhs.count, rhs.count))
        var count = 0
        while count < limit {
            if singleRowSAD(lhs[count], rhs[count]) > staticRowDiffThreshold {
                break
            }
            count += 1
        }
        return count
    }

    private static func detectStaticSuffixRows(
        lhs: [RowSignature],
        rhs: [RowSignature],
        maxRows: Int
    ) -> Int {
        let total = min(lhs.count, rhs.count)
        let limit = min(maxRows, total)
        var count = 0
        while count < limit {
            let idx = total - 1 - count
            if singleRowSAD(lhs[idx], rhs[idx]) > staticRowDiffThreshold {
                break
            }
            count += 1
        }
        return count
    }

    private static func findBestDownwardShift(
        older: [RowSignature],
        newer: [RowSignature],
        scrollTop: Int,
        scrollBottom: Int
    ) -> (shift: Int, meanSAD: Float)? {
        let bandHeight = scrollBottom - scrollTop
        let minShift = max(6, bandHeight / 55)
        let maxShift = bandHeight * 82 / 100
        guard minShift <= maxShift else {
            return nil
        }

        var bestShift: Int?
        var bestScore: Float = .greatestFiniteMagnitude

        // Coarse pass (step 2) then +/-1 refinement around best candidate
        var coarseShift = minShift
        var coarseBestShift = minShift
        var coarseBestScore: Float = .greatestFiniteMagnitude

        while coarseShift <= maxShift {
            if let score = overlapScore(
                older: older,
                newer: newer,
                scrollTop: scrollTop,
                scrollBottom: scrollBottom,
                shift: coarseShift,
                rowStep: 2
            ), score < coarseBestScore {
                coarseBestScore = score
                coarseBestShift = coarseShift
            }
            coarseShift += 2
        }

        let refineStart = max(minShift, coarseBestShift - 3)
        let refineEnd = min(maxShift, coarseBestShift + 3)
        for shift in refineStart...refineEnd {
            if let score = overlapScore(
                older: older,
                newer: newer,
                scrollTop: scrollTop,
                scrollBottom: scrollBottom,
                shift: shift,
                rowStep: 1
            ), score < bestScore {
                bestScore = score
                bestShift = shift
            }
        }

        guard let resolvedShift = bestShift else {
            return nil
        }
        return (resolvedShift, bestScore)
    }

    private static func overlapScore(
        older: [RowSignature],
        newer: [RowSignature],
        scrollTop: Int,
        scrollBottom: Int,
        shift: Int,
        rowStep: Int
    ) -> Float? {
        let overlapRows = (scrollBottom - scrollTop) - shift
        guard overlapRows >= 20 else {
            return nil
        }

        var weightedDiffSum: Float = 0
        var weightSum: Float = 0
        var informativeRows = 0

        var offset = 0
        while offset < overlapRows {
            let olderRow = older[scrollTop + shift + offset]
            let newerRow = newer[scrollTop + offset]
            let diff = singleRowSAD(olderRow, newerRow)
            let isInformative = olderRow.horizontalSpread >= 8.0 || newerRow.horizontalSpread >= 8.0
            let weight: Float = isInformative ? 3.0 : 0.5
            if isInformative {
                informativeRows += 1
            }
            weightedDiffSum += diff * weight
            weightSum += weight
            offset += rowStep
        }

        // Reject degenerate matches on completely blank uniform backgrounds.
        let minRequiredInformative = max(2, 5 / max(1, rowStep))
        guard informativeRows >= minRequiredInformative, weightSum > 0 else {
            return nil
        }

        return weightedDiffSum / weightSum
    }

    private static func meanRowDifference(
        lhs: [RowSignature],
        lhsStart: Int,
        rhs: [RowSignature],
        rhsStart: Int,
        rowCount: Int
    ) -> Float {
        guard rowCount > 0 else { return 0 }
        var total: Float = 0
        for i in 0..<rowCount {
            total += singleRowSAD(lhs[lhsStart + i], rhs[rhsStart + i])
        }
        return total / Float(rowCount)
    }

    private static func singleRowSAD(_ a: RowSignature, _ b: RowSignature) -> Float {
        var diffSum = 0
        for i in 0..<profileBuckets {
            diffSum += abs(Int(a.buckets[i]) - Int(b.buckets[i]))
        }
        return Float(diffSum) / Float(profileBuckets)
    }
}
