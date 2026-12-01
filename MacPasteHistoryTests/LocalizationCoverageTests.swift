import XCTest
@testable import MacPasteHistory

final class LocalizationCoverageTests: XCTestCase {
    private let pinnedSlotKeys = [
        "Pinned", "Press 1–9 to reuse", "Pin to Slot", "Slot %lld", "Empty", "Image",
        "Copy or Paste", "Edit Custom Text", "Clear Slot", "Edit Slot %lld",
        "Replace Pinned Slot?", "Replace", "The existing slot content will be replaced.",
        "Pinned slot is unavailable.", "Copy Slot", "Paste Slot", "Pinned slot saved.",
        "Pinned slot cleared.", "Enter non-empty text within the allowed limit.",
        "The pinned slot changed. Try again.", "Pinned slot operation failed.",
        "pinned.accessibility.empty", "pinned.accessibility.text", "pinned.accessibility.image",
        "pinned.error.image-too-large", "pinned.error.invalid-image", "pinned.error.storage-unavailable",
        "pinned.shortcut.conflict", "pinned.shortcut.invalid", "pinned.shortcut.unregistered",
        "Pinned Slot Shortcuts"
    ]

    func testEnhancedFeatureKeys_existInEverySupportedLocalization() throws {
        let requiredKeys = [
            "Automatic", "Recommended Actions", "All Actions", "Search actions", "Copy Result", "Paste Result", "Save as New Record", "Restore Result",
            "Actions", "All Actions…", "Back", "Origin", "Original", "Result", "Save", "Steps", "Recognize Text", "Remove search token",
            "Existing clipboard record was reused.", "Failed to record clipboard usage.", "Failed to save derived clipboard content.",
            "Failed to update clipboard content type.", "Paste was not sent. Press Command-V to paste manually.",
            "Source record deleted", "Derived content", "Recognizing text", "Retry", "content-action.jwt.signature-not-verified",
            "content-action.jwt.expired", "content-action.jwt.not-expired", "content-action.jwt.no-expiration",
            "content-action.timestamp.invalid", "content-action.base64.invalid", "jwt.inspect", "timestamp.convert", "imageMissing", "visionFailed", "Execute selected content action", "Edited result", "Recognized text", "Text recognition failed",
            "url.encode-query-value", "url.decode", "url.extract-host", "url.parse-query", "sql.single-line", "shell.quote-argument",
            "header", "payload", "summary", "local", "utc", "iso8601", "seconds", "milliseconds", "Unsupported for this content",
            "content-type.plain-text", "content-type.image", "content-type.json", "content-type.url", "content-type.base64",
            "content-type.jwt", "content-type.timestamp", "content-type.sql", "content-type.shell", "Space", "Return",
            "Filter sensitive content", "Disable Sensitive Content Filtering?",
            "Detected passwords, tokens, identity numbers, and payment card numbers may be stored in the local unencrypted history database.",
            "Keep Filtering", "Disable Filtering",
            "When enabled, detected passwords, tokens, identity numbers, and payment card numbers are not saved.",
            "About & Updates", "Version information and software updates", "Version %@ (Build %@)", "View on GitHub",
            "Automatically check for updates", "Check for Updates…", "Checking for updates…",
            "You're up to date.", "Update %@ is available.", "Update check failed: %@",
            "Automatic Paste", "When disabled, selected content is copied and you can paste it manually.",
            "Accessibility permission is required for Automatic Paste.", "Copied. Press Command-V to paste manually.",
            "ai.action.polish", "ai.polishing.progress", "ai.consent.title", "ai.consent.message", "ai.consent.continue",
            "ai.error.missing-api-key", "ai.error.authentication", "ai.error.rate-limited", "ai.error.offline",
            "ai.error.timeout", "ai.error.response-too-large", "ai.error.empty-result", "ai.error.invalid-input",
            "ai.error.service-unavailable", "ai.usage.persistence-failed", "ai.usage.request-summary", "ai.usage.unavailable",
            "ai.settings.title", "ai.settings.subtitle", "ai.settings.configuration", "ai.settings.remote-processing-note",
            "ai.settings.model", "ai.settings.api-key-placeholder", "ai.settings.save-key", "ai.settings.replace-key",
            "ai.settings.key-stored", "ai.settings.key-saved", "ai.settings.key-save-failed", "ai.settings.key-removed",
            "ai.settings.key-remove-failed", "ai.settings.key-status-failed", "ai.settings.remove-key-title",
            "ai.settings.remove-key-message", "ai.settings.token-usage", "ai.settings.provider-reported",
            "ai.settings.current-model", "ai.settings.all-models", "ai.settings.token-summary",
            "Pinned", "Press 1–9 to reuse", "Pin to Slot", "Slot %lld", "Empty", "Copy or Paste",
            "Edit Custom Text", "Clear Slot", "Edit Slot %lld", "Replace Pinned Slot?", "Replace",
            "The existing slot content will be replaced.", "Pinned slot is unavailable.",
            "Copy Slot", "Paste Slot", "Pinned slot saved.", "Pinned slot cleared.",
            "Enter non-empty text within the allowed limit.", "The pinned slot changed. Try again.",
            "Pinned slot operation failed.", "pinned.shortcut.conflict", "pinned.shortcut.invalid",
            "pinned.shortcut.unregistered", "Pinned Slot Shortcuts",
            "Tags", "Manage Tags", "Assign Tag", "Create and Attach Tag", "Rename Tag", "Remove Tag from History",
            "Delete Tag", "Tag Name", "Enter a tag name", "No tags assigned.", "No reusable tags yet.", "Delete Tag?",
            "Deleting this tag removes it from every history item but does not delete clipboard history or its payloads.",
            "Existing tag attached.", "Tag created and attached.", "Tag removed from history.", "Tag renamed.",
            "Tag deleted.", "Tag deletion cancelled.", "Tag name cannot be empty.", "Tag name is too long.",
            "Tag name contains unsupported characters.", "This history item has reached its tag limit.",
            "A tag with the same name already exists.", "This history item no longer exists.", "This tag no longer exists.",
            "Tag operation failed. Please try again.", "Tag list", "Attached tags", "Add or remove tags",
            "Smart Collections", "New Smart Collection", "Edit Smart Collection", "Delete Smart Collection",
            "Move Smart Collection Up", "Move Smart Collection Down", "Refresh Smart Collection", "Smart Collection Name",
            "Search Query", "Enter a collection name", "Enter a structured search query", "No Smart Collections yet.",
            "No history matches this Smart Collection.", "Delete Smart Collection?",
            "Deleting this Smart Collection removes only its saved definition. History and Tags are unchanged.",
            "Smart Collection name is invalid.", "Smart Collection query must be edited.",
            "A Smart Collection with the same name already exists.", "Smart Collection limit reached.",
            "Smart Collection query format is unsupported.", "Smart Collection no longer exists.",
            "Smart Collection order could not be saved.", "Smart Collection search is unavailable.",
            "Smart Collection operation failed. Please try again.", "Smart Collection list", "Saved query: %@",
            "Use tag:\"Design System\" for names with spaces. Repeated tag conditions require every tag.",
            "Invalid tag search condition.", "Unterminated tag search quote."
        ]
        let localizations = ["en", "zh-Hans", "zh-Hant"]

        for localization in localizations {
            let values = try strings(for: localization)
            XCTAssertTrue(Set(requiredKeys).isSubset(of: Set(values.keys)), "Missing enhanced feature key in \(localization)")
            XCTAssertFalse(requiredKeys.contains { values[$0]?.isEmpty ?? true }, "Empty enhanced feature value in \(localization)")
        }
    }

