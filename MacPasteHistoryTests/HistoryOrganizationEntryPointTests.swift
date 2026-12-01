import Foundation
import XCTest

final class HistoryOrganizationEntryPointTests: XCTestCase {
    func testHistoryRowsAndDetails_shouldExposeTagStateAndManagementAction() throws {
        let rowSource = try source("MacPasteHistory/Views/History/HistoryRowView.swift")
        let detailSource = try source("MacPasteHistory/Views/History/HistoryDetailView.swift")

        assertContainsAll(
            rowSource,
            [
                "manageTagsAction: () -> Void",
                "item.tags",
                "Button(action: manageTagsAction)",
                "L10n.string(\"Manage Tags\")",
                ".accessibilityLabel"
            ],
            surface: "HistoryRowView"
        )
        assertContainsAll(
            detailSource,
            [
                "manageTagsAction: () -> Void",
                "item.tags",
                "Button(action: manageTagsAction)",
                "L10n.string(\"Manage Tags\")",
                ".accessibilityLabel"
            ],
            surface: "HistoryDetailView"
        )
    }

    func testMainPanel_shouldPresentRealTagManagementForTextAndImageHistory() throws {
        let source = try source("MacPasteHistory/Views/MainPanelView.swift")

        assertContainsAll(
            source,
            [
                "HistoryTagManagementViewModel",
                "HistoryTagManagementView",
                "tagManagementItem",
                "manageTagsAction:",
                "viewModel.applyTagMutation"
            ],
            surface: "MainPanelView Tag integration"
        )
        XCTAssertGreaterThanOrEqual(
            source.components(separatedBy: "manageTagsAction:").count - 1,
            2,
            "Both the History row path and detail path must open Tag management."
        )
        XCTAssertFalse(
            source.contains("item.contentType == .text ? manageTagsAction"),
            "Tag management must remain reachable for image History as well as text History."
        )
    }

    func testMainPanel_shouldExposeEverySmartCollectionLifecycleAction() throws {
        let source = try source("MacPasteHistory/Views/MainPanelView.swift")

        assertContainsAll(
            source,
            [
                "viewModel.loadSmartCollections()",
                "viewModel.smartCollections",
                "viewModel.createSmartCollection",
                "viewModel.editSmartCollection",
                "viewModel.openSmartCollection",
                "viewModel.reorderSmartCollections",
                "viewModel.deleteSmartCollection",
                "L10n.string(\"Smart Collections\")",
                "L10n.string(\"New Smart Collection\")"
            ],
            surface: "MainPanelView Smart Collections integration"
        )
    }

    func testCollectionControls_shouldBeNamedForKeyboardAndVoiceOverUsers() throws {
        let source = try source("MacPasteHistory/Views/MainPanelView.swift")
        let collectionRegion = try XCTUnwrap(
            source.range(of: "viewModel.smartCollections").map { range in
                String(source[range.lowerBound...])
            },
            "MainPanelView must render the persisted Smart Collections snapshot."
        )

        assertContainsAll(
            collectionRegion,
            [
                ".accessibilityLabel",
                ".help(",
                "Button",
                "Menu"
            ],
            surface: "Smart Collections controls"
        )
    }

    private func source(_ relativePath: String) throws -> String {
        let repositoryURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        return try String(
            contentsOf: repositoryURL.appendingPathComponent(relativePath),
            encoding: .utf8
        )
    }

    private func assertContainsAll(
        _ source: String,
        _ requiredFragments: [String],
        surface: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        for fragment in requiredFragments {
            XCTAssertTrue(
                source.contains(fragment),
                "\(surface) is missing required user-reachable fragment: \(fragment)",
                file: file,
                line: line
            )
        }
    }
}
