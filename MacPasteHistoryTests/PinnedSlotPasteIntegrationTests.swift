import AppKit
import Foundation
import XCTest

@testable import MacPasteHistory

@MainActor
final class PinnedSlotPasteIntegrationTests: XCTestCase {
    func testSlotText_whenAutomaticPasteDisabled_shouldWriteClipboardAndRecordReuseOnce() async throws {
        let number = try PinnedSlotNumber(validating: 1)
        let fixture = makeFixture(readiness: .clipboardOnly)

        let outcome = await fixture.coordinator.paste(PasteRequest(
            payload: .text("slot text"),
            source: .pinnedSlot(number)
        ))

        XCTAssertEqual(outcome, .clipboardOnly(.automaticPasteDisabled))
        XCTAssertEqual(fixture.writer.textWrites, ["slot text"])
        XCTAssertEqual(fixture.usage.reuseSources, [.pinnedSlot(number)])
        XCTAssertTrue(fixture.usage.pasteSources.isEmpty)
    }

    func testSlotImage_whenPermissionMissing_shouldWriteClipboardAndRecordReuseOnce() async throws {
        let number = try PinnedSlotNumber(validating: 2)
        let fixture = makeFixture(readiness: .permissionRequired)
        let data = Data([1, 2, 3, 4])

        let outcome = await fixture.coordinator.paste(PasteRequest(
            payload: .image(data),
            source: .pinnedSlot(number)
        ))

        XCTAssertEqual(outcome, .permissionRequired)
        XCTAssertEqual(fixture.writer.imageWrites, [data])
        XCTAssertEqual(fixture.usage.reuseSources, [.pinnedSlot(number)])
        XCTAssertTrue(fixture.usage.pasteSources.isEmpty)
    }

    func testSlotPaste_whenTargetMissing_shouldRecordReuseOnceWithoutDispatch() async throws {
        let number = try PinnedSlotNumber(validating: 3)
        let fixture = makeFixture(readiness: .ready, target: nil)

        let outcome = await fixture.coordinator.paste(PasteRequest(
            payload: .text("target missing"),
            source: .pinnedSlot(number)
        ))

        XCTAssertEqual(outcome, .clipboardOnly(.targetUnavailable))
        XCTAssertEqual(fixture.usage.reuseSources, [.pinnedSlot(number)])
        XCTAssertTrue(fixture.usage.pasteSources.isEmpty)
        XCTAssertEqual(fixture.dispatcher.callCount, 0)
    }

    func testSlotPaste_whenCommandFails_shouldRecordReuseOnceWithoutPaste() async throws {
        let number = try PinnedSlotNumber(validating: 4)
        let fixture = makeFixture(readiness: .ready, didDispatch: false)

        let outcome = await fixture.coordinator.paste(PasteRequest(
            payload: .text("dispatch failure"),
            source: .pinnedSlot(number)
        ))

        XCTAssertEqual(outcome, .clipboardOnly(.commandFailed))
        XCTAssertEqual(fixture.usage.reuseSources, [.pinnedSlot(number)])
        XCTAssertTrue(fixture.usage.pasteSources.isEmpty)
    }

    func testSlotPaste_whenDispatchPreparationFails_shouldRecordReuseOnce() async throws {
        let number = try PinnedSlotNumber(validating: 5)
        let fixture = makeFixture(readiness: .ready, delay: FailingSlotPasteDelay())

        let outcome = await fixture.coordinator.paste(PasteRequest(
            payload: .text("preparation failure"),
            source: .pinnedSlot(number)
        ))

        XCTAssertEqual(outcome, .failed(.dispatchPreparation))
        XCTAssertEqual(fixture.usage.reuseSources, [.pinnedSlot(number)])
        XCTAssertTrue(fixture.usage.pasteSources.isEmpty)
    }

    func testSlotPaste_whenCancelledAfterClipboardWrite_shouldRecordReuseOnce() async throws {
        let number = try PinnedSlotNumber(validating: 6)
        let delay = ControlledSlotPasteDelay()
        let fixture = makeFixture(readiness: .ready, delay: delay)
        let task = Task {
            await fixture.coordinator.paste(PasteRequest(
                payload: .text("cancelled"),
                source: .pinnedSlot(number)
            ))
        }
        await delay.waitUntilStarted()

        task.cancel()
        let outcome = await task.value

        XCTAssertEqual(outcome, .cancelled(clipboardAvailable: true))
        XCTAssertEqual(fixture.usage.reuseSources, [.pinnedSlot(number)])
        XCTAssertTrue(fixture.usage.pasteSources.isEmpty)
    }

