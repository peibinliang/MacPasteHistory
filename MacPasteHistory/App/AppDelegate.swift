import AppKit
import Combine
import SwiftUI

enum AppLaunchPolicy {
    static let appSupportOverrideEnvironmentKey = "MACPASTEHISTORY_APP_SUPPORT_DIR"
    static let openHistoryEnvironmentKey = "MACPASTEHISTORY_OPEN_HISTORY_ON_LAUNCH"
    static let userDefaultsSuiteEnvironmentKey = "MACPASTEHISTORY_USER_DEFAULTS_SUITE"
    private static let qaSuitePrefix = "com.peibin.MacPasteHistory.qa."

    static func shouldOpenHistory(environment: [String: String]) -> Bool {
        guard let appSupportPath = environment[appSupportOverrideEnvironmentKey],
              appSupportPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false,
              let requestedValue = environment[openHistoryEnvironmentKey]?.lowercased() else {
            return false
        }
        return ["1", "true", "yes"].contains(requestedValue)
    }

    static func isolatedUserDefaultsSuiteName(environment: [String: String]) -> String? {
        guard let appSupportPath = environment[appSupportOverrideEnvironmentKey],
              appSupportPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false,
              let suiteName = environment[userDefaultsSuiteEnvironmentKey],
              suiteName.hasPrefix(qaSuitePrefix),
              suiteName.count <= 255,
              suiteName.range(of: #"^[A-Za-z0-9.-]+$"#, options: .regularExpression) != nil else {
            return nil
        }
        return suiteName
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private static let xctestConfigurationEnvironmentKey = "XCTestConfigurationFilePath"

    private let logger = Logger(category: "AppDelegate")
    private lazy var applicationSupportService = ApplicationSupportService(
        applicationSupportOverrideURL: Self.applicationSupportOverrideURL()
    )
    private let restorationState = ClipboardRestorationState()
    private let persistenceMaintenanceCoordinator = PersistenceMaintenanceCoordinator()
    private lazy var databaseInitializer = DatabaseInitializer(
        applicationSupportService: applicationSupportService,
        logger: Logger(category: "DatabaseInitializer")
    )
    private var statusItem: NSStatusItem?
    private var mainWindowController: NSWindowController?
    private var settingsWindowController: NSWindowController?
    private var historyViewModel: ClipboardHistoryViewModel?
    private var contentActionViewModel: ContentActionPanelViewModel?
    private var pinnedSlotsViewModel: PinnedSlotsViewModel?
    private var settingsViewModel: SettingsViewModel?
    private let pasteTarget = DynamicPasteTarget()
    private var clipboardHistoryRepository: ClipboardHistoryRepository?
    private var ftsIndexHealthService: FTSIndexHealthService?
    private var historyTagRepository: HistoryTagRepository?
    private var smartCollectionRepository: SmartCollectionRepository?
    private var pinnedSlotRepository: PinnedSlotRepository?
    private var pinnedSlotImageStorage: PinnedSlotImageStorage?
    private var clipboardWriter: ClipboardWriter?
    private var imageStorageService: ImageStorageService?
    private var clipboardMonitor: ClipboardMonitor?
    private var searchCoordinator: SearchCoordinator?
    private var aiTokenUsageRepository: AITokenUsageRepository?
    private var clearDataCancellable: AnyCancellable?
    private let shortcutService: ShortcutService
    private var shortcutCancellable: AnyCancellable?
    private var pinnedSlotShortcutRuntime: PinnedSlotShortcutRuntime?
    private lazy var pinnedSlotShortcutService = PinnedSlotShortcutService(
        registrationManager: CarbonMultiShortcutRegistrationManager()
    )
    private lazy var inlineAIPolishShortcutService = InlineAIPolishShortcutService(
        config: UserDefaultsConfig(),
        descriptor: .polish
    )
    private lazy var inlineAITranslateShortcutService = InlineAIPolishShortcutService(
        config: UserDefaultsConfig(),
        descriptor: .translate
    )
    private lazy var screenshotWorkbenchShortcutService = InlineAIPolishShortcutService(
        config: UserDefaultsConfig(),
        descriptor: .screenshotWorkbench
    )
    private lazy var screenshotOCRShortcutService = InlineAIPolishShortcutService(
        config: UserDefaultsConfig(),
        descriptor: .screenshotOCR
    )
    private lazy var screenshotTranslateShortcutService = InlineAIPolishShortcutService(
        config: UserDefaultsConfig(),
        descriptor: .screenshotTranslate
    )
    private lazy var screenshotScrollingShortcutService = InlineAIPolishShortcutService(
        config: UserDefaultsConfig(),
        descriptor: .screenshotScrolling
    )
    private lazy var inlinePolishHUDController = InlinePolishHUDController()
    private lazy var screenshotWorkbenchWindowController = ScreenshotWorkbenchWindowController()
    private lazy var scrollingCaptureSessionController = ScrollingCaptureSessionController()
    private var pinnedScreenshotManager: PinnedScreenshotManager?
    private var inlineAIPolishCoordinator: InlineAIPolishCoordinator?
    private var screenshotWorkbenchCoordinator: ScreenshotWorkbenchCoordinator?
    private var workspaceActivationCancellable: AnyCancellable?
    private var lastExternalApplication: NSRunningApplication?
    private let sourceApplicationProvider = SourceApplicationProvider()
    private let appPreferencesService = AppPreferencesService()
    private let appearanceService = AppearanceService()
    private let accessibilityPermissionService: AccessibilityPermissionService
    private let screenRecordingPermissionService = ScreenRecordingPermissionService()
    private lazy var updateService = UpdateService(driver: SparkleUpdateDriver())

    override init() {
        shortcutService = Self.makeRuntimeShortcutService()
        accessibilityPermissionService = AccessibilityPermissionService()
        super.init()
    }

    init(shortcutService: ShortcutService) {
        self.shortcutService = shortcutService
        accessibilityPermissionService = AccessibilityPermissionService()
        super.init()
    }

    static func makeRuntimeShortcutService(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> ShortcutService {
        let config = UserDefaultsConfig(environment: environment)
        if config.isIsolatedQASession {
            return ShortcutService(
                config: config,
                registrationManager: IsolatedQAShortcutRegistrationManager()
            )
        }
        return ShortcutService(config: config)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        LanguageManager(defaults: UserDefaultsConfig().backingDefaults).applyCurrentLanguage()
        configureApplication()
        initializeLocalStorage()
        guard Self.isRunningUnderXCTest == false else {
            return
        }
        createStatusItem()
        setupPasteTargetTracking()
        clipboardMonitor?.start()
        setupClearDataObserver()
        setupShortcut()
        if AppLaunchPolicy.shouldOpenHistory(environment: ProcessInfo.processInfo.environment) {
            openMainPanel()
        }
    }

    private static func applicationSupportOverrideURL() -> URL? {
        let processInfo = ProcessInfo.processInfo
        if let path = processInfo.environment[AppLaunchPolicy.appSupportOverrideEnvironmentKey],
           path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        guard isRunningUnderXCTest else {
            return nil
        }
        return FileManager.default.temporaryDirectory
            .appendingPathComponent("MacPasteHistory-XCTest-\(processInfo.processIdentifier)", isDirectory: true)
    }

    private static var isRunningUnderXCTest: Bool {
        ProcessInfo.processInfo.environment[xctestConfigurationEnvironmentKey] != nil
    }

    private func setupClearDataObserver() {
        clearDataCancellable = NotificationCenter.default
            .publisher(for: .clearAllDataRequested)
            .sink { [weak self] _ in
                self?.handleClearAllData()
            }
    }

    private func setupShortcut() {
        shortcutService.registerConfiguredShortcut()
        shortcutCancellable = NotificationCenter.default
            .publisher(for: .globalShortcutPressed)
            .sink { [weak self] _ in
                self?.openMainPanel()
            }

        let runtime = PinnedSlotShortcutRuntime(
            shortcutService: pinnedSlotShortcutService,
            reuseSlot: { [weak self] number in self?.reusePinnedSlotFromGlobalShortcut(number) }
        )
        runtime.start(preferences: UserDefaultsConfig().pinnedSlotShortcutPreferences)
        pinnedSlotShortcutRuntime = runtime

        inlineAIPolishShortcutService.onShortcutTriggered = { [weak self] in
            self?.triggerInlineAIPolishFromShortcut()
        }
        inlineAIPolishShortcutService.syncWithConfiguration()

        inlineAITranslateShortcutService.onShortcutTriggered = { [weak self] in
            self?.triggerInlineAITranslateFromShortcut()
        }
        inlineAITranslateShortcutService.syncWithConfiguration()

        screenshotWorkbenchShortcutService.onShortcutTriggered = { [weak self] in
            self?.triggerScreenshotWorkbenchFromShortcut()
        }
        screenshotWorkbenchShortcutService.syncWithConfiguration()

        screenshotOCRShortcutService.onShortcutTriggered = { [weak self] in
            self?.triggerScreenshotOCRFromShortcut()
        }
        screenshotOCRShortcutService.syncWithConfiguration()

        screenshotTranslateShortcutService.onShortcutTriggered = { [weak self] in
            self?.triggerScreenshotTranslateFromShortcut()
        }
        screenshotTranslateShortcutService.syncWithConfiguration()

        screenshotScrollingShortcutService.onShortcutTriggered = { [weak self] in
            self?.triggerScreenshotScrollingFromShortcut()
        }
        screenshotScrollingShortcutService.syncWithConfiguration()
    }

    private func triggerScreenshotWorkbenchFromShortcut() {
        let coordinator = screenshotWorkbenchCoordinator ?? makeScreenshotWorkbenchCoordinator()
        screenshotWorkbenchCoordinator = coordinator
        coordinator.triggerWorkbenchFromShortcut()
    }

    private func triggerScreenshotOCRFromShortcut() {
        let coordinator = screenshotWorkbenchCoordinator ?? makeScreenshotWorkbenchCoordinator()
        screenshotWorkbenchCoordinator = coordinator
        coordinator.triggerDirectOCRFromShortcut()
    }

    private func triggerScreenshotTranslateFromShortcut() {
        let coordinator = screenshotWorkbenchCoordinator ?? makeScreenshotWorkbenchCoordinator()
        screenshotWorkbenchCoordinator = coordinator
        coordinator.triggerDirectTranslateFromShortcut()
    }

    private func triggerScreenshotScrollingFromShortcut() {
        let coordinator = screenshotWorkbenchCoordinator ?? makeScreenshotWorkbenchCoordinator()
        screenshotWorkbenchCoordinator = coordinator
        coordinator.triggerDirectScrollingFromShortcut()
    }

    private func makeScreenshotWorkbenchCoordinator() -> ScreenshotWorkbenchCoordinator {
        let config = UserDefaultsConfig()
        let translationService = AITextTranslationService(
            config: config,
            usageRepository: aiTokenUsageRepository
        )
        let clipboardBridge = SystemScreenshotClipboardBridge(
            onDidWriteToPasteboard: { [weak self] in
                self?.clipboardMonitor?.pollOnce()
            }
        )
        let pinner = pinnedScreenshotManager ?? PinnedScreenshotManager(
            clipboardBridge: clipboardBridge,
            hudPresenter: inlinePolishHUDController
        )
        pinnedScreenshotManager = pinner
        return ScreenshotWorkbenchCoordinator(
            screenRecordingPermissionService: screenRecordingPermissionService,
            accessibilityPermissionService: accessibilityPermissionService,
            translationService: translationService,
            credentialStore: LocalFileAICredentialStore(),
            clipboardBridge: clipboardBridge,
            pinner: pinner,
            scrollingCaptureController: scrollingCaptureSessionController,
            presenter: screenshotWorkbenchWindowController,
            hudPresenter: inlinePolishHUDController,
            openSettingsHandler: { [weak self] in
                self?.openSettings()
            }
        )
    }

    private func triggerInlineAIPolishFromShortcut() {
        let coordinator = inlineAIPolishCoordinator ?? makeInlineAIPolishCoordinator()
        inlineAIPolishCoordinator = coordinator
        coordinator.triggerFromShortcut()
    }

    private func triggerInlineAITranslateFromShortcut() {
        let coordinator = inlineAIPolishCoordinator ?? makeInlineAIPolishCoordinator()
        inlineAIPolishCoordinator = coordinator
        coordinator.triggerTranslateFromShortcut()
    }

    private func makeInlineAIPolishCoordinator() -> InlineAIPolishCoordinator {
        let snapshotter = PasteboardSnapshotter()
        let reader = SelectedTextReader(snapshotter: snapshotter)
        let config = UserDefaultsConfig()
        let polishingService = AITextPolishingService(
            config: config,
            usageRepository: aiTokenUsageRepository
        )
        let translationService = AITextTranslationService(
            config: config,
            usageRepository: aiTokenUsageRepository
        )
        return InlineAIPolishCoordinator(
            selectedTextReader: reader,
            snapshotter: snapshotter,
            restorationState: restorationState,
            polishingService: polishingService,
            translationService: translationService,
            credentialStore: LocalFileAICredentialStore(),
            accessibilityPermissionService: accessibilityPermissionService,
            pasteSender: PasteCommandService(),
            hudPresenter: inlinePolishHUDController,
            openSettingsHandler: { [weak self] in
                self?.openSettings()
            }
        )
    }

    private func reusePinnedSlotFromGlobalShortcut(_ number: PinnedSlotNumber) {
        guard let repository = clipboardHistoryRepository,
              let writer = clipboardWriter,
              let pinnedViewModel = pinnedSlotsViewModel ?? makePinnedSlotsViewModel() else {
            logger.error("Cannot reuse Pinned Slot before local storage is initialized")
            return
        }
        let viewModel = historyViewModel ?? ClipboardHistoryViewModel(
            repository: repository,
            writer: writer,
            tagRepository: historyTagRepository,
            imageStorageService: imageStorageService,
            searchCoordinator: searchCoordinator,
            smartCollectionRepository: smartCollectionRepository,
            historySnapshotLoader: DatabaseHistoryListSnapshotLoader(databaseURL: repository.databaseURL)
        )
        let coordinator = makePasteCoordinator(
            viewModel: viewModel,
            target: currentPasteTargetApplication().map(RunningApplicationPasteTarget.init(application:))
        )
        Task {
            do {
                let request = try await pinnedViewModel.pasteRequest(for: number)
                _ = await coordinator.paste(request)
            } catch {
                logger.error("Configured Pinned Slot is unavailable")
            }
        }
    }

    private func setupPasteTargetTracking() {
        rememberExternalApplication(NSWorkspace.shared.frontmostApplication)
        workspaceActivationCancellable = NSWorkspace.shared.notificationCenter
            .publisher(for: NSWorkspace.didActivateApplicationNotification)
            .sink { [weak self] notification in
                let application = notification.userInfo?[NSWorkspace.applicationUserInfoKey]
                    as? NSRunningApplication
                self?.rememberExternalApplication(application)
            }
    }

    private func rememberExternalApplication(_ application: NSRunningApplication?) {
        guard application?.bundleIdentifier != Bundle.main.bundleIdentifier else {
            return
        }
        lastExternalApplication = application
        sourceApplicationProvider.rememberExternalApplication(SourceApplication(
            name: application?.localizedName,
            bundleID: application?.bundleIdentifier
        ))
    }

    private func handleClearAllData() {
        guard let repository = clipboardHistoryRepository,
              let imageStorageService else {
            return
        }
        do {
            try ClipboardDataClearService(
                repository: repository,
                imageStorageService: imageStorageService,
                aiTokenUsageRepository: aiTokenUsageRepository,
                pinnedSlotDataDeleter: pinnedSlotRepository.flatMap { pinnedRepository in
                    pinnedSlotImageStorage.map { imageStorage in
                        PinnedSlotDataClearService(
                            repository: pinnedRepository,
                            imageStorage: imageStorage
                        )
                    }
                }
            ).clearAllData()
            PreviewImageCache.shared.removeAll()
            historyViewModel?.loadHistory()
            historyViewModel?.loadSmartCollections()
            if let pinnedSlotsViewModel {
                Task { await pinnedSlotsViewModel.load() }
            }
            logger.info("All clipboard data cleared")
        } catch {
            logger.error("Failed to clear all data: \(error.localizedDescription)")
        }
    }

    private func configureApplication() {
        appPreferencesService.applyDockIconPreference()
        appearanceService.applyCurrentAppearance()
    }

    private func createStatusItem() {
        let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let statusIcon = NSImage(named: "StatusBarIcon") ?? NSImage(
            systemSymbolName: "doc.on.clipboard",
            accessibilityDescription: AppBrand.displayName
        )
        statusIcon?.isTemplate = true
        statusItem.button?.image = statusIcon
        statusItem.button?.toolTip = AppBrand.displayName
        statusItem.button?.target = self
        statusItem.button?.action = #selector(openMainPanel)
        statusItem.menu = createStatusMenu()
        self.statusItem = statusItem
    }

    private func createStatusMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: L10n.string("Open History"), action: #selector(openMainPanel), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: L10n.string("Settings"), action: #selector(openSettings), keyEquivalent: ","))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: L10n.string("Quit"), action: #selector(quitApplication), keyEquivalent: "q"))
        menu.items.forEach { item in
            item.target = self
        }
        return menu
    }

    private func initializeLocalStorage() {
        do {
            try applicationSupportService.createRequiredDirectories()
            try databaseInitializer.initializeDatabase()
            guard let database = databaseInitializer.currentDatabase() else {
                logger.error("Database connection unavailable after initialization")
                return
            }
            let repository = ClipboardHistoryRepository(
                database: database,
                maintenanceCoordinator: persistenceMaintenanceCoordinator
            )
            ftsIndexHealthService = FTSIndexHealthService(
                databaseURL: try applicationSupportService.databaseURL,
                maintenanceCoordinator: persistenceMaintenanceCoordinator
            )
            let writer = ClipboardWriter(restorationState: restorationState)
            let imageStorageService = ImageStorageService(
                imagesDirectory: try applicationSupportService.imagesURL,
                thumbnailsDirectory: try applicationSupportService.thumbnailsURL,
                maxImageSizeInBytesProvider: { UserDefaultsConfig().maxImageSizeInBytes }
            )
            let cleanupService = DataCleanupService(
                repository: repository,
                imageStorageService: imageStorageService,
                captureEventAggregationService: CaptureEventAggregationService(
                    repository: repository,
                    preferences: makeCaptureEventAggregationPreferences()
                )
            )
            clipboardHistoryRepository = repository
            historyTagRepository = HistoryTagRepository(database: database)
            smartCollectionRepository = SmartCollectionRepository(database: database)
            let pinnedRepository = PinnedSlotRepository(database: database)
            let pinnedImageStorage = PinnedSlotImageStorage(
                rootDirectory: try applicationSupportService.pinnedSlotsURL,
                sourcePolicy: PinnedSlotImageSourcePolicy(
                    historyImagesDirectory: try applicationSupportService.imagesURL,
                    historyThumbnailsDirectory: try applicationSupportService.thumbnailsURL
                ),
                maxImageSizeInBytesProvider: { UserDefaultsConfig().maxImageSizeInBytes }
            )
            try pinnedImageStorage.prepareDirectories()
            pinnedSlotRepository = pinnedRepository
            pinnedSlotImageStorage = pinnedImageStorage
            aiTokenUsageRepository = AITokenUsageRepository(database: database)
            clipboardWriter = writer
            self.imageStorageService = imageStorageService
            clipboardMonitor = ClipboardMonitor(
                repository: repository,
                imageStorageService: imageStorageService,
                sourceApplicationProvider: sourceApplicationProvider,
                restorationState: restorationState,
                periodicCleanupHandler: {
                    cleanupService.performStartupCleanup()
                }
            )
            searchCoordinator = SearchCoordinator(
                recallProvider: SearchCandidateProvider(
                    databaseURL: try applicationSupportService.databaseURL,
                    searchV2Capability: databaseInitializer.searchV2Capability
                )
            )
            logger.info("Local storage initialized")

            // Perform data cleanup on startup (expired records, count limits, storage caps)
            cleanupService.performStartupCleanup()
            startStorageReconciliation()
        } catch {
            logger.error("Local storage initialization failed: \(error.localizedDescription)")
        }
    }

    private func startStorageReconciliation() {
        do {
            let databaseURL = try applicationSupportService.databaseURL
            let imagesURL = try applicationSupportService.imagesURL
            let thumbnailsURL = try applicationSupportService.thumbnailsURL
            let temporaryURL = try applicationSupportService.reconciliationTemporaryURL
            DispatchQueue.global(qos: .utility).async {
                let reconciliationLogger = Logger(category: "StorageReconciliation")
                do {
                    let database = try DatabaseConnection(databaseURL: databaseURL, mode: .readOnly)
                    defer { try? database.close() }
                    let report = StorageReconciliationService(
                        repository: ClipboardHistoryRepository(database: database),
                        imagesDirectory: imagesURL,
                        thumbnailsDirectory: thumbnailsURL,
                        temporaryDirectory: temporaryURL
                    ).reconcile()
                    let issueCount = report.issueCounts.values.reduce(0, +)
                    reconciliationLogger.info(
                        "Storage reconciliation completed, issues: \(issueCount), "
                            + "planned: \(report.plannedActionCount), "
                            + "completed: \(report.completedActionCount), failed: \(report.failedActionCount)"
                    )
                } catch {
                    reconciliationLogger.error("Storage reconciliation could not start")
                }
            }
        } catch {
            logger.error("Storage reconciliation paths unavailable")
        }
    }

    @objc private func openMainPanel() {
        guard let clipboardHistoryRepository, let clipboardWriter else {
            logger.error("Cannot open history before local storage is initialized")
            return
        }
        if let existingController = mainWindowController,
           let existingPanel = existingController.window as? HistoryPanelWindow,
           existingPanel.isVisible,
           existingPanel.attachedSheet != nil {
            existingPanel.makeKeyAndOrderFront(nil)
            return
        }

        pasteTarget.application = currentPasteTargetApplication()
        guard let pinnedViewModel = pinnedSlotsViewModel ?? makePinnedSlotsViewModel() else {
            logger.error("Cannot open history before Pinned Slots storage is initialized")
            return
        }
        pinnedSlotsViewModel = pinnedViewModel

        let isReusingPanel = mainWindowController != nil
        let viewModel = historyViewModel ?? ClipboardHistoryViewModel(
            repository: clipboardHistoryRepository,
            writer: clipboardWriter,
            tagRepository: historyTagRepository,
            imageStorageService: imageStorageService,
            searchCoordinator: searchCoordinator,
            smartCollectionRepository: smartCollectionRepository,
            historySnapshotLoader: DatabaseHistoryListSnapshotLoader(
                databaseURL: clipboardHistoryRepository.databaseURL
            )
        )
        historyViewModel = viewModel

        let actionViewModel = contentActionViewModel ?? makeContentActionViewModel()
        contentActionViewModel = actionViewModel

        let controller = mainWindowController ?? createHistoryPanelController(
            viewModel: viewModel,
            actionViewModel: actionViewModel,
            pinnedViewModel: pinnedViewModel,
            pasteCoordinator: makePasteCoordinator(
                viewModel: viewModel,
                target: pasteTarget
            )
        )
        mainWindowController = controller
        if isReusingPanel {
            viewModel.loadSmartCollections()
            Task { await pinnedViewModel.load() }
        }
        viewModel.setPanelVisible(true)
        showHistoryPanel(controller)
    }

    private func currentPasteTargetApplication() -> NSRunningApplication? {
        let frontmostApplication = NSWorkspace.shared.frontmostApplication
        let preferredBundleIdentifier = PasteTargetPolicy.preferredBundleIdentifier(
            frontmostBundleIdentifier: frontmostApplication?.bundleIdentifier,
            lastExternalBundleIdentifier: lastExternalApplication?.bundleIdentifier,
            ownBundleIdentifier: Bundle.main.bundleIdentifier
        )

        if frontmostApplication?.bundleIdentifier == preferredBundleIdentifier {
            rememberExternalApplication(frontmostApplication)
            return frontmostApplication
        }
        return lastExternalApplication?.bundleIdentifier == preferredBundleIdentifier
            ? lastExternalApplication
            : nil
    }

    func makeSettingsViewModel(
        config: UserDefaultsConfig = UserDefaultsConfig()
    ) -> SettingsViewModel {
        SettingsViewModel(
            config: config,
            loginItemService: makeLoginItemService(config: config),
            languageManager: LanguageManager(defaults: config.backingDefaults),
            appearanceService: AppearanceService(config: config),
            shortcutService: makeSettingsShortcutService(config: config),
            pinnedSlotShortcutService: pinnedSlotShortcutService,
            inlineAIPolishShortcutService: makeSettingsInlineAIPolishShortcutService(config: config),
            inlineAITranslateShortcutService: makeSettingsInlineAITranslateShortcutService(config: config),
            screenshotWorkbenchShortcutService: makeSettingsScreenshotShortcutService(
                config: config,
                descriptor: .screenshotWorkbench,
                runtimeService: screenshotWorkbenchShortcutService
            ),
            screenshotOCRShortcutService: makeSettingsScreenshotShortcutService(
                config: config,
                descriptor: .screenshotOCR,
                runtimeService: screenshotOCRShortcutService
            ),
            screenshotTranslateShortcutService: makeSettingsScreenshotShortcutService(
                config: config,
                descriptor: .screenshotTranslate,
                runtimeService: screenshotTranslateShortcutService
            ),
            screenshotScrollingShortcutService: makeSettingsScreenshotShortcutService(
                config: config,
                descriptor: .screenshotScrolling,
                runtimeService: screenshotScrollingShortcutService
            ),
            sourceApplicationProvider: sourceApplicationProvider,
            accessibilityPermissionService: accessibilityPermissionService,
            screenRecordingPermissionService: screenRecordingPermissionService,
            aiCredentialStore: LocalFileAICredentialStore(),
            aiTokenUsageRepository: aiTokenUsageRepository
        )
    }

    func makeLoginItemService(config: UserDefaultsConfig = UserDefaultsConfig()) -> LoginItemService {
        if config.isIsolatedQASession {
            return LoginItemService(manager: IsolatedQALoginItemManager(), config: config)
        }
        return LoginItemService(manager: SystemLoginItemManager(), config: config)
    }

    func makeSettingsShortcutService(config: UserDefaultsConfig = UserDefaultsConfig()) -> ShortcutService {
        if config.isIsolatedQASession {
            return ShortcutService(
                config: config,
                registrationManager: IsolatedQAShortcutRegistrationManager()
            )
        }
        return shortcutService
    }

    func makeSettingsInlineAIPolishShortcutService(
        config: UserDefaultsConfig = UserDefaultsConfig()
    ) -> InlineAIPolishShortcutService {
        if config.isIsolatedQASession {
            return InlineAIPolishShortcutService(config: config, descriptor: .polish)
        }
        return inlineAIPolishShortcutService
    }

    func makeSettingsInlineAITranslateShortcutService(
        config: UserDefaultsConfig = UserDefaultsConfig()
    ) -> InlineAIPolishShortcutService {
        if config.isIsolatedQASession {
            return InlineAIPolishShortcutService(config: config, descriptor: .translate)
        }
        return inlineAITranslateShortcutService
    }

    func makeSettingsScreenshotShortcutService(
        config: UserDefaultsConfig = UserDefaultsConfig(),
        descriptor: InlineAIShortcutDescriptor,
        runtimeService: InlineAIPolishShortcutService
    ) -> InlineAIPolishShortcutService {
        if config.isIsolatedQASession {
            return InlineAIPolishShortcutService(config: config, descriptor: descriptor)
        }
        return runtimeService
    }

    func makeCaptureEventAggregationPreferences(
        config: UserDefaultsConfig = UserDefaultsConfig()
    ) -> CaptureEventAggregationPreferences {
        CaptureEventAggregationPreferences(defaults: config.backingDefaults)
    }

    func makeUpdateService() -> UpdateService {
        updateService
    }

    private func makeContentActionViewModel() -> ContentActionPanelViewModel {
        let config = UserDefaultsConfig()
        let polishingAction = AITextPolishingAction(
            service: AITextPolishingService(
                config: config,
                usageRepository: aiTokenUsageRepository
            )
        )
        let translationAction = AITextTranslationAction(
            service: AITextTranslationService(
                config: config,
                usageRepository: aiTokenUsageRepository
            )
        )
        let registry = ContentActionRegistry(
            actions: ContentActionRegistry.defaultActions + [polishingAction, translationAction]
        )
        return ContentActionPanelViewModel(registry: registry, config: config)
    }

    @objc private func openSettings() {
        let viewModel = settingsViewModel ?? makeSettingsViewModel()
        settingsViewModel = viewModel
        let controller = settingsWindowController ?? createWindowController(
            title: L10n.string("Settings"),
            rootView: SettingsView(
                viewModel: viewModel,
                updateService: makeUpdateService()
            ),
            size: NSSize(width: 720, height: 560)
        )
        settingsWindowController = controller
        showWindow(controller)
    }

    @objc private func quitApplication() {
        scrollingCaptureSessionController.cancelActiveSession()
        pinnedScreenshotManager?.closeAllPinnedScreenshots()
        clipboardMonitor?.stop()
        NSApp.terminate(nil)
    }

    private func createWindowController<Content: View>(
        title: String,
        rootView: Content,
        size: NSSize
    ) -> NSWindowController {
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = title
        window.center()
        window.contentView = NSHostingView(rootView: rootView)
        return NSWindowController(window: window)
    }

    private func createHistoryPanelController(
        viewModel: ClipboardHistoryViewModel,
        actionViewModel: ContentActionPanelViewModel,
        pinnedViewModel: PinnedSlotsViewModel,
        pasteCoordinator: PasteCoordinator
    ) -> NSWindowController {
        let panel = HistoryPanelWindow(
            contentRect: NSRect(origin: .zero, size: HistoryPanelWindow.defaultSize)
        )
        panel.onDidOrderOut = { [weak viewModel] in
            viewModel?.setPanelVisible(false)
        }
        panel.contentView = NSHostingView(
            rootView: MainPanelView(
                viewModel: viewModel,
                accessibilityPermissionService: accessibilityPermissionService,
                actionViewModel: actionViewModel,
                pinnedViewModel: pinnedViewModel,
                pasteCoordinator: pasteCoordinator,
                historyRepository: clipboardHistoryRepository,
                tagRepository: historyTagRepository,
                dismissAction: { [weak panel] in
                    panel?.orderOut(nil)
                },
                openSettingsAction: { [weak self] in
                    self?.openSettings()
                }
            )
        )
        return NSWindowController(window: panel)
    }

    private func makePasteCoordinator(
        viewModel: ClipboardHistoryViewModel,
        target: (any PasteTargetActivating)?
    ) -> PasteCoordinator {
        let usageRecorder: any PasteUsageRecording
        if let clipboardHistoryRepository, let pinnedSlotRepository {
            usageRecorder = PasteUsageRouter(
                historyRepository: clipboardHistoryRepository,
                pinnedSlotRepository: pinnedSlotRepository
            )
        } else {
            usageRecorder = HistoryPasteUsageRecorder(viewModel: viewModel)
        }
        return PasteCoordinator(
            writer: viewModel,
            readinessProvider: AutomaticPastePolicy(
                accessibilityPermissionService: accessibilityPermissionService
            ),
            target: target,
            commandDispatcher: PasteCommandService(),
            usageRecorder: usageRecorder
        )
    }

    private func makePinnedSlotsViewModel() -> PinnedSlotsViewModel? {
        guard let repository = pinnedSlotRepository,
              let imageStorage = pinnedSlotImageStorage,
              let pinnedSlotsURL = try? applicationSupportService.pinnedSlotsURL else {
            return nil
        }
        return PinnedSlotsViewModel(
            repository: repository,
            imageAssignmentService: PinnedSlotImageAssignmentService(
                repository: repository,
                imageStorage: imageStorage
            ),
            requestFactory: PinnedSlotPasteRequestFactory(
                repository: repository,
                managedAssetsDirectory: pinnedSlotsURL.appendingPathComponent("assets", isDirectory: true)
            )
        )
    }

    private func showHistoryPanel(_ controller: NSWindowController) {
        guard let panel = controller.window as? HistoryPanelWindow else {
            return
        }
        panel.resizeForActiveScreen()
        panel.positionOnActiveScreen()
        controller.showWindow(nil)
        panel.makeKeyAndOrderFront(nil)
    }

    private func showWindow(_ controller: NSWindowController) {
        NSRunningApplication.current.activate(options: [.activateAllWindows])
        NSApp.activate()
        controller.showWindow(nil)
        controller.window?.orderFrontRegardless()
        controller.window?.makeKeyAndOrderFront(nil)
    }
}
