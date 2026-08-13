import XCTest
import Carbon
@testable import MacPasteHistory

final class SettingsViewModelTests: XCTestCase {
    private var defaultsSuiteName: String!
    private var defaults: UserDefaults!
    private var config: UserDefaultsConfig!
    private var manager: SettingsFakeLoginItemManager!

    override func setUpWithError() throws {
        try super.setUpWithError()
        defaultsSuiteName = "SettingsViewModelTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: defaultsSuiteName)!
        config = UserDefaultsConfig(defaults: defaults)
        manager = SettingsFakeLoginItemManager()
    }

    override func tearDownWithError() throws {
        defaults.removePersistentDomain(forName: defaultsSuiteName)
        manager = nil
        config = nil
        defaults = nil
        defaultsSuiteName = nil
        try super.tearDownWithError()
    }

    @MainActor
    func testUpdateLaunchAtStartup_whenEnabled_shouldRegisterLoginItemAndUpdateState() {
        let viewModel = makeViewModel()

        viewModel.updateLaunchAtStartup(true)

        XCTAssertEqual(manager.registerCallCount, 1)
        XCTAssertTrue(viewModel.launchAtStartup)
        XCTAssertTrue(config.launchAtStartup)
        XCTAssertNil(viewModel.launchAtStartupErrorMessage)
    }

    @MainActor
    func testUpdateLaunchAtStartup_whenRegistrationFails_shouldRollbackStateAndExposeError() {
        manager.errorToThrow = SettingsLoginItemTestError.failed
        let viewModel = makeViewModel()

        viewModel.updateLaunchAtStartup(true)

        XCTAssertEqual(manager.registerCallCount, 1)
        XCTAssertFalse(viewModel.launchAtStartup)
        XCTAssertFalse(config.launchAtStartup)
        XCTAssertNotNil(viewModel.launchAtStartupErrorMessage)
    }

    @MainActor
    func testUpdateRecordingPaused_shouldPersistPauseState() {
        let viewModel = makeViewModel()

        viewModel.updateRecordingPaused(true)

        XCTAssertTrue(config.recordingPaused)
        XCTAssertTrue(viewModel.recordingPaused)
    }

    @MainActor
    func testRequestSensitiveFilteringDisabled_whenRiskNotAcknowledged_shouldKeepEnabledAndRequestConfirmation() {
        let viewModel = makeViewModel()
        viewModel.loadSettings()

        viewModel.requestSensitiveContentFiltering(false)

        XCTAssertTrue(viewModel.filterSensitiveContent)
        XCTAssertTrue(viewModel.showSensitiveContentWarning)
        XCTAssertTrue(config.filterSensitiveContent)
    }

    @MainActor
    func testConfirmSensitiveFilteringDisabled_shouldPersistChoiceAndAcknowledgement() {
        let viewModel = makeViewModel()

        viewModel.requestSensitiveContentFiltering(false)
        viewModel.confirmSensitiveContentFilteringDisabled()

        XCTAssertFalse(viewModel.filterSensitiveContent)
        XCTAssertFalse(viewModel.showSensitiveContentWarning)
        XCTAssertFalse(config.filterSensitiveContent)
        XCTAssertTrue(config.hasAcknowledgedSensitiveContentRisk)
    }

    @MainActor
    func testRequestSensitiveFilteringDisabled_whenRiskAlreadyAcknowledged_shouldDisableImmediately() {
        config.hasAcknowledgedSensitiveContentRisk = true
        let viewModel = makeViewModel()
        viewModel.loadSettings()

        viewModel.requestSensitiveContentFiltering(false)

        XCTAssertFalse(viewModel.filterSensitiveContent)
        XCTAssertFalse(viewModel.showSensitiveContentWarning)
    }

    @MainActor
    func testUpdateAutomaticPaste_withoutPermission_shouldPersistEnabledPendingState() {
        let accessibilityService = SettingsFakeAccessibilityPermissionService(hasPermission: false)
        let viewModel = makeViewModel(accessibilityPermissionService: accessibilityService)

        viewModel.updateAutomaticPasteEnabled(true)

        XCTAssertTrue(config.automaticPasteEnabled)
        XCTAssertTrue(viewModel.automaticPasteEnabled)
        XCTAssertTrue(viewModel.isAutomaticPastePermissionRequired)
    }

