import AppKit
import CoreGraphics
import Foundation

struct LocatedScreenRegion: Equatable, Sendable {
    let displayID: CGDirectDisplayID
    /// AppKit global screen coordinates (bottom-left origin).
    let appKitScreenRect: CGRect
    /// Display-local top-left coordinates (used by `ScreenCaptureKit` `sourceRect`).
    let displayLocalTopLeftRect: CGRect
    let pixelWidth: Int
    let pixelHeight: Int
    let didMatchExactPixels: Bool
}

enum ScrollingRegionLocator {
    private static let coarseDivisor = 4
    private static let maxAcceptableMAD: Float = 14.0
    private static let dragSizeTolerancePoints: CGFloat = 18.0
    private static let localRefineRadiusPixels = 28
    private static let coarseRefineRadiusPixels = 16

    /// Locates `templateCGImage` inside `fullDisplayCGImage` and converts the result into both AppKit global and display-local rects.
    static func locateRegion(
        templateCGImage: CGImage,
        templatePointSize: CGSize,
        in fullDisplayCGImage: CGImage,
        displayID: CGDirectDisplayID,
        screenFrame: CGRect,
        selectionHint: ScreenshotSelectionHint? = nil
    ) -> LocatedScreenRegion {
        let scaleX = screenFrame.width > 0
            ? max(1.0, CGFloat(fullDisplayCGImage.width) / screenFrame.width)
            : 1.0
        let scaleY = screenFrame.height > 0
            ? max(1.0, CGFloat(fullDisplayCGImage.height) / screenFrame.height)
            : 1.0

        if let dragRegion = locateUsingDragHint(
            templateCGImage: templateCGImage,
            in: fullDisplayCGImage,
            displayID: displayID,
            screenFrame: screenFrame,
            scaleX: scaleX,
            scaleY: scaleY,
            selectionHint: selectionHint
        ) {
            return dragRegion
        }

        let preferredPixelCenter = pixelPoint(
            fromAppKitPoint: selectionHint?.releaseAppKitPoint,
            screenFrame: screenFrame,
            scaleX: scaleX,
            scaleY: scaleY
        )

        if let matchedPixelOrigin = matchPixelTopLeft(
            template: templateCGImage,
            in: fullDisplayCGImage,
            preferredPixelPoint: preferredPixelCenter
        ) {
            return buildLocatedRegion(
                pixelOrigin: matchedPixelOrigin,
                pixelWidth: templateCGImage.width,
                pixelHeight: templateCGImage.height,
                displayID: displayID,
                screenFrame: screenFrame,
                scaleX: scaleX,
                scaleY: scaleY,
                didMatchExactPixels: true
            )
        }

        return buildFallbackRegion(
            templateCGImage: templateCGImage,
            templatePointSize: templatePointSize,
            displayID: displayID,
            screenFrame: screenFrame,
            scaleX: scaleX,
            scaleY: scaleY,
            releaseAppKitPoint: selectionHint?.releaseAppKitPoint
        )
    }

    private static func locateUsingDragHint(
        templateCGImage: CGImage,
        in fullDisplayCGImage: CGImage,
        displayID: CGDirectDisplayID,
        screenFrame: CGRect,
        scaleX: CGFloat,
        scaleY: CGFloat,
        selectionHint: ScreenshotSelectionHint?
    ) -> LocatedScreenRegion? {
        guard let hint = selectionHint,
              let dragRect = hint.dragAppKitRect,
              hint.displayID == nil || hint.displayID == displayID,
              dragRect.intersects(screenFrame),
              templateCGImage.width <= fullDisplayCGImage.width,
              templateCGImage.height <= fullDisplayCGImage.height else {
            return nil
        }

        let expectedPointWidth = CGFloat(templateCGImage.width) / scaleX
        let expectedPointHeight = CGFloat(templateCGImage.height) / scaleY
        guard abs(dragRect.width - expectedPointWidth) <= dragSizeTolerancePoints,
              abs(dragRect.height - expectedPointHeight) <= dragSizeTolerancePoints else {
            return nil
        }

        let rawPixelX = Int(((dragRect.minX - screenFrame.minX) * scaleX).rounded())
        let rawPixelY = Int(((screenFrame.maxY - dragRect.maxY) * scaleY).rounded())
        let clampedX = max(0, min(fullDisplayCGImage.width - templateCGImage.width, rawPixelX))
        let clampedY = max(0, min(fullDisplayCGImage.height - templateCGImage.height, rawPixelY))

        if let templateLuma = grayscaleBuffer(
            for: templateCGImage,
            width: templateCGImage.width,
            height: templateCGImage.height
        ),
           let refined = refineFullResolutionWindow(
               template: templateCGImage,
               templateLuma: templateLuma,
               in: fullDisplayCGImage,
               approxOrigin: (clampedX, clampedY),
               radiusPixels: localRefineRadiusPixels
           ) {
            return buildLocatedRegion(
                pixelOrigin: refined.origin,
                pixelWidth: templateCGImage.width,
                pixelHeight: templateCGImage.height,
                displayID: displayID,
                screenFrame: screenFrame,
                scaleX: scaleX,
                scaleY: scaleY,
                didMatchExactPixels: true
            )
        }

        return buildLocatedRegion(
            pixelOrigin: (clampedX, clampedY),
            pixelWidth: templateCGImage.width,
            pixelHeight: templateCGImage.height,
            displayID: displayID,
            screenFrame: screenFrame,
            scaleX: scaleX,
            scaleY: scaleY,
            didMatchExactPixels: false
        )
    }

