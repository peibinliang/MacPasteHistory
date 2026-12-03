import AppKit
import SwiftUI

@MainActor
protocol InlinePolishHUDPresenting: AnyObject {
    func showProcessing(message: String, onCancel: @escaping () -> Void)
    func showPolishing(onCancel: @escaping () -> Void)
    func showSucceeded(message: String)
    func showWarning(message: String, actionTitle: String?, onAction: (() -> Void)?)
    func showFailed(message: String)
    func dismiss()
}

extension InlinePolishHUDPresenting {
    func showProcessing(message: String, onCancel: @escaping () -> Void) {
        showPolishing(onCancel: onCancel)
    }
}

@MainActor
final class InlinePolishHUDController: InlinePolishHUDPresenting {
    private static let topScreenInset: CGFloat = 28
    private static let successAutoDismissDelay: Duration = .milliseconds(1_300)
    private static let noticeAutoDismissDelay: Duration = .milliseconds(2_800)

    private let model = InlinePolishHUDModel()
    private var panel: NonActivatingHUDPanel?
    private var autoDismissTask: Task<Void, Never>?

    func showPolishing(onCancel: @escaping () -> Void) {
        showProcessing(
            message: L10n.string("ai.inline-polish.hud.polishing"),
            onCancel: onCancel
        )
    }

    func showProcessing(message: String, onCancel: @escaping () -> Void) {
        autoDismissTask?.cancel()
        model.onCancel = onCancel
        model.onAction = nil
        model.state = .polishing(
            message: message,
            cancelTitle: L10n.string("Cancel")
        )
        presentPanel()
    }

    func showSucceeded(message: String) {
        model.onCancel = nil
        model.onAction = nil
        model.state = .succeeded(message: message)
        presentPanel()
        scheduleAutoDismiss(after: Self.successAutoDismissDelay)
    }

    func showWarning(message: String, actionTitle: String? = nil, onAction: (() -> Void)? = nil) {
        model.onCancel = nil
        model.onAction = { [weak self] in
            self?.dismiss()
            onAction?()
        }
        model.state = .warning(message: message, actionTitle: actionTitle)
        presentPanel()
        scheduleAutoDismiss(after: Self.noticeAutoDismissDelay)
    }

    func showFailed(message: String) {
        model.onCancel = nil
        model.onAction = nil
        model.state = .failed(message: message)
        presentPanel()
        scheduleAutoDismiss(after: Self.noticeAutoDismissDelay)
    }

    func dismiss() {
        autoDismissTask?.cancel()
        autoDismissTask = nil
        model.state = .hidden
        panel?.orderOut(nil)
    }

    private func presentPanel() {
        let hudPanel = panel ?? makePanel()
        panel = hudPanel
        hudPanel.contentView?.layoutSubtreeIfNeeded()
        let fittingSize = hudPanel.contentView?.fittingSize ?? NSSize(width: 320, height: 56)
        hudPanel.setContentSize(fittingSize)
        positionOnActiveScreen(hudPanel, size: fittingSize)
        hudPanel.orderFrontRegardless()
    }

    private func makePanel() -> NonActivatingHUDPanel {
        let hudPanel = NonActivatingHUDPanel(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 56)
        )
        let hostingView = NSHostingView(rootView: InlinePolishHUDView(model: model))
        hudPanel.contentView = hostingView
        return hudPanel
    }

    private func positionOnActiveScreen(_ hudPanel: NSPanel, size: NSSize) {
        let mouseLocation = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouseLocation) } ?? NSScreen.main
        guard let visibleFrame = screen?.visibleFrame else {
            return
        }
        let origin = NSPoint(
            x: visibleFrame.midX - size.width / 2,
            y: visibleFrame.maxY - size.height - Self.topScreenInset
        )
        hudPanel.setFrame(NSRect(origin: origin, size: size), display: true)
    }

    private func scheduleAutoDismiss(after delay: Duration) {
        autoDismissTask?.cancel()
        autoDismissTask = Task { [weak self] in
            do {
                try await Task.sleep(for: delay)
            } catch {
                return
            }
            self?.dismiss()
        }
    }
}

private final class NonActivatingHUDPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        isFloatingPanel = true
        level = .popUpMenu
        hidesOnDeactivate = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isMovable = false
    }
}
