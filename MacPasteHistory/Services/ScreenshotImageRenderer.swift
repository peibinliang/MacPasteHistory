import AppKit
import CoreGraphics
import CoreImage
import Foundation

enum ScreenshotImageRenderer {
    private static let sharedCIContext = CIContext(options: [.useSoftwareRenderer: false])

    static func renderPNGData(
        basePayload: ScreenshotCapturePayload,
        annotations: [ScreenshotAnnotationItem]
    ) -> Data? {
        if annotations.isEmpty {
            return basePayload.pngData
        }
        guard let cgImage = renderCGImage(basePayload: basePayload, annotations: annotations) else {
            return nil
        }
        let bitmapRep = NSBitmapImageRep(cgImage: cgImage)
        bitmapRep.size = basePayload.pointSize
        return bitmapRep.representation(using: .png, properties: [:])
    }

    static func renderMosaicOnlyPNGData(
        basePayload: ScreenshotCapturePayload,
        annotations: [ScreenshotAnnotationItem]
    ) -> Data? {
        let mosaicItems = annotations.filter(\.isMosaic)
        guard mosaicItems.isEmpty == false else {
            return basePayload.pngData
        }
        return renderPNGData(basePayload: basePayload, annotations: mosaicItems)
    }

    static func renderNSImage(
        basePayload: ScreenshotCapturePayload,
        annotations: [ScreenshotAnnotationItem]
    ) -> NSImage? {
        guard let cgImage = renderCGImage(basePayload: basePayload, annotations: annotations) else {
            return nil
        }
        return NSImage(cgImage: cgImage, size: basePayload.pointSize)
    }

    static func renderCGImage(
        basePayload: ScreenshotCapturePayload,
        annotations: [ScreenshotAnnotationItem]
    ) -> CGImage? {
        guard let baseCGImage = basePayload.makeCGImage() else {
            return nil
        }
        if annotations.isEmpty {
            return baseCGImage
        }

        let pixelWidth = baseCGImage.width
        let pixelHeight = baseCGImage.height
        let widthFloat = CGFloat(pixelWidth)
        let heightFloat = CGFloat(pixelHeight)
        let backingScale = basePayload.pointSize.width > 0
            ? max(1.0, widthFloat / basePayload.pointSize.width)
            : 1.0

        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil,
            width: pixelWidth,
            height: pixelHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }

        let fullRect = CGRect(x: 0, y: 0, width: widthFloat, height: heightFloat)
        context.draw(baseCGImage, in: fullRect)

        let mosaicItems = annotations.filter(\.isMosaic)
        if mosaicItems.isEmpty == false,
           let pixelatedCGImage = makePixelatedImage(from: baseCGImage, scaleFactor: backingScale),
           let maskedMosaic = makeMaskedMosaicImage(
               pixelatedImage: pixelatedCGImage,
               mosaicItems: mosaicItems,
               pixelWidth: pixelWidth,
               pixelHeight: pixelHeight,
               backingScale: backingScale
           ) {
            context.draw(maskedMosaic, in: fullRect)
        }

        for item in annotations where item.isMosaic == false {
            drawVectorAnnotation(
                item.kind,
                in: context,
                imageWidth: widthFloat,
                imageHeight: heightFloat,
                backingScale: backingScale
            )
        }

