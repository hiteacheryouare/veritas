import AppKit
import VeritasCore
import VeritasDesign
import VeritasKit

/// Where a window gets its budgets from, and whether file panels are skipped.
/// Only debug builds read the UI-test launch arguments.
enum LaunchEnvironment {
	static func library() -> any BudgetLibrary {
		#if DEBUG
		if let stub = StubLaunch.current {
			return stub.library
		}
		if RealCoreLaunch.isOn {
			return CoreBudgetLibrary(workingCopies: RealCoreLaunch.workingCopiesDirectory)
		}
		#endif
		return CoreBudgetLibrary()
	}

	/// One for every window: a budget's settings can move while another window
	/// has it open, and the store keeps its backup folder's sandbox access.
	static let localSettings: any LocalBudgetSettings = makeLocalSettings()

	private static func makeLocalSettings() -> any LocalBudgetSettings {
		#if DEBUG
		if StubLaunch.current != nil || RealCoreLaunch.isOn {
			let settings = InMemoryBudgetSettings()
			if !UserDefaults.standard.bool(forKey: "VeritasStubNoBackupFolder") {
				try? settings.rememberBackupFolder(RealCoreLaunch.isOn ? RealCoreLaunch.backupsDirectory : StubLaunch.backupFolder)
			}
			return settings
		}
		#endif
		return BookmarkedBudgetSettings()
	}

	/// `-VeritasStubSharedBridge YES`: the stub shares through the real
	/// folder, to check the sandbox lets the app in.
	private static var stubUsesSharedBridge: Bool {
		UserDefaults.standard.bool(forKey: "VeritasStubSharedBridge")
	}

