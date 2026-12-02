import Carbon
import XCTest
@testable import MacPasteHistory

@MainActor
final class InlineAIPolishSettingsTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!
    private var config: UserDefaultsConfig!

    override func setUpWithError() throws {
        try super.setUpWithError()
        suiteName = "InlineAIPolishSettingsTests-\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        config = UserDefaultsConfig(defaults: defaults)
    }

    override func tearDownWithError() throws {
        defaults.removePersistentDomain(forName: suiteName)
        config = nil
        defaults = nil
        suiteName = nil
        try super.tearDownWithError()
    }

    func testDefaults_shouldBeDisabledWithControlCommandM() {
        XCTAssertFalse(config.inlineAIPolishEnabled)
        XCTAssertEqual(
            config.inlineAIPolishShortcutConfiguration,
            ShortcutConfiguration(
                keyCode: UInt32(kVK_ANSI_M),
                modifiers: UInt32(controlKey | cmdKey)
            )
        )
    }

    func testEnableAndCustomizeInlinePolishShortcut_shouldRegisterPersistAndExposePermissionNotice() {
        let registrationManager = SpyMultiShortcutRegistrationManager()
        let inlineService = InlineAIPolishShortcutService(
            config: config,
            registrationManager: registrationManager
        )
        let viewModel = makeViewModel(
            inlineService: inlineService,
            hasAccessibilityPermission: false
        )

        viewModel.updateInlineAIPolishEnabled(true)

        XCTAssertTrue(viewModel.inlineAIPolishEnabled)
        XCTAssertTrue(config.inlineAIPolishEnabled)
        XCTAssertTrue(viewModel.isInlineAIPolishPermissionRequired)
        XCTAssertEqual(registrationManager.registered[.inlineAIPolish], .inlineAIPolishDefault)

        let custom = ShortcutConfiguration(
            keyCode: UInt32(kVK_ANSI_J),
            modifiers: UInt32(controlKey | optionKey | cmdKey)
        )
        viewModel.updateInlineAIPolishShortcut(custom)

        XCTAssertEqual(viewModel.inlineAIPolishShortcutConfiguration, custom)
        XCTAssertEqual(config.inlineAIPolishShortcutConfiguration, custom)
        XCTAssertEqual(registrationManager.registered[.inlineAIPolish], custom)

        viewModel.resetInlineAIPolishShortcut()
        XCTAssertEqual(viewModel.inlineAIPolishShortcutConfiguration, .inlineAIPolishDefault)
    }

    func testUpdateInlinePolishShortcut_whenConflictingWithOpenHistoryShortcut_shouldRejectAndKeepPrevious() {
        let registrationManager = SpyMultiShortcutRegistrationManager()
        let inlineService = InlineAIPolishShortcutService(
            config: config,
            registrationManager: registrationManager
        )
        let viewModel = makeViewModel(
            inlineService: inlineService,
            hasAccessibilityPermission: true
        )
        viewModel.updateInlineAIPolishEnabled(true)

        viewModel.updateInlineAIPolishShortcut(.default)

        XCTAssertEqual(viewModel.inlineAIPolishShortcutConfiguration, .inlineAIPolishDefault)
        XCTAssertNotNil(viewModel.inlineAIPolishShortcutMessage)
    }

    private func makeViewModel(
        inlineService: InlineAIPolishShortcutService,
        hasAccessibilityPermission: Bool
    ) -> SettingsViewModel {
        SettingsViewModel(
            config: config,
            loginItemService: LoginItemService(manager: IsolatedQALoginItemManager(), config: config),
            shortcutService: ShortcutService(
                config: config,
                registrationManager: IsolatedQAShortcutRegistrationManager()
            ),
            pinnedSlotShortcutService: PinnedSlotShortcutService(
                registrationManager: SpyMultiShortcutRegistrationManager()
            ),
            inlineAIPolishShortcutService: inlineService,
            accessibilityPermissionService: StubAccessibilityPermissionService(
                isGranted: hasAccessibilityPermission
            )
        )
    }
}

private final class StubAccessibilityPermissionService: AccessibilityPermissionServing {
    let isGranted: Bool
    init(isGranted: Bool) { self.isGranted = isGranted }
    var hasAccessibilityPermission: Bool { isGranted }
    func openSystemSettings() {}
}

private final class SpyMultiShortcutRegistrationManager: MultiShortcutRegistrationManaging {
    var eventHandler: ((GlobalShortcutAction) -> Void)?
    private(set) var registered: [GlobalShortcutAction: ShortcutConfiguration] = [:]

    func register(action: GlobalShortcutAction, configuration: ShortcutConfiguration) -> OSStatus {
        registered[action] = configuration
        return noErr
    }

    func unregister(action: GlobalShortcutAction) {
        registered.removeValue(forKey: action)
    }
}
