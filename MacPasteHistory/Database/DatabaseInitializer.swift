import Foundation
import SQLite3

final class DatabaseInitializer {
    private let applicationSupportService: ApplicationSupportService
    private let logger: Logger
    private let capabilityProbe: (() throws -> FTS5Capabilities)?
    private var database: DatabaseConnection?
    private(set) var searchV2Capability: SearchV2Capability = .unavailable

    init(
        applicationSupportService: ApplicationSupportService,
        logger: Logger,
        capabilityProbe: (() throws -> FTS5Capabilities)? = nil
    ) {
        self.applicationSupportService = applicationSupportService
        self.logger = logger
        self.capabilityProbe = capabilityProbe
    }

    func initializeDatabase() throws {
        let connection = try DatabaseConnection(databaseURL: applicationSupportService.databaseURL)
        searchV2Capability = try MigrationManager(
            database: connection,
            capabilityProbe: capabilityProbe
        ).migrate()
        database = connection
        logger.info("SQLite database opened")
    }

    func currentDatabase() -> DatabaseConnection? {
        database
    }
}
