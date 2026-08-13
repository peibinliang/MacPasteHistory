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

struct PinnedSlotImageStorageUsage: Equatable {
    let originalBytes: Int
    let thumbnailBytes: Int

    var totalBytes: Int { originalBytes + thumbnailBytes }

    static let zero = PinnedSlotImageStorageUsage(originalBytes: 0, thumbnailBytes: 0)
}

enum PinnedSlotImageStorageError: Error, Equatable {
    case invalidSource
    case invalidImage
    case invalidManagedPath
    case imageTooLarge
    case storageUnavailable
    case rollbackFailed
}

final class PinnedSlotImageStorage: @unchecked Sendable {
    private let rootDirectory: URL
    private let sourcePolicy: PinnedSlotImageSourcePolicy
    private let maxImageSizeInBytesProvider: () -> Int
    private let afterSourceValidation: () throws -> Void
    private let fileManager: FileManager

    init(
        rootDirectory: URL,
        sourcePolicy: PinnedSlotImageSourcePolicy,
        maxImageSizeInBytesProvider: @escaping () -> Int = { DefaultSettings.maxImageSizeInBytes },
        afterSourceValidation: @escaping () throws -> Void = {},
        fileManager: FileManager = .default
    ) {
        self.rootDirectory = rootDirectory
        self.sourcePolicy = sourcePolicy
        self.maxImageSizeInBytesProvider = maxImageSizeInBytesProvider
        self.afterSourceValidation = afterSourceValidation
        self.fileManager = fileManager
    }

    func prepareDirectories() throws {
        do {
            try validateRootBoundaryIfPresent()
            for directory in [rootDirectory, stagingDirectory, assetsDirectory, trashDirectory] {
                try fileManager.createDirectory(
                    at: directory,
                    withIntermediateDirectories: true,
                    attributes: [.posixPermissions: NSNumber(value: 0o700)]
                )
                try fileManager.setAttributes(
                    [.posixPermissions: NSNumber(value: 0o700)],
                    ofItemAtPath: directory.path
                )
            }
        } catch let error as PinnedSlotImageStorageError {
            throw error
        } catch {
            throw PinnedSlotImageStorageError.storageUnavailable
        }
    }

