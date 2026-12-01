import Foundation
import SQLite3
import XCTest

@testable import MacPasteHistory

final class PersistenceMaintenanceCoordinatorTests: XCTestCase {
    func testExclusiveMaintenance_whenCaptureArrives_shouldDeferCaptureUntilMaintenanceFinishes() async throws {
        let coordinator = PersistenceMaintenanceCoordinator()
        let maintenanceStarted = DispatchSemaphore(value: 0)
        let allowMaintenanceToFinish = DispatchSemaphore(value: 0)
        let events = LockedEventRecorder()

        let maintenance = Task.detached {
            try coordinator.withExclusiveMaintenance {
                events.append("maintenance-started")
                maintenanceStarted.signal()
                allowMaintenanceToFinish.wait()
                events.append("maintenance-finished")
            }
        }
        XCTAssertEqual(maintenanceStarted.wait(timeout: .now() + 2), .success)

        let capture = Task.detached {
            try coordinator.withCapturePersistence {
                events.append("capture-persisted")
            }
        }

        try await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(events.snapshot(), ["maintenance-started"])

        allowMaintenanceToFinish.signal()
        try await maintenance.value
        try await capture.value

        XCTAssertEqual(
            events.snapshot(),
            ["maintenance-started", "maintenance-finished", "capture-persisted"]
        )
    }

    func testExclusiveMaintenance_whenOperationIsCancelled_shouldReleaseDeferredCaptureExactlyOnce() async throws {
        let coordinator = PersistenceMaintenanceCoordinator()
        let maintenanceStarted = DispatchSemaphore(value: 0)
        let allowCancellation = DispatchSemaphore(value: 0)
        let captureCount = LockedCounter()

        let maintenance = Task.detached {
            try coordinator.withExclusiveMaintenance {
                maintenanceStarted.signal()
                allowCancellation.wait()
                throw CancellationError()
            }
        }
        XCTAssertEqual(maintenanceStarted.wait(timeout: .now() + 2), .success)

        let capture = Task.detached {
            try coordinator.withCapturePersistence {
                captureCount.increment()
            }
        }
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(captureCount.value, 0)

        allowCancellation.signal()
        do {
            try await maintenance.value
            XCTFail("Expected maintenance cancellation")
        } catch is CancellationError {
            // Expected: ownership must still be released by the coordinator.
        }
        try await capture.value

        XCTAssertEqual(captureCount.value, 1)
    }

    func testRebuild_whenCaptureWaitsLongerThanSQLiteBusyTimeout_shouldPersistAfterCommitWithoutLoss() async throws {
        let temporary = try TemporaryDatabase()
        defer { temporary.remove() }
        try MigrationManager(database: temporary.connection).migrate()
        let seedRepository = ClipboardHistoryRepository(database: temporary.connection)
        _ = try seedRepository.saveText("synthetic rebuild seed", sourceApp: nil, sourceBundleID: nil)
        try insertExtraFTSRow(id: 99_999, text: "synthetic orphan", database: temporary.connection)

        let coordinator = PersistenceMaintenanceCoordinator()
        let rebuildReachedWriteTransaction = DispatchSemaphore(value: 0)
        let allowRebuildToFinish = DispatchSemaphore(value: 0)
        let captureFinished = LockedFlag()
        let databaseURL = temporary.url

        let rebuild = Task.detached {
            let service = FTSIndexHealthService(
                databaseURL: databaseURL,
                maintenanceCoordinator: coordinator,
                rebuildHooks: FTSIndexRebuildHooks(
                    afterDeleteBeforeRebuild: {
                        rebuildReachedWriteTransaction.signal()
                        allowRebuildToFinish.wait()
                    }
                )
            )
            return try await service.rebuild()
        }
        XCTAssertEqual(rebuildReachedWriteTransaction.wait(timeout: .now() + 3), .success)

        let capture = Task.detached {
            let database = try DatabaseConnection(databaseURL: databaseURL)
            defer { try? database.close() }
            let repository = ClipboardHistoryRepository(
                database: database,
                maintenanceCoordinator: coordinator
            )
            let item = try repository.saveText(
                "synthetic capture deferred during maintenance",
                sourceApp: "Fixture Editor",
                sourceBundleID: "com.example.fixture-editor"
            )
            captureFinished.setTrue()
            return item.id
        }

        try await Task.sleep(for: .milliseconds(1_200))
        XCTAssertFalse(
            captureFinished.value,
            "Capture must wait locally instead of exhausting SQLite's one-second busy timeout"
        )

        allowRebuildToFinish.signal()
        let rebuildResult = try await rebuild.value
        let capturedID = try await capture.value

        XCTAssertEqual(rebuildResult.status, FTSIndexRebuildStatus.rebuilt)
        XCTAssertTrue(captureFinished.value)
        XCTAssertEqual(
            try seedRepository.historyItem(id: capturedID)?.textContent,
            "synthetic capture deferred during maintenance"
        )
        XCTAssertEqual(
            try scalarCount(
                "SELECT COUNT(*) FROM clipboard_history WHERE id = ?;",
                id: capturedID,
                database: temporary.connection
            ),
            1
        )
        let finalHealth = try await FTSIndexHealthService(databaseURL: databaseURL).diagnose()
        XCTAssertEqual(finalHealth.status, .healthy)
    }

    private func insertExtraFTSRow(id: Int64, text: String, database: DatabaseConnection) throws {
        let statement = try database.prepare(
            "INSERT INTO clipboard_history_fts(rowid, searchable_text) VALUES (?, ?);"
        )
        defer { sqlite3_finalize(statement) }
        guard sqlite3_bind_int64(statement, 1, id) == SQLITE_OK,
              sqlite3_bind_text(statement, 2, text, -1, SQLITE_TRANSIENT) == SQLITE_OK,
              sqlite3_step(statement) == SQLITE_DONE else {
            throw DatabaseError.stepFailed(database.lastErrorMessage)
        }
    }

    private func scalarCount(
        _ sql: String,
        id: Int64,
        database: DatabaseConnection
    ) throws -> Int {
        let statement = try database.prepare(sql)
        defer { sqlite3_finalize(statement) }
        guard sqlite3_bind_int64(statement, 1, id) == SQLITE_OK,
              sqlite3_step(statement) == SQLITE_ROW else {
            throw DatabaseError.stepFailed(database.lastErrorMessage)
        }
        return Int(sqlite3_column_int64(statement, 0))
    }
}

private final class LockedEventRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var events: [String] = []

    func append(_ event: String) {
        lock.lock()
        events.append(event)
        lock.unlock()
    }

    func snapshot() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return events
    }
}

private final class LockedCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    var value: Int {
        lock.lock()
        defer { lock.unlock() }
        return count
    }

    func increment() {
        lock.lock()
        count += 1
        lock.unlock()
    }
}

private final class LockedFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var isSet = false

    var value: Bool {
        lock.lock()
        defer { lock.unlock() }
        return isSet
    }

    func setTrue() {
        lock.lock()
        isSet = true
        lock.unlock()
    }
}

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
