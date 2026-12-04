import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

@MainActor
protocol ScrollingAutoScrollDriving: AnyObject {
    var hasAccessibilityPermission: Bool { get }
    func requestAccessibilityPermission() -> Bool
    func prepareCursorInViewport(appKitViewportRect: CGRect, primaryScreenHeight: CGFloat)
    @discardableResult
    func postDownwardPixelScroll(
        deltaPoints: Int32,
        appKitViewportRect: CGRect,
        primaryScreenHeight: CGFloat
    ) -> Bool
}

@MainActor
final class SystemScrollingAutoScroller: ScrollingAutoScrollDriving {
    static let syntheticScrollEventTag: Int64 = 0x4D50_485F_5343_524C // "MPH_SCRL"

    var hasAccessibilityPermission: Bool {
        AXIsProcessTrusted()
    }

    func requestAccessibilityPermission() -> Bool {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    func prepareCursorInViewport(appKitViewportRect: CGRect, primaryScreenHeight: CGFloat) {
        let quartzCenter = Self.quartzGlobalPoint(
            fromAppKitPoint: CGPoint(x: appKitViewportRect.midX, y: appKitViewportRect.midY),
            primaryScreenHeight: primaryScreenHeight
        )
        CGWarpMouseCursorPosition(quartzCenter)
        CGAssociateMouseAndMouseCursorPosition(1)
    }

    @discardableResult
    func postDownwardPixelScroll(
        deltaPoints: Int32,
        appKitViewportRect: CGRect,
        primaryScreenHeight: CGFloat
    ) -> Bool {
        guard AXIsProcessTrusted(), deltaPoints > 0 else {
            return false
        }
        let eventSource = CGEventSource(stateID: .privateState)
        guard let scrollEvent = CGEvent(
            scrollWheelEvent2Source: eventSource,
            units: .pixel,
            wheelCount: 1,
            wheel1: -deltaPoints,
            wheel2: 0,
            wheel3: 0
        ) else {
            return false
        }

        let quartzCenter = Self.quartzGlobalPoint(
            fromAppKitPoint: CGPoint(x: appKitViewportRect.midX, y: appKitViewportRect.midY),
            primaryScreenHeight: primaryScreenHeight
        )
        scrollEvent.location = quartzCenter
        scrollEvent.setIntegerValueField(.eventSourceUserData, value: Self.syntheticScrollEventTag)
        scrollEvent.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        scrollEvent.post(tap: .cghidEventTap)
        return true
    }

    static func quartzGlobalPoint(fromAppKitPoint point: CGPoint, primaryScreenHeight: CGFloat) -> CGPoint {
        CGPoint(x: point.x, y: primaryScreenHeight - point.y)
    }

    static func isSyntheticAutoScrollEvent(_ event: NSEvent) -> Bool {
        event.cgEvent?.getIntegerValueField(.eventSourceUserData) == syntheticScrollEventTag
    }
}
