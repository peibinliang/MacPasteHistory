import AppKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

@MainActor
protocol ScreenshotPinning: AnyObject {
    var activePinCount: Int { get }
    @discardableResult
    func pinScreenshot(pngData: Data, pointSize: CGSize) -> UUID?
    func closePinnedScreenshot(id: UUID)
    func closeAllPinnedScreenshots()
}

@MainActor
final class PinnedScreenshotManager: NSObject, ScreenshotPinning, NSWindowDelegate {
    static let minZoomScale: CGFloat = 0.25
    static let maxZoomScale: CGFloat = 6.0
    private static let minWindowEdge: CGFloat = 96

    private struct PinnedEntry {
        let model: PinnedScreenshotItemModel
        let panel: PinnedScreenshotPanel
    }

    private let clipboardBridge: any ScreenshotClipboardWriting
    private let hudPresenter: (any InlinePolishHUDPresenting)?
    private let imageSaveHandler: (Data) -> Bool
    private let presentWindowsOnScreen: Bool
    private var entries: [UUID: PinnedEntry] = [:]
    private var cascadeStep = 0

    init(
        clipboardBridge: any ScreenshotClipboardWriting,
        hudPresenter: (any InlinePolishHUDPresenting)? = nil,
        imageSaveHandler: ((Data) -> Bool)? = nil,
        presentWindowsOnScreen: Bool = true
    ) {
        self.clipboardBridge = clipboardBridge
        self.hudPresenter = hudPresenter
        self.imageSaveHandler = imageSaveHandler ?? Self.presentSavePanel
        self.presentWindowsOnScreen = presentWindowsOnScreen
        super.init()
    }

    var activePinCount: Int {
        entries.count
    }

    @discardableResult
    func pinScreenshot(pngData: Data, pointSize: CGSize) -> UUID? {
        guard pngData.isEmpty == false,
              let source = CGImageSourceCreateWithData(pngData as CFData, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil),
              cgImage.width > 0,
              cgImage.height > 0 else {
            return nil
        }

        let resolvedBaseSize = Self.initialBaseSize(
            requestedPointSize: pointSize,
            pixelWidth: cgImage.width,
            pixelHeight: cgImage.height
        )
        let nsImage = NSImage(cgImage: cgImage, size: resolvedBaseSize)
        let id = UUID()
        let model = PinnedScreenshotItemModel(
            id: id,
            pngData: pngData,
            image: nsImage,
            basePointSize: resolvedBaseSize
        )

        let panel = PinnedScreenshotPanel(
            id: id,
            contentRect: NSRect(origin: .zero, size: resolvedBaseSize)
        )
        panel.delegate = self
        panel.onCloseRequested = { [weak self] targetID in
            self?.closePinnedScreenshot(id: targetID)
        }
        panel.onRelativeZoomDelta = { [weak self] targetID, delta in
            self?.applyRelativeZoom(id: targetID, delta: delta)
        }

        let rootView = PinnedScreenshotView(
            model: model,
            totalPinnedCount: { [weak self] in self?.activePinCount ?? 0 },
            onCopyImage: { [weak self] in self?.copyPinnedImage(id: id) },
            onSaveImage: { [weak self] in self?.savePinnedImage(id: id) },
            onResetZoom: { [weak self] in self?.setZoom(id: id, scale: 1.0) },
            onSetOpacity: { [weak self] opacity in self?.setOpacity(id: id, opacity: opacity) },
            onClose: { [weak self] in self?.closePinnedScreenshot(id: id) },
            onCloseAll: { [weak self] in self?.closeAllPinnedScreenshots() }
        )
        panel.contentView = NSHostingView(rootView: rootView)
        positionNewPinnedPanel(panel, size: resolvedBaseSize)

        entries[id] = PinnedEntry(model: model, panel: panel)
        if presentWindowsOnScreen {
            panel.orderFrontRegardless()
        }
        return id
    }

    func closePinnedScreenshot(id: UUID) {
        guard let entry = entries.removeValue(forKey: id) else {
            return
        }
        entry.panel.delegate = nil
        entry.panel.orderOut(nil)
        entry.panel.close()
    }

    func closeAllPinnedScreenshots() {
        let allIDs = Array(entries.keys)
        for id in allIDs {
            closePinnedScreenshot(id: id)
        }
    }

    func windowWillClose(_ notification: Notification) {
        guard let closingPanel = notification.object as? PinnedScreenshotPanel else {
            return
        }
        entries.removeValue(forKey: closingPanel.pinID)
    }

    private func copyPinnedImage(id: UUID) {
        guard let entry = entries[id] else { return }
        if clipboardBridge.copyImageToClipboardAndHistory(entry.model.pngData) {
            hudPresenter?.showSucceeded(message: L10n.string("screenshot.hud.image-copied"))
        }
    }

    private func savePinnedImage(id: UUID) {
        guard let entry = entries[id] else { return }
        _ = imageSaveHandler(entry.model.pngData)
    }

    private func setOpacity(id: UUID, opacity: Double) {
        guard let entry = entries[id] else { return }
        let clamped = min(max(opacity, 0.30), 1.0)
        entry.model.windowOpacity = clamped
        entry.panel.alphaValue = clamped
    }

