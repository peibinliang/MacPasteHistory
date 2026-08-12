import SQLite3
import XCTest

@testable import MacPasteHistory

final class HistoryTagHydrationTests: XCTestCase {
    private var temporary: TemporaryDatabase!
    private var historyRepository: ClipboardHistoryRepository!
    private var tagRepository: HistoryTagRepository!

    override func setUpWithError() throws {
        temporary = try TemporaryDatabase()
        try MigrationManager(database: temporary.connection).migrate()
        historyRepository = ClipboardHistoryRepository(database: temporary.connection)
        tagRepository = HistoryTagRepository(database: temporary.connection)
    }

    override func tearDown() {
        tagRepository = nil
        historyRepository = nil
        temporary?.remove()
        temporary = nil
    }

    func testFetchHistory_shouldHydrateEveryRowWithOneBatchTagQueryAndCurrentRevision() throws {
        let first = try save("first hydration row")
        let second = try save("second hydration row")
        _ = try save("untagged hydration row")
        let work = try tagRepository.createOrReuseTag(named: "Work")
        let urgent = try tagRepository.createOrReuseTag(named: "Urgent")
        try tagRepository.attachTag(id: work.id, toHistoryID: first.id)
        try tagRepository.attachTag(id: urgent.id, toHistoryID: first.id)
        try tagRepository.attachTag(id: urgent.id, toHistoryID: second.id)

        let trace = SQLiteQueryTrace(database: temporary.connection)
        try trace.start()
        defer { trace.stop() }

        let items = try historyRepository.fetchHistory(query: HistoryQuery(limit: 50))

        XCTAssertEqual(items.count, 3)
        XCTAssertEqual(
            items.first(where: { $0.id == first.id })?.tags.map(\.name),
            ["Work", "Urgent"]
        )
        XCTAssertEqual(
            items.first(where: { $0.id == first.id })?.tags.map(\.normalizedKey),
            ["work", "urgent"]
        )
        XCTAssertEqual(items.first(where: { $0.id == second.id })?.tags.map(\.name), ["Urgent"])
        XCTAssertEqual(items.first(where: { $0.textContent == "untagged hydration row" })?.tags, [])
        XCTAssertTrue(items.allSatisfy { $0.tagRevision == tagRepository.currentTagRevision })
        XCTAssertEqual(trace.tagHydrationQueryCount, 1, "History Tag hydration must be batched, not queried once per row")
    }

    func testAssociationRevision_shouldAdvanceForEveryMembershipOrIdentityMutation() throws {
        let first = try save("revision first")
        let second = try save("revision second")
        let tag = try tagRepository.createOrReuseTag(named: "Before")
        let initialRevision = tagRepository.currentTagRevision

        try tagRepository.attachTag(id: tag.id, toHistoryID: first.id)
        XCTAssertEqual(tagRepository.currentTagRevision, initialRevision + 1)

        try tagRepository.attachTag(id: tag.id, toHistoryID: second.id)
        XCTAssertEqual(tagRepository.currentTagRevision, initialRevision + 2)

        try tagRepository.detachTag(id: tag.id, fromHistoryID: first.id)
        XCTAssertEqual(tagRepository.currentTagRevision, initialRevision + 3)

        _ = try tagRepository.renameTag(id: tag.id, to: "After")
        XCTAssertEqual(tagRepository.currentTagRevision, initialRevision + 4)

        try tagRepository.deleteTag(id: tag.id)
        XCTAssertEqual(tagRepository.currentTagRevision, initialRevision + 5)
    }

    func testNoOpAssociationMutation_shouldNotAdvanceRevision() throws {
        let history = try save("idempotent revision")
        let tag = try tagRepository.createOrReuseTag(named: "Stable")
        try tagRepository.attachTag(id: tag.id, toHistoryID: history.id)
        let attachedRevision = tagRepository.currentTagRevision

        try tagRepository.attachTag(id: tag.id, toHistoryID: history.id)
        XCTAssertEqual(tagRepository.currentTagRevision, attachedRevision)

        try tagRepository.detachTag(id: tag.id, fromHistoryID: history.id)
        let detachedRevision = tagRepository.currentTagRevision
        try tagRepository.detachTag(id: tag.id, fromHistoryID: history.id)
        XCTAssertEqual(tagRepository.currentTagRevision, detachedRevision)
    }

    private func save(_ text: String) throws -> ClipboardHistoryItem {
        try historyRepository.saveText(text, sourceApp: nil, sourceBundleID: nil)
    }
}

private final class SQLiteQueryTrace {
    private let database: DatabaseConnection
    private var statements: [String] = []

    init(database: DatabaseConnection) {
        self.database = database
    }

    var tagHydrationQueryCount: Int {
        statements.filter { statement in
            let normalized = statement.lowercased()
            return normalized.contains("history_tags") && normalized.contains("select")
        }.count
    }

    func start() throws {
        guard let handle = database.handle else {
            throw DatabaseError.executeFailed("Database is closed")
        }
        let context = Unmanaged.passUnretained(self).toOpaque()
        guard sqlite3_trace_v2(handle, UInt32(SQLITE_TRACE_STMT), { _, context, statement, _ in
            guard let context, let statement,
                  let sql = sqlite3_sql(OpaquePointer(statement)) else {
                return 0
            }
            Unmanaged<SQLiteQueryTrace>.fromOpaque(context)
                .takeUnretainedValue()
                .statements.append(String(cString: sql))
            return 0
        }, context) == SQLITE_OK else {
            throw DatabaseError.executeFailed(database.lastErrorMessage)
        }
    }

    func stop() {
        guard let handle = database.handle else { return }
        sqlite3_trace_v2(handle, 0, nil, nil)
    }
}
