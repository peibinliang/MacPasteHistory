import AppKit
import Combine
import SwiftUI

@MainActor
protocol ScreenshotWorkbenchPresenting: AnyObject {
    func present(viewModel: ScreenshotWorkbenchViewModel)
    func dismiss()
}

@MainActor
final class ScreenshotWorkbenchWindowController: NSObject, ScreenshotWorkbenchPresenting, NSWindowDelegate {
    private static let defaultSize = NSSize(width: 760, height: 480)
    private static let expandedSize = NSSize(width: 760, height: 640)
    private static let screenMargin: CGFloat = 24

    private var panel: ScreenshotWorkbenchPanel?
    private weak var currentViewModel: ScreenshotWorkbenchViewModel?
    private var expansionCancellable: AnyCancellable?

    func present(viewModel: ScreenshotWorkbenchViewModel) {
        dismiss()
        currentViewModel = viewModel

        let initialSize = viewModel.isTextSectionExpanded ? Self.expandedSize : Self.defaultSize
        let workbenchPanel = ScreenshotWorkbenchPanel(
            contentRect: NSRect(origin: .zero, size: initialSize)
        )
        workbenchPanel.delegate = self
        workbenchPanel.onEscapePressed = { [weak viewModel] in
            viewModel?.closeWorkbench()
        }
        workbenchPanel.contentView = NSHostingView(
            rootView: ScreenshotWorkbenchView(viewModel: viewModel)
        )
        positionNearMouseScreen(
            workbenchPanel,
            size: initialSize,
            anchorPoint: viewModel.payload.selectionHint?.releaseAppKitPoint
        )
        panel = workbenchPanel

        expansionCancellable = viewModel.$isTextSectionExpanded
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] isExpanded in
                self?.resizeForTextSection(isExpanded: isExpanded)
            }

        NSRunningApplication.current.activate(options: [.activateAllWindows])
        NSApp.activate()
        workbenchPanel.orderFrontRegardless()
        workbenchPanel.makeKeyAndOrderFront(nil)
    }

    func dismiss() {
        expansionCancellable = nil
        currentViewModel?.cancelActiveTasks()
        currentViewModel = nil
        if let existingPanel = panel {
            existingPanel.delegate = nil
            existingPanel.orderOut(nil)
            existingPanel.close()
            panel = nil
        }
    }

    func windowWillClose(_ notification: Notification) {
        expansionCancellable = nil
        currentViewModel?.cancelActiveTasks()
        currentViewModel = nil
        panel = nil
    }

    private func resizeForTextSection(isExpanded: Bool) {
        guard let workbenchPanel = panel else { return }
        let targetHeight = isExpanded ? Self.expandedSize.height : Self.defaultSize.height
        let currentFrame = workbenchPanel.frame
        guard isExpanded == false || currentFrame.height < targetHeight else { return }

        let screen = workbenchPanel.screen ?? NSScreen.main
        let maxAllowedHeight = (screen?.visibleFrame.height ?? targetHeight) - Self.screenMargin * 2
        let resolvedHeight = min(targetHeight, max(360, maxAllowedHeight))
        var newOriginY = currentFrame.maxY - resolvedHeight
        if let minVisibleY = screen?.visibleFrame.minY {
            newOriginY = max(minVisibleY + Self.screenMargin, newOriginY)
        }
        let targetFrame = NSRect(
            x: currentFrame.origin.x,
            y: newOriginY,
            width: max(currentFrame.width, Self.defaultSize.width),
            height: resolvedHeight
        )
        workbenchPanel.setFrame(targetFrame, display: true, animate: true)
    }

    private func positionNearMouseScreen(
        _ targetPanel: NSPanel,
        size: NSSize,
        anchorPoint: CGPoint? = nil
    ) {
        let referencePoint = anchorPoint ?? NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(referencePoint) } ?? NSScreen.main
        guard let visibleFrame = screen?.visibleFrame else {
            targetPanel.center()
            return
        }

        let clampedWidth = min(size.width, max(480, visibleFrame.width - Self.screenMargin * 2))
        let clampedHeight = min(size.height, max(340, visibleFrame.height - Self.screenMargin * 2))
        let origin = NSPoint(
            x: visibleFrame.midX - clampedWidth / 2,
            y: visibleFrame.midY - clampedHeight / 2 + 24
        )
        targetPanel.setFrame(
            NSRect(origin: origin, size: NSSize(width: clampedWidth, height: clampedHeight)),
            display: true
        )
    }
}

private final class ScreenshotWorkbenchPanel: NSPanel {
    var onEscapePressed: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.titled, .closable, .resizable, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        standardWindowButton(.closeButton)?.isHidden = true
        standardWindowButton(.miniaturizeButton)?.isHidden = true
        standardWindowButton(.zoomButton)?.isHidden = true
        isFloatingPanel = true
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        hidesOnDeactivate = false
        isMovableByWindowBackground = true
        isReleasedWhenClosed = false
    }

    override func cancelOperation(_ sender: Any?) {
        onEscapePressed?()
    }
}
