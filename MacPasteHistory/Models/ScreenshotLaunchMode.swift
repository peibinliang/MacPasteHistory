import Foundation

enum ScreenshotLaunchMode: Equatable, Sendable {
    case workbench
    case directOCR
    case directTranslate
    case directScrolling
}

enum ScreenshotAsyncPhase: Equatable, Sendable {
    case idle
    case running
    case succeeded
    case failed(String)

    var isRunning: Bool {
        if case .running = self {
            return true
        }
        return false
    }
}

enum ScreenshotCoordinatorOutcome: Equatable, Sendable {
    case presented(ScreenshotLaunchMode)
    case cancelled
    case skippedAlreadyCapturing
    case skippedPermissionRequired
    case failed(String)
}