    func testSlotPaste_whenSuccessful_shouldRecordPasteOnceWithoutReuse() async throws {
        let number = try PinnedSlotNumber(validating: 7)
        let fixture = makeFixture(readiness: .ready)

        let outcome = await fixture.coordinator.paste(PasteRequest(
            payload: .text("successful"),
            source: .pinnedSlot(number)
        ))

        XCTAssertEqual(outcome, .pasted)
        XCTAssertEqual(fixture.usage.pasteSources, [.pinnedSlot(number)])
        XCTAssertTrue(fixture.usage.reuseSources.isEmpty)
        XCTAssertEqual(fixture.dispatcher.callCount, 1)
    }

    func testSlotPaste_whenClipboardWriteFails_shouldNotRecordOrDispatch() async throws {
        let number = try PinnedSlotNumber(validating: 8)
        let fixture = makeFixture(readiness: .ready, shouldWrite: false)

        let outcome = await fixture.coordinator.paste(PasteRequest(
            payload: .text("write failure"),
            source: .pinnedSlot(number)
        ))

        XCTAssertEqual(outcome, .failed(.clipboardWrite))
        XCTAssertTrue(fixture.usage.reuseSources.isEmpty)
        XCTAssertTrue(fixture.usage.pasteSources.isEmpty)
        XCTAssertEqual(fixture.dispatcher.callCount, 0)
    }

    func testSlotCopyTextAndImage_shouldRecordExactlyOneReuseEachWithoutPasteUsage() throws {
        let temporary = try TemporaryDatabase()
        defer { temporary.remove() }
        try MigrationManager(database: temporary.connection).migrate()
        let historyRepository = ClipboardHistoryRepository(database: temporary.connection)
        let repository = PinnedSlotRepository(database: temporary.connection)
        let textNumber = try PinnedSlotNumber(validating: 1)
        let imageNumber = try PinnedSlotNumber(validating: 2)
        _ = try repository.assign(.customText("copy text"), to: textNumber, expecting: .empty)
        _ = try repository.assign(.customText("image request owner"), to: imageNumber, expecting: .empty)
        let writer = SlotClipboardWriter(shouldWrite: true)
        let coordinator = makeCopyCoordinator(
            writer: writer,
            usageRecorder: PasteUsageRouter(
                historyRepository: historyRepository,
                pinnedSlotRepository: repository
            )
        )
        let imageData = Data([9, 8, 7, 6])

        let textOutcome = coordinator.copy(PasteRequest(
            payload: .text("copy text"),
            source: .pinnedSlot(textNumber)
        ))
        let imageOutcome = coordinator.copy(PasteRequest(
            payload: .image(imageData),
            source: .pinnedSlot(imageNumber)
        ))

        XCTAssertEqual(textOutcome, .clipboardOnly(.automaticPasteDisabled))
        XCTAssertEqual(imageOutcome, .clipboardOnly(.automaticPasteDisabled))
        XCTAssertEqual(writer.textWrites, ["copy text"])
        XCTAssertEqual(writer.imageWrites, [imageData])
        XCTAssertEqual(try repository.fetchSlot(textNumber)?.usage.reuseCopyCount, 1)
        XCTAssertEqual(try repository.fetchSlot(textNumber)?.usage.pasteCount, 0)
        XCTAssertEqual(try repository.fetchSlot(imageNumber)?.usage.reuseCopyCount, 1)
        XCTAssertEqual(try repository.fetchSlot(imageNumber)?.usage.pasteCount, 0)
    }

    func testSlotCopy_whenWriterFails_shouldLeaveBothUsageCountersAtZero() throws {
        let temporary = try TemporaryDatabase()
        defer { temporary.remove() }
        try MigrationManager(database: temporary.connection).migrate()
        let historyRepository = ClipboardHistoryRepository(database: temporary.connection)
        let repository = PinnedSlotRepository(database: temporary.connection)
        let number = try PinnedSlotNumber(validating: 3)
        _ = try repository.assign(.customText("failed copy"), to: number, expecting: .empty)
        let coordinator = makeCopyCoordinator(
            writer: SlotClipboardWriter(shouldWrite: false),
            usageRecorder: PasteUsageRouter(
                historyRepository: historyRepository,
                pinnedSlotRepository: repository
            )
        )

        let outcome = coordinator.copy(PasteRequest(
            payload: .text("failed copy"),
            source: .pinnedSlot(number)
        ))

        XCTAssertEqual(outcome, .failed(.clipboardWrite))
        XCTAssertEqual(try repository.fetchSlot(number)?.usage, .zero)
    }

