import XCTest
@testable import MacPasteHistory

final class HistoryTimelinePaginationTests: XCTestCase {
    func testPaginationTrigger_isOnlyAttachedToTheLastItemOfTheLastSection() {
        XCTAssertFalse(HistoryTimelineView.shouldTriggerLoadMore(
            sectionIndex: 0,
            itemIndex: 0,
            sectionCount: 2,
            itemCount: 3
        ))
        XCTAssertFalse(HistoryTimelineView.shouldTriggerLoadMore(
            sectionIndex: 0,
            itemIndex: 2,
            sectionCount: 2,
            itemCount: 3
        ))
        XCTAssertFalse(HistoryTimelineView.shouldTriggerLoadMore(
            sectionIndex: 1,
            itemIndex: 1,
            sectionCount: 2,
            itemCount: 3
        ))
        XCTAssertTrue(HistoryTimelineView.shouldTriggerLoadMore(
            sectionIndex: 1,
            itemIndex: 2,
            sectionCount: 2,
            itemCount: 3
        ))
    }
}
