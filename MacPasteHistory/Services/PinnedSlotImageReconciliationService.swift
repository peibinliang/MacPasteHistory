import AppKit
import Foundation

enum PinnedSlotImageReconciliationIssueKind: Equatable {
    case uncertainOwnership
    case missingOriginal
    case missingThumbnail
    case corruptedOriginal
    case corruptedThumbnail
    case recoverableQuarantine
    case cleanupFailed
    case repositoryReadFailed
}

struct PinnedSlotImageReconciliationIssue: Equatable {
    let kind: PinnedSlotImageReconciliationIssueKind
    let slotNumber: PinnedSlotNumber?
    let safeDetails: String?
}

struct PinnedSlotImageReconciliationReport: Equatable {
    var deletedOrphanAssetDirectoryCount = 0
    var deletedStaleWorkDirectoryCount = 0
    var issues: [PinnedSlotImageReconciliationIssue] = []
}

final class PinnedSlotImageReconciliationService {
    private let repository: PinnedSlotRepository
    private let rootDirectory: URL
    private let minimumSafeAge: TimeInterval
    private let now: () -> Date
    private let fileManager: FileManager

    init(
        repository: PinnedSlotRepository,
        rootDirectory: URL,
        minimumSafeAge: TimeInterval,
        now: @escaping () -> Date = Date.init,
        fileManager: FileManager = .default
    ) {
        self.repository = repository
        self.rootDirectory = rootDirectory
        self.minimumSafeAge = max(0, minimumSafeAge)
        self.now = now
        self.fileManager = fileManager
    }

    func reconcile() -> PinnedSlotImageReconciliationReport {
        var report = PinnedSlotImageReconciliationReport()
        let slots: [PinnedSlot]
        do {
            slots = try repository.fetchSlots()
        } catch {
            report.issues.append(issue(.repositoryReadFailed))
            return report
        }

        let imageSlots = slots.compactMap { slot -> (PinnedSlot, PinnedSlotImageSnapshot)? in
            guard case .image(let image)? = slot.snapshot else { return nil }
            return (slot, image)
        }
        let referencedAssets = validateReferencedAssets(imageSlots, report: &report)
        let referencedDirectories = Set(referencedAssets.map(\.directoryPath))
        let referencedIdentifiers = Set(referencedAssets.map(\.identifier))
        cleanAssetOrphans(referencedDirectories: referencedDirectories, report: &report)
        cleanWorkDirectories(root: stagingDirectory, report: &report)
        cleanWorkDirectories(
            root: trashDirectory,
            protectedIdentifiers: referencedIdentifiers,
            report: &report
        )
        return report
    }

    private func validateReferencedAssets(
        _ imageSlots: [(PinnedSlot, PinnedSlotImageSnapshot)],
        report: inout PinnedSlotImageReconciliationReport
    ) -> [(identifier: String, directoryPath: String)] {
        var referencedAssets: [(identifier: String, directoryPath: String)] = []
        for (slot, image) in imageSlots {
            guard let identifier = managedAssetIdentifier(for: image) else {
                report.issues.append(issue(.uncertainOwnership, slotNumber: slot.number))
                continue
            }
            referencedAssets.append((identifier, image.fileURL.deletingLastPathComponent().path))
            let quarantined = trashDirectory.appendingPathComponent(identifier, isDirectory: true)
            if fileManager.fileExists(atPath: quarantined.path),
               isSafeOwnedDirectory(quarantined, expectedAssetLayout: true) {
                report.issues.append(issue(.recoverableQuarantine, slotNumber: slot.number))
                continue
            }
            validate(
                image.fileURL,
                slotNumber: slot.number,
                missing: .missingOriginal,
                corrupted: .corruptedOriginal,
                report: &report
            )
            validate(
                image.thumbnailURL,
                slotNumber: slot.number,
                missing: .missingThumbnail,
                corrupted: .corruptedThumbnail,
                report: &report
            )
        }
        return referencedAssets
    }

    private func validate(
        _ url: URL,
        slotNumber: PinnedSlotNumber,
        missing: PinnedSlotImageReconciliationIssueKind,
        corrupted: PinnedSlotImageReconciliationIssueKind,
        report: inout PinnedSlotImageReconciliationReport
    ) {
        guard isRegularFile(url) else {
            report.issues.append(issue(missing, slotNumber: slotNumber))
            return
        }
        guard let data = try? Data(contentsOf: url), NSImage(data: data) != nil else {
            report.issues.append(issue(corrupted, slotNumber: slotNumber))
            return
        }
    }

    private func cleanAssetOrphans(
        referencedDirectories: Set<String>,
        report: inout PinnedSlotImageReconciliationReport
    ) {
        for candidate in directChildren(of: assetsDirectory, report: &report) {
            guard isSafeOwnedDirectory(candidate, expectedAssetLayout: true) else {
                report.issues.append(issue(.uncertainOwnership))
                continue
            }
            if referencedDirectories.contains(candidate.standardizedFileURL.path) {
                continue
            }
            guard isOlderThanMinimumAge(candidate) else { continue }
            do {
                try fileManager.removeItem(at: candidate)
                report.deletedOrphanAssetDirectoryCount += 1
            } catch {
                report.issues.append(issue(.cleanupFailed))
            }
        }
    }