        return context.makeImage()
    }

    private static func makePixelatedImage(from baseCGImage: CGImage, scaleFactor: CGFloat) -> CGImage? {
        let inputImage = CIImage(cgImage: baseCGImage)
        let extent = inputImage.extent
        let clamped = inputImage.clampedToExtent()
        guard let filter = CIFilter(name: "CIPixellate") else {
            return nil
        }
        let tileScale = max(14.0 * scaleFactor, min(extent.width, extent.height) / 28.0)
        filter.setValue(clamped, forKey: kCIInputImageKey)
        filter.setValue(CIVector(x: extent.midX, y: extent.midY), forKey: kCIInputCenterKey)
        filter.setValue(tileScale, forKey: kCIInputScaleKey)
        guard let output = filter.outputImage?.cropped(to: extent) else {
            return nil
        }
        return sharedCIContext.createCGImage(output, from: extent)
    }

    private static func makeMaskedMosaicImage(
        pixelatedImage: CGImage,
        mosaicItems: [ScreenshotAnnotationItem],
        pixelWidth: Int,
        pixelHeight: Int,
        backingScale: CGFloat
    ) -> CGImage? {
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let maskContext = CGContext(
            data: nil,
            width: pixelWidth,
            height: pixelHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }

        let widthFloat = CGFloat(pixelWidth)
        let heightFloat = CGFloat(pixelHeight)
        maskContext.setStrokeColor(NSColor.white.cgColor)
        maskContext.setFillColor(NSColor.white.cgColor)
        maskContext.setLineCap(.round)
        maskContext.setLineJoin(.round)

        for item in mosaicItems {
            guard case let .mosaic(points, strokeSize) = item.kind,
                  points.isEmpty == false else {
                continue
            }
            let brushWidth = strokeSize.mosaicBrushWidthPoints * backingScale
            maskContext.setLineWidth(brushWidth)
            if points.count == 1, let single = points.first {
                let pt = single.pixelPoint(width: widthFloat, height: heightFloat)
                let dotRect = CGRect(
                    x: pt.x - brushWidth / 2,
                    y: pt.y - brushWidth / 2,
                    width: brushWidth,
                    height: brushWidth
                )
                maskContext.fillEllipse(in: dotRect)
            } else {
                maskContext.beginPath()
                let firstPoint = points[0].pixelPoint(width: widthFloat, height: heightFloat)
                maskContext.move(to: firstPoint)
                for point in points.dropFirst() {
                    maskContext.addLine(to: point.pixelPoint(width: widthFloat, height: heightFloat))
                }
                maskContext.strokePath()
            }
        }

        maskContext.setBlendMode(.sourceIn)
        maskContext.draw(pixelatedImage, in: CGRect(x: 0, y: 0, width: widthFloat, height: heightFloat))
        return maskContext.makeImage()
    }

    private static func drawVectorAnnotation(
        _ kind: ScreenshotAnnotationKind,
        in context: CGContext,
        imageWidth: CGFloat,
        imageHeight: CGFloat,
        backingScale: CGFloat
    ) {
        switch kind {
        case let .rectangle(rect, color, strokeSize):
            let targetRect = rect.pixelRect(imageWidth: imageWidth, imageHeight: imageHeight)
            guard targetRect.width >= 1, targetRect.height >= 1 else { return }
            context.saveGState()
            context.setStrokeColor(color.nsColor.cgColor)
            context.setLineWidth(strokeSize.vectorLineWidthPoints * backingScale)
            context.setLineJoin(.round)
            context.stroke(targetRect)
            context.restoreGState()

        case let .arrow(start, end, color, strokeSize):
            let startPixel = start.pixelPoint(width: imageWidth, height: imageHeight)
            let endPixel = end.pixelPoint(width: imageWidth, height: imageHeight)
            let dx = endPixel.x - startPixel.x
            let dy = endPixel.y - startPixel.y
            let length = hypot(dx, dy)
            guard length >= 4 else { return }

            let lineWidth = strokeSize.vectorLineWidthPoints * backingScale
            let headLength = min(max(lineWidth * 4.2, 14 * backingScale), length * 0.65)
            let headAngle: CGFloat = .pi / 6.2
            let angle = atan2(dy, dx)

            let shaftEnd = CGPoint(
                x: endPixel.x - cos(angle) * (headLength * 0.65),
                y: endPixel.y - sin(angle) * (headLength * 0.65)
            )

            context.saveGState()
            context.setStrokeColor(color.nsColor.cgColor)
            context.setFillColor(color.nsColor.cgColor)
            context.setLineWidth(lineWidth)
            context.setLineCap(.round)

            context.beginPath()
            context.move(to: startPixel)
            context.addLine(to: shaftEnd)
            context.strokePath()

            let wing1 = CGPoint(
                x: endPixel.x - headLength * cos(angle - headAngle),
                y: endPixel.y - headLength * sin(angle - headAngle)
            )
            let wing2 = CGPoint(
                x: endPixel.x - headLength * cos(angle + headAngle),
                y: endPixel.y - headLength * sin(angle + headAngle)
            )
            context.beginPath()
            context.move(to: endPixel)
            context.addLine(to: wing1)
            context.addLine(to: wing2)
            context.closePath()
            context.fillPath()
            context.restoreGState()

        case let .text(anchor, content, color, strokeSize):
            let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.isEmpty == false else { return }
            let anchorPixel = anchor.pixelPoint(width: imageWidth, height: imageHeight)
            let fontSize = strokeSize.textFontSizePoints * backingScale
            let font = NSFont.systemFont(ofSize: fontSize, weight: .semibold)
            let attributes: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: color.nsColor
            ]
            let attributed = NSAttributedString(string: trimmed, attributes: attributes)
            let textSize = attributed.size()
            let paddingX = 6.0 * backingScale
            let paddingY = 3.0 * backingScale

            let clampedX = min(max(anchorPixel.x, paddingX), max(paddingX, imageWidth - textSize.width - paddingX))
            let clampedY = min(
                max(anchorPixel.y - textSize.height, paddingY),
                max(paddingY, imageHeight - textSize.height - paddingY)
            )
            let pillRect = CGRect(
                x: clampedX - paddingX,
                y: clampedY - paddingY,
                width: textSize.width + paddingX * 2,
                height: textSize.height + paddingY * 2
            )

            context.saveGState()
            let pillBackground = color == .white
                ? NSColor.black.withAlphaComponent(0.68).cgColor
                : NSColor.black.withAlphaComponent(0.52).cgColor
            context.setFillColor(pillBackground)
            let pillPath = CGPath(
                roundedRect: pillRect,
                cornerWidth: 5 * backingScale,
                cornerHeight: 5 * backingScale,
                transform: nil
            )
            context.addPath(pillPath)
            context.fillPath()

            let nsContext = NSGraphicsContext(cgContext: context, flipped: false)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = nsContext
            attributed.draw(at: CGPoint(x: clampedX, y: clampedY))
            NSGraphicsContext.restoreGraphicsState()
            context.restoreGState()

        case .mosaic:
            break
        }
    }
}
