import Foundation

final class PersistenceMaintenanceCoordinator: @unchecked Sendable {
    private let persistenceLock = NSLock()

  func withCapturePersistence<T>(_ operation: () throws -> T) rethrows -> T {
    try withExclusiveOwnership(operation)
  }

  func withExclusiveMaintenance<T>(_ operation: () throws -> T) rethrows -> T {
    try withExclusiveOwnership(operation)
  }

  private func withExclusiveOwnership<T>(_ operation: () throws -> T) rethrows -> T {
    persistenceLock.lock()
    defer { persistenceLock.unlock() }
    return try operation()
  }
}
