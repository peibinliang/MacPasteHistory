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
/// Automatically strips static top/bottom toolbars (sticky headers/footers), ignores right-edge scrollbars,
/// supports high-velocity 60 FPS scrolling up to 90% single-frame viewport shift, and stages micro-shifts cleanly.
final class ScrollingImageStitcher {
    static let defaultMaxOutputPixelHeight = 64_000
    private static let profileBuckets = 48
    private static let sampleColumns = 192
    private static let staticRowDiffThreshold: Float = 4.2
    private static let unchangedFrameDiffThreshold: Float = 1.6
    private static let normalMaxAcceptableScore: Float = 14.5
    private static let smallOverlapMaxAcceptableScore: Float = 10.0

    private struct AnalyzedFrame {
        let cgImage: CGImage
        let width: Int
        let height: Int
        let buckets: [UInt8]
        let smoothedBuckets: [UInt8]
        let rowSpread: [Float]
        let verticalEdge: [Float]
    }

    private struct StripSegment {
        let image: CGImage
    }

    private struct PendingStep {
        let frame: AnalyzedFrame
        let shift: Int
        let scrollBottom: Int
        let stickyBottom: Int
    }

    let maxOutputPixelHeight: Int
    let minimumImmediateCommitRatio: CGFloat

    private var frameWidth: Int = 0
    private var frameHeight: Int = 0
    private var firstFrame: AnalyzedFrame?
    private var lastCommittedFrame: AnalyzedFrame?
    private var firstFrameInitialCropBottom: Int = 0
    private var lastStickyBottomRows: Int = 0
    private var middleStrips: [StripSegment] = []
    private var pendingStep: PendingStep?
    private(set) var acceptedFrameCount: Int = 0

    init(
        maxOutputPixelHeight: Int = ScrollingImageStitcher.defaultMaxOutputPixelHeight,
        minimumImmediateCommitRatio: CGFloat = 0
    ) {
        self.maxOutputPixelHeight = max(800, maxOutputPixelHeight)
        self.minimumImmediateCommitRatio = min(max(0, minimumImmediateCommitRatio), 0.35)
    }

    var currentTotalPixelHeight: Int {
        guard firstFrame != nil else { return 0 }
        let committedMiddleHeight = middleStrips.reduce(0) { $0 + $1.image.height }
        if let pending = pendingStep {
            let topBase = acceptedFrameCount <= 1 ? pending.scrollBottom : firstFrameInitialCropBottom
            let rawTotal = topBase + committedMiddleHeight + pending.shift + pending.stickyBottom
            return min(maxOutputPixelHeight, rawTotal)
        }
        if acceptedFrameCount <= 1 {
            return frameHeight
        }
        return firstFrameInitialCropBottom + committedMiddleHeight + lastStickyBottomRows
    }

    @discardableResult
    func flushPending() -> ScrollingStitchStepOutcome {
        guard let pending = pendingStep else {
            return .unchanged
        }
        pendingStep = nil
        return commitMatchedStep(
            candidate: pending.frame,
            shift: pending.shift,
            scrollBottom: pending.scrollBottom,
            stickyBottom: pending.stickyBottom,
            previousVisibleTotal: nil
        )
    }

