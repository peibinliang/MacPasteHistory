import AppKit
import Foundation

enum PinnedSlotPasteRequestFactoryError: Error, Equatable {
    case slotNotFound(PinnedSlotNumber)
    case invalidImage
}

struct PinnedSlotPasteRequestFactory: @unchecked Sendable {
    private let repository: PinnedSlotRepository
    private let managedAssetsDirectory: URL

    init(
        repository: PinnedSlotRepository,
        managedAssetsDirectory: URL
    ) {
        self.repository = repository
        self.managedAssetsDirectory = managedAssetsDirectory.standardizedFileURL
    }

    func using(repository: PinnedSlotRepository) -> PinnedSlotPasteRequestFactory {
        PinnedSlotPasteRequestFactory(
            repository: repository,
            managedAssetsDirectory: managedAssetsDirectory
        )
    }

    func request(for number: PinnedSlotNumber) throws -> PasteRequest {
        guard let slot = try repository.fetchSlot(number), let snapshot = slot.snapshot else {
            throw PinnedSlotPasteRequestFactoryError.slotNotFound(number)
        }
        let payload: PastePayload
        switch snapshot {
        case .text(let text, _), .customText(let text):
            payload = .text(text)
        case .image(let image):
            guard isValidManagedImageLayout(image),
                  let data = try? Data(contentsOf: image.fileURL),
                  data.count == image.fileSize,
                  NSImage(data: data) != nil,
                  let thumbnailData = try? Data(contentsOf: image.thumbnailURL),
                  NSImage(data: thumbnailData) != nil else {
                throw PinnedSlotPasteRequestFactoryError.invalidImage
            }
            payload = .image(data)
        }
        return PasteRequest(payload: payload, source: .pinnedSlot(number))
    }

    private func isValidManagedImageLayout(_ image: PinnedSlotImageSnapshot) -> Bool {
        let original = image.fileURL.standardizedFileURL
        let thumbnail = image.thumbnailURL.standardizedFileURL
        let directory = original.deletingLastPathComponent()
        guard thumbnail.deletingLastPathComponent() == directory,
              directory.deletingLastPathComponent() == managedAssetsDirectory,
              UUID(uuidString: directory.lastPathComponent) != nil,
              original.lastPathComponent == "original.\(image.format.rawValue)",
              thumbnail.lastPathComponent == "thumbnail.png",
              isConcreteDirectory(managedAssetsDirectory),
              isConcreteDirectory(directory),
              isRegularNonSymbolicFile(original),
              isRegularNonSymbolicFile(thumbnail),
              original.resolvingSymlinksInPath().standardizedFileURL == original,
              thumbnail.resolvingSymlinksInPath().standardizedFileURL == thumbnail else {
            return false
        }
        return true
    }

    private func isConcreteDirectory(_ url: URL) -> Bool {
        guard let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]) else {
            return false
        }
        return values.isDirectory == true
            && values.isSymbolicLink != true
            && url.resolvingSymlinksInPath().standardizedFileURL == url.standardizedFileURL
    }

    private func isRegularNonSymbolicFile(_ url: URL) -> Bool {
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]) else {
            return false
        }
        return values.isRegularFile == true && values.isSymbolicLink != true
    }
}
