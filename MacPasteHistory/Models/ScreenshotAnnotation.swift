import AppKit
import CoreGraphics
import Foundation

enum ScreenshotAnnotationTool: String, CaseIterable, Identifiable, Equatable, Sendable {
    case rectangle
    case arrow
    case text
    case mosaic

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .rectangle: return "rectangle"
        case .arrow: return "arrow.up.right"
        case .text: return "textformat"
        case .mosaic: return "checkerboard.rectangle"
        }
    }

    var titleKey: String {
        switch self {
        case .rectangle: return "screenshot.annotate.tool.rectangle"
        case .arrow: return "screenshot.annotate.tool.arrow"
        case .text: return "screenshot.annotate.tool.text"
        case .mosaic: return "screenshot.annotate.tool.mosaic"
        }
    }
}

enum ScreenshotAnnotationColor: String, CaseIterable, Identifiable, Equatable, Sendable {
    case red
    case orange
    case yellow
    case green
    case blue
    case white

    var id: String { rawValue }

    var nsColor: NSColor {
        switch self {
        case .red: return NSColor(srgbRed: 0.95, green: 0.22, blue: 0.22, alpha: 1.0)
        case .orange: return NSColor(srgbRed: 0.98, green: 0.55, blue: 0.12, alpha: 1.0)
        case .yellow: return NSColor(srgbRed: 0.98, green: 0.80, blue: 0.14, alpha: 1.0)
        case .green: return NSColor(srgbRed: 0.18, green: 0.78, blue: 0.38, alpha: 1.0)
        case .blue: return NSColor(srgbRed: 0.16, green: 0.54, blue: 0.98, alpha: 1.0)
        case .white: return NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 1.0)
        }
    }
}

enum ScreenshotStrokeSize: String, CaseIterable, Identifiable, Equatable, Sendable {
    case small
    case medium
    case large

    var id: String { rawValue }

    var vectorLineWidthPoints: CGFloat {
        switch self {
        case .small: return 2.5
        case .medium: return 4.0
        case .large: return 6.5
        }
    }

    var textFontSizePoints: CGFloat {
        switch self {
        case .small: return 15
        case .medium: return 20
        case .large: return 28
        }
    }

    var mosaicBrushWidthPoints: CGFloat {
        switch self {
        case .small: return 16
        case .medium: return 26
        case .large: return 40
        }
    }

    var label: String {
        switch self {
        case .small: return "S"
        case .medium: return "M"
        case .large: return "L"
        }
    }
}

/// Normalized 2D point in top-left image coordinate space (`x` and `y` in `0.0...1.0`).
struct NormalizedImagePoint: Equatable, Sendable {
    let x: CGFloat
    let y: CGFloat

    init(x: CGFloat, y: CGFloat) {
        self.x = min(max(x, 0), 1)
        self.y = min(max(y, 0), 1)
    }

    func pixelPoint(width: CGFloat, height: CGFloat) -> CGPoint {
        // CoreGraphics bitmap context has bottom-left origin, so flip Y.
        CGPoint(x: x * width, y: (1.0 - y) * height)
    }

    func viewPoint(in rect: CGRect) -> CGPoint {
        CGPoint(
            x: rect.minX + x * rect.width,
            y: rect.minY + y * rect.height
        )
    }
}

/// Normalized rectangle in top-left image coordinate space (`0.0...1.0`).
struct NormalizedImageRect: Equatable, Sendable {
    let originX: CGFloat
    let originY: CGFloat
    let width: CGFloat
    let height: CGFloat

    init(from start: NormalizedImagePoint, to end: NormalizedImagePoint) {
        let minX = min(start.x, end.x)
        let minY = min(start.y, end.y)
        let maxX = max(start.x, end.x)
        let maxY = max(start.y, end.y)
        self.originX = minX
        self.originY = minY
        self.width = maxX - minX
        self.height = maxY - minY
    }

    func pixelRect(imageWidth: CGFloat, imageHeight: CGFloat) -> CGRect {
        let flippedOriginY = (1.0 - originY - height) * imageHeight
        return CGRect(
            x: originX * imageWidth,
            y: flippedOriginY,
            width: width * imageWidth,
            height: height * imageHeight
        )
    }

    func viewRect(in bounds: CGRect) -> CGRect {
        CGRect(
            x: bounds.minX + originX * bounds.width,
            y: bounds.minY + originY * bounds.height,
            width: width * bounds.width,
            height: height * bounds.height
        )
    }
}

enum ScreenshotAnnotationKind: Equatable, Sendable {
    case rectangle(rect: NormalizedImageRect, color: ScreenshotAnnotationColor, strokeSize: ScreenshotStrokeSize)
    case arrow(
        start: NormalizedImagePoint,
        end: NormalizedImagePoint,
        color: ScreenshotAnnotationColor,
        strokeSize: ScreenshotStrokeSize
    )
    case text(
        anchor: NormalizedImagePoint,
        content: String,
        color: ScreenshotAnnotationColor,
        strokeSize: ScreenshotStrokeSize
    )
    case mosaic(points: [NormalizedImagePoint], strokeSize: ScreenshotStrokeSize)
}

struct ScreenshotAnnotationItem: Identifiable, Equatable, Sendable {
    let id: UUID
    let kind: ScreenshotAnnotationKind

    init(id: UUID = UUID(), kind: ScreenshotAnnotationKind) {
        self.id = id
        self.kind = kind
    }

    var isMosaic: Bool {
        if case .mosaic = kind {
            return true
        }
        return false
    }
}

struct ScreenshotAnnotationDocument: Equatable, Sendable {
    private(set) var items: [ScreenshotAnnotationItem] = []
    private var redoStack: [ScreenshotAnnotationItem] = []

    var canUndo: Bool {
        items.isEmpty == false
    }

    var canRedo: Bool {
        redoStack.isEmpty == false
    }

    var hasAnnotations: Bool {
        items.isEmpty == false
    }

    var hasMosaicAnnotations: Bool {
        items.contains(where: \.isMosaic)
    }

    mutating func append(_ item: ScreenshotAnnotationItem) {
        items.append(item)
        redoStack.removeAll()
    }

    @discardableResult
    mutating func undo() -> ScreenshotAnnotationItem? {
        guard let popped = items.popLast() else {
            return nil
        }
        redoStack.append(popped)
        return popped
    }

    @discardableResult
    mutating func redo() -> ScreenshotAnnotationItem? {
        guard let restored = redoStack.popLast() else {
            return nil
        }
        items.append(restored)
        return restored
    }

    mutating func clearAll() {
        guard items.isEmpty == false else {
            return
        }
        items.removeAll()
        redoStack.removeAll()
    }
}
