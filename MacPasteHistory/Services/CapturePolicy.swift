import Foundation

enum CapturePolicyDecision: Equatable, Sendable {
    case allow
    case reject(CapturePolicyRejectionReason)
}

enum CapturePolicyRejectionReason: Equatable, Sendable {
    case recordingPaused
    case applicationRuleDontRecord(bundleID: String?)
    case sensitiveContent
    case normalCaptureDisabled
}

/// Produces payload-free capture decisions in the privacy precedence order.
struct CapturePolicy: Sendable {
    func decide(
        isRecordingPaused: Bool,
        applicationAction: ApplicationRuleAction,
        normalizedBundleID: String?,
        sensitiveContentEvaluation: () -> Bool,
        isNormalCaptureEnabled: Bool
    ) -> CapturePolicyDecision {
        if isRecordingPaused {
            return .reject(.recordingPaused)
        }

        if applicationAction == .dontRecord {
            return .reject(
                .applicationRuleDontRecord(
                    bundleID: ApplicationRule.normalizedBundleIdentifier(normalizedBundleID)
                )
            )
        }

        if sensitiveContentEvaluation() {
            return .reject(.sensitiveContent)
        }

        guard isNormalCaptureEnabled else {
            return .reject(.normalCaptureDisabled)
        }

        return .allow
    }
}
