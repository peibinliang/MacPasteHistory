import Carbon
import XCTest
@testable import MacPasteHistory

@MainActor
final class ScreenshotSettingsTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suiteName = "com.peibin.MacPasteHistory.ScreenshotSettingsTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        if let suiteName {
            defaults?.removePersistentDomain(forName: suiteName)
        }
        defaults = nil
        suiteName = nil
        super.tearDown()
    }

    func testScreenshotDefaultsAreDisabledAndTargetSimplifiedChinese() {
        let config = UserDefaultsConfig(defaults: defaults)

        XCTAssertFalse(config.screenshotWorkbenchEnabled)
        XCTAssertFalse(config.screenshotOCREnabled)
        XCTAssertFalse(config.screenshotTranslateEnabled)
        XCTAssertFalse(config.screenshotAutoCopyResult)
        XCTAssertEqual(config.screenshotTranslationTarget, .simplifiedChinese)
        XCTAssertEqual(
            config.screenshotWorkbenchShortcutConfiguration,
            ShortcutConfiguration(keyCode: UInt32(kVK_ANSI_A), modifiers: UInt32(controlKey | shiftKey | cmdKey))
        )
        XCTAssertEqual(
            config.screenshotOCRShortcutConfiguration,
            ShortcutConfiguration(keyCode: UInt32(kVK_ANSI_O), modifiers: UInt32(controlKey | shiftKey | cmdKey))
        )
        XCTAssertEqual(
            config.screenshotTranslateShortcutConfiguration,
            ShortcutConfiguration(keyCode: UInt32(kVK_ANSI_T), modifiers: UInt32(controlKey | shiftKey | cmdKey))
        )
    }

    func testSettingsViewModelDetectsCrossShortcutConflictsAndScreenRecordingPermissionState() {
        let config = UserDefaultsConfig(defaults: defaults)
        let screenRecordingPermission = MutableScreenRecordingPermission(hasPermission: false)
        let viewModel = SettingsViewModel(
            config: config,
            loginItemService: LoginItemService(manager: IsolatedQALoginItemManager(), config: config),
            shortcutService: ShortcutService(
                config: config,
                registrationManager: IsolatedQAShortcutRegistrationManager()
            ),
            pinnedSlotShortcutService: PinnedSlotShortcutService(
                registrationManager: StubMultiShortcutRegistrationManager()
            ),
            inlineAIPolishShortcutService: InlineAIPolishShortcutService(
                config: config,
                descriptor: .polish,
                registrationManager: StubMultiShortcutRegistrationManager()
            ),
            inlineAITranslateShortcutService: InlineAIPolishShortcutService(
                config: config,
                descriptor: .translate,
                registrationManager: StubMultiShortcutRegistrationManager()
            ),
            screenshotWorkbenchShortcutService: InlineAIPolishShortcutService(
                config: config,
                descriptor: .screenshotWorkbench,
                registrationManager: StubMultiShortcutRegistrationManager()
            ),
            screenshotOCRShortcutService: InlineAIPolishShortcutService(
                config: config,
                descriptor: .screenshotOCR,
                registrationManager: StubMultiShortcutRegistrationManager()
            ),
            screenshotTranslateShortcutService: InlineAIPolishShortcutService(
                config: config,
                descriptor: .screenshotTranslate,
                registrationManager: StubMultiShortcutRegistrationManager()
            ),
            screenRecordingPermissionService: screenRecordingPermission
        )

        XCTAssertFalse(viewModel.isScreenRecordingPermissionRequired)

        viewModel.updateScreenshotWorkbenchEnabled(true)
        XCTAssertTrue(viewModel.screenshotWorkbenchEnabled)
        XCTAssertTrue(viewModel.isScreenRecordingPermissionRequired)

        screenRecordingPermission.hasScreenRecordingPermission = true
        viewModel.refreshAutomaticPastePermissionState()
        XCTAssertFalse(viewModel.isScreenRecordingPermissionRequired)

        // Attempting to assign the enabled workbench shortcut (⌃⌘S) to Direct OCR must be rejected
        viewModel.updateScreenshotOCREnabled(true)
        viewModel.updateScreenshotOCRShortcut(ShortcutConfiguration.screenshotWorkbenchDefault)
        XCTAssertNotNil(viewModel.screenshotOCRShortcutMessage)
        XCTAssertEqual(
            viewModel.screenshotOCRShortcutConfiguration,
            ShortcutConfiguration.screenshotOCRDefault
        )

        // Updating screenshot translation target and auto-copy persists cleanly
        viewModel.updateScreenshotTranslationTarget(AITranslationTarget.english)
        viewModel.updateScreenshotAutoCopyResult(true)
        let reloaded = UserDefaultsConfig(defaults: defaults)
        XCTAssertEqual(reloaded.screenshotTranslationTarget, AITranslationTarget.english)
        XCTAssertTrue(reloaded.screenshotAutoCopyResult)
    }

    func testRecordingScreenshotShortcutWhileDisabledAutoEnablesAndRegisters() {
        let config = UserDefaultsConfig(defaults: defaults)
        let manager = StubMultiShortcutRegistrationManager()
        let workbenchService = InlineAIPolishShortcutService(
            config: config,
            descriptor: .screenshotWorkbench,
            registrationManager: manager
        )
        let viewModel = SettingsViewModel(
            config: config,
            loginItemService: LoginItemService(manager: IsolatedQALoginItemManager(), config: config),
            shortcutService: ShortcutService(
                config: config,
                registrationManager: IsolatedQAShortcutRegistrationManager()
            ),
            pinnedSlotShortcutService: PinnedSlotShortcutService(
                registrationManager: StubMultiShortcutRegistrationManager()
            ),
            screenshotWorkbenchShortcutService: workbenchService,
            screenRecordingPermissionService: MutableScreenRecordingPermission(hasPermission: true)
        )

        XCTAssertFalse(viewModel.screenshotWorkbenchEnabled)
        let customShortcut = ShortcutConfiguration(
            keyCode: UInt32(kVK_ANSI_K),
            modifiers: UInt32(optionKey | shiftKey)
        )
        viewModel.updateScreenshotWorkbenchShortcut(customShortcut)

        XCTAssertTrue(viewModel.screenshotWorkbenchEnabled)
        XCTAssertEqual(viewModel.screenshotWorkbenchShortcutConfiguration, customShortcut)
        XCTAssertNil(viewModel.screenshotWorkbenchShortcutMessage)
    }

    func testSyncWithConfigurationMigratesLegacyV114ConflictingDefaultToNewDefault() {
        var config = UserDefaultsConfig(defaults: defaults)
        config.screenshotWorkbenchEnabled = true
        config.screenshotWorkbenchShortcutConfiguration = .legacyV114ScreenshotWorkbenchDefault

        let manager = SelectiveConflictRegistrationManager(
            conflictingConfigurations: [.legacyV114ScreenshotWorkbenchDefault]
        )
        let service = InlineAIPolishShortcutService(
            config: config,
            descriptor: .screenshotWorkbench,
            registrationManager: manager
        )

        let state = service.syncWithConfiguration()
        XCTAssertEqual(state, .registered(.screenshotWorkbenchDefault))
        XCTAssertEqual(
            UserDefaultsConfig(defaults: defaults).screenshotWorkbenchShortcutConfiguration,
            .screenshotWorkbenchDefault
        )
    }
}

