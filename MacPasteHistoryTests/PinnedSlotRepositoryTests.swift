import XCTest

@testable import MacPasteHistory

final class PinnedSlotRepositoryTests: XCTestCase {
    private var temporary: TemporaryDatabase!
    private var repository: PinnedSlotRepository!

    override func setUpWithError() throws {
        temporary = try TemporaryDatabase()
        try MigrationManager(database: temporary.connection).migrate()
        repository = PinnedSlotRepository(database: temporary.connection)
    }

    override func tearDown() {
        temporary?.remove()
        repository = nil
        temporary = nil
    }

    func testFetchSlots_whenDatabaseIsEmpty_shouldProjectNineOrderedLogicalSlots() throws {
        let slots = try repository.fetchSlots()

        XCTAssertEqual(slots.map(\.number.rawValue), Array(1...9))
        XCTAssertTrue(slots.allSatisfy { $0.snapshot == nil })
    }

    func testSlotNumber_whenOutsideSupportedRange_shouldBeRejectedWithoutMutation() throws {
        XCTAssertThrowsError(try PinnedSlotNumber(validating: 0))
        XCTAssertThrowsError(try PinnedSlotNumber(validating: 10))
        XCTAssertEqual(try repository.fetchSlots().compactMap(\.snapshot).count, 0)
    }

    func testAssignTextHistorySnapshot_shouldPersistIndependentTextAndProvenanceAcrossReopen() throws {
        let number = try PinnedSlotNumber(validating: 3)
        let assigned = try repository.assign(
            .text("stable history text", sourceHistoryID: 42),
            to: number,
            expecting: .empty
        )

        let reopenedRepository = PinnedSlotRepository(database: temporary.connection)
        let reopened = try reopenedRepository.fetchSlot(number)

        XCTAssertEqual(assigned.number, number)
        XCTAssertEqual(reopened?.snapshot, .text("stable history text", sourceHistoryID: 42))
        XCTAssertEqual(reopened?.revision, 1)
    }

    func testAssignCustomText_shouldTrimOuterWhitespaceAndRejectBlankValue() throws {
        let number = try PinnedSlotNumber(validating: 1)

        let assigned = try repository.assign(
            .customText("  reusable value \n"),
            to: number,
            expecting: .empty
        )

        XCTAssertEqual(assigned.snapshot, .customText("reusable value"))
        XCTAssertThrowsError(try repository.assign(
            .customText(" \n\t "),
            to: try PinnedSlotNumber(validating: 2),
            expecting: .empty
        ))
        XCTAssertNil(try repository.fetchSlot(try PinnedSlotNumber(validating: 2)))
    }

    func testAssignCustomText_whenValueExceedsBound_shouldRejectWithoutMutation() throws {
        let number = try PinnedSlotNumber(validating: 2)
        let oversized = String(
            repeating: "a",
            count: PinnedSlotSnapshot.maximumCustomTextCharacterCount + 1
        )

        XCTAssertThrowsError(try repository.assign(
            .customText(oversized),
            to: number,
            expecting: .empty
        )) { error in
            XCTAssertEqual(error as? PinnedSlotRepositoryError, .invalidSnapshot)
        }
        XCTAssertNil(try repository.fetchSlot(number))
    }

    func testAssign_whenSlotIsOccupiedAndExpectedEmpty_shouldRequireExplicitReplacement() throws {
        let number = try PinnedSlotNumber(validating: 5)
        let original = try repository.assign(
            .customText("original"),
            to: number,
            expecting: .empty
        )

        XCTAssertThrowsError(try repository.assign(
            .customText("replacement"),
            to: number,
            expecting: .empty
        )) { error in
            XCTAssertEqual(error as? PinnedSlotRepositoryError, .replacementRequired(number))
        }
        XCTAssertEqual(try repository.fetchSlot(number), original)
    }

    func testReplace_whenExpectedRevisionMatches_shouldChangeAtomicallyAndAdvanceRevision() throws {
        let number = try PinnedSlotNumber(validating: 7)
        let original = try repository.assign(
            .customText("original"),
            to: number,
            expecting: .empty
        )

        let replacement = try repository.assign(
            .customText("replacement"),
            to: number,
            expecting: .occupied(revision: original.revision)
        )

        XCTAssertEqual(replacement.snapshot, .customText("replacement"))
        XCTAssertEqual(replacement.revision, original.revision + 1)
    }

    func testReplace_whenExpectedRevisionIsStale_shouldPreserveCurrentSnapshot() throws {
        let number = try PinnedSlotNumber(validating: 8)
        let original = try repository.assign(
            .customText("v1"),
            to: number,
            expecting: .empty
        )
        let current = try repository.assign(
            .customText("v2"),
            to: number,
            expecting: .occupied(revision: original.revision)
        )

        XCTAssertThrowsError(try repository.assign(
            .customText("stale replacement"),
            to: number,
            expecting: .occupied(revision: original.revision)
        )) { error in
            XCTAssertEqual(error as? PinnedSlotRepositoryError, .staleExpectedState(number))
        }
        XCTAssertEqual(try repository.fetchSlot(number), current)
    }

    func testClear_shouldOnlyClearRequestedSlotAndClearAllShouldClearEverySlot() throws {
        let first = try PinnedSlotNumber(validating: 1)
        let second = try PinnedSlotNumber(validating: 2)
        _ = try repository.assign(.customText("one"), to: first, expecting: .empty)
        _ = try repository.assign(.customText("two"), to: second, expecting: .empty)

        try repository.clear(first)

        XCTAssertNil(try repository.fetchSlot(first))
        XCTAssertNotNil(try repository.fetchSlot(second))

        try repository.clearAll()

        XCTAssertEqual(try repository.fetchSlots().compactMap(\.snapshot).count, 0)
    }
}