    @MainActor
    func testUpdateAutomaticPaste_withPermission_shouldBecomeReady() {
        let accessibilityService = SettingsFakeAccessibilityPermissionService(hasPermission: true)
        let viewModel = makeViewModel(accessibilityPermissionService: accessibilityService)

        viewModel.updateAutomaticPasteEnabled(true)

        XCTAssertFalse(viewModel.isAutomaticPastePermissionRequired)
    }

    @MainActor
    func testUpdateAutomaticPaste_whenDisabled_shouldStopRequiringPermission() {
        config.automaticPasteEnabled = true
        let accessibilityService = SettingsFakeAccessibilityPermissionService(hasPermission: false)
        let viewModel = makeViewModel(accessibilityPermissionService: accessibilityService)

        viewModel.updateAutomaticPasteEnabled(false)

        XCTAssertFalse(config.automaticPasteEnabled)
        XCTAssertFalse(viewModel.automaticPasteEnabled)
        XCTAssertFalse(viewModel.isAutomaticPastePermissionRequired)
    }

    @MainActor
    func testRefreshAutomaticPastePermissionState_afterReturningFromSystemSettings_shouldUseCurrentPermission() {
        config.automaticPasteEnabled = true
        let accessibilityService = SettingsFakeAccessibilityPermissionService(hasPermission: false)
        let viewModel = makeViewModel(accessibilityPermissionService: accessibilityService)
        viewModel.loadSettings()
        XCTAssertTrue(viewModel.isAutomaticPastePermissionRequired)

        accessibilityService.hasAccessibilityPermission = true
        viewModel.refreshAutomaticPastePermissionState()

        XCTAssertFalse(viewModel.isAutomaticPastePermissionRequired)
    }

    @MainActor
    func testLoadAndUpdateAppearance_shouldPersistAndApplyImmediately() {
        config.appAppearance = .dark
        var appliedAppearances: [AppAppearance] = []
        let appearanceService = AppearanceService(config: config) { appearance in
            appliedAppearances.append(appearance)
        }
        let viewModel = makeViewModel(appearanceService: appearanceService)

        viewModel.loadSettings()
        XCTAssertEqual(viewModel.selectedAppearance, .dark)

        viewModel.updateAppearance(.light)

        XCTAssertEqual(config.appAppearance, .light)
        XCTAssertEqual(viewModel.selectedAppearance, .light)
        XCTAssertEqual(appliedAppearances, [.light])
    }

    @MainActor
    func testAISettings_shouldPersistModelAndKeepCredentialEntryTransient() {
        let credentialStore = SettingsFakeAICredentialStore()
        let viewModel = makeViewModel(aiCredentialStore: credentialStore)

        viewModel.updateAIModelIdentifier(" custom-model ")
        viewModel.aiAPIKeyEntry = "synthetic-key"
        viewModel.saveAIAPIKey()

        XCTAssertEqual(config.aiModelIdentifier, "custom-model")
        XCTAssertEqual(viewModel.aiModelIdentifier, "custom-model")
        XCTAssertEqual(viewModel.aiAPIKeyEntry, "")
        XCTAssertTrue(viewModel.hasStoredAIAPIKey)
        XCTAssertEqual(credentialStore.apiKey, "synthetic-key")
    }

    @MainActor
    func testAIModelEditing_shouldPersistWithoutSubmittingTheTextField() {
        let viewModel = makeViewModel()

        viewModel.aiModelIdentifier = "custom-model-without-submit"

        XCTAssertEqual(config.aiModelIdentifier, "custom-model-without-submit")
    }

    @MainActor
    func testAISettings_shouldLoadProviderReportedAllAndCurrentModelTotals() throws {
        let temporary = try TemporaryDatabase()
        defer { temporary.remove() }
        try MigrationManager(database: temporary.connection).migrate()
        let repository = AITokenUsageRepository(database: temporary.connection)
        try repository.insert(AITokenUsageRecord(
            requestID: "usage-1", provider: "deepseek", modelIdentifier: DefaultSettings.aiModelIdentifier,
            inputTokens: 7, outputTokens: 3, totalTokens: 10, cachedInputTokens: nil, createdAt: Date()
        ))
        try repository.insert(AITokenUsageRecord(
            requestID: "usage-2", provider: "deepseek", modelIdentifier: "another-model",
            inputTokens: 4, outputTokens: 2, totalTokens: 6, cachedInputTokens: nil, createdAt: Date()
        ))
        let viewModel = makeViewModel(aiTokenUsageRepository: repository)

        viewModel.loadSettings()

        XCTAssertEqual(viewModel.selectedModelAIUsage.totalTokens, 10)
        XCTAssertEqual(viewModel.allModelsAIUsage.totalTokens, 16)
    }