    func testRequestFactory_whenPinnedImageIsMissingOrInvalid_shouldFailBeforeUsageAccounting() throws {
        let temporary = try TemporaryDatabase()
        defer { temporary.remove() }
        try MigrationManager(database: temporary.connection).migrate()
        let repository = PinnedSlotRepository(database: temporary.connection)
        let number = try PinnedSlotNumber(validating: 9)
        let missingFile = temporary.url.deletingLastPathComponent()
            .appendingPathComponent(UUID().uuidString)
        let missingSlot = try repository.assign(.image(PinnedSlotImageSnapshot(
            fileURL: missingFile,
            thumbnailURL: missingFile.appendingPathExtension("thumb"),
            fileSize: 100,
            width: 10,
            height: 10,
            format: .png,
            sourceHistoryID: nil
        )), to: number, expecting: .empty)
        let usage = TypedSlotPasteUsageRecorder()
        let managedAssetsDirectory = temporary.url.deletingLastPathComponent()
            .appendingPathComponent("assets", isDirectory: true)
        try FileManager.default.createDirectory(at: managedAssetsDirectory, withIntermediateDirectories: true)
        let factory = PinnedSlotPasteRequestFactory(
            repository: repository,
            managedAssetsDirectory: managedAssetsDirectory
        )

        XCTAssertThrowsError(try factory.request(for: number))
        let invalidFile = temporary.url.deletingLastPathComponent()
            .appendingPathComponent(UUID().uuidString)
        let invalidThumbnail = invalidFile.appendingPathExtension("thumb")
        defer {
            try? FileManager.default.removeItem(at: invalidFile)
            try? FileManager.default.removeItem(at: invalidThumbnail)
        }
        try Data("invalid image".utf8).write(to: invalidFile)
        try Data("invalid thumbnail".utf8).write(to: invalidThumbnail)
        _ = try repository.assign(.image(PinnedSlotImageSnapshot(
            fileURL: invalidFile,
            thumbnailURL: invalidThumbnail,
            fileSize: try Data(contentsOf: invalidFile).count,
            width: 10,
            height: 10,
            format: .png,
            sourceHistoryID: nil
        )), to: number, expecting: .occupied(revision: missingSlot.revision))
        XCTAssertThrowsError(try factory.request(for: number))
        XCTAssertTrue(usage.reuseSources.isEmpty)
        XCTAssertTrue(usage.pasteSources.isEmpty)
        XCTAssertEqual(try repository.fetchSlot(number)?.usage, .zero)
    }

    func testRequestFactory_shouldRejectImagesOutsideManagedDirectChildOwnership() throws {
        let temporary = try TemporaryDatabase()
        defer { temporary.remove() }
        try MigrationManager(database: temporary.connection).migrate()
        let repository = PinnedSlotRepository(database: temporary.connection)
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let assets = root.appendingPathComponent("assets", isDirectory: true)
        try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
        let factory = PinnedSlotPasteRequestFactory(
            repository: repository,
            managedAssetsDirectory: assets
        )
        let data = try makeValidPNGData()

        let outsideDirectory = root.appendingPathComponent("outside", isDirectory: true)
        let outside = try makeImageFiles(in: outsideDirectory, data: data)
        try assertFactoryRejects(
            factory,
            repository: repository,
            number: 1,
            original: outside.original,
            thumbnail: outside.thumbnail,
            declaredSize: data.count
        )

        let nestedDirectory = assets
            .appendingPathComponent("nested", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let nested = try makeImageFiles(in: nestedDirectory, data: data)
        try assertFactoryRejects(
            factory,
            repository: repository,
            number: 2,
            original: nested.original,
            thumbnail: nested.thumbnail,
            declaredSize: data.count
        )
    }

    func testRequestFactory_shouldRejectFileAndDirectorySymlinksWithoutReadingExternalData() throws {
        let temporary = try TemporaryDatabase()
        defer { temporary.remove() }
        try MigrationManager(database: temporary.connection).migrate()
        let repository = PinnedSlotRepository(database: temporary.connection)
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let assets = root.appendingPathComponent("assets", isDirectory: true)
        try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
        let factory = PinnedSlotPasteRequestFactory(
            repository: repository,
            managedAssetsDirectory: assets
        )
        let data = try makeValidPNGData()
        let outside = try makeImageFiles(
            in: root.appendingPathComponent("external", isDirectory: true),
            data: data
        )

        let fileLinkDirectory = assets.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: fileLinkDirectory, withIntermediateDirectories: true)
        let linkedOriginal = fileLinkDirectory.appendingPathComponent("original.png")
        try FileManager.default.createSymbolicLink(at: linkedOriginal, withDestinationURL: outside.original)
        let localThumbnail = fileLinkDirectory.appendingPathComponent("thumbnail.png")
        try data.write(to: localThumbnail)
        try assertFactoryRejects(
            factory,
            repository: repository,
            number: 3,
            original: linkedOriginal,
            thumbnail: localThumbnail,
            declaredSize: data.count
        )

        let directoryLink = assets.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createSymbolicLink(
            at: directoryLink,
            withDestinationURL: outside.original.deletingLastPathComponent()
        )
        try assertFactoryRejects(
            factory,
            repository: repository,
            number: 4,
            original: directoryLink.appendingPathComponent("original.png"),
            thumbnail: directoryLink.appendingPathComponent("thumbnail.png"),
            declaredSize: data.count
        )
        XCTAssertEqual(try Data(contentsOf: outside.original), data)
    }

