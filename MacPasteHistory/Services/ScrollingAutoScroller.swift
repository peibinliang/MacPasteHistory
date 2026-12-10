import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

enum AutoScrollGesturePhase: Int64, Sendable {
    case began = 1
    case changed = 2
    case ended = 4
}

@MainActor
protocol ScrollingAutoScrollDriving: AnyObject {
    var hasAccessibilityPermission: Bool { get }
    func requestAccessibilityPermission() -> Bool
    func prepareCursorInViewport(
        appKitViewportRect: CGRect,
        avoidingHUDRect: CGRect?,
        primaryScreenHeight: CGFloat
    )
    @discardableResult
    func postDownwardPixelScroll(deltaPoints: Int32, phase: AutoScrollGesturePhase) -> Bool
}

@MainActor
final class SystemScrollingAutoScroller: ScrollingAutoScrollDriving {
    static let syntheticScrollEventTag: Int64 = 0x4D50_485F_5343_524C // "MPH_SCRL"
    static let ticksPerGestureCycle = 16

    var hasAccessibilityPermission: Bool {
        AXIsProcessTrusted()
    }

    func requestAccessibilityPermission() -> Bool {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    func prepareCursorInViewport(
        appKitViewportRect: CGRect,
        avoidingHUDRect: CGRect?,
        primaryScreenHeight: CGFloat
    ) {
        let safeAppKitPoint = Self.safeInitialCursorPoint(
            in: appKitViewportRect,
            avoidingHUDRect: avoidingHUDRect
        )
        let quartzPoint = Self.quartzGlobalPoint(
            fromAppKitPoint: safeAppKitPoint,
            primaryScreenHeight: primaryScreenHeight
        )
        CGWarpMouseCursorPosition(quartzPoint)
        CGAssociateMouseAndMouseCursorPosition(1)
    }

    /// Posts a smooth pixel-unit scroll wheel event at the current cursor position WITHOUT overwriting
    /// `scrollEvent.location`, cycling `Began -> Changed -> Ended` phases periodically so virtualized
    /// web/chat lists re-hit-test live DOM containers instead of stalling when initial rows unmount.
    @discardableResult
    func postDownwardPixelScroll(deltaPoints: Int32, phase: AutoScrollGesturePhase) -> Bool {
        guard AXIsProcessTrusted() else {
            return false
        }
        let wheelDelta = phase == .ended ? Int32(0) : -max(1, deltaPoints)
        let eventSource = CGEventSource(stateID: .privateState)
        guard let scrollEvent = CGEvent(
            scrollWheelEvent2Source: eventSource,
            units: .pixel,
            wheelCount: 1,
            wheel1: wheelDelta,
            wheel2: 0,
            wheel3: 0
        ) else {
            return false
        }

        scrollEvent.setIntegerValueField(.eventSourceUserData, value: Self.syntheticScrollEventTag)
        scrollEvent.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        scrollEvent.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase.rawValue)
        scrollEvent.setIntegerValueField(.scrollWheelEventMomentumPhase, value: 0)
        scrollEvent.post(tap: .cghidEventTap)
        return true
    }

    static func phaseForTick(_ tickIndex: Int) -> AutoScrollGesturePhase {
        let slot = tickIndex % ticksPerGestureCycle
        if slot == 0 {
            return .began
        }
        if slot == ticksPerGestureCycle - 1 {
            return .ended
        }
        return .changed
    }

    static func safeInitialCursorPoint(in viewportRect: CGRect, avoidingHUDRect hudRect: CGRect?) -> CGPoint {
        let center = CGPoint(x: viewportRect.midX, y: viewportRect.midY)
        guard let hudRect else {
            return center
        }
        let paddedHUD = hudRect.insetBy(dx: -16, dy: -16)
        guard paddedHUD.contains(center) else {
            return center
        }
        let leftCandidate = CGPoint(
            x: max(viewportRect.minX + 24, min(center.x, paddedHUD.minX - 24)),
            y: center.y
        )
        if viewportRect.contains(leftCandidate) && !paddedHUD.contains(leftCandidate) {
            return leftCandidate
        }
        let rightCandidate = CGPoint(
            x: min(viewportRect.maxX - 24, max(center.x, paddedHUD.maxX + 24)),
            y: center.y
        )
        if viewportRect.contains(rightCandidate) && !paddedHUD.contains(rightCandidate) {
            return rightCandidate
        }
        return center
    }

    static func shouldEmitAutoScrollTick(
        cursorAppKitPoint: CGPoint,
        viewportRect: CGRect,
        hudRect: CGRect?
    ) -> Bool {
        if let hudRect, hudRect.insetBy(dx: -10, dy: -10).contains(cursorAppKitPoint) {
            return false
        }
        return viewportRect.contains(cursorAppKitPoint)
    }

    static func quartzGlobalPoint(fromAppKitPoint point: CGPoint, primaryScreenHeight: CGFloat) -> CGPoint {
        CGPoint(x: point.x, y: primaryScreenHeight - point.y)
    }

    static func isSyntheticAutoScrollEvent(_ event: NSEvent) -> Bool {
        event.cgEvent?.getIntegerValueField(.eventSourceUserData) == syntheticScrollEventTag
    }
}