    static func matchPixelTopLeft(
        template: CGImage,
        in fullImage: CGImage,
        preferredPixelPoint: (x: Int, y: Int)? = nil
    ) -> (x: Int, y: Int)? {
        guard template.width <= fullImage.width,
              template.height <= fullImage.height,
              template.width >= 32,
              template.height >= 32 else {
            return nil
        }

        let smallFullW = max(16, fullImage.width / coarseDivisor)
        let smallFullH = max(16, fullImage.height / coarseDivisor)
        let smallTempW = max(8, Int((Double(template.width) / Double(coarseDivisor)).rounded()))
        let smallTempH = max(8, Int((Double(template.height) / Double(coarseDivisor)).rounded()))
        guard smallTempW <= smallFullW,
              smallTempH <= smallFullH,
              let fullLuma = grayscaleBuffer(for: fullImage, width: smallFullW, height: smallFullH),
              let tempLuma = grayscaleBuffer(for: template, width: smallTempW, height: smallTempH),
              let fullResTempLuma = grayscaleBuffer(for: template, width: template.width, height: template.height) else {
            return nil
        }

        let samples = makeContrastSortedSamples(luma: tempLuma, width: smallTempW, height: smallTempH)
        guard samples.isEmpty == false else { return nil }

        let coarseCandidates = findTopCoarseCandidates(
            samples: samples,
            fullLuma: fullLuma,
            fullWidth: smallFullW,
            fullHeight: smallFullH,
            tempWidth: smallTempW,
            tempHeight: smallTempH,
            preferredSmallPoint: preferredPixelPoint.map { ($0.x / coarseDivisor, $0.y / coarseDivisor) }
        )

        var bestRefined: (origin: (x: Int, y: Int), mad: Float)?
        for candidate in coarseCandidates {
            let approxOrigin = (
                max(0, min(fullImage.width - template.width, candidate.x * coarseDivisor)),
                max(0, min(fullImage.height - template.height, candidate.y * coarseDivisor))
            )
            guard let refined = refineFullResolutionWindow(
                template: template,
                templateLuma: fullResTempLuma,
                in: fullImage,
                approxOrigin: approxOrigin,
                radiusPixels: coarseRefineRadiusPixels
            ) else {
                continue
            }
            if let currentBest = bestRefined {
                if refined.mad < currentBest.mad {
                    bestRefined = refined
                }
            } else {
                bestRefined = refined
            }
        }

        return bestRefined?.origin
    }

    private struct CoarseSample {
        let dx: Int
        let dy: Int
        let value: Int
        let contrast: Int
    }