    @discardableResult
    func appendFrame(_ cgImage: CGImage) -> ScrollingStitchStepOutcome {
        guard cgImage.width >= 32, cgImage.height >= 32 else {
            return .unchanged
        }

        guard let analyzed = Self.analyze(cgImage: cgImage) else {
            return .unchanged
        }

        guard let committed = lastCommittedFrame else {
            frameWidth = analyzed.width
            frameHeight = analyzed.height
            firstFrame = analyzed
            lastCommittedFrame = analyzed
            firstFrameInitialCropBottom = analyzed.height
            lastStickyBottomRows = 0
            pendingStep = nil
            acceptedFrameCount = 1
            return .initialized(totalPixelHeight: analyzed.height)
        }

        guard analyzed.width == frameWidth, analyzed.height == frameHeight else {
            return .unchanged
        }

        if currentTotalPixelHeight >= maxOutputPixelHeight {
            _ = flushPending()
            return .reachedMaxHeight(totalPixelHeight: currentTotalPixelHeight)
        }

        let referenceForUnchanged = pendingStep?.frame ?? committed
        let overallDiff = Self.meanRowDifference(
            lhs: referenceForUnchanged.buckets,
            lhsStart: 0,
            rhs: analyzed.buckets,
            rhsStart: 0,
            rowCount: frameHeight
        )
        if overallDiff < Self.unchangedFrameDiffThreshold {
            return .unchanged
        }

        if let directOutcome = evaluateCandidate(analyzed, against: committed) {
            switch directOutcome {
            case .overlapLost where pendingStep != nil:
                // Candidate jumped beyond lastCommittedFrame's window while we had an intermediate pending frame:
                // promote pendingStep first so its forward progress bridges the fast scroll!
                let priorTotal = currentTotalPixelHeight
                let flushOutcome = flushPending()
                if case .reachedMaxHeight = flushOutcome {
                    return flushOutcome
                }
                if let newCommitted = lastCommittedFrame,
                   let chainedOutcome = evaluateCandidate(
                       analyzed,
                       against: newCommitted,
                       baselineTotalBeforePromotion: priorTotal
                   ) {
                    return chainedOutcome
                }
                return .overlapLost
            default:
                return directOutcome
            }
        }

        return .unchanged
    }