	/// The stub's folder in the real shared folder goes when the app quits.
	/// A UI test that kills the app skips that, so every stub launch clears
	/// what an earlier run left, whether or not it shares the folder itself.
	@MainActor static func prepareStubBridge() {
		#if DEBUG
		guard !hasStubBridgeCleanup else { return }
		hasStubBridgeCleanup = true
		let root = BridgeModel.sharedRoot
		// Debug builds wrote straight into the Release folder until 2026-12-21.
		let releaseRoot = root?.deletingLastPathComponent().deletingLastPathComponent().appending(path: "bridge", directoryHint: .isDirectory)
		_ = removeLeftoverStubBridge(isStub: StubLaunch.current != nil, root: releaseRoot)
		guard removeLeftoverStubBridge(isStub: StubLaunch.current != nil, root: root), stubUsesSharedBridge else { return }
		NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: nil) { _ in
			_ = removeLeftoverStubBridge(isStub: true, root: root)
		}
		#endif
	}

	#if DEBUG
	/// True for a stub launch, which is the only kind that touches the stub's folder.
	static func removeLeftoverStubBridge(isStub: Bool, root: URL?) -> Bool {
		guard isStub else { return false }
		if let folder = root?.appending(path: StubProposals.budgetId, directoryHint: .isDirectory) {
			try? FileManager.default.removeItem(at: folder)
		}
		return true
	}

	@MainActor private static var hasStubBridgeCleanup = false
	#endif

	/// The folder AI apps read budgets from. UI tests get a scratch one, so
	/// they never touch the shared folder.
	static var bridgeRoot: URL? {
		#if DEBUG
		if StubLaunch.current != nil || RealCoreLaunch.isOn {
			return stubUsesSharedBridge ? BridgeModel.sharedRoot : RealCoreLaunch.bridgeDirectory
		}
		#endif
		return BridgeModel.sharedRoot
	}

	/// The stub names the installed app's helper, so screenshots never show a build's own path.
	static var bridgeHelper: URL {
		#if DEBUG
		return bridgeHelper(isStub: StubLaunch.current != nil, sharesRealFolder: stubUsesSharedBridge)
		#else
		return BridgeModel.bundledHelper
		#endif
	}

	static let sampleBridgeHelper = URL(filePath: "/Applications/Veritas.app/Contents/MacOS/\(BridgeModel.helperName)")

	static func bridgeHelper(isStub: Bool, sharesRealFolder: Bool) -> URL {
		isStub && !sharesRealFolder ? sampleBridgeHelper : BridgeModel.bundledHelper
	}

	static var bridgeDefaults: UserDefaults {
		#if DEBUG
		if StubLaunch.current != nil || RealCoreLaunch.isOn, let defaults = UserDefaults(suiteName: "veritas-ui-test-bridge") {
			if !RealCoreLaunch.keepsDocuments {
				defaults.removePersistentDomain(forName: "veritas-ui-test-bridge")
			}
			if stubUsesSharedBridge {
				defaults.set(true, forKey: BridgeModel.onKey(StubProposals.budgetId))
			}
			return defaults
		}
		#endif
		return .standard
	}

	/// The app's own preferences (`AppPreferences`). UI test launches get a fresh
	/// suite, seeded from any of those keys passed as launch arguments, so a test
	/// that changes a setting never changes the Mac's real one.
	@MainActor static func preparePreferences() {
		#if DEBUG
		guard StubLaunch.current != nil || RealCoreLaunch.isOn, let defaults = UserDefaults(suiteName: "veritas-ui-test-prefs") else { return }
		defaults.removePersistentDomain(forName: "veritas-ui-test-prefs")
		let arguments = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
		let preferenceArguments = arguments.filter { key, _ in AppPreferences.keyPrefixes.contains(where: key.hasPrefix) }
		for (key, value) in preferenceArguments {
			defaults.set(value, forKey: key)
		}
		// Every suite reads the argument domain first, so a launch argument would hide what the app writes later.
		UserDefaults.standard.removeVolatileDomain(forName: UserDefaults.argumentDomain)
		UserDefaults.standard.setVolatileDomain(arguments.filter { preferenceArguments[$0.key] == nil }, forName: UserDefaults.argumentDomain)
		// UI tests were written against one month on screen. A journey through
		// several passes `-budget.monthCount` itself, 0 for Auto.
		if arguments[BudgetMonthCount.key] == nil {
			BudgetMonthCount.choose(1, defaults: defaults)
		}
		// Opening a budget asks the experience question once per Mac. A journey
		// about something else has answered it; `-VeritasOnboarding YES` hasn't.
		if arguments[ExperienceLevel.storageKey] == nil, !UserDefaults.standard.bool(forKey: "VeritasOnboarding") {
			defaults.set(ExperienceLevel.default.rawValue, forKey: ExperienceLevel.storageKey)
		}
		AppPreferences.store = defaults
		#endif
	}

	/// Where the tour remembers it was skipped or finished. UI tests get a
	/// fresh store with the tour already seen, unless they pass `-VeritasTour YES`.
	@MainActor static let tourDefaults: UserDefaults = {
		#if DEBUG
		if StubLaunch.current != nil || RealCoreLaunch.isOn, let defaults = UserDefaults(suiteName: "veritas-ui-test-tour") {
			defaults.removePersistentDomain(forName: "veritas-ui-test-tour")
			defaults.set(!UserDefaults.standard.bool(forKey: "VeritasTour"), forKey: GuidedTour.finishedKey)
			defaults.set(!UserDefaults.standard.bool(forKey: "VeritasOnboarding"), forKey: FirstTimeHints.onboardingSeenKey)
			return defaults
		}
		#endif
		return .standard
	}()

	/// Whether onboarding has run, and the hints Settings can bring back. UI tests
	/// get onboarding already seen, unless they pass `-VeritasOnboarding YES`.
	@MainActor static var hints: FirstTimeHints {
		FirstTimeHints(defaults: tourDefaults)
	}

	/// The launch logo, for every window that opens. UI tests skip it unless
	/// they pass `-VeritasLaunchSplash YES`, and then only the first window gets
	/// it; they get the first launch's draw-on, or every launch's logo with
	/// `-VeritasLaunchSeen YES`. `-VeritasSplashHold YES` holds that logo until
	/// a click or key skips it; a number of seconds holds it that long.
	@MainActor static func launchSplash() -> LaunchSplash? {
		#if DEBUG
		if StubLaunch.current != nil || RealCoreLaunch.isOn {
			guard !hasLaunchSplash else { return nil }
			hasLaunchSplash = true
			guard UserDefaults.standard.bool(forKey: "VeritasLaunchSplash"), let defaults = UserDefaults(suiteName: "veritas-ui-test-launch") else { return nil }
			defaults.removePersistentDomain(forName: "veritas-ui-test-launch")
			defaults.set(UserDefaults.standard.bool(forKey: "VeritasLaunchSeen"), forKey: LaunchSplash.drawnOnKey)
			let holdSeconds = UserDefaults.standard.string(forKey: "VeritasSplashHold").flatMap(Double.init)
				?? (UserDefaults.standard.bool(forKey: "VeritasSplashHold") ? 60 : 0)
			let hold = holdSeconds > 0 ? Duration.seconds(holdSeconds) : nil
			return LaunchSplash(defaults: defaults, reduceMotion: Motion.systemReducesMotion, hold: hold)
		}
		#endif
		return LaunchSplash(defaults: .standard, reduceMotion: Motion.systemReducesMotion)
	}

	#if DEBUG
	@MainActor private static var hasLaunchSplash = false
	#endif

	/// MIG-1.1's offer after an import. UI tests don't get it, so it never
	/// covers a journey, unless they pass `-VeritasUpgradeOffer YES`.
	static var offersUpgradeAfterImport: Bool {
		#if DEBUG
		if StubLaunch.current != nil || RealCoreLaunch.isOn {
			return UserDefaults.standard.bool(forKey: "VeritasUpgradeOffer")
		}
		#endif
		return true
	}

	/// The budgets every window's menus offer. UI tests start with none,
	/// unless they pass `-VeritasKeepDocuments YES` to relaunch onto the last
	/// run's. The stub's files don't exist, so it never looks for them.
	@MainActor static let recentBudgets: RecentBudgets = {
		#if DEBUG
		if StubLaunch.current != nil || RealCoreLaunch.isOn, let defaults = UserDefaults(suiteName: "veritas-ui-test-recents") {
			if !RealCoreLaunch.keepsDocuments {
				defaults.removePersistentDomain(forName: "veritas-ui-test-recents")
			}
			if StubLaunch.current != nil {
				return RecentBudgets(defaults: defaults, locate: { _ in .here }, bookmarks: .none)
			}
			return RecentBudgets(defaults: defaults)
		}
		#endif
		return RecentBudgets(defaults: .standard)
	}()

	/// UI tests can't drive a save or open panel, so new budgets go into a
	/// scratch folder, and Open Other… opens `-VeritasOpenOther <file name>`
	/// from it. The folder panel picks the folder it was asked about, after
	/// another one first with `-VeritasStubWrongFolder YES`.
	@MainActor static var panels: any DocumentPanels {
		#if DEBUG
		if StubLaunch.current != nil || RealCoreLaunch.isOn {
			let folder = RealCoreLaunch.documentsDirectory
			let panels = ScratchPanels(folder: folder, toOpen: UserDefaults.standard.string(forKey: "VeritasOpenOther").map { folder.appending(path: $0) })
			if UserDefaults.standard.bool(forKey: "VeritasStubWrongFolder") {
				panels.foldersToWatch = [URL(filePath: "/stub/Elsewhere", directoryHint: .isDirectory)]
			}
			return panels
		}
		#endif
		return SystemPanels()
	}

	/// UI tests can't drive a folder panel, so the stub picks its folder itself.
	static var backupFolderWithoutPanel: URL? {
		#if DEBUG
		return StubLaunch.current == nil ? nil : StubLaunch.backupFolder
		#else
		return nil
		#endif
	}

	static var budgetToOpenOnLaunch: URL? {
		#if DEBUG
		return StubLaunch.current?.opensBudgetOnLaunch == true ? StubLaunch.budgetDocument : nil
		#else
		return nil
		#endif
	}

	/// UI tests can't drive an open panel, so the stub hands over a bank file itself.
	static var transactionFileWithoutPanel: (data: Data, name: String)? {
		#if DEBUG
		return StubLaunch.current == nil ? nil : (Data("stub".utf8), StubImports.fileName)
		#else
		return nil
		#endif
	}

	/// The same for "Import from Another App…".
	static var appCsvWithoutPanel: (data: Data, name: String)? {
		#if DEBUG
		return StubLaunch.current == nil ? nil : (Data("stub".utf8), StubCsv.fileName)
		#else
		return nil
		#endif
	}

	/// And for "Import from YNAB…".
	static var ynabWithoutPanel: [YnabFile]? {
		#if DEBUG
		return StubLaunch.current == nil ? nil : StubYnab.files
		#else
		return nil
		#endif
	}

	static var importWithoutPanel: URL? {
		#if DEBUG
		return StubLaunch.current == nil ? nil : StubLaunch.zip
		#else
		return nil
		#endif
	}
}
