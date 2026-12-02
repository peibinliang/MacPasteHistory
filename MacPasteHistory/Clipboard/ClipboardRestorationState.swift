import Foundation

final class ClipboardRestorationState: @unchecked Sendable {
    private let lock = NSLock()
    private var shouldSkipNextChange = false
    private var suppressionDepth = 0
    private var suppressedUpToChangeCount: Int?

    func markNextChangeShouldBeSkipped() {
        lock.lock()
        defer { lock.unlock() }
        shouldSkipNextChange = true
    }

    func consumeShouldSkipNextChange() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return consumeShouldSkipNextChangeLocked()
    }

    func beginSuppression() {
        lock.lock()
        defer { lock.unlock() }
        suppressionDepth += 1
    }

    func endSuppression(ignoringUpToChangeCount changeCount: Int?) {
        lock.lock()
        defer { lock.unlock() }
        suppressionDepth = max(0, suppressionDepth - 1)
        if let changeCount {
            if let existing = suppressedUpToChangeCount {
                suppressedUpToChangeCount = max(existing, changeCount)
            } else {
                suppressedUpToChangeCount = changeCount
            }
        }
    }

    func shouldSkipChange(currentChangeCount: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }

        if suppressionDepth > 0 {
            return true
        }
        if let suppressedUpTo = suppressedUpToChangeCount {
            if currentChangeCount <= suppressedUpTo {
                if currentChangeCount == suppressedUpTo {
                    suppressedUpToChangeCount = nil
                }
                return true
            }
            suppressedUpToChangeCount = nil
        }
        return consumeShouldSkipNextChangeLocked()
    }

    private func consumeShouldSkipNextChangeLocked() -> Bool {
        guard shouldSkipNextChange else {
            return false
        }
        shouldSkipNextChange = false
        return true
    }
}