private final class SelectiveConflictRegistrationManager: MultiShortcutRegistrationManaging {
    var eventHandler: ((GlobalShortcutAction) -> Void)?
    private let conflictingConfigurations: Set<ShortcutConfiguration>

    init(conflictingConfigurations: [ShortcutConfiguration]) {
        self.conflictingConfigurations = Set(conflictingConfigurations)
    }

    func register(action: GlobalShortcutAction, configuration: ShortcutConfiguration) -> OSStatus {
        conflictingConfigurations.contains(configuration) ? OSStatus(eventHotKeyExistsErr) : noErr
    }

    func unregister(action: GlobalShortcutAction) {}
}

extension ShortcutConfiguration: Hashable {
    public func hash(into hasher: inout Hasher) {
        hasher.combine(keyCode)
        hasher.combine(modifiers)
    }
}

private final class MutableScreenRecordingPermission: ScreenRecordingPermissionServing {
    var hasScreenRecordingPermission: Bool

    init(hasPermission: Bool) {
        self.hasScreenRecordingPermission = hasPermission
    }

    func requestPermission() -> Bool { hasScreenRecordingPermission }
    func openSystemSettings() {}
}

private final class StubMultiShortcutRegistrationManager: MultiShortcutRegistrationManaging {
    var eventHandler: ((GlobalShortcutAction) -> Void)?

    func register(action: GlobalShortcutAction, configuration: ShortcutConfiguration) -> OSStatus {
        noErr
    }

    func unregister(action: GlobalShortcutAction) {}
}
