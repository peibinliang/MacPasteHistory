import ApplicationServices
import Carbon
import Foundation

enum SelectedTextReadResult: Equatable, Sendable {
    case accessibility(String)
    case simulatedCopy(text: String, priorSnapshot: PasteboardSnapshot)
    case noSelection
    case permissionDenied
}

protocol AccessibilitySelectedTextProviding {
    var isTrusted: Bool { get }
    func selectedText() -> String?
}

protocol CopyCommandSending {
    func sendCommandCCopy() -> Bool
}

@MainActor
protocol SelectedTextReading: AnyObject {
    func readSelectedText() async -> SelectedTextReadResult
}

@MainActor
final class SelectedTextReader: SelectedTextReading {
    private let accessibilityProvider: any AccessibilitySelectedTextProviding
    private let copySender: any CopyCommandSending
    private let snapshotter: any PasteboardSnapshotting
    private let settleDelay: Duration
    private let pollInterval: Duration
    private let maxPollAttempts: Int

    init(
        accessibilityProvider: any AccessibilitySelectedTextProviding = SystemAccessibilitySelectedTextProvider(),
        copySender: any CopyCommandSending = SystemCopyCommandSender(),
        snapshotter: any PasteboardSnapshotting,
        settleDelay: Duration = .milliseconds(45),
        pollInterval: Duration = .milliseconds(20),
        maxPollAttempts: Int = 14
    ) {
        self.accessibilityProvider = accessibilityProvider
        self.copySender = copySender
        self.snapshotter = snapshotter
        self.settleDelay = settleDelay
        self.pollInterval = pollInterval
        self.maxPollAttempts = maxPollAttempts
    }

    func readSelectedText() async -> SelectedTextReadResult {
        guard accessibilityProvider.isTrusted else {
            return .permissionDenied
        }

        if let axText = accessibilityProvider.selectedText(),
           Self.hasMeaningfulContent(axText) {
            return .accessibility(axText)
        }

        return await readViaSimulatedCopy()
    }

    private func readViaSimulatedCopy() async -> SelectedTextReadResult {
        let priorSnapshot = snapshotter.captureSnapshot()
        let baselineChangeCount = snapshotter.changeCount

        do {
            try await Task.sleep(for: settleDelay)
        } catch {
            return .noSelection
        }

        guard copySender.sendCommandCCopy() else {
            return .noSelection
        }

        for _ in 0..<maxPollAttempts {
            if Task.isCancelled {
                snapshotter.restore(priorSnapshot)
                return .noSelection
            }
            if snapshotter.changeCount != baselineChangeCount {
                guard let copiedText = snapshotter.currentString(),
                      Self.hasMeaningfulContent(copiedText) else {
                    snapshotter.restore(priorSnapshot)
                    return .noSelection
                }
                return .simulatedCopy(text: copiedText, priorSnapshot: priorSnapshot)
            }
            do {
                try await Task.sleep(for: pollInterval)
            } catch {
                snapshotter.restore(priorSnapshot)
                return .noSelection
            }
        }

        return .noSelection
    }

    private static func hasMeaningfulContent(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
    }
}

struct SystemAccessibilitySelectedTextProvider: AccessibilitySelectedTextProviding {
    var isTrusted: Bool {
        AXIsProcessTrusted()
    }

    func selectedText() -> String? {
        guard AXIsProcessTrusted() else {
            return nil
        }
        let systemWideElement = AXUIElementCreateSystemWide()
        var focusedValue: CFTypeRef?
        let focusStatus = AXUIElementCopyAttributeValue(
            systemWideElement,
            kAXFocusedUIElementAttribute as CFString,
            &focusedValue
        )
        guard focusStatus == .success, let focusedValue else {
            return nil
        }
        guard CFGetTypeID(focusedValue) == AXUIElementGetTypeID() else {
            return nil
        }
        let focusedElement = unsafeBitCast(focusedValue, to: AXUIElement.self)

        var selectedTextValue: CFTypeRef?
        let textStatus = AXUIElementCopyAttributeValue(
            focusedElement,
            kAXSelectedTextAttribute as CFString,
            &selectedTextValue
        )
        guard textStatus == .success, let selectedText = selectedTextValue as? String else {
            return nil
        }
        return selectedText
    }
}

struct SystemCopyCommandSender: CopyCommandSending {
    func sendCommandCCopy() -> Bool {
        guard AXIsProcessTrusted() else {
            return false
        }
        // 使用独立 privateState 事件源，避免用户尚未松开的 Control 键混入 Command+C。
        let eventSource = CGEventSource(stateID: .privateState)
        let keyCode = CGKeyCode(kVK_ANSI_C)
        guard let keyDown = CGEvent(keyboardEventSource: eventSource, virtualKey: keyCode, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: eventSource, virtualKey: keyCode, keyDown: false) else {
            return false
        }
        keyDown.flags = .maskCommand
        keyUp.flags = .maskCommand
        keyDown.post(tap: .cghidEventTap)
        keyUp.post(tap: .cghidEventTap)
        return true
    }
}