    func testEveryRegisteredActionAndDetectedTypeHasLocalizedTitles() throws {
        let actionKeys = ContentActionRegistry().actions.map(\.titleKey)
        let typeKeys = DetectedContentType.allCases.map(\.localizationKey)

        for localization in ["en", "zh-Hans", "zh-Hant"] {
            let values = try strings(for: localization)
            XCTAssertTrue(Set(actionKeys + typeKeys).isSubset(of: Set(values.keys)))
        }
    }

    func testPinnedSlotKeys_existAndAreNonEmptyInEverySupportedLocalization() throws {
        for localization in ["en", "zh-Hans", "zh-Hant"] {
            let values = try strings(for: localization)

            XCTAssertTrue(
                Set(pinnedSlotKeys).isSubset(of: Set(values.keys)),
                "Missing Pinned Slot key in \(localization)"
            )
            XCTAssertFalse(
                pinnedSlotKeys.contains { values[$0]?.isEmpty ?? true },
                "Empty Pinned Slot value in \(localization)"
            )
        }
    }

    func testPinnedSlotInterpolations_haveMatchingArgumentSignaturesInEveryLocalization() throws {
        let interpolatedKeys = [
            "Slot %lld",
            "Edit Slot %lld",
            "pinned.accessibility.empty",
            "pinned.accessibility.text",
            "pinned.accessibility.image"
        ]
        let english = try strings(for: "en")

        for localization in ["zh-Hans", "zh-Hant"] {
            let values = try strings(for: localization)
            for key in interpolatedKeys {
                XCTAssertEqual(
                    formatArguments(in: values[key]),
                    formatArguments(in: english[key]),
                    "Format arguments for \(key) differ in \(localization)"
                )
            }
        }
    }

    func testPinnedSlotString_whenSystemLocaleIsUnsupported_shouldFallBackToEnglish() {
        let suiteName = UUID().uuidString
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            return XCTFail("Unable to create isolated defaults")
        }
        defer { UserDefaults().removePersistentDomain(forName: suiteName) }
        defaults.set(AppLanguage.system.rawValue, forKey: LanguageManager.preferredLanguageKey)
        defaults.set(["fr-FR"], forKey: "AppleLanguages")

        XCTAssertEqual(L10n.string("Pinned", defaults: defaults), "Pinned")
        XCTAssertEqual(
            String(format: L10n.string("Slot %lld", defaults: defaults), 6),
            "Slot 6"
        )
    }

    private func formatArguments(in value: String?) -> [String] {
        guard let value else { return [] }
        let expression = try? NSRegularExpression(pattern: #"%(?:\d+\$)?(?:@|lld)"#)
        let range = NSRange(value.startIndex..<value.endIndex, in: value)
        return expression?.matches(in: value, range: range).compactMap { match in
            Range(match.range, in: value).map { String(value[$0]) }
        } ?? []
    }

    private func strings(for language: String) throws -> [String: String] {
        let repositoryURL = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let url = repositoryURL.appendingPathComponent("MacPasteHistory/Resources/\(language).lproj/Localizable.strings")
        guard let values = NSDictionary(contentsOf: url) as? [String: String] else {
            throw NSError(domain: "LocalizationCoverageTests", code: 1)
        }
        return values
    }
}
