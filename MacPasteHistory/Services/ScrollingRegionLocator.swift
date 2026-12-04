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
    private static let downsampleDivisor = 8
    private static let maxAcceptableMAD: Float = 15.0

    /// Locates `templateCGImage` inside `fullDisplayCGImage` and converts the result into both AppKit global and display-local rects.
    static func locateRegion(
        templateCGImage: CGImage,
        templatePointSize: CGSize,
        in fullDisplayCGImage: CGImage,
        displayID: CGDirectDisplayID,
        screenFrame: CGRect
    ) -> LocatedScreenRegion {
        if let matchedPixelOrigin = matchPixelTopLeft(
            template: templateCGImage,
            in: fullDisplayCGImage
        ) {
            let scaleX = screenFrame.width > 0
                ? CGFloat(fullDisplayCGImage.width) / screenFrame.width
                : 1.0
            let scaleY = screenFrame.height > 0
                ? CGFloat(fullDisplayCGImage.height) / screenFrame.height
                : 1.0

            let localLeftX = CGFloat(matchedPixelOrigin.x) / max(1.0, scaleX)
            let localTopY = CGFloat(matchedPixelOrigin.y) / max(1.0, scaleY)
            let pointWidth = CGFloat(templateCGImage.width) / max(1.0, scaleX)
            let pointHeight = CGFloat(templateCGImage.height) / max(1.0, scaleY)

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
                pixelWidth: templateCGImage.width,
                pixelHeight: templateCGImage.height,
                didMatchExactPixels: true
            )
        }

        // Fallback: center a viewport of matching point size on the active screen.
        let clampedWidth = min(max(120, templatePointSize.width), screenFrame.width * 0.85)
        let clampedHeight = min(max(120, templatePointSize.height), screenFrame.height * 0.80)
        let localLeftX = ((screenFrame.width - clampedWidth) / 2).rounded()
        let localTopY = ((screenFrame.height - clampedHeight) / 2).rounded()
        let scale = screenFrame.width > 0
            ? CGFloat(fullDisplayCGImage.width) / screenFrame.width
            : 2.0

        let displayLocalRect = CGRect(
            x: localLeftX,
            y: localTopY,
            width: clampedWidth,
            height: clampedHeight
        )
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
            pixelWidth: max(64, Int((clampedWidth * scale).rounded())),
            pixelHeight: max(64, Int((clampedHeight * scale).rounded())),
            didMatchExactPixels: false
        )
    }

    static func matchPixelTopLeft(
        template: CGImage,
        in fullImage: CGImage
    ) -> (x: Int, y: Int)? {
        guard template.width <= fullImage.width,
              template.height <= fullImage.height,
              template.width >= 32,
              template.height >= 32 else {
            return nil
        }

        let smallFullW = max(16, fullImage.width / downsampleDivisor)
        let smallFullH = max(16, fullImage.height / downsampleDivisor)
        let smallTempW = max(8, template.width / downsampleDivisor)
        let smallTempH = max(8, template.height / downsampleDivisor)
        guard smallTempW <= smallFullW, smallTempH <= smallFullH,
              let fullLuma = grayscaleBuffer(for: fullImage, width: smallFullW, height: smallFullH),
              let tempLuma = grayscaleBuffer(for: template, width: smallTempW, height: smallTempH) else {
            return nil
        }

        // Sample up to an 8x8 interior grid for ultra-fast coarse template matching.
        let gridStepsX = min(8, smallTempW)
        let gridStepsY = min(8, smallTempH)
        var sampleOffsets: [(dx: Int, dy: Int, value: Int)] = []
        for gy in 0..<gridStepsY {
            let dy = (gy * (smallTempH - 1)) / max(1, gridStepsY - 1)
            for gx in 0..<gridStepsX {
                let dx = (gx * (smallTempW - 1)) / max(1, gridStepsX - 1)
                sampleOffsets.append((dx, dy, Int(tempLuma[dy * smallTempW + dx])))
            }
        }
        guard sampleOffsets.isEmpty == false else { return nil }

        let maxSearchX = smallFullW - smallTempW
        let maxSearchY = smallFullH - smallTempH
        var bestSmallX = 0
        var bestSmallY = 0
        var bestDiffSum = Int.max

        for sy in 0...maxSearchY {
            for sx in 0...maxSearchX {
                var diffSum = 0
                for sample in sampleOffsets {
                    let fullVal = Int(fullLuma[(sy + sample.dy) * smallFullW + (sx + sample.dx)])
                    diffSum += abs(fullVal - sample.value)
                    if diffSum >= bestDiffSum {
                        break
                    }
                }
                if diffSum < bestDiffSum {
                    bestDiffSum = diffSum
                    bestSmallX = sx
                    bestSmallY = sy
                }
            }
        }

        // Refine in a local window at 1/2 resolution for crisp pixel lock.
        let halfFullW = max(32, fullImage.width / 2)
        let halfFullH = max(32, fullImage.height / 2)
        let halfTempW = max(16, template.width / 2)
        let halfTempH = max(16, template.height / 2)
        guard halfTempW <= halfFullW, halfTempH <= halfFullH,
              let halfFull = grayscaleBuffer(for: fullImage, width: halfFullW, height: halfFullH),
              let halfTemp = grayscaleBuffer(for: template, width: halfTempW, height: halfTempH) else {
            let meanDiff = Float(bestDiffSum) / Float(sampleOffsets.count)
            guard meanDiff <= maxAcceptableMAD else { return nil }
            return (
                min(fullImage.width - template.width, bestSmallX * downsampleDivisor),
                min(fullImage.height - template.height, bestSmallY * downsampleDivisor)
            )
        }

        var fineSamples: [(dx: Int, dy: Int, value: Int)] = []
        let fineGrid = 12
        for gy in 0..<fineGrid {
            let dy = (gy * (halfTempH - 1)) / (fineGrid - 1)
            for gx in 0..<fineGrid {
                let dx = (gx * (halfTempW - 1)) / (fineGrid - 1)
                fineSamples.append((dx, dy, Int(halfTemp[dy * halfTempW + dx])))
            }
        }

        let centerHalfX = bestSmallX * (downsampleDivisor / 2)
        let centerHalfY = bestSmallY * (downsampleDivisor / 2)
        let radius = downsampleDivisor
        let startHalfX = max(0, centerHalfX - radius)
        let endHalfX = min(halfFullW - halfTempW, centerHalfX + radius)
        let startHalfY = max(0, centerHalfY - radius)
        let endHalfY = min(halfFullH - halfTempH, centerHalfY + radius)

        var bestHalfX = max(0, min(halfFullW - halfTempW, centerHalfX))
        var bestHalfY = max(0, min(halfFullH - halfTempH, centerHalfY))
        var bestFineDiff = Int.max

        if startHalfY <= endHalfY && startHalfX <= endHalfX {
            for hy in startHalfY...endHalfY {
                for hx in startHalfX...endHalfX {
                    var sum = 0
                    for s in fineSamples {
                        let fv = Int(halfFull[(hy + s.dy) * halfFullW + (hx + s.dx)])
                        sum += abs(fv - s.value)
                        if sum >= bestFineDiff {
                            break
                        }
                    }
                    if sum < bestFineDiff {
                        bestFineDiff = sum
                        bestHalfX = hx
                        bestHalfY = hy
                    }
                }
            }
        }

        let fineMAD = Float(bestFineDiff) / Float(max(1, fineSamples.count))
        guard fineMAD <= maxAcceptableMAD else {
            return nil
        }

        return (
            min(fullImage.width - template.width, bestHalfX * 2),
            min(fullImage.height - template.height, bestHalfY * 2)
        )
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
        context.interpolationQuality = .low
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return buffer
    }
}