    func stageCopy(
        of source: StoredClipboardImage,
        sourceHistoryID: Int64?
    ) throws -> StagedPinnedSlotImage {
        let maximumSize = maxImageSizeInBytesProvider()
        guard isRegularFile(source.fileURL, within: sourcePolicy.historyImagesDirectory),
              isRegularFile(source.thumbnailURL, within: sourcePolicy.historyThumbnailsDirectory),
              source.fileSize >= 0,
              maximumSize >= 0,
              source.width > 0,
              source.height > 0 else {
            throw PinnedSlotImageStorageError.invalidSource
        }
        guard source.fileSize <= maximumSize else {
            throw PinnedSlotImageStorageError.imageTooLarge
        }

        let originalData: Data
        let thumbnailData: Data
        do {
            originalData = try Data(contentsOf: source.fileURL)
            thumbnailData = try Data(contentsOf: source.thumbnailURL)
        } catch {
            throw PinnedSlotImageStorageError.storageUnavailable
        }
        guard originalData.count == source.fileSize,
              NSImage(data: originalData) != nil,
              NSImage(data: thumbnailData) != nil else {
            throw PinnedSlotImageStorageError.invalidImage
        }

        try afterSourceValidation()
        try prepareDirectories()
        let identifier = UUID()
        let directory = stagingDirectory.appendingPathComponent(identifier.uuidString, isDirectory: true)
        let fileURL = directory.appendingPathComponent("original.\(source.format.rawValue)")
        let thumbnailURL = directory.appendingPathComponent("thumbnail.png")
        do {
            try fileManager.createDirectory(
                at: directory,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: NSNumber(value: 0o700)]
            )
            try fileManager.setAttributes(
                [.posixPermissions: NSNumber(value: 0o700)],
                ofItemAtPath: directory.path
            )
            try originalData.write(to: fileURL, options: [.atomic])
            try thumbnailData.write(to: thumbnailURL, options: [.atomic])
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
            throw PinnedSlotImageStorageError.storageUnavailable
        }
    }

    func promote(_ staged: StagedPinnedSlotImage) throws -> PinnedSlotImageSnapshot {
        let destination = assetsDirectory.appendingPathComponent(
            staged.identifier.uuidString,
            isDirectory: true
        )
        do {
            try prepareDirectories()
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
        } catch let error as PinnedSlotImageStorageError {
            try? removeManagedDirectory(staged.directoryURL, within: stagingDirectory)
            throw error
        } catch {
            try? removeManagedDirectory(staged.directoryURL, within: stagingDirectory)
            throw PinnedSlotImageStorageError.storageUnavailable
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
        try prepareDirectories()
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

    func storageUsage() throws -> PinnedSlotImageStorageUsage {
        guard fileManager.fileExists(atPath: assetsDirectory.path) else { return .zero }
        try validateConcreteManagedDirectory(assetsDirectory, directChildOf: rootDirectory)
        var originalBytes = 0
        var thumbnailBytes = 0
        for directory in try directChildDirectories(of: assetsDirectory) {
            let original = try regularFile(in: directory, prefix: "original.")
            let thumbnail = directory.appendingPathComponent("thumbnail.png", isDirectory: false)
            if let original {
                originalBytes += try fileSize(at: original)
            }
            if isRegularFile(thumbnail, within: directory) {
                thumbnailBytes += try fileSize(at: thumbnail)
            }
        }
        return PinnedSlotImageStorageUsage(
            originalBytes: originalBytes,
            thumbnailBytes: thumbnailBytes
        )
    }

    /// Removes only proven direct children of the three managed roots. Unknown
    /// ownership (including symbolic links) is preserved and reported.
    func deleteAllManagedFiles() throws {
        try validateRootBoundaryIfPresent()
        var firstError: (any Error)?
        for directory in [assetsDirectory, stagingDirectory, trashDirectory] {
            guard fileManager.fileExists(atPath: directory.path) else { continue }
            do {
                try validateConcreteManagedDirectory(directory, directChildOf: rootDirectory)
                let children = try fileManager.contentsOfDirectory(
                    at: directory,
                    includingPropertiesForKeys: [.isSymbolicLinkKey],
                    options: [.skipsHiddenFiles]
                )
                for child in children {
                    let isSymbolicLink = try child.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink
                    guard isSymbolicLink != true else {
                        firstError = firstError ?? PinnedSlotImageStorageError.invalidManagedPath
                        continue
                    }
                    do {
                        try fileManager.removeItem(at: child)
                    } catch {
                        firstError = firstError ?? error
                    }
                }
            } catch {
                firstError = firstError ?? error
            }
        }
        if let firstError { throw firstError }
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

    private func directChildDirectories(of root: URL) throws -> [URL] {
        try fileManager.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ).filter { url in
            guard let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]) else {
                return false
            }
            return values.isDirectory == true && values.isSymbolicLink != true
        }
    }

    private func regularFile(in directory: URL, prefix: String) throws -> URL? {
        try fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ).first { url in
            guard url.lastPathComponent.hasPrefix(prefix),
                  let values = try? url.resourceValues(
                    forKeys: [.isRegularFileKey, .isSymbolicLinkKey]
                  ) else {
                return false
            }
            return values.isRegularFile == true && values.isSymbolicLink != true
        }
    }

    private func fileSize(at url: URL) throws -> Int {
        let attributes = try fileManager.attributesOfItem(atPath: url.path)
        return (attributes[.size] as? NSNumber)?.intValue ?? 0
    }

    private func validateRootBoundaryIfPresent() throws {
        guard fileManager.fileExists(atPath: rootDirectory.path) else { return }
        guard let attributes = try? fileManager.attributesOfItem(atPath: rootDirectory.path),
              attributes[.type] as? FileAttributeType == .typeDirectory,
              (try? rootDirectory.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink)
                == false else {
            throw PinnedSlotImageStorageError.invalidManagedPath
        }
    }

    private func validateConcreteManagedDirectory(_ directory: URL, directChildOf parent: URL) throws {
        let standardizedDirectory = directory.standardizedFileURL
        let standardizedParent = parent.standardizedFileURL
        guard standardizedDirectory.deletingLastPathComponent() == standardizedParent,
              let attributes = try? fileManager.attributesOfItem(atPath: directory.path),
              attributes[.type] as? FileAttributeType == .typeDirectory,
              (try? directory.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink)
                == false,
              directory.resolvingSymlinksInPath().standardizedFileURL == standardizedDirectory else {
            throw PinnedSlotImageStorageError.invalidManagedPath
        }
    }
}

final class PinnedSlotImageAssignmentService: @unchecked Sendable {
    private static let mutationLock = NSRecursiveLock()
    private let repository: PinnedSlotRepository
    private let imageStorage: PinnedSlotImageStorage

    init(repository: PinnedSlotRepository, imageStorage: PinnedSlotImageStorage) {
        self.repository = repository
        self.imageStorage = imageStorage
    }