    @MainActor
    func testAISettings_whenPolishingPersistsUsage_shouldRefreshExistingTotals() async throws {
        let temporary = try TemporaryDatabase()
        defer { temporary.remove() }
        try MigrationManager(database: temporary.connection).migrate()
        let repository = AITokenUsageRepository(database: temporary.connection)
        let credentialStore = SettingsFakeAICredentialStore()
        credentialStore.apiKey = "synthetic-key"
        let response = DeepSeekPolishingResult(
            requestID: "settings-refresh",
            modelIdentifier: config.aiModelIdentifier,
            polishedText: "Polished",
            usage: DeepSeekTokenUsage(inputTokens: 7, outputTokens: 3, totalTokens: 10, cachedInputTokens: nil)
        )
        let viewModel = makeViewModel(aiTokenUsageRepository: repository)
        let service = AITextPolishingService(
            config: config,
            credentialStore: credentialStore,
            client: SettingsTokenUsageClientFake(response: response),
            usageRepository: repository
        )
        viewModel.loadSettings()
        XCTAssertEqual(viewModel.allModelsAIUsage, .zero)

        _ = try await service.polish("draft")
        for _ in 0..<100 where viewModel.allModelsAIUsage.totalTokens == 0 {
            try await Task.sleep(for: .milliseconds(10))
        }

        XCTAssertEqual(viewModel.selectedModelAIUsage.totalTokens, 10)
        XCTAssertEqual(viewModel.allModelsAIUsage.totalTokens, 10)
    }

    @MainActor
    func testLoadSettings_whenLegacyBlockedAppExists_shouldExposeMigratedApplicationRule() {
        config.blockedApps = [
            BlockedAppEntry(bundleID: "com.apple.Safari", displayName: "Safari", isEnabled: false)
        ]
        let viewModel = makeViewModel()

        viewModel.loadSettings()

        XCTAssertEqual(viewModel.applicationRules.count, 1)
        XCTAssertEqual(viewModel.applicationRules.first?.bundleID, "com.apple.safari")
        XCTAssertEqual(viewModel.applicationRules.first?.displayName, "Safari")
        XCTAssertEqual(viewModel.applicationRules.first?.action, .dontRecord)
        XCTAssertEqual(viewModel.applicationRules.first?.isEnabled, false)
    }

    @MainActor
    func testApplicationRules_shouldLoadPersistedRules() throws {
        config.applicationRules = [
            try ApplicationRule(
                bundleID: "com.example.editor",
                displayName: "Editor",
                action: .record,
                isEnabled: false
            )
        ]
        let viewModel = makeViewModel()

        viewModel.loadSettings()

        XCTAssertEqual(viewModel.applicationRules, config.applicationRules)
    }

    @MainActor
    func testAddApplicationRuleFromFields_shouldPersistSelectedActionAndClearPresentationState() {
        let viewModel = makeViewModel()
        viewModel.applicationRuleBundleID = " COM.Example.Editor "
        viewModel.applicationRuleDisplayName = " Editor "
        viewModel.applicationRuleAction = .record

        viewModel.addApplicationRuleFromFields()

        XCTAssertEqual(config.applicationRules.count, 1)
        XCTAssertEqual(config.applicationRules.first?.bundleID, "com.example.editor")
        XCTAssertEqual(config.applicationRules.first?.displayName, "Editor")
        XCTAssertEqual(config.applicationRules.first?.action, .record)
        XCTAssertEqual(viewModel.applicationRules, config.applicationRules)
        XCTAssertEqual(viewModel.applicationRuleBundleID, "")
        XCTAssertEqual(viewModel.applicationRuleDisplayName, "")
        XCTAssertNil(viewModel.applicationRuleErrorMessage)
    }

    @MainActor
    func testUpdateApplicationRule_shouldEditIdentityNameAndAction() throws {
        let original = try ApplicationRule(
            bundleID: "com.example.editor",
            displayName: "Old Editor",
            action: .dontRecord
        )
        config.applicationRules = [original]
        let viewModel = makeViewModel()
        viewModel.loadSettings()

        viewModel.updateApplicationRule(
            original,
            bundleID: " COM.Example.Writer ",
            displayName: "Writer",
            action: .record
        )

        XCTAssertEqual(config.applicationRules.count, 1)
        XCTAssertEqual(config.applicationRules.first?.bundleID, "com.example.writer")
        XCTAssertEqual(config.applicationRules.first?.displayName, "Writer")
        XCTAssertEqual(config.applicationRules.first?.action, .record)
        XCTAssertEqual(config.applicationRules.first?.createdAt, original.createdAt)
        XCTAssertGreaterThanOrEqual(config.applicationRules.first?.updatedAt ?? .distantPast, original.updatedAt)
    }