    func testRequestFactory_shouldRejectNonRegularFileAndDeclaredSizeMismatchBeforeUsage() throws {
        let temporary = try TemporaryDatabase()
        defer { temporary.remove() }
        try MigrationManager(database: temporary.connection).migrate()
        let repository = PinnedSlotRepository(database: temporary.connection)
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let assets = root.appendingPathComponent("assets", isDirectory: true)
        try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
        let factory = PinnedSlotPasteRequestFactory(
            repository: repository,
            managedAssetsDirectory: assets
        )
        let data = try makeValidPNGData()

        let nonRegularDirectory = assets.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: nonRegularDirectory, withIntermediateDirectories: true)
        let originalDirectory = nonRegularDirectory.appendingPathComponent("original.png", isDirectory: true)
        try FileManager.default.createDirectory(at: originalDirectory, withIntermediateDirectories: true)
        let thumbnail = nonRegularDirectory.appendingPathComponent("thumbnail.png")
        try data.write(to: thumbnail)
        try assertFactoryRejects(
            factory,
            repository: repository,
            number: 5,
            original: originalDirectory,
            thumbnail: thumbnail,
            declaredSize: data.count
        )

        let mismatched = try makeImageFiles(
            in: assets.appendingPathComponent(UUID().uuidString, isDirectory: true),
            data: data
        )
        try assertFactoryRejects(
            factory,
            repository: repository,
            number: 6,
            original: mismatched.original,
            thumbnail: mismatched.thumbnail,
            declaredSize: data.count + 1
        )
    }

    private func makeFixture(
        readiness: AutomaticPasteReadiness,
        target: SlotPasteTarget? = SlotPasteTarget(didActivate: true),
        didDispatch: Bool = true,
        shouldWrite: Bool = true,
        delay: any PasteDispatchDelaying = ImmediateSlotPasteDelay()
    ) -> SlotPasteFixture {
        let writer = SlotClipboardWriter(shouldWrite: shouldWrite)
        let usage = TypedSlotPasteUsageRecorder()
        let dispatcher = SlotPasteDispatcher(didDispatch: didDispatch)
        let coordinator = PasteCoordinator(
            writer: writer,
            readinessProvider: SlotReadinessProvider(readiness: readiness),
            target: target,
            commandDispatcher: dispatcher,
            usageRecorder: usage,
            dispatchDelay: delay
        )
        return SlotPasteFixture(
            coordinator: coordinator,
            writer: writer,
            usage: usage,
            dispatcher: dispatcher
        )
    }

    private func makeCopyCoordinator(
        writer: SlotClipboardWriter,
        usageRecorder: any PasteUsageRecording
    ) -> PasteCoordinator {
        PasteCoordinator(
            writer: writer,
            readinessProvider: ExplodingSlotCopyReadinessProvider(),
            target: ExplodingSlotCopyTarget(),
            commandDispatcher: ExplodingSlotCopyDispatcher(),
            usageRecorder: usageRecorder
        )
    }

    private func assertFactoryRejects(
        _ factory: PinnedSlotPasteRequestFactory,
        repository: PinnedSlotRepository,
        number rawNumber: Int,
        original: URL,
        thumbnail: URL,
        declaredSize: Int
    ) throws {
        let number = try PinnedSlotNumber(validating: rawNumber)
        _ = try repository.assign(.image(PinnedSlotImageSnapshot(
            fileURL: original,
            thumbnailURL: thumbnail,
            fileSize: declaredSize,
            width: 16,
            height: 10,
            format: .png,
            sourceHistoryID: nil
        )), to: number, expecting: .empty)

        XCTAssertThrowsError(try factory.request(for: number))
        XCTAssertEqual(try repository.fetchSlot(number)?.usage, .zero)
    }

    private func makeImageFiles(in directory: URL, data: Data) throws -> (original: URL, thumbnail: URL) {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let original = directory.appendingPathComponent("original.png")
        let thumbnail = directory.appendingPathComponent("thumbnail.png")
        try data.write(to: original)
        try data.write(to: thumbnail)
        return (original, thumbnail)
    }

    private func makeValidPNGData() throws -> Data {
        let image = NSImage(size: NSSize(width: 16, height: 10))
        image.lockFocus()
        NSColor.systemPurple.setFill()
        NSRect(x: 0, y: 0, width: 16, height: 10).fill()
        image.unlockFocus()
        guard let tiffData = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiffData),
              let pngData = bitmap.representation(using: .png, properties: [:]) else {
            throw SlotPasteTestError.imageEncodingFailed
        }
        return pngData
    }
}

