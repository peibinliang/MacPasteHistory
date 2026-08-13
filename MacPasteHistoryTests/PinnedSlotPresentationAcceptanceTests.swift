import AppKit
import SwiftUI
import XCTest

@testable import MacPasteHistory

@MainActor
final class PinnedSlotPresentationAcceptanceTests: XCTestCase {
    func testEmptySlotAccessibilityLabel_shouldIdentifyNumberAndEmptyState() throws {
        let slot = try makeSlot(number: 4, snapshot: nil)

        let labels = accessibilityLabels(for: PinnedSlotButton(
            slot: slot,
            copy: {},
            paste: {},
            edit: {},
            clear: {}
        ))

        let expected = String(format: L10n.string("pinned.accessibility.empty"), 4)
        XCTAssertTrue(labels.contains(expected), "Accessibility labels: \(labels)")
    }

    func testTextSlotAccessibilityLabel_shouldIdentifyNumberKindAndBoundedPreview() throws {
        let slot = try makeSlot(
            number: 7,
            snapshot: .customText(String(repeating: "a", count: 200))
        )

        let labels = accessibilityLabels(for: PinnedSlotButton(
            slot: slot,
            copy: {},
            paste: {},
            edit: {},
            clear: {}
        ))

        let marker = "bounded-preview-marker"
        let expectedPrefix = String(
            format: L10n.string("pinned.accessibility.text"),
            7,
            marker
        ).replacingOccurrences(of: marker, with: "")
        let matchingLabel = labels.first { $0.hasPrefix(expectedPrefix) }
        XCTAssertNotNil(matchingLabel, "Accessibility labels: \(labels)")
        XCTAssertLessThanOrEqual(matchingLabel?.count ?? .max, 100)
    }

    func testNineSlotButtons_shouldFitDefaultPanelContentWidthWithoutHorizontalOverflow() throws {
        let slots = try (1...9).map { try makeSlot(number: $0, snapshot: nil) }
        let content = HStack(spacing: 7) {
            ForEach(slots, id: \.number) { slot in
                PinnedSlotButton(slot: slot, copy: {}, paste: {}, edit: {}, clear: {})
            }
        }
        let availableWidth = HistoryPanelWindow.defaultSize.width - 36
        let hostingView = NSHostingView(rootView: content.frame(width: availableWidth))
        hostingView.frame = NSRect(x: 0, y: 0, width: availableWidth, height: 64)
        hostingView.layoutSubtreeIfNeeded()

        XCTAssertLessThanOrEqual(hostingView.fittingSize.width, availableWidth)
        XCTAssertLessThanOrEqual(hostingView.fittingSize.height, 64)
    }

    private func makeSlot(number: Int, snapshot: PinnedSlotSnapshot?) throws -> PinnedSlot {
        PinnedSlot(
            number: try PinnedSlotNumber(validating: number),
            snapshot: snapshot,
            revision: snapshot == nil ? 0 : 1,
            usage: .zero,
            createdAt: nil,
            updatedAt: nil
        )
    }

    private func accessibilityLabels<Content: View>(for content: Content) -> [String] {
        let hostingView = NSHostingView(rootView: content)
        hostingView.frame = NSRect(x: 0, y: 0, width: 120, height: 64)
        hostingView.layoutSubtreeIfNeeded()
        return collectAccessibilityLabels(from: hostingView)
    }

    private func collectAccessibilityLabels(from element: Any) -> [String] {
        var labels: [String] = []
        if let accessible = element as? NSObject,
           let label = accessible.accessibilityAttributeValue(.description) as? String,
           label.isEmpty == false {
            labels.append(label)
        }
        if let accessible = element as? NSObject,
           let children = accessible.accessibilityAttributeValue(.children) as? [Any] {
            labels.append(contentsOf: children.flatMap(collectAccessibilityLabels))
        }
        return labels
    }
}