    @MainActor
    func testApplicationRuleCommands_shouldDisableReenableAndRemoveRule() throws {
        let removableRule = try ApplicationRule(
            bundleID: "com.example.editor",
            displayName: "Editor",
            action: .dontRecord
        )
        let preservedRule = try ApplicationRule(
            bundleID: "com.example.browser",
            displayName: "Browser",
            action: .record
        )
        config.applicationRules = [removableRule, preservedRule]
        let viewModel = makeViewModel()
        viewModel.loadSettings()

        viewModel.setApplicationRuleEnabled(removableRule, isEnabled: false)
        XCTAssertFalse(config.applicationRules[0].isEnabled)
        XCTAssertFalse(viewModel.applicationRules[0].isEnabled)

        viewModel.setApplicationRuleEnabled(viewModel.applicationRules[0], isEnabled: true)
        XCTAssertTrue(config.applicationRules[0].isEnabled)
        XCTAssertTrue(viewModel.applicationRules[0].isEnabled)

        viewModel.removeApplicationRule(viewModel.applicationRules[0])

        XCTAssertEqual(config.applicationRules, [preservedRule])
        XCTAssertEqual(viewModel.applicationRules, [preservedRule])
        let reloadedViewModel = makeViewModel()
        reloadedViewModel.loadSettings()
        XCTAssertEqual(reloadedViewModel.applicationRules, [preservedRule])
    }

    func testApplicationRuleSettingsControls_shouldExposeAccessibleActionsAndScopedRemoval() throws {
        let settingsSource = try String(
            contentsOf: repositoryRoot.appendingPathComponent("MacPasteHistory/Views/SettingsView.swift"),
            encoding: .utf8
        )
        let applicationRulesSource = try XCTUnwrap(
            settingsSource.range(of: "private var privacySection").map { range in
                String(settingsSource[range.lowerBound...])
            }
        )

        XCTAssertGreaterThanOrEqual(
            applicationRulesSource.components(separatedBy: ".accessibilityLabel(L10n.string(\"Action\"))").count - 1,
            2,
            "Both the rule editor and each row's action picker need a stable VoiceOver label."
        )
        XCTAssertTrue(applicationRulesSource.contains("Button(role: .destructive)"))
        XCTAssertTrue(applicationRulesSource.contains("Label(L10n.string(\"Remove\"), systemImage: \"minus.circle\")"))
        XCTAssertTrue(applicationRulesSource.contains("viewModel.removeApplicationRule(rule)"))
    }

    @MainActor
    func testAddApplicationRule_whenNormalizedIdentityAlreadyExists_shouldRejectDuplicateWithoutMutation() throws {
        let existing = try ApplicationRule(
            bundleID: "com.example.editor",
            displayName: "Existing Editor",
            action: .dontRecord,
            isEnabled: false
        )
        config.applicationRules = [existing]
        let viewModel = makeViewModel()
        viewModel.loadSettings()
        viewModel.applicationRuleBundleID = " COM.EXAMPLE.EDITOR "
        viewModel.applicationRuleDisplayName = "Replacement"
        viewModel.applicationRuleAction = .record

        viewModel.addApplicationRuleFromFields()

        XCTAssertEqual(config.applicationRules, [existing])
        XCTAssertEqual(viewModel.applicationRules, [existing])
        XCTAssertNotNil(viewModel.applicationRuleErrorMessage)
        XCTAssertEqual(viewModel.applicationRuleBundleID, " COM.EXAMPLE.EDITOR ")
    }

    @MainActor
    func testUpdateApplicationRule_whenNormalizedIdentityBelongsToAnotherRule_shouldRejectDuplicate() throws {
        let editor = try ApplicationRule(
            bundleID: "com.example.editor",
            displayName: "Editor",
            action: .dontRecord
        )
        let browser = try ApplicationRule(
            bundleID: "com.example.browser",
            displayName: "Browser",
            action: .record
        )
        config.applicationRules = [editor, browser]
        let viewModel = makeViewModel()
        viewModel.loadSettings()

        viewModel.updateApplicationRule(
            browser,
            bundleID: " COM.EXAMPLE.EDITOR ",
            displayName: "Duplicate",
            action: .record
        )

        XCTAssertEqual(Set(config.applicationRules.map(\.bundleID)), ["com.example.editor", "com.example.browser"])
        XCTAssertEqual(config.applicationRules.first(where: { $0.bundleID == "com.example.browser" }), browser)
        XCTAssertNotNil(viewModel.applicationRuleErrorMessage)
    }