@MainActor
private struct SlotPasteFixture {
    let coordinator: PasteCoordinator
    let writer: SlotClipboardWriter
    let usage: TypedSlotPasteUsageRecorder
    let dispatcher: SlotPasteDispatcher
}

@MainActor
private final class SlotClipboardWriter: ClipboardContentWriting {
    let shouldWrite: Bool
    private(set) var textWrites: [String] = []
    private(set) var imageWrites: [Data] = []

    init(shouldWrite: Bool) {
        self.shouldWrite = shouldWrite
    }

    func writeText(_ text: String) -> Bool {
        textWrites.append(text)
        return shouldWrite
    }

    func writeImage(_ data: Data) -> Bool {
        imageWrites.append(data)
        return shouldWrite
    }
}

@MainActor
private struct SlotReadinessProvider: AutomaticPasteReadinessProviding {
    let readiness: AutomaticPasteReadiness
}

@MainActor
private struct ExplodingSlotCopyReadinessProvider: AutomaticPasteReadinessProviding {
    var readiness: AutomaticPasteReadiness {
        XCTFail("Slot copy must not consult Automatic Paste readiness")
        return .ready
    }
}

@MainActor
private final class SlotPasteTarget: PasteTargetActivating {
    let didActivate: Bool

    init(didActivate: Bool) {
        self.didActivate = didActivate
    }

    func activateForPaste() -> Bool { didActivate }
}

@MainActor
private final class ExplodingSlotCopyTarget: PasteTargetActivating {
    func activateForPaste() -> Bool {
        XCTFail("Slot copy must not activate a paste target")
        return false
    }
}

@MainActor
private final class SlotPasteDispatcher: PasteCommandDispatching {
    let didDispatch: Bool
    private(set) var callCount = 0

    init(didDispatch: Bool) {
        self.didDispatch = didDispatch
    }

    func sendPasteCommand() -> Bool {
        callCount += 1
        return didDispatch
    }
}

@MainActor
private final class ExplodingSlotCopyDispatcher: PasteCommandDispatching {
    func sendPasteCommand() -> Bool {
        XCTFail("Slot copy must not dispatch a paste command")
        return false
    }
}

@MainActor
private final class TypedSlotPasteUsageRecorder: PasteUsageRecording {
    private(set) var reuseSources: [PasteUsageSource] = []
    private(set) var pasteSources: [PasteUsageSource] = []

    func recordReuseCopy(source: PasteUsageSource, at date: Date) throws {
        reuseSources.append(source)
    }

    func recordPaste(source: PasteUsageSource, at date: Date) throws {
        pasteSources.append(source)
    }
}

private struct ImmediateSlotPasteDelay: PasteDispatchDelaying {
    func wait() async throws {}
}

private struct FailingSlotPasteDelay: PasteDispatchDelaying {
    func wait() async throws {
        throw SlotPasteTestError.preparationFailed
    }
}

private actor ControlledSlotPasteDelay: PasteDispatchDelaying {
    private var started = false

    func wait() async throws {
        started = true
        while true {
            try Task.checkCancellation()
            await Task.yield()
        }
    }

    func waitUntilStarted() async {
        while started == false {
            await Task.yield()
        }
    }
}

private enum SlotPasteTestError: Error {
    case preparationFailed
    case imageEncodingFailed
}
