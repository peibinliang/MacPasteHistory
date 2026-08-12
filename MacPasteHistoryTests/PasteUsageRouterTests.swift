import XCTest

@testable import MacPasteHistory

final class PasteUsageRouterTests: XCTestCase {
    private var temporary: TemporaryDatabase!
    private var historyRepository: ClipboardHistoryRepository!
    private var pinnedRepository: PinnedSlotRepository!

    override func setUpWithError() throws {
        temporary = try TemporaryDatabase()
        try MigrationManager(database: temporary.connection).migrate()
        historyRepository = ClipboardHistoryRepository(database: temporary.connection)
        pinnedRepository = PinnedSlotRepository(database: temporary.connection)
    }

    override func tearDown() {
        pinnedRepository = nil
        historyRepository = nil
        temporary?.remove()
        temporary = nil
    }

    @MainActor
    func testRouter_shouldSendHistoryAndPinnedSourcesToTheirOwningRepositoriesExactlyOnce() throws {
        let router = PasteUsageRouter(
            historyRepository: historyRepository,
            pinnedSlotRepository: pinnedRepository
        )
        let history = try historyRepository.saveText(
            "router history",
            sourceApp: nil,
            sourceBundleID: nil
        )
        let number = try PinnedSlotNumber(validating: 3)
        _ = try pinnedRepository.assign(.customText("router slot"), to: number, expecting: .empty)
        let historyDate = Date(timeIntervalSince1970: 2_300_000_001)
        let slotDate = Date(timeIntervalSince1970: 2_300_000_002)

        try router.recordReuseCopy(source: .history(history.id), at: historyDate)
        try router.recordPaste(source: .pinnedSlot(number), at: slotDate)

        let storedHistory = try XCTUnwrap(historyRepository.historyItem(id: history.id))
        let storedSlot = try XCTUnwrap(pinnedRepository.fetchSlot(number))
        XCTAssertEqual(storedHistory.reuseCopyCount, 1)
        XCTAssertEqual(storedHistory.pasteCount, 0)
        XCTAssertEqual(storedHistory.lastReuseCopiedAt?.timeIntervalSince1970, historyDate.timeIntervalSince1970)
        XCTAssertEqual(storedSlot.usage.reuseCopyCount, 0)
        XCTAssertEqual(storedSlot.usage.pasteCount, 1)
        XCTAssertEqual(storedSlot.usage.lastPastedAt?.timeIntervalSince1970, slotDate.timeIntervalSince1970)
    }

    @MainActor
    func testRouter_whenPinnedSlotDoesNotExist_shouldFailWithoutChangingHistoryOrCreatingSlot() throws {
        let router = PasteUsageRouter(
            historyRepository: historyRepository,
            pinnedSlotRepository: pinnedRepository
        )
        let history = try historyRepository.saveText(
            "unchanged history",
            sourceApp: nil,
            sourceBundleID: nil
        )
        let missingNumber = try PinnedSlotNumber(validating: 8)

        XCTAssertThrowsError(try router.recordReuseCopy(
            source: .pinnedSlot(missingNumber),
            at: Date()
        ))
        XCTAssertThrowsError(try router.recordPaste(
            source: .pinnedSlot(missingNumber),
            at: Date()
        ))

        let storedHistory = try XCTUnwrap(historyRepository.historyItem(id: history.id))
        XCTAssertEqual(storedHistory.reuseCopyCount, 0)
        XCTAssertEqual(storedHistory.pasteCount, 0)
        XCTAssertNil(try pinnedRepository.fetchSlot(missingNumber))
    }
}