    @MainActor
    func testApplicationRuleEditor_whenEditedIdentityIsInvalid_shouldKeepEditorAndPersistedRuleUnchanged() throws {
        let original = try ApplicationRule(
            bundleID: "com.example.editor",
            displayName: "Editor",
            action: .dontRecord
        )
        config.applicationRules = [original]
        let viewModel = makeViewModel()
        viewModel.loadSettings()
        viewModel.beginEditingApplicationRule(original)
        viewModel.applicationRuleBundleID = "not a bundle identifier"
        viewModel.applicationRuleDisplayName = "Invalid replacement"
        viewModel.applicationRuleAction = .record

        viewModel.addApplicationRuleFromFields()

        XCTAssertEqual(config.applicationRules, [original])
        XCTAssertEqual(viewModel.applicationRules, [original])
        XCTAssertEqual(viewModel.editingApplicationRuleID, original.bundleID)
        XCTAssertEqual(viewModel.applicationRuleBundleID, "not a bundle identifier")
        XCTAssertEqual(viewModel.applicationRuleDisplayName, "Invalid replacement")
        XCTAssertEqual(viewModel.applicationRuleAction, .record)
        XCTAssertNotNil(viewModel.applicationRuleErrorMessage)
    }

    @MainActor
    func testApplicationRuleEditor_whenEditingTargetBecomesStale_shouldAddCurrentFieldsAsNewRule() throws {
        let removed = try ApplicationRule(
            bundleID: "com.example.removed",
            displayName: "Removed",
            action: .dontRecord
        )
        config.applicationRules = [removed]
        let viewModel = makeViewModel()
        viewModel.loadSettings()
        viewModel.beginEditingApplicationRule(removed)
        viewModel.removeApplicationRule(removed)
        viewModel.applicationRuleBundleID = "com.example.replacement"
        viewModel.applicationRuleDisplayName = "Replacement"
        viewModel.applicationRuleAction = .record

        viewModel.addApplicationRuleFromFields()

        XCTAssertEqual(config.applicationRules.map(\.bundleID), ["com.example.replacement"])
        XCTAssertEqual(config.applicationRules.first?.displayName, "Replacement")
        XCTAssertEqual(config.applicationRules.first?.action, .record)
        XCTAssertNil(viewModel.editingApplicationRuleID)
        XCTAssertEqual(viewModel.applicationRuleBundleID, "")
        XCTAssertEqual(viewModel.applicationRuleDisplayName, "")
        XCTAssertNil(viewModel.applicationRuleErrorMessage)
    }

    @MainActor
    func testApplicationRuleCommands_whenRuleIsStale_shouldNotMutatePersistedRules() throws {
        let persisted = try ApplicationRule(
            bundleID: "com.example.persisted",
            displayName: "Persisted",
            action: .record
        )
        let stale = try ApplicationRule(
            bundleID: "com.example.stale",
            displayName: "Stale",
            action: .dontRecord
        )
        config.applicationRules = [persisted]
        let viewModel = makeViewModel()
        viewModel.loadSettings()

        viewModel.updateApplicationRule(
            stale,
            bundleID: "com.example.replacement",
            displayName: "Replacement",
            action: .dontRecord
        )
        viewModel.setApplicationRuleEnabled(stale, isEnabled: false)

        XCTAssertEqual(config.applicationRules, [persisted])
        XCTAssertEqual(viewModel.applicationRules, [persisted])
        XCTAssertNil(viewModel.applicationRuleErrorMessage)
    }

    @MainActor
    func testAddLastExternalApplicationToRules_shouldUsePreviouslyObservedExternalApplicationNotCurrentSelf() {
        let provider = SettingsStubSourceApplicationProvider(
            current: SourceApplication(name: "MacPasteHistory", bundleID: "com.peibin.MacPasteHistory"),
            lastExternal: SourceApplication(name: "External Editor", bundleID: "com.example.ExternalEditor")
        )
        let viewModel = makeViewModel(sourceApplicationProvider: provider)
        viewModel.applicationRuleAction = .dontRecord

        viewModel.addLastExternalApplicationToRules()

        XCTAssertEqual(config.applicationRules.map(\.bundleID), ["com.example.externaleditor"])
        XCTAssertEqual(config.applicationRules.first?.displayName, "External Editor")
        XCTAssertEqual(config.applicationRules.first?.action, .dontRecord)
    }