    private static func makeContrastSortedSamples(
        luma: [UInt8],
        width: Int,
        height: Int
    ) -> [CoarseSample] {
        let gridStepsX = min(16, width)
        let gridStepsY = min(12, height)
        var samples: [CoarseSample] = []
        samples.reserveCapacity(gridStepsX * gridStepsY)
        for gy in 0..<gridStepsY {
            let dy = (gy * (height - 1)) / max(1, gridStepsY - 1)
            for gx in 0..<gridStepsX {
                let dx = (gx * (width - 1)) / max(1, gridStepsX - 1)
                let val = Int(luma[dy * width + dx])
                let left = Int(luma[dy * width + max(0, dx - 1)])
                let up = Int(luma[max(0, dy - 1) * width + dx])
                samples.append(CoarseSample(
                    dx: dx,
                    dy: dy,
                    value: val,
                    contrast: abs(val - left) + abs(val - up)
                ))
            }
        }
        return samples.sorted { $0.contrast > $1.contrast }
    }

    private static func findTopCoarseCandidates(
        samples: [CoarseSample],
        fullLuma: [UInt8],
        fullWidth: Int,
        fullHeight: Int,
        tempWidth: Int,
        tempHeight: Int,
        preferredSmallPoint: (x: Int, y: Int)?
    ) -> [(x: Int, y: Int)] {
        let maxSearchX = fullWidth - tempWidth
        let maxSearchY = fullHeight - tempHeight
        let maxCandidateCount = 4
        let suppressionDistance = max(4, min(tempWidth, tempHeight) / 2)
        var topPeaks: [(x: Int, y: Int, score: Int)] = []
        let cutoffAllowance = samples.count * Int(maxAcceptableMAD + 6)

        for sy in 0...maxSearchY {
            for sx in 0...maxSearchX {
                let threshold = topPeaks.count == maxCandidateCount
                    ? min(cutoffAllowance, topPeaks[maxCandidateCount - 1].score)
                    : cutoffAllowance
                var diffSum = 0
                for sample in samples {
                    let fullVal = Int(fullLuma[(sy + sample.dy) * fullWidth + (sx + sample.dx)])
                    diffSum += abs(fullVal - sample.value)
                    if diffSum > threshold {
                        break
                    }
                }
                guard diffSum <= threshold else { continue }
                var tieBreakScore = diffSum * 4
                if let preferred = preferredSmallPoint {
                    let centerX = sx + tempWidth / 2
                    let centerY = sy + tempHeight / 2
                    let dist = abs(centerX - preferred.x) + abs(centerY - preferred.y)
                    tieBreakScore += min(3, dist / 64)
                }
                insertPeak(
                    x: sx,
                    y: sy,
                    score: tieBreakScore,
                    into: &topPeaks,
                    maxCount: maxCandidateCount,
                    suppressionDistance: suppressionDistance
                )
            }
        }
        return topPeaks.map { ($0.x, $0.y) }
    }

    private static func insertPeak(
        x: Int,
        y: Int,
        score: Int,
        into peaks: inout [(x: Int, y: Int, score: Int)],
        maxCount: Int,
        suppressionDistance: Int
    ) {
        if let nearIndex = peaks.firstIndex(where: {
            abs($0.x - x) < suppressionDistance && abs($0.y - y) < suppressionDistance
        }) {
            if score < peaks[nearIndex].score {
                peaks[nearIndex] = (x, y, score)
                peaks.sort { $0.score < $1.score }
            }
            return
        }
        peaks.append((x, y, score))
        peaks.sort { $0.score < $1.score }
        if peaks.count > maxCount {
            peaks.removeLast()
        }
    }

