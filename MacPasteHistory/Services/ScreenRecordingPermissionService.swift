import AppKit
import CoreGraphics
import Foundation

protocol ScreenRecordingPermissionChecking: Sendable {
    func preflightAccess() -> Bool
    func requestAccess() -> Bool
}

protocol ScreenRecordingPermissionServing: AnyObject {
    var hasScreenRecordingPermission: Bool { get }
    @discardableResult
    func requestPermission() -> Bool
    func openSystemSettings()
}

final class ScreenRecordingPermissionService: ScreenRecordingPermissionServing {
    static let systemSettingsURL = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
    )

    private let permissionChecker: any ScreenRecordingPermissionChecking
    private let settingsOpener: any AccessibilitySettingsOpening

    init(
        permissionChecker: any ScreenRecordingPermissionChecking = SystemScreenRecordingPermissionChecker(),
        settingsOpener: any AccessibilitySettingsOpening = SystemScreenRecordingSettingsOpener()
    ) {
        self.permissionChecker = permissionChecker
        self.settingsOpener = settingsOpener
    }

    var hasScreenRecordingPermission: Bool {
        permissionChecker.preflightAccess()
    }

    @discardableResult
    func requestPermission() -> Bool {
        permissionChecker.requestAccess()
    }

    func openSystemSettings() {
        guard let url = Self.systemSettingsURL else {
            return
        }
        settingsOpener.open(url)
    }
}

struct SystemScreenRecordingPermissionChecker: ScreenRecordingPermissionChecking {
    func preflightAccess() -> Bool {
        CGPreflightScreenCaptureAccess()
    }

    func requestAccess() -> Bool {
        CGRequestScreenCaptureAccess()
    }
}

private final class SystemScreenRecordingSettingsOpener: AccessibilitySettingsOpening {
    func open(_ url: URL) {
        NSWorkspace.shared.open(url)
    }
}
