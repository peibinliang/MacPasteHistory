import AppKit
import SwiftUI
import XCTest

@testable import MacPasteHistory

@MainActor
final class HistoryTagAccessibilityAcceptanceTests: XCTestCase {
    func testTagSheet_shouldDeclareKeyboardFocusTargetsAndRestoreFocusAfterModalActions() throws {
        let source = try tagManagementSource()

        assertContainsAll(
            source,
            [
                "@FocusState",
                ".focused(",
                ".onSubmit",
                "focusedControl ="
            ],
            requirement: "Tag create, rename, delete-confirmation, and cancellation flows need an explicit keyboard focus/restoration policy."
        )
    }

    func testReusableTagRows_shouldExposeTagIdentityAndAttachmentStateToVoiceOver() throws {
        let source = try tagManagementSource()
        let rowSource = try XCTUnwrap(
            source.range(of: "private func reusableTagRow").map { range in
                String(source[range.lowerBound...])
            }
        )

        assertContainsAll(
            rowSource,
            [
                ".accessibilityElement(children: .contain)",
                ".accessibilityLabel(tag.name)",
                ".accessibilityValue("
            ],
            requirement: "Every reusable Tag row must announce which Tag it controls and whether that Tag is attached."
        )
    }

    func testTagSheet_shouldUseAdaptiveSizingInsteadOfAWidthThatOverflowsCompactPanels() throws {
        let source = try tagManagementSource()

        XCTAssertFalse(
            source.contains(".frame(minWidth: 440"),
            "The Tag sheet must not force a 440-point minimum width when hosted in a compact panel."
        )
    }

    func testTagSheet_shouldRenderWithinCompactWidthInLightAndDarkAppearances() throws {
        let temporary = try TemporaryDatabase()
        defer { temporary.remove() }
        _ = try MigrationManager(database: temporary.connection).migrate()
        let historyRepository = ClipboardHistoryRepository(database: temporary.connection)
        let tagRepository = HistoryTagRepository(database: temporary.connection)

        for colorScheme in [ColorScheme.light, .dark] {
            let history = try historyRepository.saveText(
                "compact Tag layout fixture",
                sourceApp: nil,
                sourceBundleID: nil
            )
            let viewModel = HistoryTagManagementViewModel(
                tagRepository: tagRepository,
                historyRepository: historyRepository,
                historyItem: history,
                didMutate: { _, _ in }
            )
            let content = HistoryTagManagementView(viewModel: viewModel)
                .environment(\.colorScheme, colorScheme)
            let hostingView = NSHostingView(rootView: content)
            hostingView.frame = NSRect(x: 0, y: 0, width: 360, height: 420)
            hostingView.layoutSubtreeIfNeeded()

            XCTAssertLessThanOrEqual(
                hostingView.fittingSize.width,
                360,
                "The Tag sheet overflowed a 360-point compact host in \(colorScheme) appearance."
            )
            XCTAssertLessThanOrEqual(
                hostingView.fittingSize.height,
                420,
                "The Tag sheet must keep all controls reachable within its compact scrollable layout in \(colorScheme) appearance."
            )
        }
    }

    func testTagSheet_shouldRenderLoadedAttachedAndReusableTagStatesInCompactWidth() async throws {
        let temporary = try TemporaryDatabase()
        defer { temporary.remove() }
        _ = try MigrationManager(database: temporary.connection).migrate()
        let historyRepository = ClipboardHistoryRepository(database: temporary.connection)
        let tagRepository = HistoryTagRepository(database: temporary.connection)
        let history = try historyRepository.saveText(
            "stateful Tag layout fixture",
            sourceApp: nil,
            sourceBundleID: nil
        )
        let attachedTags = try ["One", "Two", "Three", "Four", "Five", "Six"].map {
            try tagRepository.createOrReuseTag(named: $0)
        }
        let reusableTag = try tagRepository.createOrReuseTag(named: "Free")
        for tag in attachedTags {
            _ = try tagRepository.attachTag(id: tag.id, toHistoryID: history.id)
        }
        let viewModel = makeViewModel(
            tagRepository: tagRepository,
            historyRepository: historyRepository,
            historyItem: history
        )

        await viewModel.load()

        XCTAssertEqual(viewModel.historyItem.tags, attachedTags)
        XCTAssertEqual(viewModel.availableTags, attachedTags + [reusableTag])
        let rendered = render(
            HistoryTagManagementView(viewModel: viewModel)
                .frame(width: 360),
            size: NSSize(width: 360, height: 420)
        )
        XCTAssertLessThanOrEqual(rendered.fittingSize.width, 360)
        XCTAssertLessThanOrEqual(rendered.fittingSize.height, 420)
    }

    func testTagSheet_shouldRenderFailureFeedbackAndEmptyReusableStateWhenLoadFails() async throws {
        let temporary = try TemporaryDatabase()
        defer { temporary.remove() }
        _ = try MigrationManager(database: temporary.connection).migrate()
        let historyRepository = ClipboardHistoryRepository(database: temporary.connection)
        let tagRepository = HistoryTagRepository(database: temporary.connection)
        let history = try historyRepository.saveText(
            "missing history layout fixture",
            sourceApp: nil,
            sourceBundleID: nil
        )
        let viewModel = makeViewModel(
            tagRepository: tagRepository,
            historyRepository: historyRepository,
            historyItem: history
        )
        try historyRepository.deleteItem(id: history.id)

        await viewModel.load()

        XCTAssertEqual(viewModel.feedback, .failed(.historyNotFound))
        XCTAssertEqual(
            viewModel.feedback?.localizationKey,
            "This history item no longer exists."
        )
        XCTAssertTrue(viewModel.availableTags.isEmpty)
        let rendered = render(
            HistoryTagManagementView(viewModel: viewModel),
            size: NSSize(width: 360, height: 420)
        )
        XCTAssertLessThanOrEqual(rendered.fittingSize.width, 360)
        XCTAssertLessThanOrEqual(rendered.fittingSize.height, 420)
    }

    private func tagManagementSource() throws -> String {
        let repositoryURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        return try String(
            contentsOf: repositoryURL.appendingPathComponent(
                "MacPasteHistory/Views/Tags/HistoryTagManagementView.swift"
            ),
            encoding: .utf8
        )
    }

    private func makeViewModel(
        tagRepository: HistoryTagRepository,
        historyRepository: ClipboardHistoryRepository,
        historyItem: ClipboardHistoryItem
    ) -> HistoryTagManagementViewModel {
        HistoryTagManagementViewModel(
            tagRepository: tagRepository,
            historyRepository: historyRepository,
            historyItem: historyItem,
            didMutate: { _, _ in }
        )
    }

    private func render<Content: View>(_ content: Content, size: NSSize) -> NSHostingView<Content> {
        let hostingView = NSHostingView(rootView: content)
        hostingView.frame = NSRect(origin: .zero, size: size)
        hostingView.layoutSubtreeIfNeeded()
        hostingView.displayIfNeeded()
        return hostingView
    }

    private func assertContainsAll(
        _ source: String,
        _ fragments: [String],
        requirement: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        for fragment in fragments {
            XCTAssertTrue(
                source.contains(fragment),
                "Missing acceptance marker `\(fragment)`. \(requirement)",
                file: file,
                line: line
            )
        }
    }
}
