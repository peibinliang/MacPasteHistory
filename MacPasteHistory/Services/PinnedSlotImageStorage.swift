import AppKit
import Foundation

struct PinnedSlotImageSourcePolicy {
    let historyImagesDirectory: URL
    let historyThumbnailsDirectory: URL
}

struct StagedPinnedSlotImage {
    let identifier: UUID
    let directoryURL: URL
    let fileURL: URL
    let thumbnailURL: URL
    let fileSize: Int
    let width: Int
    let height: Int
    let format: ClipboardImageFormat
    let sourceHistoryID: Int64?
}

struct QuarantinedPinnedSlotImage {
    let originalDirectoryURL: URL
    let quarantinedDirectoryURL: URL
}

enum PinnedSlotImageStorageError: Error {
    case invalidSource
    case invalidManagedPath
    case rollbackFailed
}

final class PinnedSlotImageStorage {
    private let rootDirectory: URL
    private let sourcePolicy: PinnedSlotImageSourcePolicy
    private let fileManager: FileManager

    init(
        rootDirectory: URL,
        sourcePolicy: PinnedSlotImageSourcePolicy,
        fileManager: FileManager = .default
    ) {
        self.rootDirectory = rootDirectory
        self.sourcePolicy = sourcePolicy
        self.fileManager = fileManager
    }

    func stageCopy(
        of source: StoredClipboardImage,
        sourceHistoryID: Int64?
    ) throws -> StagedPinnedSlotImage {
        guard isRegularFile(source.fileURL, within: sourcePolicy.historyImagesDirectory),
              isRegularFile(source.thumbnailURL, within: sourcePolicy.historyThumbnailsDirectory),
              source.fileSize >= 0,
              source.width > 0,
              source.height > 0,
              let originalData = try? Data(contentsOf: source.fileURL),
              originalData.count == source.fileSize,
              NSImage(data: originalData) != nil,
              let thumbnailData = try? Data(contentsOf: source.thumbnailURL),
              NSImage(data: thumbnailData) != nil else {
            throw PinnedSlotImageStorageError.invalidSource
        }

        let identifier = UUID()
        let directory = stagingDirectory.appendingPathComponent(identifier.uuidString, isDirectory: true)
        let fileURL = directory.appendingPathComponent("original.\(source.format.rawValue)")
        let thumbnailURL = directory.appendingPathComponent("thumbnail.png")
        do {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            try fileManager.copyItem(at: source.fileURL, to: fileURL)
            try fileManager.copyItem(at: source.thumbnailURL, to: thumbnailURL)
            return StagedPinnedSlotImage(
                identifier: identifier,
                directoryURL: directory,
                fileURL: fileURL,
                thumbnailURL: thumbnailURL,
                fileSize: source.fileSize,
                width: source.width,
                height: source.height,
                format: source.format,
                sourceHistoryID: sourceHistoryID
            )
        } catch {
            try? removeManagedDirectory(directory, within: stagingDirectory)
            throw error
        }
    }

    func promote(_ staged: StagedPinnedSlotImage) throws -> PinnedSlotImageSnapshot {
        let destination = assetsDirectory.appendingPathComponent(
            staged.identifier.uuidString,
            isDirectory: true
        )
        do {
            try fileManager.createDirectory(at: assetsDirectory, withIntermediateDirectories: true)
            try fileManager.moveItem(at: staged.directoryURL, to: destination)
            return PinnedSlotImageSnapshot(
                fileURL: destination.appendingPathComponent(staged.fileURL.lastPathComponent),
                thumbnailURL: destination.appendingPathComponent(staged.thumbnailURL.lastPathComponent),
                fileSize: staged.fileSize,
                width: staged.width,
                height: staged.height,
                format: staged.format,
                sourceHistoryID: staged.sourceHistoryID
            )
        } catch {
            try? removeManagedDirectory(staged.directoryURL, within: stagingDirectory)
            throw error
        }
    }

    func discard(_ staged: StagedPinnedSlotImage) {
        try? removeManagedDirectory(staged.directoryURL, within: stagingDirectory)
    }

    func delete(_ snapshot: PinnedSlotImageSnapshot) throws {
        try removeManagedDirectory(try assetDirectory(for: snapshot), within: assetsDirectory)
    }

    func quarantine(_ snapshot: PinnedSlotImageSnapshot) throws -> QuarantinedPinnedSlotImage {
        let originalDirectory = try assetDirectory(for: snapshot)
        let quarantineDirectory = trashDirectory.appendingPathComponent(
            originalDirectory.lastPathComponent,
            isDirectory: true
        )
        try fileManager.createDirectory(at: trashDirectory, withIntermediateDirectories: true)
        try fileManager.moveItem(at: originalDirectory, to: quarantineDirectory)
        return QuarantinedPinnedSlotImage(
            originalDirectoryURL: originalDirectory,
            quarantinedDirectoryURL: quarantineDirectory
        )
    }

    func restore(_ quarantined: QuarantinedPinnedSlotImage) throws {
        guard isContained(quarantined.quarantinedDirectoryURL, within: trashDirectory),
              isContained(quarantined.originalDirectoryURL, within: assetsDirectory) else {
            throw PinnedSlotImageStorageError.invalidManagedPath
        }
        try fileManager.moveItem(
            at: quarantined.quarantinedDirectoryURL,
            to: quarantined.originalDirectoryURL
        )
    }