    private static func refineFullResolutionWindow(
        template: CGImage,
        templateLuma: [UInt8],
        in fullImage: CGImage,
        approxOrigin: (x: Int, y: Int),
        radiusPixels: Int
    ) -> (origin: (x: Int, y: Int), mad: Float)? {
        let winX = max(0, approxOrigin.x - radiusPixels)
        let winY = max(0, approxOrigin.y - radiusPixels)
        let winMaxX = min(fullImage.width, approxOrigin.x + template.width + radiusPixels)
        let winMaxY = min(fullImage.height, approxOrigin.y + template.height + radiusPixels)
        let winW = winMaxX - winX
        let winH = winMaxY - winY
        guard winW >= template.width,
              winH >= template.height,
              let subImage = fullImage.cropping(to: CGRect(x: winX, y: winY, width: winW, height: winH)),
              let subLuma = grayscaleBuffer(for: subImage, width: winW, height: winH) else {
            return nil
        }

        let fineSamples = makeFineSamples(
            templateLuma: templateLuma,
            width: template.width,
            height: template.height
        )
        guard fineSamples.isEmpty == false else { return nil }

        let preferredLX = approxOrigin.x - winX
        let preferredLY = approxOrigin.y - winY
        var bestLX = preferredLX
        var bestLY = preferredLY
        var bestDiff = Int.max
        var bestDistance = Int.max

        for ly in 0...(winH - template.height) {
            for lx in 0...(winW - template.width) {
                var sum = 0
                for sample in fineSamples {
                    sum += abs(Int(subLuma[(ly + sample.dy) * winW + (lx + sample.dx)]) - sample.value)
                    if sum > bestDiff {
                        break
                    }
                }
                let distance = abs(lx - preferredLX) + abs(ly - preferredLY)
                if sum < bestDiff || (sum == bestDiff && distance < bestDistance) {
                    bestDiff = sum
                    bestDistance = distance
                    bestLX = lx
                    bestLY = ly
                }
            }
        }

        let fineMAD = Float(bestDiff) / Float(fineSamples.count)
        guard fineMAD <= maxAcceptableMAD else {
            return nil
        }
        return ((winX + bestLX, winY + bestLY), fineMAD)
    }

    private static func makeFineSamples(
        templateLuma: [UInt8],
        width: Int,
        height: Int
    ) -> [(dx: Int, dy: Int, value: Int)] {
        let scanStepX = max(1, width / 640)
        let scanStepY = max(1, height / 480)
        var horizontalEdges: [(dx: Int, dy: Int, value: Int, grad: Int)] = []
        var verticalEdges: [(dx: Int, dy: Int, value: Int, grad: Int)] = []
        for dy in stride(from: scanStepY, to: height, by: scanStepY) {
            let rowOffset = dy * width
            let prevRowOffset = (dy - scanStepY) * width
            for dx in stride(from: scanStepX, to: width, by: scanStepX) {
                let val = Int(templateLuma[rowOffset + dx])
                let gradX = abs(val - Int(templateLuma[rowOffset + dx - scanStepX]))
                let gradY = abs(val - Int(templateLuma[prevRowOffset + dx]))
                if gradX >= 8 {
                    horizontalEdges.append((dx, dy, val, gradX))
                }
                if gradY >= 8 {
                    verticalEdges.append((dx, dy, val, gradY))
                }
            }
        }
        horizontalEdges.sort { $0.grad > $1.grad }
        verticalEdges.sort { $0.grad > $1.grad }

        var result: [(dx: Int, dy: Int, value: Int)] = []
        for edge in horizontalEdges.prefix(80) {
            result.append((edge.dx, edge.dy, edge.value))
            let leftX = max(0, edge.dx - scanStepX)
            result.append((leftX, edge.dy, Int(templateLuma[edge.dy * width + leftX])))
        }
        for edge in verticalEdges.prefix(80) {
            result.append((edge.dx, edge.dy, edge.value))
            let upY = max(0, edge.dy - scanStepY)
            result.append((edge.dx, upY, Int(templateLuma[upY * width + edge.dx])))
        }

        let gridStepX = max(2, width / 16)
        let gridStepY = max(2, height / 12)
        for dy in stride(from: 0, to: height, by: gridStepY) {
            for dx in stride(from: 0, to: width, by: gridStepX) {
                result.append((dx, dy, Int(templateLuma[dy * width + dx])))
            }
        }
        return result
    }

