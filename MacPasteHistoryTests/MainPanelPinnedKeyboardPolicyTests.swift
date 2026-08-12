import AppKit
import XCTest
@testable import MacPasteHistory

final class MainPanelPinnedKeyboardPolicyTests: XCTestCase {
    func testNumberKeys_whenHistoryListOwnsKeyboardFocus_shouldSelectMatchingPinnedSlot() throws {
        for rawValue in 1...9 {
            let action = MainPanelKeyboardPolicy.action(
                for: .character(String(rawValue), modifiers: []),
                focus: .historyList
            )

            XCTAssertEqual(action, .reusePinnedSlot(try PinnedSlotNumber(validating: rawValue)))
        }
    }

    func testNumberKeys_whenSearchFieldIsFocused_shouldRemainAvailableToTextInput() {
        XCTAssertNil(MainPanelKeyboardPolicy.action(
            for: .character("4", modifiers: []),
            focus: .searchField
        ))
    }

    func testNumberKeys_whenCustomTextEditorIsFocused_shouldRemainAvailableToTextInput() {
        XCTAssertNil(MainPanelKeyboardPolicy.action(
            for: .character("7", modifiers: []),
            focus: .textEditor
        ))
    }

    func testModifiedNumberKey_shouldNotTriggerPanelLocalSlot() {
        XCTAssertNil(MainPanelKeyboardPolicy.action(
            for: .character("2", modifiers: [.command]),
            focus: .historyList
        ))
    }

    func testExistingNavigationAndPanelCommands_shouldRemainMapped() {
        XCTAssertEqual(
            MainPanelKeyboardPolicy.action(for: .upArrow, focus: .historyList),
            .moveSelectionUp
        )
        XCTAssertEqual(
            MainPanelKeyboardPolicy.action(for: .downArrow, focus: .historyList),
            .moveSelectionDown
        )
        XCTAssertEqual(
            MainPanelKeyboardPolicy.action(
                for: .character("k", modifiers: [.command]),
                focus: .historyList
            ),
            .openAllActions
        )
        XCTAssertEqual(
            MainPanelKeyboardPolicy.action(for: .escape, focus: .historyList),
            .escape
        )
    }
}