    @MainActor
    func testAddLastExternalApplicationToRules_whenUnavailable_shouldExposeActionableErrorAndKeepManualEntry() {
        let provider = SettingsStubSourceApplicationProvider(
            current: SourceApplication(name: "MacPasteHistory", bundleID: "com.peibin.MacPasteHistory"),
            lastExternal: nil
        )
        let viewModel = makeViewModel(sourceApplicationProvider: provider)
        viewModel.applicationRuleBundleID = "com.example.manual"

        viewModel.addLastExternalApplicationToRules()

        XCTAssertTrue(config.applicationRules.isEmpty)
        XCTAssertTrue(viewModel.applicationRules.isEmpty)
        XCTAssertNotNil(viewModel.applicationRuleErrorMessage)
        XCTAssertEqual(viewModel.applicationRuleBundleID, "com.example.manual")
    }

    @MainActor
    func testUpdateShortcut_whenValid_shouldPersistShortcut() {
        let shortcutManager = SettingsFakeShortcutRegistrationManager()
        let shortcutService = ShortcutService(config: config, registrationManager: shortcutManager)
        let viewModel = makeViewModel(shortcutService: shortcutService)
        let shortcut = ShortcutConfiguration(keyCode: 11, modifiers: 1_280)

        viewModel.updateShortcut(shortcut)

        XCTAssertEqual(config.shortcutConfiguration, shortcut)
        XCTAssertNil(viewModel.shortcutMessage)
    }

    @MainActor
    func testLoadSettings_whenPinnedSlotShortcutsAreUnset_shouldProjectNineDisabledPreferences() {
        let shortcutService = PinnedSlotShortcutService(
            registrationManager: SettingsFakeMultiShortcutRegistrationManager()
        )
        let viewModel = makeViewModel(pinnedSlotShortcutService: shortcutService)

        viewModel.loadSettings()

        XCTAssertEqual(viewModel.pinnedSlotShortcutPreferences.map(\.number.rawValue), Array(1...9))
        XCTAssertTrue(viewModel.pinnedSlotShortcutPreferences.allSatisfy { $0.isEnabled == false })
        XCTAssertTrue(viewModel.pinnedSlotShortcutPreferences.allSatisfy { $0.configuration == nil })
    }

    @MainActor
    func testUpdatePinnedSlotShortcut_whenRegistrationSucceeds_shouldPersistConfigurationAndRegisteredState() throws {
        let registrar = SettingsFakeMultiShortcutRegistrationManager()
        let shortcutService = PinnedSlotShortcutService(registrationManager: registrar)
        let viewModel = makeViewModel(pinnedSlotShortcutService: shortcutService)
        viewModel.loadSettings()
        let slot = try PinnedSlotNumber(validating: 3)
        let shortcut = ShortcutConfiguration(
            keyCode: UInt32(kVK_ANSI_3),
            modifiers: UInt32(cmdKey | optionKey)
        )

        viewModel.updatePinnedSlotShortcut(number: slot, configuration: shortcut, isEnabled: true)

        let persisted = try XCTUnwrap(
            UserDefaultsConfig(defaults: defaults).pinnedSlotShortcutPreferences.first { $0.number == slot }
        )
        XCTAssertEqual(persisted.configuration, shortcut)
        XCTAssertTrue(persisted.isEnabled)
        XCTAssertEqual(viewModel.pinnedSlotShortcutStates[slot], .registered(shortcut))
        XCTAssertNil(viewModel.pinnedSlotShortcutMessages[slot])
        XCTAssertEqual(registrar.registeredActions, [.pinnedSlot(slot)])
    }

