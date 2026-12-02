import XCTest
@testable import MacPasteHistory

@MainActor
final class SelectedTextReaderTests: XCTestCase {
    func testReadSelectedText_whenAXReturnsText_shouldReturnWithoutTouchingPasteboard() async {
        let snapshotter = FakePasteboardSnapshotter(initialText: "user-original-clipboard")
        let axProvider = StubAccessibilitySelectedTextProvider(isTrusted: true, text: "微信里选中的原句")
        let copySender = SpyCopyCommandSender(onCopy: {})
        let reader = SelectedTextReader(
            accessibilityProvider: axProvider,
            copySender: copySender,
            snapshotter: snapshotter,
            settleDelay: .zero,
            pollInterval: .zero,
            maxPollAttempts: 2
        )

        let result = await reader.readSelectedText()

        XCTAssertEqual(result, .accessibility("微信里选中的原句"))
        XCTAssertEqual(copySender.sendCount, 0)
        XCTAssertEqual(snapshotter.currentString(), "user-original-clipboard")
    }

    func testReadSelectedText_whenAXReturnsNil_shouldFallbackToCommandCAndReturnPriorSnapshot() async {
        let snapshotter = FakePasteboardSnapshotter(initialText: "previous-clipboard-payload")
        let expectedPriorSnapshot = snapshotter.captureSnapshot()
        let axProvider = StubAccessibilitySelectedTextProvider(isTrusted: true, text: nil)
        let copySender = SpyCopyCommandSender {
            _ = snapshotter.writePlainText("微信输入框选中的草稿文本")
        }
        let reader = SelectedTextReader(
            accessibilityProvider: axProvider,
            copySender: copySender,
            snapshotter: snapshotter,
            settleDelay: .zero,
            pollInterval: .milliseconds(1),
            maxPollAttempts: 3
        )

        let result = await reader.readSelectedText()

        XCTAssertEqual(
            result,
            .simulatedCopy(text: "微信输入框选中的草稿文本", priorSnapshot: expectedPriorSnapshot)
        )
        XCTAssertEqual(copySender.sendCount, 1)
    }

    func testReadSelectedText_whenCommandCDoesNotChangePasteboard_shouldReturnNoSelection() async {
        let snapshotter = FakePasteboardSnapshotter(initialText: "do-not-send-old-clipboard")
        let axProvider = StubAccessibilitySelectedTextProvider(isTrusted: true, text: nil)
        let copySender = SpyCopyCommandSender(onCopy: {})
        let reader = SelectedTextReader(
            accessibilityProvider: axProvider,
            copySender: copySender,
            snapshotter: snapshotter,
            settleDelay: .zero,
            pollInterval: .milliseconds(1),
            maxPollAttempts: 3
        )

        let result = await reader.readSelectedText()

        XCTAssertEqual(result, .noSelection)
        XCTAssertEqual(snapshotter.currentString(), "do-not-send-old-clipboard")
    }

    func testReadSelectedText_whenCommandCCopiesWhitespaceOnly_shouldRestorePriorSnapshot() async {
        let snapshotter = FakePasteboardSnapshotter(initialText: "keep-my-clipboard")
        let axProvider = StubAccessibilitySelectedTextProvider(isTrusted: true, text: "")
        let copySender = SpyCopyCommandSender {
            _ = snapshotter.writePlainText("   \n\t  ")
        }
        let reader = SelectedTextReader(
            accessibilityProvider: axProvider,
            copySender: copySender,
            snapshotter: snapshotter,
            settleDelay: .zero,
            pollInterval: .milliseconds(1),
            maxPollAttempts: 3
        )

        let result = await reader.readSelectedText()

        XCTAssertEqual(result, .noSelection)
        XCTAssertEqual(snapshotter.currentString(), "keep-my-clipboard")
    }

    func testReadSelectedText_whenPermissionDenied_shouldReturnPermissionDeniedWithoutSimulatingCopy() async {
        let snapshotter = FakePasteboardSnapshotter(initialText: "original")
        let axProvider = StubAccessibilitySelectedTextProvider(isTrusted: false, text: "ignored")
        let copySender = SpyCopyCommandSender(onCopy: {})
        let reader = SelectedTextReader(
            accessibilityProvider: axProvider,
            copySender: copySender,
            snapshotter: snapshotter,
            settleDelay: .zero,
            pollInterval: .zero,
            maxPollAttempts: 1
        )

        let result = await reader.readSelectedText()

        XCTAssertEqual(result, .permissionDenied)
        XCTAssertEqual(copySender.sendCount, 0)
    }
}

private struct StubAccessibilitySelectedTextProvider: AccessibilitySelectedTextProviding {
    let isTrusted: Bool
    let text: String?

    func selectedText() -> String? { text }
}

private final class SpyCopyCommandSender: CopyCommandSending {
    private(set) var sendCount = 0
    private let onCopy: () -> Void

    init(onCopy: @escaping () -> Void) {
        self.onCopy = onCopy
    }

    func sendCommandCCopy() -> Bool {
        sendCount += 1
        onCopy()
        return true
    }
}

@MainActor
final class FakePasteboardSnapshotter: PasteboardSnapshotting {
    private(set) var changeCount = 1
    private var storedText: String?

    init(initialText: String?) {
        self.storedText = initialText
    }

    func captureSnapshot() -> PasteboardSnapshot {
        guard let storedText, let data = storedText.data(using: .utf8) else {
            return .empty
        }
        return PasteboardSnapshot(items: [
            PasteboardSnapshot.Item(representations: [
                PasteboardSnapshot.Representation(typeRawValue: "public.utf8-plain-text", data: data)
            ])
        ])
    }

    func restore(_ snapshot: PasteboardSnapshot) {
        changeCount += 1
        guard let data = snapshot.items.first?.representations.first?.data else {
            storedText = nil
            return
        }
        storedText = String(data: data, encoding: .utf8)
    }

    func currentString() -> String? {
        storedText
    }

    func writePlainText(_ text: String) -> Bool {
        changeCount += 1
        storedText = text
        return true
    }
}