    func using(repository: PinnedSlotRepository) -> PinnedSlotImageAssignmentService {
        PinnedSlotImageAssignmentService(repository: repository, imageStorage: imageStorage)
    }

    @discardableResult
    func assignSnapshot(
        _ snapshot: PinnedSlotSnapshot,
        to number: PinnedSlotNumber,
        expecting expectedState: PinnedSlotExpectedState
    ) throws -> PinnedSlot {
        guard case .image = snapshot else {
            return try assignNonImageSnapshot(snapshot, to: number, expecting: expectedState)
        }
        throw PinnedSlotRepositoryError.invalidSnapshot
    }

    private func assignNonImageSnapshot(
        _ snapshot: PinnedSlotSnapshot,
        to number: PinnedSlotNumber,
        expecting expectedState: PinnedSlotExpectedState
    ) throws -> PinnedSlot {
        try Self.mutationLock.withLock {
            let previous = try repository.fetchSlot(number)
            try verify(expectedState, matches: previous, number: number)
            let quarantined: QuarantinedPinnedSlotImage?
            if case .image(let oldImage)? = previous?.snapshot {
                quarantined = try imageStorage.quarantine(oldImage)
            } else {
                quarantined = nil
            }
            do {
                let assigned = try repository.assign(snapshot, to: number, ifUnchangedFrom: previous)
                if let quarantined {
                    imageStorage.discard(quarantined)
                }
                return assigned
            } catch {
                if let quarantined {
                    do {
                        try resolveFailedDeletion(
                            quarantined,
                            original: previous,
                            number: number,
                            error: error
                        )
                    } catch {
                        throw PinnedSlotImageStorageError.rollbackFailed
                    }
                }
                throw error
            }
        }
    }

    @discardableResult
    func assignHistoryImage(
        _ source: StoredClipboardImage,
        sourceHistoryID: Int64?,
        to number: PinnedSlotNumber,
        expecting expectedState: PinnedSlotExpectedState
    ) throws -> PinnedSlot {
        try Self.mutationLock.withLock {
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
                assigned = try repository.assign(.image(promoted), to: number, ifUnchangedFrom: previous)
            } catch {
                try? imageStorage.delete(promoted)
                throw error
            }
            if case .image(let oldImage)? = previous?.snapshot {
                try? imageStorage.delete(oldImage)
            }
            return assigned
        }
    }

    func clear(_ number: PinnedSlotNumber) throws {
        try Self.mutationLock.withLock {
            let previous = try repository.fetchSlot(number)
            let quarantined: QuarantinedPinnedSlotImage?
            if case .image(let image)? = previous?.snapshot {
                quarantined = try imageStorage.quarantine(image)
            } else {
                quarantined = nil
            }
            do {
                try repository.clear(number, ifUnchangedFrom: previous)
            } catch {
                if let quarantined {
                    do {
                        try resolveFailedDeletion(
                            quarantined,
                            original: previous,
                            number: number,
                            error: error
                        )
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
    }

    func clearAll() throws {
        try Self.mutationLock.withLock {
            let expectedSlots = try repository.fetchSlots()
            let images = expectedSlots.compactMap { slot -> (PinnedSlot, PinnedSlotImageSnapshot)? in
                guard case .image(let image)? = slot.snapshot else { return nil }
                return (slot, image)
            }
            var quarantined: [(PinnedSlot, QuarantinedPinnedSlotImage)] = []
            do {
                for (slot, image) in images {
                    quarantined.append((slot, try imageStorage.quarantine(image)))
                }
                try repository.clearAll(ifUnchangedFrom: expectedSlots)
            } catch {
                var rollbackFailed = false
                for (slot, item) in quarantined.reversed() {
                    do {
                        try resolveFailedDeletion(
                            item,
                            original: slot,
                            number: slot.number,
                            error: error
                        )
                    } catch {
                        rollbackFailed = true
                    }
                }
                if rollbackFailed {
                    throw PinnedSlotImageStorageError.rollbackFailed
                }
                throw error
            }
            for (_, item) in quarantined {
                imageStorage.discard(item)
            }
        }
    }

    private func resolveFailedDeletion(
        _ quarantined: QuarantinedPinnedSlotImage,
        original: PinnedSlot?,
        number: PinnedSlotNumber,
        error: any Error
    ) throws {
        if case PinnedSlotRepositoryError.staleExpectedState = error {
            let current = try repository.fetchSlot(number)
            if current?.revision == original?.revision,
               current?.snapshot == original?.snapshot {
                try imageStorage.restore(quarantined)
            } else {
                imageStorage.discard(quarantined)
            }
        } else {
            try imageStorage.restore(quarantined)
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