    @MainActor
    func testUpdatePinnedSlotShortcut_whenOneSlotConflicts_shouldExposeOnlyThatSlotErrorAndKeepOthersRegistered() throws {
        let registrar = SettingsFakeMultiShortcutRegistrationManager()
        let first = try PinnedSlotNumber(validating: 1)
        let second = try PinnedSlotNumber(validating: 2)
        registrar.statusByAction[.pinnedSlot(second)] = OSStatus(eventHotKeyExistsErr)
        let shortcutService = PinnedSlotShortcutService(registrationManager: registrar)
        let viewModel = makeViewModel(pinnedSlotShortcutService: shortcutService)
        viewModel.loadSettings()
        let firstShortcut = ShortcutConfiguration(
            keyCode: UInt32(kVK_ANSI_1),
            modifiers: UInt32(cmdKey | optionKey)
        )
        let secondShortcut = ShortcutConfiguration(
            keyCode: UInt32(kVK_ANSI_2),
            modifiers: UInt32(cmdKey | optionKey)
        )

        viewModel.updatePinnedSlotShortcut(number: first, configuration: firstShortcut, isEnabled: true)
        viewModel.updatePinnedSlotShortcut(number: second, configuration: secondShortcut, isEnabled: true)

        XCTAssertEqual(viewModel.pinnedSlotShortcutStates[first], .registered(firstShortcut))
        XCTAssertEqual(
            viewModel.pinnedSlotShortcutStates[second],
            .conflict(secondShortcut, OSStatus(eventHotKeyExistsErr))
        )
        XCTAssertNil(viewModel.pinnedSlotShortcutMessages[first])
        let conflictMessage = try XCTUnwrap(viewModel.pinnedSlotShortcutMessages[second])
        XCTAssertFalse(conflictMessage.isEmpty)
        XCTAssertEqual(conflictMessage, L10n.string("pinned.shortcut.conflict"))
        XCTAssertFalse(conflictMessage.contains("clipboard"))
        XCTAssertTrue(registrar.activeActions.contains(.pinnedSlot(first)))
        XCTAssertFalse(registrar.activeActions.contains(.pinnedSlot(second)))
    }

    @MainActor
    func testDisablePinnedSlotShortcut_shouldPersistDisabledAndUnregisterOnlyThatSlot() throws {
        let registrar = SettingsFakeMultiShortcutRegistrationManager()
        let shortcutService = PinnedSlotShortcutService(registrationManager: registrar)
        let viewModel = makeViewModel(pinnedSlotShortcutService: shortcutService)
        viewModel.loadSettings()
        let first = try PinnedSlotNumber(validating: 1)
        let second = try PinnedSlotNumber(validating: 2)
        let firstShortcut = ShortcutConfiguration(keyCode: UInt32(kVK_ANSI_1), modifiers: UInt32(cmdKey))
        let secondShortcut = ShortcutConfiguration(keyCode: UInt32(kVK_ANSI_2), modifiers: UInt32(cmdKey))
        viewModel.updatePinnedSlotShortcut(number: first, configuration: firstShortcut, isEnabled: true)
        viewModel.updatePinnedSlotShortcut(number: second, configuration: secondShortcut, isEnabled: true)

        viewModel.updatePinnedSlotShortcut(number: first, configuration: firstShortcut, isEnabled: false)

        let reloaded = UserDefaultsConfig(defaults: defaults).pinnedSlotShortcutPreferences
        XCTAssertEqual(reloaded.first { $0.number == first }?.configuration, firstShortcut)
        XCTAssertEqual(reloaded.first { $0.number == first }?.isEnabled, false)
        XCTAssertEqual(reloaded.first { $0.number == second }?.isEnabled, true)
        XCTAssertEqual(registrar.unregisteredActions.last, .pinnedSlot(first))
        XCTAssertFalse(registrar.activeActions.contains(.pinnedSlot(first)))
        XCTAssertTrue(registrar.activeActions.contains(.pinnedSlot(second)))
        XCTAssertEqual(viewModel.pinnedSlotShortcutStates[first], .unregistered)
    }

    @MainActor
    func testChangePinnedSlotShortcutConfiguration_whenDisabled_shouldRemainDisabledAndNotRegister() throws {
        let registrar = SettingsFakeMultiShortcutRegistrationManager()
        let shortcutService = PinnedSlotShortcutService(registrationManager: registrar)
        let viewModel = makeViewModel(pinnedSlotShortcutService: shortcutService)
        viewModel.loadSettings()
        let slot = try PinnedSlotNumber(validating: 4)
        let shortcut = ShortcutConfiguration(
            keyCode: UInt32(kVK_ANSI_4),
            modifiers: UInt32(cmdKey | optionKey)
        )

        viewModel.updatePinnedSlotShortcutConfiguration(number: slot, configuration: shortcut)

        let persisted = try XCTUnwrap(
            UserDefaultsConfig(defaults: defaults).pinnedSlotShortcutPreferences.first { $0.number == slot }
        )
        XCTAssertEqual(persisted.configuration, shortcut)
        XCTAssertFalse(persisted.isEnabled)
        XCTAssertFalse(registrar.registeredActions.contains(.pinnedSlot(slot)))
        XCTAssertEqual(viewModel.pinnedSlotShortcutStates[slot], .unregistered)
    }

