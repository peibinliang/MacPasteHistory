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
        XCTAssertFalse(config.inlineAITranslateEnabled)
        XCTAssertEqual(config.inlineAITranslationTarget, .english)
        XCTAssertEqual(
            config.inlineAITranslateShortcutConfiguration,
            ShortcutConfiguration(
                keyCode: UInt32(kVK_ANSI_T),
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

    func testEnableCustomizeTargetAndCrossConflictForInlineTranslation() {
        let polishManager = SpyMultiShortcutRegistrationManager()
        let translateManager = SpyMultiShortcutRegistrationManager()
        let polishService = InlineAIPolishShortcutService(
            config: config,
            descriptor: .polish,
            registrationManager: polishManager
        )
        let translateService = InlineAIPolishShortcutService(
            config: config,
            descriptor: .translate,
            registrationManager: translateManager
        )
        let viewModel = makeViewModel(
            inlineService: polishService,
            inlineTranslateService: translateService,
            hasAccessibilityPermission: false
        )

        viewModel.updateInlineAIPolishEnabled(true)
        viewModel.updateInlineAITranslateEnabled(true)
        viewModel.updateInlineAITranslationTarget(.korean)

        XCTAssertTrue(viewModel.inlineAITranslateEnabled)
        XCTAssertTrue(config.inlineAITranslateEnabled)
        XCTAssertTrue(viewModel.isInlineAITranslatePermissionRequired)
        XCTAssertEqual(config.inlineAITranslationTarget, .korean)
        XCTAssertEqual(translateManager.registered[.inlineAITranslate], .inlineAITranslateDefault)

        // Attempting to bind translate shortcut to the active polish shortcut must reject as conflict.
        viewModel.updateInlineAITranslateShortcut(.inlineAIPolishDefault)
        XCTAssertEqual(viewModel.inlineAITranslateShortcutConfiguration, .inlineAITranslateDefault)
        XCTAssertNotNil(viewModel.inlineAITranslateShortcutMessage)
    }

    func testCustomizeClampAndResetRolePrompts_shouldPersistAndFallbackToDefaults() {
        let polishService = InlineAIPolishShortcutService(
            config: config,
            descriptor: .polish,
            registrationManager: SpyMultiShortcutRegistrationManager()
        )
        let viewModel = makeViewModel(
            inlineService: polishService,
            hasAccessibilityPermission: true
        )

        XCTAssertEqual(viewModel.inlineAIPolishRolePrompt, DefaultSettings.inlineAIPolishRolePrompt)
        XCTAssertEqual(viewModel.inlineAITranslateRolePrompt, DefaultSettings.inlineAITranslateRolePrompt)

        viewModel.updateInlineAIPolishRolePrompt("自定义高情商职场微信润色提示词")
        viewModel.updateInlineAITranslateRolePrompt("自定义商务翻译提示词 -> {{target_language}}")
        XCTAssertEqual(config.inlineAIPolishRolePrompt, "自定义高情商职场微信润色提示词")
        XCTAssertEqual(config.inlineAITranslateRolePrompt, "自定义商务翻译提示词 -> {{target_language}}")

        let oversized = String(repeating: "A", count: DefaultSettings.maxRolePromptCharacters + 200)
        viewModel.updateInlineAIPolishRolePrompt(oversized)
        XCTAssertEqual(viewModel.inlineAIPolishRolePrompt.count, DefaultSettings.maxRolePromptCharacters)
        XCTAssertEqual(config.inlineAIPolishRolePrompt.count, DefaultSettings.maxRolePromptCharacters)

        viewModel.updateInlineAIPolishRolePrompt("   \n  ")
        XCTAssertEqual(config.inlineAIPolishRolePrompt, DefaultSettings.inlineAIPolishRolePrompt)

        viewModel.resetInlineAIPolishRolePrompt()
        viewModel.resetInlineAITranslateRolePrompt()
        XCTAssertEqual(viewModel.inlineAIPolishRolePrompt, DefaultSettings.inlineAIPolishRolePrompt)
        XCTAssertEqual(viewModel.inlineAITranslateRolePrompt, DefaultSettings.inlineAITranslateRolePrompt)
    }

    private func makeViewModel(
        inlineService: InlineAIPolishShortcutService,
        inlineTranslateService: InlineAIPolishShortcutService? = nil,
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
            inlineAITranslateShortcutService: inlineTranslateService,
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