    func buildStitchedCGImage(maxPixelWidth: Int? = nil, maxPixelHeight: Int? = nil) -> CGImage? {
        if maxPixelWidth == nil && maxPixelHeight == nil {
            _ = flushPending()
        }

        guard let first = firstFrame else {
            return nil
        }

        let activePending = pendingStep
        if acceptedFrameCount <= 1 && middleStrips.isEmpty && activePending == nil {
            return first.cgImage
        }

        let effectiveTopBottom: Int
        if acceptedFrameCount <= 1, let pending = activePending {
            effectiveTopBottom = pending.scrollBottom
        } else {
            effectiveTopBottom = firstFrameInitialCropBottom
        }

        let topSegmentHeight = min(max(1, effectiveTopBottom), frameHeight)
        guard let topCGImage = first.cgImage.cropping(
            to: CGRect(x: 0, y: 0, width: frameWidth, height: topSegmentHeight)
        ) else {
            return first.cgImage
        }

        var pendingStripImage: CGImage?
        let effectiveStickyBottom: Int
        let footerSourceFrame: AnalyzedFrame?

        if let pending = activePending {
            let committedHeight = topCGImage.height + middleStrips.reduce(0) { $0 + $1.image.height }
            let remaining = max(0, maxOutputPixelHeight - committedHeight - pending.stickyBottom)
            let clampedShift = min(pending.shift, remaining)
            if clampedShift > 0 {
                pendingStripImage = pending.frame.cgImage.cropping(
                    to: CGRect(
                        x: 0,
                        y: pending.scrollBottom - pending.shift,
                        width: frameWidth,
                        height: clampedShift
                    )
                )
            }
            effectiveStickyBottom = pending.stickyBottom
            footerSourceFrame = pending.frame
        } else {
            effectiveStickyBottom = lastStickyBottomRows
            footerSourceFrame = lastCommittedFrame
        }

        var footerCGImage: CGImage?
        if effectiveStickyBottom > 0, let last = footerSourceFrame {
            footerCGImage = last.cgImage.cropping(
                to: CGRect(
                    x: 0,
                    y: frameHeight - effectiveStickyBottom,
                    width: frameWidth,
                    height: effectiveStickyBottom
                )
            )
        }

        let pendingHeight = pendingStripImage?.height ?? 0
        let footerHeight = footerCGImage?.height ?? 0
        let fullTotalHeight = topCGImage.height
            + middleStrips.reduce(0) { $0 + $1.image.height }
            + pendingHeight
            + footerHeight

        var downscaleRatio: CGFloat = 1.0
        if let maxPixelWidth, maxPixelWidth > 0, frameWidth > maxPixelWidth {
            downscaleRatio = min(downscaleRatio, CGFloat(maxPixelWidth) / CGFloat(frameWidth))
        }
        if let maxPixelHeight, maxPixelHeight > 0, fullTotalHeight > maxPixelHeight {
            downscaleRatio = min(downscaleRatio, CGFloat(maxPixelHeight) / CGFloat(fullTotalHeight))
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

        let isFullResolutionOutput = (maxPixelWidth == nil && maxPixelHeight == nil)
        context.interpolationQuality = isFullResolutionOutput ? .none : .high

        if isFullResolutionOutput {
            var pixelCursorFromTop = 0
            func drawExactSegment(_ segment: CGImage) {
                let segH = segment.height
                let cgY = targetHeight - pixelCursorFromTop - segH
                context.draw(
                    segment,
                    in: CGRect(x: 0, y: cgY, width: targetWidth, height: segH)
                )
                pixelCursorFromTop += segH
            }
            drawExactSegment(topCGImage)
            for strip in middleStrips {
                drawExactSegment(strip.image)
            }
            if let pendingStripImage {
                drawExactSegment(pendingStripImage)
            }
            if let footerCGImage {
                drawExactSegment(footerCGImage)
            }
        } else {
            var cursorFromTop: CGFloat = 0
            let totalHeightFloat = CGFloat(targetHeight)
            func drawScaledSegment(_ segment: CGImage) {
                let scaledH = CGFloat(segment.height) * downscaleRatio
                let cgY = totalHeightFloat - cursorFromTop - scaledH
                context.draw(
                    segment,
                    in: CGRect(x: 0, y: cgY, width: CGFloat(targetWidth), height: scaledH)
                )
                cursorFromTop += scaledH
            }
            drawScaledSegment(topCGImage)
            for strip in middleStrips {
                drawScaledSegment(strip.image)
            }
            if let pendingStripImage {
                drawScaledSegment(pendingStripImage)
            }
            if let footerCGImage {
                drawScaledSegment(footerCGImage)
            }
        }

        return context.makeImage()
    }

    func buildPreviewNSImage(
        pointScale: CGFloat,
        maxPreviewPixelWidth: Int = 360,
        maxPreviewPixelHeight: Int = 8_192
    ) -> NSImage? {
        guard let cgImage = buildStitchedCGImage(
            maxPixelWidth: maxPreviewPixelWidth,
            maxPixelHeight: maxPreviewPixelHeight
        ) else {
            return nil
        }
        let size = NSSize(width: cgImage.width, height: cgImage.height)
        return NSImage(cgImage: cgImage, size: size)
    }

    // MARK: - Candidate Evaluation & Commit

    private func evaluateCandidate(
        _ analyzed: AnalyzedFrame,
        against reference: AnalyzedFrame,
        baselineTotalBeforePromotion: Int? = nil
    ) -> ScrollingStitchStepOutcome? {
        let maxStickyRows = frameHeight * 32 / 100
        let stickyTop = Self.detectStickyHeaderRows(lhs: reference, rhs: analyzed, maxRows: maxStickyRows)
        let stickyBottom = Self.detectStickyFooterRows(lhs: reference, rhs: analyzed, maxRows: maxStickyRows)

        let scrollTop = stickyTop
        let scrollBottom = frameHeight - stickyBottom
        let bandHeight = scrollBottom - scrollTop
        guard bandHeight >= 28 else {
            return .unchanged
        }

        let bandDiff = Self.meanRowDifference(
            lhs: reference.buckets,
            lhsStart: scrollTop,
            rhs: analyzed.buckets,
            rhsStart: scrollTop,
            rowCount: bandHeight
        )
        if bandDiff < Self.unchangedFrameDiffThreshold {
            return .unchanged
        }

        let downwardMatch = Self.findBestDownwardShift(
            older: reference,
            newer: analyzed,
            scrollTop: scrollTop,
            scrollBottom: scrollBottom
        )
        let upwardMatch = Self.findBestDownwardShift(
            older: analyzed,
            newer: reference,
            scrollTop: scrollTop,
            scrollBottom: scrollBottom
        )

        if let down = downwardMatch {
            // Only treat as reverse/upward scroll if upward alignment is decisively better than downward alignment.
            if let up = upwardMatch, up.score + 2.0 < down.score {
                return .unchanged
            }
            let previousVisibleTotal = baselineTotalBeforePromotion ?? currentTotalPixelHeight
            let minImmediateShift = Int((CGFloat(bandHeight) * minimumImmediateCommitRatio).rounded())

            if down.shift < minImmediateShift {
                if let existingPending = pendingStep, down.shift <= existingPending.shift {
                    return .unchanged
                }
                pendingStep = PendingStep(
                    frame: analyzed,
                    shift: down.shift,
                    scrollBottom: scrollBottom,
                    stickyBottom: stickyBottom
                )
                let newVisibleTotal = currentTotalPixelHeight
                if newVisibleTotal >= maxOutputPixelHeight {
                    return flushPending()
                }
                let added = max(0, newVisibleTotal - previousVisibleTotal)
                return added > 0
                    ? .appended(addedPixels: added, totalPixelHeight: newVisibleTotal)
                    : .unchanged
            }

            pendingStep = nil
            return commitMatchedStep(
                candidate: analyzed,
                shift: down.shift,
                scrollBottom: scrollBottom,
                stickyBottom: stickyBottom,
                previousVisibleTotal: previousVisibleTotal
            )
        }

        if upwardMatch != nil {
            return .unchanged
        }

        return .overlapLost
    }

    private func commitMatchedStep(
        candidate: AnalyzedFrame,
        shift: Int,
        scrollBottom: Int,
        stickyBottom: Int,
        previousVisibleTotal: Int?
    ) -> ScrollingStitchStepOutcome {
        let priorTotal = previousVisibleTotal ?? currentTotalPixelHeight
        if acceptedFrameCount == 1 {
            firstFrameInitialCropBottom = scrollBottom
        }

        let stripStartRow = scrollBottom - shift
        let committedMiddle = middleStrips.reduce(0) { $0 + $1.image.height }
        let remainingBudget = maxOutputPixelHeight - (firstFrameInitialCropBottom + committedMiddle + stickyBottom)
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
        guard let croppedView = candidate.cgImage.cropping(to: cropRect) else {
            return .unchanged
        }
        let standaloneStrip = Self.makeCompactCopy(of: croppedView) ?? croppedView

        middleStrips.append(StripSegment(image: standaloneStrip))
        lastCommittedFrame = candidate
        lastStickyBottomRows = stickyBottom
        acceptedFrameCount += 1

        let newTotal = currentTotalPixelHeight
        if clampedStripHeight < shift || newTotal >= maxOutputPixelHeight {
            return .reachedMaxHeight(totalPixelHeight: newTotal)
        }
        let added = max(1, previousVisibleTotal != nil ? max(0, newTotal - priorTotal) : clampedStripHeight)
        return .appended(addedPixels: added, totalPixelHeight: newTotal)
    }

    // MARK: - Fast Grayscale Bucket & Vertical Gradient Extraction

    private static func analyze(cgImage: CGImage) -> AnalyzedFrame? {
        let width = cgImage.width
        let height = cgImage.height
        let leftMargin = min(16, width / 14)
        let rightMargin = min(36, width / 8)
        let usableStart = leftMargin
        let usableEnd = max(usableStart + 8, width - rightMargin)
        let usableWidth = usableEnd - usableStart

        let sourceForSampling: CGImage
        if usableStart > 0 || usableWidth < width,
           let cropped = cgImage.cropping(
               to: CGRect(x: usableStart, y: 0, width: usableWidth, height: height)
           ) {
            sourceForSampling = cropped
        } else {
            sourceForSampling = cgImage
        }

        let cols = sampleColumns
        var rawGray = [UInt8](repeating: 255, count: cols * height)
        let graySpace = CGColorSpaceCreateDeviceGray()
        guard let context = CGContext(
            data: &rawGray,
            width: cols,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: cols,
            space: graySpace,
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else {
            return nil
        }
        context.interpolationQuality = .medium
        context.setFillColor(gray: 1.0, alpha: 1.0)
        context.fill(CGRect(x: 0, y: 0, width: cols, height: height))
        context.draw(sourceForSampling, in: CGRect(x: 0, y: 0, width: cols, height: height))

        let bucketsCount = profileBuckets
        let samplesPerBucket = cols / bucketsCount // 4
        var buckets = [UInt8](repeating: 0, count: height * bucketsCount)
        var rowSpread = [Float](repeating: 0, count: height)

        for row in 0..<height {
            let srcBase = row * cols
            let dstBase = row * bucketsCount
            var minVal = 255
            var maxVal = 0

            for b in 0..<bucketsCount {
                let sOffset = srcBase + b * samplesPerBucket
                let sum = Int(rawGray[sOffset])
                    + Int(rawGray[sOffset + 1])
                    + Int(rawGray[sOffset + 2])
                    + Int(rawGray[sOffset + 3])
                let avg = (sum + 2) >> 2
                buckets[dstBase + b] = UInt8(avg)
                if avg < minVal { minVal = avg }
                if avg > maxVal { maxVal = avg }
            }
            rowSpread[row] = Float(maxVal - minVal)
        }

        var smoothedBuckets = [UInt8](repeating: 0, count: height * bucketsCount)
        var verticalEdge = [Float](repeating: 0, count: height)

        for row in 0..<height {
            let prevRow = max(0, row - 1)
            let nextRow = min(height - 1, row + 1)
            let prevBase = prevRow * bucketsCount
            let curBase = row * bucketsCount
            let nextBase = nextRow * bucketsCount

            var edgeDiffSum = 0
            for b in 0..<bucketsCount {
                let prevV = Int(buckets[prevBase + b])
                let curV = Int(buckets[curBase + b])
                let nextV = Int(buckets[nextBase + b])
                smoothedBuckets[curBase + b] = UInt8((prevV + (curV << 1) + nextV + 2) >> 2)
                edgeDiffSum += abs(curV - prevV)
            }
            verticalEdge[row] = Float(edgeDiffSum) / Float(bucketsCount)
        }

        return AnalyzedFrame(
            cgImage: cgImage,
            width: width,
            height: height,
            buckets: buckets,
            smoothedBuckets: smoothedBuckets,
            rowSpread: rowSpread,
            verticalEdge: verticalEdge
        )
    }

    // MARK: - Sticky Toolbar Detection

    private static func detectStickyHeaderRows(
        lhs: AnalyzedFrame,
        rhs: AnalyzedFrame,
        maxRows: Int
    ) -> Int {
        let limit = min(maxRows, min(lhs.height, rhs.height))
        var count = 0
        while count < limit {
            if singleRowSAD(lhs.buckets, lhsRow: count, rhs: rhs.buckets, rhsRow: count) > staticRowDiffThreshold {
                break
            }
            count += 1
        }
        // Trim trailing featureless blank margin rows unless bounded by a real horizontal edge
        while count > 0 {
            let boundaryIdx = min(lhs.height - 1, count)
            let hasBoundaryEdge = lhs.verticalEdge[boundaryIdx] >= 2.5 || rhs.verticalEdge[boundaryIdx] >= 2.5
                || lhs.verticalEdge[count - 1] >= 2.5 || rhs.verticalEdge[count - 1] >= 2.5
            let hasRowContent = lhs.rowSpread[count - 1] >= 5.0 || rhs.rowSpread[count - 1] >= 5.0
            if hasBoundaryEdge || hasRowContent {
                break
            }
            count -= 1
        }
        return count
    }

    private static func detectStickyFooterRows(
        lhs: AnalyzedFrame,
        rhs: AnalyzedFrame,
        maxRows: Int
    ) -> Int {
        let total = min(lhs.height, rhs.height)
        let limit = min(maxRows, total)
        var count = 0
        while count < limit {
            let idx = total - 1 - count
            if singleRowSAD(lhs.buckets, lhsRow: idx, rhs: rhs.buckets, rhsRow: idx) > staticRowDiffThreshold {
                break
            }
            count += 1
        }
        while count > 0 {
            let topOfFooterIdx = total - count
            let hasBoundaryEdge = lhs.verticalEdge[topOfFooterIdx] >= 2.5 || rhs.verticalEdge[topOfFooterIdx] >= 2.5
            let hasRowContent = lhs.rowSpread[topOfFooterIdx] >= 5.0 || rhs.rowSpread[topOfFooterIdx] >= 5.0
            if hasBoundaryEdge || hasRowContent {
                break
            }
            count -= 1
        }
        return count
    }

    // MARK: - Multi-Peak Coarse-to-Fine Overlap Matcher

    private static func findBestDownwardShift(
        older: AnalyzedFrame,
        newer: AnalyzedFrame,
        scrollTop: Int,
        scrollBottom: Int
    ) -> (shift: Int, score: Float)? {
        let bandHeight = scrollBottom - scrollTop
        let minShift = max(4, bandHeight / 80)
        let maxShift = min(bandHeight - 18, bandHeight * 90 / 100)
        guard minShift <= maxShift else {
            return nil
        }

        var coarseSamples: [(shift: Int, score: Float)] = []
        coarseSamples.reserveCapacity((maxShift - minShift) / 2 + 2)

        var s = minShift
        while s <= maxShift {
            if let score = coarseOverlapScore(
                older: older,
                newer: newer,
                scrollTop: scrollTop,
                scrollBottom: scrollBottom,
                shift: s
            ) {
                coarseSamples.append((s, score))
            }
            if s == maxShift { break }
            s = min(maxShift, s + 2)
        }

        guard !coarseSamples.isEmpty else {
            return nil
        }

        // Collect local minima + global top candidates so odd-pixel shifts or repetitive structures never miss true peak
        var candidatePeaks: [(shift: Int, score: Float)] = []
        for i in coarseSamples.indices {
            let cur = coarseSamples[i]
            let prevScore = i > 0 ? coarseSamples[i - 1].score : .greatestFiniteMagnitude
            let nextScore = i + 1 < coarseSamples.count ? coarseSamples[i + 1].score : .greatestFiniteMagnitude
            if cur.score <= prevScore && cur.score <= nextScore {
                candidatePeaks.append(cur)
            }
        }
        if candidatePeaks.isEmpty {
            candidatePeaks = coarseSamples
        }
        candidatePeaks.sort { $0.score < $1.score }

        var selectedPeaks: [Int] = []
        for peak in candidatePeaks {
            if selectedPeaks.allSatisfy({ abs($0 - peak.shift) >= 6 }) {
                selectedPeaks.append(peak.shift)
                if selectedPeaks.count >= 8 {
                    break
                }
            }
        }

        var bestShift: Int?
        var bestRawScore: Float = .greatestFiniteMagnitude
        var bestEffectiveScore: Float = .greatestFiniteMagnitude

        for center in selectedPeaks {
            let start = max(minShift, center - 3)
            let end = min(maxShift, center + 3)
            for shift in start...end {
                guard let rawScore = fineOverlapScore(
                    older: older,
                    newer: newer,
                    scrollTop: scrollTop,
                    scrollBottom: scrollBottom,
                    shift: shift
                ) else {
                    continue
                }
                // Slight tie-breaker favoring larger overlap when periodic rows produce near-identical scores
                let effectiveScore = rawScore + 0.30 * (Float(shift) / Float(max(1, bandHeight)))
                if effectiveScore < bestEffectiveScore {
                    bestEffectiveScore = effectiveScore
                    bestRawScore = rawScore
                    bestShift = shift
                }
            }
        }

        guard let resolvedShift = bestShift else {
            return nil
        }
        let overlapRows = bandHeight - resolvedShift
        let maxAllowedScore: Float = overlapRows < (bandHeight * 18 / 100)
            ? smallOverlapMaxAcceptableScore
            : normalMaxAcceptableScore
        guard bestRawScore <= maxAllowedScore else {
            return nil
        }
        return (resolvedShift, bestRawScore)
    }

    private static func coarseOverlapScore(
        older: AnalyzedFrame,
        newer: AnalyzedFrame,
        scrollTop: Int,
        scrollBottom: Int,
        shift: Int
    ) -> Float? {
        let overlapRows = (scrollBottom - scrollTop) - shift
        guard overlapRows >= 18 else {
            return nil
        }

        var weightedDiffSum: Float = 0
        var weightSum: Float = 0
        var anchorCount = 0
        var spreadCount = 0

        var offset = 0
        while offset < overlapRows {
            let rOld = scrollTop + shift + offset
            let rNew = scrollTop + offset
            let diff = singleRowSAD(older.smoothedBuckets, lhsRow: rOld, rhs: newer.smoothedBuckets, rhsRow: rNew)
            let isAnchor = older.verticalEdge[rOld] >= 1.8 || newer.verticalEdge[rNew] >= 1.8
            let hasSpread = older.rowSpread[rOld] >= 7.0 || newer.rowSpread[rNew] >= 7.0
            if isAnchor { anchorCount += 1 }
            if hasSpread { spreadCount += 1 }

            let weight: Float = isAnchor ? 3.5 : (hasSpread ? 1.4 : 0.3)
            weightedDiffSum += diff * weight
            weightSum += weight
            offset += 2
        }

        guard (anchorCount >= 1 || spreadCount >= 2), weightSum > 0 else {
            return nil
        }
        return weightedDiffSum / weightSum
    }

    private static func fineOverlapScore(
        older: AnalyzedFrame,
        newer: AnalyzedFrame,
        scrollTop: Int,
        scrollBottom: Int,
        shift: Int
    ) -> Float? {
        let overlapRows = (scrollBottom - scrollTop) - shift
        guard overlapRows >= 18 else {
            return nil
        }

        var weightedCostSum: Float = 0
        var weightSum: Float = 0
        var anchorRows = 0
        var spreadRows = 0

        for offset in 0..<overlapRows {
            let rOld = scrollTop + shift + offset
            let rNew = scrollTop + offset
            let lumaSAD = singleRowSAD(older.buckets, lhsRow: rOld, rhs: newer.buckets, rhsRow: rNew)
            let edgeDiff = abs(older.verticalEdge[rOld] - newer.verticalEdge[rNew])
            let isAnchor = older.verticalEdge[rOld] >= 2.0 || newer.verticalEdge[rNew] >= 2.0
            let hasSpread = older.rowSpread[rOld] >= 7.0 || newer.rowSpread[rNew] >= 7.0

            if isAnchor { anchorRows += 1 }
            if hasSpread { spreadRows += 1 }

            let weight: Float = isAnchor ? 4.0 : (hasSpread ? 1.5 : 0.3)
            weightedCostSum += (lumaSAD + 0.45 * edgeDiff) * weight
            weightSum += weight
        }

        let minAnchors = overlapRows >= 48 ? 3 : 2
        let hasSufficientFeatures = anchorRows >= minAnchors || (spreadRows >= 5 && anchorRows >= 1)
        guard hasSufficientFeatures, weightSum > 0 else {
            return nil
        }
        return weightedCostSum / weightSum
    }

    private static func meanRowDifference(
        lhs: [UInt8],
        lhsStart: Int,
        rhs: [UInt8],
        rhsStart: Int,
        rowCount: Int
    ) -> Float {
        guard rowCount > 0 else { return 0 }
        var total: Float = 0
        for i in 0..<rowCount {
            total += singleRowSAD(lhs, lhsRow: lhsStart + i, rhs: rhs, rhsRow: rhsStart + i)
        }
        return total / Float(rowCount)
    }

    private static func singleRowSAD(
        _ lhs: [UInt8],
        lhsRow: Int,
        rhs: [UInt8],
        rhsRow: Int
    ) -> Float {
        let lhsBase = lhsRow * profileBuckets
        let rhsBase = rhsRow * profileBuckets
        var diffSum = 0
        for i in 0..<profileBuckets {
            diffSum += abs(Int(lhs[lhsBase + i]) - Int(rhs[rhsBase + i]))
        }
        return Float(diffSum) / Float(profileBuckets)
    }

    private static func makeCompactCopy(of image: CGImage) -> CGImage? {
        let width = image.width
        let height = image.height
        guard width > 0, height > 0 else { return nil }
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        context.interpolationQuality = .none
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }
}