    private func applyRelativeZoom(id: UUID, delta: CGFloat) {
        guard let entry = entries[id] else { return }
        setZoom(id: id, scale: entry.model.zoomScale + delta)
    }

    private func setZoom(id: UUID, scale: CGFloat) {
        guard let entry = entries[id] else { return }
        let clampedScale = min(max(scale, Self.minZoomScale), Self.maxZoomScale)
        let aspect = entry.model.basePointSize.width / max(1, entry.model.basePointSize.height)
        var targetWidth = entry.model.basePointSize.width * clampedScale
        var targetHeight = entry.model.basePointSize.height * clampedScale
        if min(targetWidth, targetHeight) < Self.minWindowEdge {
            if aspect >= 1 {
                targetHeight = Self.minWindowEdge
                targetWidth = targetHeight * aspect
            } else {
                targetWidth = Self.minWindowEdge
                targetHeight = targetWidth / max(0.01, aspect)
            }
        }

        let actualScale = targetWidth / max(1, entry.model.basePointSize.width)
        entry.model.zoomScale = actualScale

        let currentFrame = entry.panel.frame
        let newOrigin = NSPoint(
            x: currentFrame.midX - targetWidth / 2,
            y: currentFrame.midY - targetHeight / 2
        )
        entry.panel.setFrame(
            NSRect(origin: newOrigin, size: NSSize(width: targetWidth, height: targetHeight)),
            display: true
        )
    }

    private func positionNewPinnedPanel(_ panel: NSPanel, size: NSSize) {
        let mouseLocation = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouseLocation) } ?? NSScreen.main
        guard let visibleFrame = screen?.visibleFrame else {
            panel.center()
            return
        }
        let offsetIndex = CGFloat(cascadeStep % 6)
        cascadeStep += 1
        let rawOrigin = NSPoint(
            x: visibleFrame.midX - size.width / 2 + offsetIndex * 22,
            y: visibleFrame.midY - size.height / 2 - offsetIndex * 22
        )
        let clampedX = min(max(rawOrigin.x, visibleFrame.minX + 12), max(visibleFrame.minX + 12, visibleFrame.maxX - size.width - 12))
        let clampedY = min(max(rawOrigin.y, visibleFrame.minY + 12), max(visibleFrame.minY + 12, visibleFrame.maxY - size.height - 12))
        panel.setFrame(NSRect(origin: NSPoint(x: clampedX, y: clampedY), size: size), display: false)
    }

    private static func initialBaseSize(
        requestedPointSize: CGSize,
        pixelWidth: Int,
        pixelHeight: Int
    ) -> CGSize {
        var width = requestedPointSize.width > 0 ? requestedPointSize.width : CGFloat(pixelWidth)
        var height = requestedPointSize.height > 0 ? requestedPointSize.height : CGFloat(pixelHeight)
        let aspect = width / max(1, height)

        if let visibleFrame = NSScreen.main?.visibleFrame {
            let maxWidth = visibleFrame.width * 0.72
            let maxHeight = visibleFrame.height * 0.72
            if width > maxWidth {
                width = maxWidth
                height = width / aspect
            }
            if height > maxHeight {
                height = maxHeight
                width = height * aspect
            }
        }
        if min(width, height) < minWindowEdge {
            if aspect >= 1 {
                height = minWindowEdge
                width = height * aspect
            } else {
                width = minWindowEdge
                height = width / max(0.01, aspect)
            }
        }
        return CGSize(width: width.rounded(), height: height.rounded())
    }

    private static func presentSavePanel(_ pngData: Data) -> Bool {
        NSApp.activate()
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.canCreateDirectories = true
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        panel.nameFieldStringValue = "Pinned-Screenshot-\(formatter.string(from: Date())).png"
        guard panel.runModal() == .OK, let destinationURL = panel.url else {
            return false
        }
        do {
            try pngData.write(to: destinationURL, options: .atomic)
            return true
        } catch {
            return false
        }
    }
}

private final class PinnedScreenshotPanel: NSPanel {
    let pinID: UUID
    var onCloseRequested: ((UUID) -> Void)?
    var onRelativeZoomDelta: ((UUID, CGFloat) -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init(id: UUID, contentRect: NSRect) {
        self.pinID = id
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        hidesOnDeactivate = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isMovableByWindowBackground = true
        isReleasedWhenClosed = false
    }

    override func cancelOperation(_ sender: Any?) {
        onCloseRequested?(pinID)
    }

    override func scrollWheel(with event: NSEvent) {
        let deltaY = event.scrollingDeltaY
        guard abs(deltaY) > 0.1 else {
            super.scrollWheel(with: event)
            return
        }
        let sensitivity: CGFloat = event.hasPreciseScrollingDeltas ? 0.004 : 0.05
        onRelativeZoomDelta?(pinID, deltaY * sensitivity)
    }

    override func magnify(with event: NSEvent) {
        guard abs(event.magnification) > 0.001 else {
            super.magnify(with: event)
            return
        }
        onRelativeZoomDelta?(pinID, event.magnification)
    }
}