    func discard(_ quarantined: QuarantinedPinnedSlotImage) {
        try? removeManagedDirectory(quarantined.quarantinedDirectoryURL, within: trashDirectory)
    }

    private var stagingDirectory: URL {
        rootDirectory.appendingPathComponent("staging", isDirectory: true)
    }

    private var assetsDirectory: URL {
        rootDirectory.appendingPathComponent("assets", isDirectory: true)
    }

    private var trashDirectory: URL {
        rootDirectory.appendingPathComponent("trash", isDirectory: true)
    }

    private func isRegularFile(_ candidate: URL, within root: URL) -> Bool {
        guard isContained(candidate, within: root),
              (try? candidate.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false,
              let attributes = try? fileManager.attributesOfItem(atPath: candidate.path),
              let type = attributes[.type] as? FileAttributeType else {
            return false
        }
        return type == .typeRegular
    }

    private func isContained(_ candidate: URL, within root: URL) -> Bool {
        let canonicalRoot = root.standardizedFileURL.resolvingSymlinksInPath()
        let canonicalCandidate = candidate.standardizedFileURL.resolvingSymlinksInPath()
        return canonicalCandidate.path.hasPrefix(canonicalRoot.path + "/")
    }

    private func removeManagedDirectory(_ candidate: URL, within root: URL) throws {
        guard isContained(candidate, within: root) else {
            throw PinnedSlotImageStorageError.invalidManagedPath
        }
        if fileManager.fileExists(atPath: candidate.path) {
            try fileManager.removeItem(at: candidate)
        }
    }

    private func assetDirectory(for snapshot: PinnedSlotImageSnapshot) throws -> URL {
        let originalDirectory = snapshot.fileURL.deletingLastPathComponent().standardizedFileURL
        let thumbnailDirectory = snapshot.thumbnailURL.deletingLastPathComponent().standardizedFileURL
        guard originalDirectory == thumbnailDirectory,
              isContained(originalDirectory, within: assetsDirectory),
              originalDirectory.deletingLastPathComponent().standardizedFileURL
                == assetsDirectory.standardizedFileURL,
              (try? originalDirectory.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink)
                == false else {
            throw PinnedSlotImageStorageError.invalidManagedPath
        }
        return originalDirectory
    }
}

final class PinnedSlotImageAssignmentService {
    private let repository: PinnedSlotRepository
    private let imageStorage: PinnedSlotImageStorage

    init(repository: PinnedSlotRepository, imageStorage: PinnedSlotImageStorage) {
        self.repository = repository
        self.imageStorage = imageStorage
    }

    @discardableResult
    func assignHistoryImage(
        _ source: StoredClipboardImage,
        sourceHistoryID: Int64?,
        to number: PinnedSlotNumber,
        expecting expectedState: PinnedSlotExpectedState
    ) throws -> PinnedSlot {
        let previous = try repository.fetchSlot(number)
        try verify(expectedState, matches: previous, number: number)

        let staged = try imageStorage.stageCopy(of: source, sourceHistoryID: sourceHistoryID)
        let promoted: PinnedSlotImageSnapshot
        do {
            promoted = try imageStorage.promote(staged)
        } catch {
            imageStorage.discard(staged)
            throw error
        }

        let assigned: PinnedSlot
        do {
            assigned = try repository.assign(.image(promoted), to: number, expecting: expectedState)
        } catch {
            try? imageStorage.delete(promoted)
            throw error
        }
        if case .image(let oldImage)? = previous?.snapshot {
            try? imageStorage.delete(oldImage)
        }
        return assigned
    }

    func clear(_ number: PinnedSlotNumber) throws {
        let previous = try repository.fetchSlot(number)
        let quarantined: QuarantinedPinnedSlotImage?
        if case .image(let image)? = previous?.snapshot {
            quarantined = try imageStorage.quarantine(image)
        } else {
            quarantined = nil
        }
        do {
            try repository.clear(number)
        } catch {
            if let quarantined {
                do {
                    try imageStorage.restore(quarantined)
                } catch {
                    throw PinnedSlotImageStorageError.rollbackFailed
                }
            }
            throw error
        }
        if let quarantined {
            imageStorage.discard(quarantined)
        }
    }

    func clearAll() throws {
        let images = try repository.fetchSlots().compactMap { slot -> PinnedSlotImageSnapshot? in
            guard case .image(let image)? = slot.snapshot else { return nil }
            return image
        }
        var quarantined: [QuarantinedPinnedSlotImage] = []
        do {
            for image in images {
                quarantined.append(try imageStorage.quarantine(image))
            }
            try repository.clearAll()
        } catch {
            var restorationFailed = false
            for item in quarantined.reversed() {
                do {
                    try imageStorage.restore(item)
                } catch {
                    restorationFailed = true
                }
            }
            if restorationFailed {
                throw PinnedSlotImageStorageError.rollbackFailed
            }
            throw error
        }
        for item in quarantined {
            imageStorage.discard(item)
        }
    }

    private func verify(
        _ expectedState: PinnedSlotExpectedState,
        matches current: PinnedSlot?,
        number: PinnedSlotNumber
    ) throws {
        switch (expectedState, current) {
        case (.empty, .none):
            return
        case (.empty, .some):
            throw PinnedSlotRepositoryError.replacementRequired(number)
        case (.occupied(let revision), .some(let slot)) where revision == slot.revision:
            return
        case (.occupied, _):
            throw PinnedSlotRepositoryError.staleExpectedState(number)
        }
    }
}
