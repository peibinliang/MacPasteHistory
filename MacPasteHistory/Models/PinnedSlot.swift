import Foundation

enum PinnedSlotError: Error, Equatable {
    case invalidNumber
    case invalidText
}

struct PinnedSlotNumber: RawRepresentable, Hashable, Comparable, Sendable, Codable {
    let rawValue: Int

    init(validating rawValue: Int) throws {
        guard (1...9).contains(rawValue) else { throw PinnedSlotError.invalidNumber }
        self.rawValue = rawValue
    }

    init(_ rawValue: Int) throws {
        try self.init(validating: rawValue)
    }

    init?(rawValue: Int) {
        guard let value = try? Self(validating: rawValue) else { return nil }
        self = value
    }

    static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

extension PinnedSlotNumber: Identifiable {
    var id: Int { rawValue }
}

enum PinnedSlotSnapshot: Equatable, Sendable {
    static let maximumCustomTextCharacterCount = 100_000

    case text(String, sourceHistoryID: Int64?)
    case customText(String)
    case image(PinnedSlotImageSnapshot)
}

struct PinnedSlotImageSnapshot: Equatable, Sendable {
    let fileURL: URL
    let thumbnailURL: URL
    let fileSize: Int
    let width: Int
    let height: Int
    let format: ClipboardImageFormat
    let sourceHistoryID: Int64?
}

struct PinnedSlot: Equatable, Sendable {
    let number: PinnedSlotNumber
    let snapshot: PinnedSlotSnapshot?
    let revision: Int
    let usage: PinnedSlotUsage
    let createdAt: Date?
    let updatedAt: Date?
}

struct PinnedSlotUsage: Equatable, Sendable {
    let reuseCopyCount: Int
    let pasteCount: Int
    let lastReuseCopiedAt: Date?
    let lastPastedAt: Date?

    static let zero = PinnedSlotUsage(
        reuseCopyCount: 0,
        pasteCount: 0,
        lastReuseCopiedAt: nil,
        lastPastedAt: nil
    )
}

enum PinnedSlotExpectedState: Equatable, Sendable {
    case empty
    case occupied(revision: Int)
}

enum PinnedSlotRepositoryError: Error, Equatable {
    case invalidSnapshot
    case slotNotFound(PinnedSlotNumber)
    case replacementRequired(PinnedSlotNumber)
    case staleExpectedState(PinnedSlotNumber)
}