    private static func buildLocatedRegion(
        pixelOrigin: (x: Int, y: Int),
        pixelWidth: Int,
        pixelHeight: Int,
        displayID: CGDirectDisplayID,
        screenFrame: CGRect,
        scaleX: CGFloat,
        scaleY: CGFloat,
        didMatchExactPixels: Bool
    ) -> LocatedScreenRegion {
        // Snap sourceRect to integer point coordinates so ScreenCaptureKit blits 1:1 native backing pixels
        // without triggering 0.5pt sub-pixel GPU bilinear interpolation blur.
        let localLeftX = (CGFloat(pixelOrigin.x) / scaleX).rounded()
        let localTopY = (CGFloat(pixelOrigin.y) / scaleY).rounded()
        let pointWidth = max(16, (CGFloat(pixelWidth) / scaleX).rounded())
        let pointHeight = max(16, (CGFloat(pixelHeight) / scaleY).rounded())
        let alignedPixelWidth = max(32, Int((pointWidth * scaleX).rounded()))
        let alignedPixelHeight = max(32, Int((pointHeight * scaleY).rounded()))
        let sizeMatchesTemplate = (alignedPixelWidth == pixelWidth && alignedPixelHeight == pixelHeight)

        let displayLocalRect = CGRect(
            x: localLeftX,
            y: localTopY,
            width: pointWidth,
            height: pointHeight
        )
        let appKitRect = CGRect(
            x: screenFrame.minX + localLeftX,
            y: screenFrame.maxY - localTopY - pointHeight,
            width: pointWidth,
            height: pointHeight
        )
        return LocatedScreenRegion(
            displayID: displayID,
            appKitScreenRect: appKitRect,
            displayLocalTopLeftRect: displayLocalRect,
            pixelWidth: alignedPixelWidth,
            pixelHeight: alignedPixelHeight,
            didMatchExactPixels: didMatchExactPixels && sizeMatchesTemplate
        )
    }

    private static func buildFallbackRegion(
        templateCGImage: CGImage,
        templatePointSize: CGSize,
        displayID: CGDirectDisplayID,
        screenFrame: CGRect,
        scaleX: CGFloat,
        scaleY: CGFloat,
        releaseAppKitPoint: CGPoint?
    ) -> LocatedScreenRegion {
        let derivedPointWidth = CGFloat(templateCGImage.width) / scaleX
        let derivedPointHeight = CGFloat(templateCGImage.height) / scaleY
        let rawWidth = derivedPointWidth > 0 ? derivedPointWidth : templatePointSize.width
        let rawHeight = derivedPointHeight > 0 ? derivedPointHeight : templatePointSize.height
        let clampedWidth = min(max(64, rawWidth), screenFrame.width * 0.92)
        let clampedHeight = min(max(48, rawHeight), screenFrame.height * 0.88)

        let localLeftX: CGFloat
        let localTopY: CGFloat
        if let releasePoint = releaseAppKitPoint, screenFrame.contains(releasePoint) {
            let relX = releasePoint.x - screenFrame.minX - clampedWidth / 2
            let relTopY = screenFrame.maxY - releasePoint.y - clampedHeight / 2
            localLeftX = max(0, min(screenFrame.width - clampedWidth, relX)).rounded()
            localTopY = max(0, min(screenFrame.height - clampedHeight, relTopY)).rounded()
        } else {
            localLeftX = ((screenFrame.width - clampedWidth) / 2).rounded()
            localTopY = ((screenFrame.height - clampedHeight) / 2).rounded()
        }

        let displayLocalRect = CGRect(x: localLeftX, y: localTopY, width: clampedWidth, height: clampedHeight)
        let appKitRect = CGRect(
            x: screenFrame.minX + localLeftX,
            y: screenFrame.maxY - localTopY - clampedHeight,
            width: clampedWidth,
            height: clampedHeight
        )
        return LocatedScreenRegion(
            displayID: displayID,
            appKitScreenRect: appKitRect,
            displayLocalTopLeftRect: displayLocalRect,
            pixelWidth: max(64, Int((clampedWidth * scaleX).rounded())),
            pixelHeight: max(64, Int((clampedHeight * scaleY).rounded())),
            didMatchExactPixels: false
        )
    }

    private static func pixelPoint(
        fromAppKitPoint appKitPoint: CGPoint?,
        screenFrame: CGRect,
        scaleX: CGFloat,
        scaleY: CGFloat
    ) -> (x: Int, y: Int)? {
        guard let point = appKitPoint, screenFrame.contains(point) else {
            return nil
        }
        let px = Int(((point.x - screenFrame.minX) * scaleX).rounded())
        let py = Int(((screenFrame.maxY - point.y) * scaleY).rounded())
        return (px, py)
    }

    private static func grayscaleBuffer(for image: CGImage, width: Int, height: Int) -> [UInt8]? {
        var buffer = [UInt8](repeating: 0, count: width * height)
        let colorSpace = CGColorSpaceCreateDeviceGray()
        guard let context = CGContext(
            data: &buffer,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else {
            return nil
        }
        // 使用高质量面积滤波替代最近邻采样，避免缩小后细文字行丢失导致纵向相位偏移。
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return buffer
    }
}