    private func cleanWorkDirectories(
        root: URL,
        protectedIdentifiers: Set<String> = [],
        report: inout PinnedSlotImageReconciliationReport
    ) {
        for candidate in directChildren(of: root, report: &report) {
            guard isSafeOwnedDirectory(candidate, expectedAssetLayout: false) else {
                report.issues.append(issue(.uncertainOwnership))
                continue
            }
            guard protectedIdentifiers.contains(candidate.lastPathComponent) == false else { continue }
            guard isOlderThanMinimumAge(candidate) else { continue }
            do {
                try fileManager.removeItem(at: candidate)
                report.deletedStaleWorkDirectoryCount += 1
            } catch {
                report.issues.append(issue(.cleanupFailed))
            }
        }
    }

    private func directChildren(
        of root: URL,
        report: inout PinnedSlotImageReconciliationReport
    ) -> [URL] {
        guard fileManager.fileExists(atPath: root.path) else { return [] }
        do {
            return try fileManager.contentsOfDirectory(
                at: root,
                includingPropertiesForKeys: [
                    .isDirectoryKey, .isSymbolicLinkKey, .contentModificationDateKey
                ],
                options: [.skipsHiddenFiles]
            )
        } catch {
            report.issues.append(issue(.cleanupFailed))
            return []
        }
    }

    private func isSafeOwnedDirectory(_ url: URL, expectedAssetLayout: Bool) -> Bool {
        guard UUID(uuidString: url.lastPathComponent) != nil,
              let attributes = try? fileManager.attributesOfItem(atPath: url.path),
              attributes[.type] as? FileAttributeType == .typeDirectory,
              let children = try? fileManager.contentsOfDirectory(
                at: url,
                includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
                options: [.skipsHiddenFiles]
              ) else {
            return false
        }
        guard children.allSatisfy({ child in
            guard let attributes = try? fileManager.attributesOfItem(atPath: child.path),
                  attributes[.type] as? FileAttributeType == .typeRegular,
                  let values = try? child.resourceValues(forKeys: [.isSymbolicLinkKey]) else {
                return false
            }
            return values.isSymbolicLink != true
        }) else {
            return false
        }
        if expectedAssetLayout {
            let names = Set(children.map(\.lastPathComponent))
            return names.contains("thumbnail.png")
                && names.contains(where: { $0.hasPrefix("original.") })
        }
        return true
    }

    private func isOlderThanMinimumAge(_ url: URL) -> Bool {
        guard let attributes = try? fileManager.attributesOfItem(atPath: url.path),
              let modificationDate = attributes[.modificationDate] as? Date else {
            return false
        }
        return now().timeIntervalSince(modificationDate) >= minimumSafeAge
    }

    private func isRegularFile(_ url: URL) -> Bool {
        guard let attributes = try? fileManager.attributesOfItem(atPath: url.path),
              attributes[.type] as? FileAttributeType == .typeRegular,
              let values = try? url.resourceValues(forKeys: [.isSymbolicLinkKey]) else {
            return false
        }
        return values.isSymbolicLink != true
    }

    private func managedAssetIdentifier(for image: PinnedSlotImageSnapshot) -> String? {
        let originalDirectory = image.fileURL.deletingLastPathComponent().standardizedFileURL
        let thumbnailDirectory = image.thumbnailURL.deletingLastPathComponent().standardizedFileURL
        let standardizedAssets = assetsDirectory.standardizedFileURL
        guard originalDirectory == thumbnailDirectory,
              originalDirectory.deletingLastPathComponent() == standardizedAssets,
              originalDirectory.resolvingSymlinksInPath().standardizedFileURL == originalDirectory,
              UUID(uuidString: originalDirectory.lastPathComponent) != nil,
              image.fileURL.lastPathComponent.hasPrefix("original."),
              image.thumbnailURL.lastPathComponent == "thumbnail.png" else {
            return nil
        }
        return originalDirectory.lastPathComponent
    }

    private func issue(
        _ kind: PinnedSlotImageReconciliationIssueKind,
        slotNumber: PinnedSlotNumber? = nil
    ) -> PinnedSlotImageReconciliationIssue {
        PinnedSlotImageReconciliationIssue(
            kind: kind,
            slotNumber: slotNumber,
            safeDetails: nil
        )
    }

    private var assetsDirectory: URL {
        rootDirectory.appendingPathComponent("assets", isDirectory: true)
    }

    private var stagingDirectory: URL {
        rootDirectory.appendingPathComponent("staging", isDirectory: true)
    }

    private var trashDirectory: URL {
        rootDirectory.appendingPathComponent("trash", isDirectory: true)
    }
}
