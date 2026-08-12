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
        let factory = PinnedSlotPasteRequestFactory(repository: repository)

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
private final class SlotPasteTarget: PasteTargetActivating {
    let didActivate: Bool

    init(didActivate: Bool) {
        self.didActivate = didActivate
    }

    func activateForPaste() -> Bool { didActivate }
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
}