    @MainActor
    private func makeViewModel(
        shortcutService: ShortcutService? = nil,
        pinnedSlotShortcutService: PinnedSlotShortcutService? = nil,
        appearanceService: AppearanceService? = nil,
        sourceApplicationProvider: SourceApplicationProviding = SourceApplicationProvider(),
        accessibilityPermissionService: AccessibilityPermissionServing = AccessibilityPermissionService(),
        aiCredentialStore: AICredentialStoring = SettingsFakeAICredentialStore(),
        aiTokenUsageRepository: AITokenUsageRepository? = nil
    ) -> SettingsViewModel {
        let service = LoginItemService(manager: manager, config: config)
        let appPreferencesService = AppPreferencesService(config: config) { _ in true }
        return SettingsViewModel(
            config: config,
            loginItemService: service,
            appPreferencesService: appPreferencesService,
            appearanceService: appearanceService,
            shortcutService: shortcutService,
            pinnedSlotShortcutService: pinnedSlotShortcutService,
            sourceApplicationProvider: sourceApplicationProvider,
            accessibilityPermissionService: accessibilityPermissionService,
            aiCredentialStore: aiCredentialStore,
            aiTokenUsageRepository: aiTokenUsageRepository
        )
    }

    private var repositoryRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }
}

private final class SettingsFakeAICredentialStore: AICredentialStoring, @unchecked Sendable {
    var apiKey: String?
    func readAPIKey() throws -> String? { apiKey }
    func hasAPIKey() throws -> Bool { apiKey != nil }
    func saveAPIKey(_ apiKey: String) throws { self.apiKey = apiKey }
    func deleteAPIKey() throws { apiKey = nil }
}

private final class SettingsTokenUsageClientFake: DeepSeekClientProtocol, @unchecked Sendable {
    private let response: DeepSeekPolishingResult

    init(response: DeepSeekPolishingResult) {
        self.response = response
    }

    func polish(text: String, modelIdentifier: String, apiKey: String) async throws -> DeepSeekPolishingResult {
        response
    }
}

private final class SettingsFakeAccessibilityPermissionService: AccessibilityPermissionServing {
    var hasAccessibilityPermission: Bool
    private(set) var openSettingsCallCount = 0

    init(hasPermission: Bool) {
        hasAccessibilityPermission = hasPermission
    }

    func openSystemSettings() {
        openSettingsCallCount += 1
    }
}

private final class SettingsFakeLoginItemManager: LoginItemManaging {
    var registerCallCount = 0
    var unregisterCallCount = 0
    var errorToThrow: Error?

    func register() throws {
        registerCallCount += 1
        if let errorToThrow {
            throw errorToThrow
        }
    }

    func unregister() throws {
        unregisterCallCount += 1
        if let errorToThrow {
            throw errorToThrow
        }
    }
}

private enum SettingsLoginItemTestError: Error {
    case failed
}

private struct SettingsStubSourceApplicationProvider: SourceApplicationProviding {
    let current: SourceApplication
    let lastExternalApplication: SourceApplication?

    init(current: SourceApplication, lastExternal: SourceApplication?) {
        self.current = current
        self.lastExternalApplication = lastExternal
    }

    func currentSourceApplication() -> SourceApplication {
        current
    }
}

private final class SettingsFakeShortcutRegistrationManager: ShortcutRegistrationManaging {
    func register(keyCode: UInt32, modifiers: UInt32) -> OSStatus {
        noErr
    }

    func unregister() {}
}

private final class SettingsFakeMultiShortcutRegistrationManager: MultiShortcutRegistrationManaging {
    var eventHandler: ((GlobalShortcutAction) -> Void)?
    var statusByAction: [GlobalShortcutAction: OSStatus] = [:]
    private(set) var registeredActions: [GlobalShortcutAction] = []
    private(set) var unregisteredActions: [GlobalShortcutAction] = []
    private(set) var activeActions: Set<GlobalShortcutAction> = []

    func register(action: GlobalShortcutAction, configuration: ShortcutConfiguration) -> OSStatus {
        registeredActions.append(action)
        let status = statusByAction[action] ?? noErr
        if status == noErr {
            activeActions.insert(action)
        }
        return status
    }

    func unregister(action: GlobalShortcutAction) {
        unregisteredActions.append(action)
        activeActions.remove(action)
    }
}
