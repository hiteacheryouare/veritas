import Foundation
import Observation
import VeritasCore

/// A budget the user asked to delete.
public struct BudgetDeletion: Hashable, Identifiable, Sendable {
	public let name: String?
	public let document: URL
	/// This window has it open, so deleting it closes it first.
	public let isOpen: Bool

	public var id: URL { document }
	public var title: String { name.map { "\"\($0)\"" } ?? "This budget" }
}

/// A file that turned out to be a Finder copy or restored backup of a budget
/// this Mac has, waiting on the person's word to become a separate budget.
public struct PendingCopy: Hashable, Identifiable, Sendable {
	public let document: URL
	/// The budget it's a copy of.
	public let original: String
	/// Where the original's settings on this Mac are kept.
	public let settings: URL
	/// The folder with the up-to-date file, when this one was gone as a save went to write it.
	public var upToDateFolder: String?

	public var id: URL { document }
	public var message: String {
		upToDateFolder.map { DocumentWords.earlierFilePrompt(original, folder: $0) } ?? DocumentWords.copyPrompt(original)
	}
}

/// The open budget, ready to be exported to Actual.
public struct ActualExport: Sendable {
	public let session: any BudgetSession
	/// What to show before it's saved. Empty when there's nothing to say.
	public let review: ActualExportReview

	public init(session: any BudgetSession, review: ActualExportReview) {
		self.session = session
		self.review = review
	}
}

/// Whether one Actual export adds the `Veritas:` note lines. On each time, and
/// not remembered. A reference, so the review on screen follows the switch.
@MainActor @Observable
public final class ActualNotesChoice: Identifiable {
	public var addsNotes = true

	nonisolated public init() {}
}

/// XPR-2 and EXA-13: an export with something to say first, waiting on the
/// person's word before they pick where it goes. `nil` when there's nothing to say.
public struct ExportReview: Identifiable, Sendable {
	public enum Export: Sendable {
		case file(ExportedFile)
		/// Written straight to where the person picks, so there's no file yet,
		/// only the budget the review was read from.
		case actualZip(from: any BudgetSession)
	}

	public let id = UUID()
	public let export: Export
	/// The name the save panel suggests.
	public let name: String
	public let lines: [String]
	/// The switch for the `Veritas:` note lines. `nil` when no note would get one.
	public let notes: ActualNotesChoice?
	private let linesWithoutNotes: [String]

	public init?(_ file: ExportedFile, name: String) {
		self.init(.file(file), name: name, lines: file.losses)
	}

	public init?(_ export: ActualExport, name: String) {
		let review = export.review
		self.init(
			.actualZip(from: export.session), name: name, lines: review.withNoteLines, linesWithoutNotes: review.withoutNoteLines,
			notes: review.hasNoteLines ? ActualNotesChoice() : nil
		)
	}

	private init?(_ export: Export, name: String, lines: [String], linesWithoutNotes: [String] = [], notes: ActualNotesChoice? = nil) {
		guard !lines.isEmpty else { return nil }
		self.export = export
		self.name = name
		self.lines = lines
		self.linesWithoutNotes = linesWithoutNotes
		self.notes = notes
	}

	public var title: String { "Before you save \(name)" }
	@MainActor public var message: String { message(addingNotes: notes?.addsNotes ?? true) }

	public func message(addingNotes: Bool) -> String {
		(addingNotes ? lines : linesWithoutNotes).joined(separator: "\n\n")
	}
}

/// A file another Mac's lease says is open there, waiting on the person's
/// word: look only, or edit anyway (D85 section 4).
public struct PendingLease: Hashable, Identifiable, Sendable {
	public let document: URL
	public let device: String
	public let since: Date

	public var id: URL { document }
	public var message: String { DocumentWords.leaseQuestion(device: device) }
	public var detail: String { DocumentWords.leaseDetail(since: since) }
}

/// One window: the budget it has open, where it is, and what it's showing on top.
@MainActor
@Observable
public final class WorkspaceModel {
	public enum Phase: Hashable, Sendable {
		case empty
		case working
		case open
	}

	public private(set) var phase = Phase.empty
	/// False until a new window has decided whether there is a budget to
	/// reopen. `phase` is `.empty` until then, but the window has no budget to
	/// offer yet, so it shouldn't show the screen for having none.
	public private(set) var hasRestored = false
	public private(set) var openingName: String?
	/// How far the budget that's opening has got, when its size is known.
	public let openingMeter = WorkMeter()
	/// The exports, undos and deletions the strip at the bottom of the window shows.
	public let working = WorkingJobs()
	/// The person asked for the budget's own check, and it's running.
	public private(set) var isCheckingBudget = false
	public private(set) var overview: BudgetOverview?
	/// A card the Wallet opens on, once.
	public var pendingCardID: String?
	/// The Wallet's cards, read with every change.
	public let cards = CardShelf()
	public let cardSecrets = CardSecrets()
	/// What a step did to cards beyond what was asked of it.
	public private(set) var cardNews: CardNews?
	/// A card form asked for from outside the Wallet, once.
	public var cardRequest: CardRequest?
	public private(set) var readOnly: ReadOnlyKind? {
		didSet {
			guard (oldValue == nil) != (readOnly == nil), let bridge else { return }
			let writable = readOnly == nil
			Task { writable ? await bridge.becameWritable() : await bridge.becameReadOnly() }
		}
	}
	public private(set) var canExport = false
	public private(set) var settings: BudgetSettingsModel?
	public private(set) var integrityReport: IntegrityReport?
	/// What the sidebar's Pinned section lists, kept per budget on this Mac.
	public internal(set) var pins: [Pin] = []
	var packets: [Int: StatementPacket] = [:]
	var unreadPackets: Set<Int> = []
	/// The revision of each part's newest change, written or not.
	@ObservationIgnored var lastShown: [UnwrittenChange.Part: Int] = [:]
	@ObservationIgnored var unwritten: [UnwrittenChange.Part: UnwrittenChange] = [:]
	/// The change being written, as it was asked for and as it goes in.
	@ObservationIgnored var writing: (asked: UnwrittenChange.Value, written: UnwrittenChange.Value)?
	/// The last write of a packet or the pins to be asked for. Each waits for the one before it.
	@ObservationIgnored var keptWrite: Task<Void, Never>?
	/// Goes up when a packet or pin changes or is written, so a read that began before then isn't shown.
	@ObservationIgnored var keptRevision = 0
	@ObservationIgnored var isFinishingKeptWrites = false
	@ObservationIgnored var isPacketSheetOpen = false
	@ObservationIgnored var lastSavedVisit: UUID?
	/// What this Mac kept that opening the budget moved into it, and the name of that step.
	@ObservationIgnored var movedFromThisMac: MovedFromThisMac?
	/// What the budget had with what this Mac keeps for it, when they were last read.
	@ObservationIgnored var lastRead = PacketsAndPins()
	/// The same through a rename, a move or a reload, and new for every other budget opened.
	@ObservationIgnored private(set) var openBudget = UUID()
	/// The session on its way out. Closing the window and then quitting asks twice, and both wait for it.
	@ObservationIgnored private var closingSession: (session: any BudgetSession, closed: Task<Void, Never>)?
	/// Dashboard card titles, kept from the dashboard's last load so the sidebar
	/// never computes every widget just to name a pinned card.
	var cardTitles: [String: String] = [:]
	var cardTitlesLoaded = false
	/// Goes up whenever the card titles may have changed, so the sidebar names
	/// its pinned cards again.
	public internal(set) var cardTitlesRevision = 0
	public var isOpenPickerShown = false
	/// A copy waiting on the person's word before it opens.
	public var pendingCopy: PendingCopy?
	public var pendingLease: PendingLease?
	public var exportReview: ExportReview?
	@ObservationIgnored private var reloading: Task<Void, Never>?
	/// Whether the window shows a sheet or popover of a screen's own, which
	/// this model can't see. The window answers it.
	@ObservationIgnored public var isEditingElsewhere: @MainActor () -> Bool = { false }
	/// A conflict choice is being carried out.
	public private(set) var isResolvingConflict = false
	private var heldFailure: (error: any Error, session: any BudgetSession, operation: Operation)?
	/// How checks have failed. One that keeps failing the same way alerts once, until one works or the budget is opened again.
	private var saidNotAdded: Set<ErrorPresentation> = []
	/// The budget a Delete is waiting on the user's word for.
	public var pendingDeletion: BudgetDeletion?
	/// Shared by every window, so each one's menus list the same budgets.
	public let recents: RecentBudgets
	/// Suggested changes still waiting for a decision, for Magic Money's count.
	public private(set) var pendingProposalChanges = 0
	/// The interest that waits for an answer, and the rates to check. `nil` until it has been read.
	public private(set) var interest: InterestOverview?
	/// The last read of it failed, so there is no list rather than an old one.
	public private(set) var interestFailed = false
	/// Interest the daily run or a change added, changed or took out by itself, for the toast that can take it back.
	public private(set) var interestNews: InterestNews?
	/// Loans the person just finished paying whose pages haven't shown it yet (CEL-1). Kept only
	/// in memory. Undo, redo and a new balance drop them.
	private var unseenPayoffs: Set<String> = []
	/// Rows that look like interest we added to a loan, which a file from Actual came back without (INT-13).
	public private(set) var lostLoanInterest: UInt32 = 0
	/// The part of Magic Money a menu or ⌘K asked for, until its page scrolls there.
	public var magicMoneyPart: MagicMoneyPart?
	/// A menu or ⌘K asked Suggestions to read the clipboard, and it hasn't yet.
	public var isReplyPastePending = false
	/// The Settings row a menu item asked Settings to open on.
	public var settingsTarget: String?
	/// The read-only banner. It also says so when the budget is shared with AI apps.
	public var readOnlyNotice: ReadOnlyNotice? {
		guard let notice = readOnly?.notice else { return nil }
		guard bridge?.isOn == true else { return notice }
		return ReadOnlyNotice(message: "\(notice.message) \(BridgeModel.readOnlyProblem)", action: notice.action)
	}

	/// A problem with the budget's file that fills the window until it's answered.
	public internal(set) var trouble: DocumentTrouble?
	public private(set) var isFixingTrouble = false
	/// Another budget wants this window while it's the only way to save the open one, whose file was deleted.
	public private(set) var isAskingToReplaceDeleted = false
	@ObservationIgnored private var replaceAnswer: CheckedContinuation<Bool, Never>?
	@ObservationIgnored private var agreedToReplace = false
	#if DEBUG
	/// Fails every page's read while the Debug menu asks for it.
	@ObservationIgnored public var sampleReadFailure: FfiError?
	/// Fails the next command that shows its own refusals, once.
	@ObservationIgnored public var sampleWriteFailure: FfiError?
	#endif
	@ObservationIgnored private var isPageFailing = false
	@ObservationIgnored private var isReadAlert = false
	/// The bills and paychecks that auto-post have been tried since the budget opened.
	@ObservationIgnored private var hasMaintained = false
	/// Which notices the person closed in the open budget.
	public private(set) var dismissals = NoticeDismissals(kept: [:]) { _ in }

	/// The open budget's bridge for other AI apps; `nil` while no budget is open.
	public private(set) var bridge: BridgeModel?
	/// Goes up after every change the core announces, so open screens refetch.
	public private(set) var changeCount = 0
	/// Goes up with each step this window adds to or takes off the undo
	/// stack: a command, a write, an undo or a redo. Changes announced from
	/// elsewhere don't move it, so it tells whether a step is still the latest.
	public private(set) var stepCount = 0
	/// The step and change counts right after the person's own edit that can
	/// reach a goal (CEL-3). Undo and redo move the step, and sync or another
	/// window moves the change, so either one ends it.
	@ObservationIgnored private var ownEdit: (step: Int, change: Int)?

	/// The day a loan was paid off, while it still owes nothing.
	public func paidOffOn(_ accountID: String) -> String? {
		overview?.accounts.first { $0.id == accountID }?.paidOffOn
	}

	/// Whether the person just finished paying this loan and its page hasn't shown it yet.
	public func hasUnseenPayoff(of accountID: String) -> Bool {
		unseenPayoffs.contains(accountID) && paidOffOn(accountID) != nil
	}

	public func payoffSeen(of accountID: String) {
		unseenPayoffs.remove(accountID)
	}

	func notePayoffs(_ loans: [String]) {
		if !loans.isEmpty { unseenPayoffs.formUnion(loans) }
	}

	public var isRightAfterOwnEdit: Bool {
		ownEdit.map { $0.step == stepCount && $0.change == changeCount } ?? false
	}
	public var destination = Destination.start {
		didSet {
			// The next page says for itself whether it can load.
			if destination != oldValue { isPageFailing = false }
		}
	}
	public var sheet: WorkspaceSheet?
	public private(set) var folderWatchState = FolderWatchState.unavailable
	/// TB-12: the offer to assign a new gross paycheck's withholding.
	public var withholding: WithholdingModel?
	@ObservationIgnored private var pendingWithholding: (model: WithholdingModel, step: Int)?
	private var withholdingStep: (text: String, step: Int)?
	public var alert: ErrorAlert?
	/// VAL-8.4: the valued accounts the last saved row left below 0, asked about one at a time.
	public private(set) var valuesBelowZero: [ValueBelowZero] = []
	/// The update sheet a VAL-8.4 prompt opened.
	public var belowZeroEditor: AssetValueEditorModel?
	public var isImportPanelShown = false
	/// The conversation that sets a budget up. While it exists it covers the whole window.
	public private(set) var onboarding: OnboardingFlow?
	/// The budgeting lesson replayed from Help. It holds only the lesson's own sample figures.
	public private(set) var lessonReplay: BudgetLesson?
	/// Onboarding ended before the first assignment, so the Budget screen offers to finish it.
	public private(set) var isSetupPending = false
	/// File, "Import Transactions…": the open file picker, then the review sheet.
	public var isTransactionFilePickerShown = false
	public var transactionImport: ImportTransactionsModel?
	/// File, "Import from Another App…": the open file picker for a CSV, then the CSV sheet.
	public var isAppCsvPickerShown = false
	/// What the first screen has chosen, kept when a file panel is cancelled.
	public var chosenSource: OnboardingFlow.Source?
	/// The next CSV makes a budget of its own, whatever is open.
	@ObservationIgnored private var csvStartsBudget = false
	public var csvImport: CsvImportModel?
	/// File, "CSV Mappings…".
	public var csvMappings: CsvMappingsModel?
	/// File, "Import from YNAB…": the open file picker, then the YNAB sheet.
	public var isYnabPickerShown = false
	/// The CSV sheet's button asked for File, "Import from YNAB…". The picker opens once the sheet is gone.
	public private(set) var opensYnabPickerAfterCsv = false
	/// The unsaved budget another app's CSV goes into when it starts one, until it's saved or given up.
	public private(set) var csvDraft: CsvDraft?
	public var ynabImport: YnabImportModel?
	/// The pairs of unlinked rows a YNAB import left in the new budget.
	public var ynabPairs: YnabPairsModel? {
		didSet {
			guard oldValue != nil, ynabPairs == nil else { return }
			if let onboarding {
				Task { await onboarding.pairsAnswered() }
			} else {
				openWaitingDocument()
			}
		}
	}
	/// Pairs a YNAB import found, until onboarding has a place for them: before the upgrade page, or once it ends.
	private var heldYnabPairs: YnabPairsModel?
	/// A budget is being imported or created, from the first await until the caller has taken it, a retry from the error alert included.
	/// The budget is already open for part of that time, so `phase` alone doesn't say the window is still busy.
	public private(set) var isImportingBudget = false
	/// A YNAB import has pairs to show or is showing them.
	public var isYnabFollowUpPending: Bool { ynabPairs != nil || heldYnabPairs != nil }
	/// EXP-6: what Actual changed in the file just imported, until the person has read it.
	public private(set) var actualEdits: [ActualEdit] = []
	/// Something about the import is still on screen or about to be. The tour and the upgrade offer come after.
	public var isImportFollowUpPending: Bool { isYnabFollowUpPending || !actualEdits.isEmpty }
	/// Budget › Upgrade to Veritas Features… (MIG-1). It also opens by itself, once, for an import whose
	/// page in onboarding never showed, such as after quitting partway.
	public var upgrade: UpgradeModel?
	/// Whether it opens by itself is the core's `migrationOfferDue(today:)`.
	public private(set) var upgradeOfferPending = false
	/// A budget is opening and it isn't known yet whether the list opens by itself, so the tour waits.
	public private(set) var isCheckingUpgradeOffer = false
	/// The keys of upgraded items (`goal:<category>`, `kind:<category>`,
	/// `bill:<schedule>`, `report:<widget>`), so each screen offers Revert
	/// where the item lives (MIG-1.5).
	public private(set) var upgradedKeys: Set<String> = []
	/// What each account and category shows beside its name (R-ACC).
	public private(set) var identities = IdentityDirectory.empty
	/// The tags and the colors of their chips.
	public private(set) var tagDirectory = TagDirectory.empty
	/// A Revert started from a screen, kept while it asks a question
	/// (MIG-4.7, MIG-5.6).
	public var reverting: UpgradeModel?
	public var isPaletteShown = false
	/// Settings is a popup over whatever page is open, so it has no destination of its own.
	public var isSettingsShown = false
	/// The year whose Wrapped story fills the window, if one is open.
	public private(set) var wrappedStoryYear: Int32?

	/// A dialog is up in this window (the window's takeover center mirrors it here), so menu commands mustn't reach the page under it.
	public var isTakeoverShown = false {
		didSet {
			if oldValue, !isTakeoverShown, overview?.reloadNeeded == true { Task { await editingEnded() } }
		}
	}

	/// A dialog, a story, the onboarding or the lesson replay covers the page, so nothing should reach it.
	public var isPageCovered: Bool { isSettingsShown || isTakeoverShown || wrappedStoryYear != nil || isOnboardingActive }

	/// The conversation or the lesson replay owns the window, so the budget behind it is not the person's to change.
	public var isOnboardingActive: Bool { onboarding != nil || lessonReplay != nil }
	/// Counts up when the page behind a closed popup should take keyboard focus back.
	public var focusRequest = 0
	/// ⌘F asked the page's search field for focus, and it hasn't taken it yet.
	public var isFindShown = false

	/// Only a register has a list to search, so ⌘F works there and nowhere else.
	public var offersFind: Bool {
		switch destination {
		case .account, .combined: true
		default: false
		}
	}
	/// Settings, Budget screen, Dense rows, and ⌘D. An app preference, so it lasts across launches.
	public private(set) var isDense: Bool
	/// View › Months and the Budget toolbar's month count, for every budget. `nil` is Auto.
	public private(set) var chosenMonthCount: Int?
	/// How many months the Budget page fits right now, so both month count menus offer the same ones.
	public var fittingMonthCount = 1
	/// Settings, Budget screen, Show hidden envelopes. Kept across launches like Dense rows.
	public var showsHiddenEnvelopes: Bool {
		didSet { preferences.set(showsHiddenEnvelopes, forKey: BudgetPreferences.showsHiddenKey) }
	}
	/// Where this window's app preferences are read and kept: `AppPreferences.store` unless a test passes its own.
	let preferences: UserDefaults
	/// The groups folded shut on the Budget screen, remembered per budget on this Mac.
	public private(set) var collapsedGroups: Set<String> = []
	/// Bills due soon, read once when a budget opens (Settings › Celebrations & nudges).
	public private(set) var billReminder: String?
	/// Where its Show button goes: Automations when only scheduled transactions are due.
	public private(set) var billReminderPage = Screen.bills
	/// Set when a budget opens with "Groups start collapsed" on; the Budget
	/// screen's first load folds every group and clears it.
	public var foldsGroupsOnNextLoad = false
	/// A reload from elsewhere reopens the budget the person already has open, so groups stay as they left them.
	/// Set for the reload's own calls only: whoever closes or switches as it finishes isn't reloading.
	@TaskLocal private static var isReloadingFromElsewhere = false
	/// The what-ifs Forecast compares against the baseline, in the order
	/// chosen, kept here so the What-ifs page and Forecast share them.
	public var comparedScenarios: [String] = []
	/// The budget's own format once the core reports it, else the Mac's.
	public var format: MoneyFormat {
		overview?.format ?? fallbackFormat
	}

	@ObservationIgnored private let library: any BudgetLibrary
	@ObservationIgnored let panels: any DocumentPanels
	/// A file from Finder that came while onboarding or the lesson covered the window.
	@ObservationIgnored private var documentWaiting: URL?
	/// A CSV was chosen, and its budget isn't ready to import into yet.
	@ObservationIgnored private var isStartingFromCsv = false
	@ObservationIgnored let localSettings: any LocalBudgetSettings
	/// The path `localSettings` keeps the open budget's settings under. It
	/// follows the budget's file, never ahead of the settings themselves.
	@ObservationIgnored private(set) var settingsDocument: URL?
	/// The core's last unfiltered totals for each combined register, so one opens with its figures (ST-12).
	/// Each is good only for the session and `changeCount` it was read at: after any edit or reopen the register shows loading until it reads again.
	@ObservationIgnored private var registerTotalsSeen: [String: (totals: RegisterTotals, stamp: RegisterTotalsStamp)] = [:]
	@ObservationIgnored private var sessionsOpened = 0
	@ObservationIgnored private let fallbackFormat: MoneyFormat
	/// Observed: `canEditDashboards` and `canPlanTransfers` read it.
	private(set) var session: (any BudgetSession)? {
		didSet {
			sessionsOpened += 1
			registerTotalsSeen = [:]
		}
	}
	@ObservationIgnored private var retry: (@MainActor () async -> Void)?
	@ObservationIgnored private var maintenance: Task<Void, Never>?
	/// Commits the core has announced, counted on the thread that made them,
	/// and how many of those `changeCount` already shows. A command this
	/// window runs is counted before it returns, so its announcement, which
	/// arrives later, bumps nothing more.
	@ObservationIgnored let commits = Locked(0)
	@ObservationIgnored private var shownCommits = 0
	@ObservationIgnored private var refreshing: Task<Void, Never>?
	@ObservationIgnored private var refreshesAgain = false
	@ObservationIgnored private var rereadsPictures = false
	/// Commands on their way that can't change a card's picture. Their announcement can arrive before their answer.
	@ObservationIgnored private var pictureSafeCommands = 0
	@ObservationIgnored private var refreshingID: UUID?
	@TaskLocal private static var insideRefresh = false
	/// The file this window holds in `recents`, while it opens or has it open.
	@ObservationIgnored private var held: URL?
	@ObservationIgnored private let maintenanceInterval: Duration
	@ObservationIgnored private let checkingInterval: Duration
	@ObservationIgnored private let offersUpgradeAfterImport: Bool
	@ObservationIgnored private let hints: FirstTimeHints?
	@ObservationIgnored private let offersBankFile: Bool
	@ObservationIgnored private let bridgeRoot: URL?
	@ObservationIgnored private let bridgeDefaults: UserDefaults
	@ObservationIgnored private let bridgeHelper: URL

	/// The core asks to be maintained every few minutes, and more often while
	/// its open check runs, because that check can turn the budget read-only.
	public init(
		library: any BudgetLibrary,
		localSettings: any LocalBudgetSettings = InMemoryBudgetSettings(),
		recents: RecentBudgets? = nil,
		format: MoneyFormat = MoneyFormat(locale: .current),
		maintenanceInterval: Duration = .seconds(300),
		checkingInterval: Duration = .seconds(2),
		offersUpgradeAfterImport: Bool = true,
		hints: FirstTimeHints? = nil,
		offersBankFile: Bool = false,
		panels: (any DocumentPanels)? = nil,
		bridgeRoot: URL? = BridgeModel.sharedRoot,
		bridgeDefaults: UserDefaults = .standard,
		bridgeHelper: URL = BridgeModel.bundledHelper,
		preferences: UserDefaults = AppPreferences.store
	) {
		self.preferences = preferences
		isDense = BudgetPreferences.bool(BudgetPreferences.denseKey, defaults: preferences, default: false)
		chosenMonthCount = BudgetMonthCount.chosen(defaults: preferences)
		showsHiddenEnvelopes = BudgetPreferences.bool(BudgetPreferences.showsHiddenKey, defaults: preferences, default: false)
		self.library = library
		self.panels = panels ?? ScratchPanels()
		self.localSettings = localSettings
		self.recents = recents ?? RecentBudgets(defaults: nil, locate: { _ in .here })
		fallbackFormat = format
		self.maintenanceInterval = maintenanceInterval
		self.checkingInterval = checkingInterval
		self.offersUpgradeAfterImport = offersUpgradeAfterImport
		self.hints = hints
		self.offersBankFile = offersBankFile
		self.bridgeRoot = bridgeRoot
		self.bridgeDefaults = bridgeDefaults
		self.bridgeHelper = bridgeHelper
		cardSecrets.attach(to: self)
	}

	public var canUndo: Bool {
		phase == .open && overview?.canUndo == true
	}

	public var canRedo: Bool {
		phase == .open && overview?.canRedo == true
	}

	/// "Undo Set Budget", or plain "Undo" when the step has no name or there's nothing to undo.
	public var undoMenuTitle: String {
		UndoMenuTitle.undo(canUndo ? overview?.undoName : nil)
	}

	public var redoMenuTitle: String {
		UndoMenuTitle.redo(canRedo ? overview?.redoName : nil)
	}

	public var paletteIndex: PaletteIndex {
		PaletteIndex(accounts: overview?.accounts ?? [], cards: cards.cards, format: format, canEdit: readOnly == nil)
	}

	public var canToggleDense: Bool {
		phase == .open && destination == .screen(.budget)
	}

	public func title(of destination: Destination) -> String {
		switch destination {
		case .screen(let screen): screen.title
		case .account(let id): overview?.accounts.first { $0.id == id }?.name ?? Screen.accounts.title
		case .combined(let register): register.title
		case .goal: Screen.goals.title
		case .report(let report): reportTitle(report)
		}
	}

	private func reportTitle(_ report: ReportRef) -> String {
		switch report {
		case .netProfit: Screen.netProfit.title
		case .sankey: Screen.sankey.title
		case .standard(let standard): standard.title
		case .custom, .card: Screen.reports.title
		}
	}

	/// The file is held from before the first `await`, so a window opening at
	/// the same time, such as an empty one at launch, doesn't pick it too. A
	/// recent file opens with the access its bookmark grants.
	/// `asking` brings up the experience question if it was never answered, for
	/// a budget the person chose rather than one a new window goes back to.
	public func reopen(document: URL, asking: Bool = false) async {
		let library = library
		let recents = recents
		if asking { askExperience(whileBringing: DocumentNames.name(of: document)) }
		if !hasRestored { openingName = DocumentNames.name(of: document) }
		defer { openingName = nil }
		recents.hold(document)
		isCheckingUpgradeOffer = true
		defer { isCheckingUpgradeOffer = false }
		let opened = await open(during: .open, copying: document, then: { [weak self] in
			await self?.armUpgradeOffer()
			if asking { await self?.endBringing(document, opened: true) }
		}) {
			try await recents.withAccess(to: document) { url in try await library.open(document: url) }
		}
		await armUpgradeOffer()
		recents.release(document)
		if asking { await endBringing(document, opened: opened) }
	}

	/// What a new window does first: saves what a crash left unsaved, then
	/// reopens the budget it was showing, else the one used last. `false`
	/// when it ends up with none open. `asking` is for a file the person opened Veritas with.
	@discardableResult
	public func restore(document: URL?, asking: Bool = false) async -> Bool {
		defer { hasRestored = true }
		await library.recoverUnsavedWork()
		if let document {
			await reopen(document: document, asking: asking)
		} else {
			await reopenMostRecent()
		}
		return phase == .open
	}

	/// A new window with nothing to restore opens the budget used last, so
	/// closing the window and coming back from the Dock or a relaunch finds it.
	public func reopenMostRecent() async {
		guard phase == .empty, let budget = recents.budgetToReopen else { return }
		await reopen(document: budget.document)
	}

	/// A `.veritas` file from Finder, the Dock or Open Other…: this window
	/// closes its own budget first, as switching does.
	/// While onboarding, the lesson or a CSV on its way to a new budget has the window, the file waits for it to end.
	public func openDocument(_ document: URL) async {
		guard !isOnboardingActive, !isStartingFromCsv, csvDraft == nil else {
			documentWaiting = document
			return
		}
		guard phase != .working else { return }
		documentWaiting = nil
		if isOpen(document) { return }
		guard await mayReplaceBudget() else { return }
		dropFailure()
		if phase == .open {
			openingName = DocumentNames.name(of: document)
			await closeBudget()
		}
		await reopen(document: document, asking: true)
		openingName = nil
	}

	/// Opens the file that came while onboarding or the lesson was up. An import that failed
	/// behind it is still reported, without a Try Again that would replace this budget.
	private func openWaitingDocument() {
		guard documentWaiting != nil else { return }
		Task {
			guard let document = documentWaiting else { return }
			let unread = alert
			await openDocument(document)
			if alert == nil, let unread { alert = ErrorAlert(title: unread.title, message: unread.message, details: unread.details) }
		}
	}

	func isOpen(_ document: URL) -> Bool {
		overview.map { RecentBudgets.key($0.document) } == RecentBudgets.key(document)
	}

	/// Open Budget's "Open Other…": a `.veritas` file anywhere.
	public func openOther() async {
		guard let document = await panels.documentToOpen() else { return }
		isOpenPickerShown = false
		await openDocument(document)
	}

	/// Every way another budget takes this window asks here first. A deleted budget can't be
	/// opened again, so it closes only when the person agrees, as Close Budget asks.
	private func mayReplaceBudget() async -> Bool {
		if agreedToReplace { return true }
		if let trouble, !trouble.isCleared, !trouble.isDeleted, phase == .open {
			// The Trash may have been emptied since the window last looked.
			await retrySave(quietly: true)
			// The window may have closed meanwhile, and nobody is left to ask.
			if agreedToReplace { return true }
		}
		guard trouble?.isDeleted == true else { return true }
		answerReplacingDeleted(false)
		return await withCheckedContinuation { answer in
			replaceAnswer = answer
			isAskingToReplaceDeleted = true
		}
	}

	public func answerReplacingDeleted(_ agreed: Bool) {
		isAskingToReplaceDeleted = false
		guard let replaceAnswer else { return }
		self.replaceAnswer = nil
		agreedToReplace = agreed
		replaceAnswer.resume(returning: agreed)
	}

	/// Quitting closes this budget for good when its file is deleted.
	public var asksBeforeQuitting: Bool {
		phase == .open && trouble?.isDeleted == true
	}

	/// Its file was in the Trash when the window last looked.
	public var wasInTrash: Bool {
		guard phase == .open, let trouble, !trouble.isCleared, case .inTrash = trouble.notice else { return false }
		return true
	}

	/// The answer is for this quit alone: another window may still keep Veritas open.
	public func agreesToQuit() async -> Bool {
		defer { agreedToReplace = false }
		return await mayReplaceBudget()
	}

	/// The person agreed: the copy opens as a separate budget with an id of its own.
	public func openAsCopy(_ copy: PendingCopy) async {
		pendingCopy = nil
		guard phase != .working, await mayReplaceBudget() else { return }
		dropFailure()
		let library = library
		if phase == .open { await closeBudget() }
		askExperience(whileBringing: DocumentNames.name(of: copy.document))
		recents.hold(copy.document)
		let opened = await open(during: .open, copyingSettingsOf: copy.settings, then: { [weak self] in await self?.endBringing(copy.document, opened: true) }) {
			try await library.openCopy(document: copy.document)
		}
		recents.release(copy.document)
		await endBringing(copy.document, opened: opened)
	}

	/// The person chose how to open a file another Mac has open.
	public func openLeased(_ lease: PendingLease, mode: OpenMode) async {
		pendingLease = nil
		guard phase != .working, await mayReplaceBudget() else { return }
		dropFailure()
		let library = library
		let recents = recents
		if phase == .open { await closeBudget() }
		askExperience(whileBringing: DocumentNames.name(of: lease.document))
		recents.hold(lease.document)
		let opened = await open(during: .open, copying: lease.document, then: { [weak self] in await self?.endBringing(lease.document, opened: true) }) {
			try await recents.withAccess(to: lease.document) { url in try await library.open(document: url, mode: mode) }
		}
		recents.release(lease.document)
		await endBringing(lease.document, opened: opened)
	}

	/// The conflict the window shows over the budget: only a window that can
	/// save may choose.
	public var conflict: DocumentConflict? {
		readOnly == nil ? overview?.conflict : nil
	}

	/// The person kept one version. Without the folder grant a save panel
	/// asks where the other one goes; cancelling it changes nothing.
	public func keep(_ side: ConflictSide) async {
		guard let session, let conflict, !isResolvingConflict else { return }
		var destination: URL?
		// A version that's gone has nothing to set aside.
		if !conflict.watchesFolder, conflict.other.isReadable {
			guard let chosen = await panels.setAsideLocation(suggesting: conflict.setAsideName, in: conflict.folder) else { return }
			destination = chosen
		}
		isResolvingConflict = true
		defer { presentHeldFailure() }
		let resolution: ConflictResolution
		do {
			resolution = try await library.resolveConflict(in: session, keeping: side, setAsideAt: destination)
			isResolvingConflict = false
		} catch {
			defer { isResolvingConflict = false }
			present(error)
			if side == .other { await settleAfterClosedSession(session) }
			return
		}
		if resolution.session !== session {
			// The library closed this session already. What this Mac kept went into the version that's set aside.
			self.session = nil
			if keepMovedOnThisMac(), let settingsDocument { localSettings.setMovedIntoFile(nil, for: settingsDocument) }
			movedFromThisMac = nil
			await open(during: .open) { resolution.session }
		} else {
			await refresh()
			await movePacketsAndPinsIntoFile()
		}
		if let warning = resolution.warning {
			present(FfiError.Io(message: warning))
		} else if trouble != nil, case .missing? = overview?.documentNotice {
			await saveElsewhere()
		}
	}

	/// The budget's file and its folder are gone: a save panel asks where
	/// it goes now. Cancelling leaves the work in this Mac's working copy.
	public func saveElsewhere() async {
		guard let session, let trouble,
			let url = await panels.saveElsewhere(suggesting: DocumentNames.suggestedFileName(for: trouble.name))
		else { return }
		isFixingTrouble = true
		defer { isFixingTrouble = false }
		do {
			try await library.saveElsewhere(session, at: url)
		} catch {
			present(error)
		}
		await refresh()
		if let overview, overview.documentNotice?.needsAnswer != true {
			hold(overview.document)
			recents.opened(name: overview.name, document: overview.document)
		}
		readFolderWatchState()
	}

	/// Saves again after a failed save. `quietly` is the window looking for itself, so a
	/// problem that went away says so instead of closing under the person.
	public func retrySave(quietly: Bool = false) async {
		guard let session, trouble != nil, !isFixingTrouble else { return }
		isFixingTrouble = !quietly
		defer { if !quietly { isFixingTrouble = false } }
		await session.retrySave()
		await refresh()
		if !quietly { trouble?.triedAt = Date() }
	}

	public func putBackDocument() async {
		guard let session, trouble != nil, !isFixingTrouble else { return }
		isFixingTrouble = true
		defer { isFixingTrouble = false }
		do {
			try await session.putBackDocument()
		} catch {
			present(error)
		}
		await refresh()
	}

	/// The person read that saving works again.
	public func troubleSeen() {
		if trouble?.isCleared == true { trouble = nil }
	}

	private func follow(_ overview: BudgetOverview) {
		// The conflict asks its own question.
		if overview.conflict != nil {
			trouble = nil
			return
		}
		guard let notice = overview.documentNotice, notice.needsAnswer else {
			if isFixingTrouble { trouble = nil } else if trouble?.isCleared == false { trouble?.isCleared = true }
			return
		}
		if trouble == nil { trouble = DocumentTrouble(notice: notice, state: overview.saveState) }
		if trouble?.notice != notice { trouble?.notice = notice }
		if trouble?.state != overview.saveState { trouble?.state = overview.saveState }
		if trouble?.isCleared == true { trouble?.isCleared = false }
	}

	/// Keeping the other version closes this window's session before the
	/// kept file opens; if that open failed, the window has no budget left.
	private func settleAfterClosedSession(_ closed: any BudgetSession) async {
		guard self.session === closed, (try? await closed.overview()) == nil else { return }
		self.session = nil
		await closeBudget()
	}

	/// The file moved on from elsewhere and this window had nothing unsaved:
	/// it loads the file again where it was, once however many refreshes
	/// see the change.
	public func reloadChangedDocument() async {
		guard reloading == nil, !holdsReload else { return }
		let reload = Task { await reloadNow() }
		reloading = reload
		await reload.value
		reloading = nil
	}

	/// A reload closes the budget, and with it whatever the person is typing
	/// in a dialog, sheet or popover, so it waits for them to close.
	var holdsReload: Bool {
		sheet != nil || withholding != nil || transactionImport != nil || csvImport != nil || csvMappings != nil
			|| ynabImport != nil || ynabPairs != nil || upgrade != nil || reverting != nil || isPaletteShown
			|| isPacketSheetOpen || isTakeoverShown || isEditingElsewhere()
	}

	/// A sheet or popover closed: a reload held for it runs now. An edit
	/// made in it meanwhile stopped the save instead, and the conflict
	/// shows rather than a reload.
	public func editingEnded() async {
		guard !holdsReload else { return }
		await refresh()
	}

	/// Waits out a reload already under way.
	func reloadSettled() async {
		await reloading?.value
	}

	private func reloadNow() async {
		guard phase == .open, let document = overview?.document else { return }
		let shown = destination
		let (back, forward) = (backHistory, forwardHistory)
		let (settings, budget) = (settingsDocument, openBudget)
		await session?.willReload()
		await Self.$isReloadingFromElsewhere.withValue(true) {
			await closeBudget()
			await reopen(document: document)
		}
		guard openBudget == budget else { return }
		guard phase == .open else { return keepUnwrittenOnThisMac(for: settings) }
		show(shown, arrival: .peer)
		(backHistory, forwardHistory) = (back, forward)
	}

	/// The library keeps the grant, which nothing observes, so the window
	/// reads it again wherever it can change, and the menu and Settings follow.
	private func readFolderWatchState() {
		folderWatchState = overview.map { library.folderWatchState(for: $0.document) } ?? .unavailable
	}

	private var canEditOpenFile: Bool { phase == .open && readOnly == nil && overview != nil }

	public var canWatchFolder: Bool { canEditOpenFile && folderWatchState == .notWatching }

	/// The open budget's folder by the name Finder shows, while Veritas watches it.
	public var watchedFolderName: String? {
		guard canEditOpenFile, folderWatchState == .watching, let document = overview?.document else { return nil }
		return FileManager.default.displayName(atPath: document.deletingLastPathComponent().path(percentEncoded: false))
	}

	/// The person asks for this in Settings, the File menu or the palette. Nothing else does.
	public func chooseFolderToWatch() async {
		guard canWatchFolder, let document = overview?.document,
			let picked = await panels.folderToWatch(startingAt: document.deletingLastPathComponent()) else { return }
		do {
			try await library.grantFolder(picked, for: document)
		} catch {
			present(error)
			return
		}
		readFolderWatchState()
		guard let session, overview.map({ RecentBudgets.key($0.document) }) == RecentBudgets.key(document) else { return }
		await session.startWatchingFolder()
		await refresh()
	}

	/// Rename… on the budget's name at the top of the sidebar.
	public var canRenameBudget: Bool {
		phase == .open && readOnly == nil && overview != nil && session != nil
	}

	/// The sidebar shows a field on the budget's name while this is set.
	public var isRenamingBudget = false

	public func startRenamingBudget() {
		guard canRenameBudget else { return }
		isRenamingBudget = true
	}

	/// Renames the file in its folder and the budget with it. Without the
	/// folder's grant the sandbox can't, so the folder is asked for once.
	@discardableResult
	public func renameBudget(to name: String) async -> Bool {
		isRenamingBudget = false
		guard canRenameBudget, let session, let old = overview?.document else { return false }
		guard DocumentNames.renameTarget(name) != overview?.name else { return true }
		// A budget that had this name may have been moved in Finder since: its settings leave first.
		await followMovedBudgets()
		let renamed: URL
		let unfinished: DocumentError?
		do {
			(renamed, unfinished) = try await renameFile(of: session, to: name)
		} catch DocumentError.folderNeeded(let current) {
			guard let picked = await panels.folderToRename(current, startingAt: old.deletingLastPathComponent()) else { return false }
			do {
				try await library.grantFolder(picked, for: old)
				readFolderWatchState()
				(renamed, unfinished) = try await renameFile(of: session, to: name)
			} catch {
				present(error)
				return false
			}
			await session.startWatchingFolder()
		} catch {
			present(error)
			return false
		}
		await settle(session, at: renamed)
		await refresh()
		if let unfinished { present(unfinished) }
		return true
	}

	private func followMovedBudgets() async {
		await library.followMoves { [localSettings] in localSettings.moved($0) }
	}

	/// The open budget's file is at `document` now: its settings, its place in
	/// the recent list and this window's hold go there with it. In the Trash
	/// they all stay where they were, for when it's put back.
	private func settle(_ session: any BudgetSession, at document: URL) async {
		// Another budget took the old path, so its place in the recent list is that budget's now.
		let wasDisplaced = held.flatMap { held in settingsDocument.map { BudgetMove(from: held, to: $0).changesPath } } ?? false
		let kept = await library.settleSettings(of: session, at: document, from: settingsDocument) { [localSettings] in localSettings.moved($0) }
		guard self.session === session else { return }
		if settingsDocument.map({ BudgetMove(from: $0, to: kept).changesPath }) ?? true {
			settingsDocument = kept
			settings?.moved(to: kept)
		}
		guard !BudgetMove(from: kept, to: document).changesPath, let held, BudgetMove(from: held, to: document).changesPath else { return }
		guard !wasDisplaced else {
			hold(document)
			recents.opened(name: DocumentNames.name(of: document), document: document)
			return
		}
		recents.moved(from: held, to: document, name: DocumentNames.name(of: document))
		self.held = document
	}

	/// A file that took the new name when the budget inside couldn't is still renamed.
	private func renameFile(of session: any BudgetSession, to name: String) async throws -> (URL, unfinished: DocumentError?) {
		do {
			return (try await library.renameBudget(session, to: name), nil)
		} catch let error as DocumentError {
			guard case .renamedFileOnly(_, let document) = error else { throw error }
			return (document, error)
		}
	}

	func savePins() {
		show(.pins(pins))
		write(.pins)
	}

	private func startBridge(for session: any BudgetSession) {
		let bridge = BridgeModel(session: session, root: bridgeRoot, defaults: bridgeDefaults, helper: bridgeHelper, isWritable: { [weak self] in self.map { $0.readOnly == nil } ?? false })
		bridge.onIngested = { [weak self] in
			self?.changeCount += 1
			await self?.refresh()
		}
		bridge.onReadOnly = { [weak self] kind in self?.readOnly = kind }
		self.bridge = bridge
		Task { await Self.$insideRefresh.withValue(false) { await bridge.start() } }
	}

	/// Swaps the file this window holds in `recents` for `document`.
	private func hold(_ document: URL?) {
		if let held, let document, RecentBudgets.key(held) == RecentBudgets.key(document) { return }
		if let held { recents.release(held) }
		held = document
		if let document { recents.hold(document) }
	}

	/// Where a new budget goes. `nil` when they cancel.
	func saveLocation(for name: String) async -> URL? {
		await panels.saveLocation(suggesting: DocumentNames.suggestedFileName(for: name))
	}

	/// File, "Import from Actual…", a drop or the first screen: the export is read and shown on the save step.
	/// Until it's saved nothing is made, and the budget that was open is still open underneath.
	public func startImport(ofActualZip zip: URL) async {
		await startImport(from: .actual, file: zip, named: zip.deletingPathExtension().lastPathComponent, reading: readingActualZip(zip)) { [weak self] in
			await self?.startImport(ofActualZip: zip)
		}
	}

	/// The same, once the YNAB sheet has its answers. A failure offers Try Again with the same answers.
	public func startImport(ofYnab request: YnabRequest, named name: String) async {
		await startImport(from: .ynab, file: request.files, named: name, reading: readingYnab(request, named: name)) { [weak self] in
			await self?.startImport(ofYnab: request, named: name)
		}
	}

	private func startImport(from source: OnboardingFlow.Source, file: AnyHashable, named name: String, reading: @escaping OnboardingFlow.Reading, again: (@MainActor () async -> Void)? = nil) async {
		guard onboarding == nil, lessonReplay == nil, phase != .working else { return }
		dropFailure()
		let flow = OnboardingFlow(entry: .importing, workspace: self, library: library, bringing: name)
		flow.choose(source: source)
		flow.finished = { [weak self] outcome in self?.finishOnboarding(outcome) }
		onboarding = flow
		if let error = await flow.read(reading, from: file) {
			present(error, during: Self.operation(reading: source), retry: again)
			flow.close()
		}
	}

	static func operation(reading source: OnboardingFlow.Source) -> Operation {
		source == .ynab ? .importingYnab : .importing
	}

	/// Holds the zip's sandbox access while it's read.
	func readingActualZip(_ zip: URL) -> OnboardingFlow.Reading {
		{ [library] in
			let access = zip.startAccessingSecurityScopedResource()
			defer { if access { zip.stopAccessingSecurityScopedResource() } }
			return try await library.readActualZip(zip)
		}
	}

	func readingYnab(_ request: YnabRequest, named name: String) -> OnboardingFlow.Reading {
		{ [library] in try await library.readYnab(name: name, request: request) }
	}

	enum FirstSave {
		case opened
		/// The person kept the budget that's open.
		case declined
		/// Nothing was saved.
		case failed(any Error)
		/// The file is there, but this window couldn't go on to open it.
		case savedOnly
	}

	/// Saves a new budget where the person chose, then opens it here.
	func firstSave(_ saving: @escaping @MainActor () async throws -> any BudgetSession) async -> FirstSave {
		guard await mayReplaceBudget() else { return .declined }
		dropFailure()
		isImportingBudget = true
		defer { isImportingBudget = false }
		var isSaved = false
		var problem: (any Error)?
		let opened = await open(during: .saving, failed: { problem = $0 }) {
			let session = try await saving()
			isSaved = true
			return session
		}
		if opened { return .opened }
		guard isSaved else { return problem.map(FirstSave.failed) ?? .declined }
		if let problem { present(problem, during: .open) }
		return .savedOnly
	}

	/// What an import brings up once it's open: the edits made in Actual, which wait for onboarding to end, and the pairs
	/// of a YNAB import.
	func followUpImport() async {
		showActualEdits()
		let pairs = (try? await quietly { try await $0.ynabTransferPairs() }) ?? []
		if !pairs.isEmpty { heldYnabPairs = YnabPairsModel(workspace: self, pairs: pairs) }
	}

	/// MIG-1.1: the pairs are answered before the upgrade page, because they change what's on it (YNAB-7.4).
	func showHeldPairs() -> Bool {
		guard offersUpgradeAfterImport, readOnly == nil, let held = heldYnabPairs else { return false }
		heldYnabPairs = nil
		ynabPairs = held
		return true
	}

	/// Onboarding's upgrade page, ready to show, and recorded as offered. `nil` when there's nothing to put on it.
	func upgradePage() async -> UpgradeModel? {
		await armUpgradeOffer()
		guard upgradeOfferPending else { return nil }
		upgradeOfferPending = false
		let model = UpgradeModel(workspace: self)
		await model.load()
		guard model.suggestions?.isEmpty == false else { return nil }
		await change(outsideUndo: true) { try await $0.markMigrationOffered() }
		return model
	}

	/// The experience question, for a budget that comes in from a file: it shows
	/// while the file is read, so answering it adds no wait.
	private func askExperience(whileBringing name: String) {
		guard asksExperience, onboarding == nil, lessonReplay == nil else { return }
		let flow = OnboardingFlow(entry: .bringing, workspace: self, library: library, bringing: name)
		flow.finished = { [weak self] outcome in self?.finishOnboarding(outcome) }
		onboarding = flow
	}

	/// Asks now if the question never came up, such as after a retry from the error alert.
	private func endBringing(_ document: URL, opened: Bool) async {
		if opened { askExperience(whileBringing: DocumentNames.name(of: document)) }
		await onboarding?.broughtIn(opened: opened)
	}

	/// The experience question hasn't been answered on this Mac.
	public var asksExperience: Bool { hints?.hasExperienceLevel == false }

	private func showActualEdits() {
		actualEdits = session?.actualEdits ?? []
	}

	public func dismissActualEdits() {
		actualEdits = []
	}

	/// MIG-1.1 (#128): the core decides whether the list is due, after an
	/// import and on a later open alike, such as after quitting before its page.
	private func armUpgradeOffer() async {
		guard phase == .open, offersUpgradeAfterImport else { return }
		let today = Self.today()
		if await report({ try await $0.migrationOfferDue(today: today) }) == true {
			upgradeOfferPending = true
		}
	}

	public func isUpgraded(_ key: String) -> Bool {
		upgradedKeys.contains(key)
	}

	/// Revert from the screen an upgraded item lives on. A kind change or a
	/// goal whose group is gone asks first, through `reverting`.
	public func revertUpgrade(_ key: String) async {
		let model = UpgradeModel(workspace: self)
		reverting = model
		await model.revert(key)
		if model.question == nil {
			reverting = nil
		}
	}

	/// The account File, "Import Transactions…" imports into: the one on
	/// screen, when it can take rows.
	public var importTargetAccount: (id: String, name: String)? {
		guard phase == .open, readOnly == nil, case .account(let id) = destination,
		      let account = overview?.accounts.first(where: { $0.id == id }), !account.isInactive
		else { return nil }
		return (account.id, account.name)
	}

	/// Opens the review sheet for a bank file the user chose. The sheet reads it.
	/// A CSV goes to the column mapper instead, into the same account.
	public func reviewTransactionFile(_ file: Data, named name: String) {
		if let flow = onboarding {
			flow.reviewBankFile(file, named: name)
			return
		}
		guard let target = importTargetAccount else { return }
		if CsvWords.isCsvFile(file, named: name) {
			opensYnabPickerAfterCsv = false
			csvImport = CsvImportModel(workspace: self, file: file, fileName: name, source: .bank(accountID: target.id, accountName: target.name))
		} else {
			transactionImport = ImportTransactionsModel(workspace: self, file: file, fileName: name, accountID: target.id, accountName: target.name)
		}
	}

	/// File, "Import from Another App…": a Mint, Monarch or Copilot file, or any CSV with an account column.
	public var canImportAppCsv: Bool { phase == .open && readOnly == nil }

	/// The "Import from…" screen offers the CSV with no budget open, too.
	public var canStartBudgetFromAppCsv: Bool { phase == .empty && !isImportingBudget && onboarding == nil && csvDraft == nil }

	/// With no budget open, the file goes into a new one named after it, which is saved once the import is done.
	public func reviewAppCsv(_ file: Data, named name: String, expecting preset: CsvPreset? = nil) {
		let startsBudget = csvStartsBudget
		csvStartsBudget = false
		guard canImportAppCsv, !startsBudget else {
			if canStartBudgetFromAppCsv || startsBudget {
				Task { await startBudget(fromAppCsv: file, named: name, expecting: preset) }
			}
			return
		}
		opensYnabPickerAfterCsv = false
		csvImport = CsvImportModel(workspace: self, file: file, fileName: name, source: .app(expected: preset))
	}

	/// The CSV import makes the file's accounts and categories, so the budget it goes into starts with none: just a name,
	/// and the Mac's currency. Nothing is made until it's saved.
	func startBudget(fromAppCsv file: Data, named fileName: String, expecting preset: CsvPreset?) async {
		guard phase != .working, !isImportingBudget, onboarding == nil, csvDraft == nil else { return }
		dropFailure()
		(isImportingBudget, isStartingFromCsv) = (true, true)
		defer {
			(isImportingBudget, isStartingFromCsv) = (false, false)
			if csvDraft == nil { openWaitingDocument() }
		}
		let stem = (fileName as NSString).deletingPathExtension.trimmingCharacters(in: .whitespaces)
		let currencies = (try? await library.currencies()) ?? []
		let preferred = Locale.current.currency?.identifier ?? "USD"
		let currency = currencies.first { $0.code == preferred } ?? currencies.first
		let budget = NewBudget(
			name: stem.isEmpty ? NewBudgetSetup.defaultName : stem,
			currencyCode: currency?.code ?? "",
			numberStyle: currency?.numberStyle ?? .commaDot,
			accounts: [],
			hasRetirementPlan: false,
			hasHealthSavingsAccount: false
		)
		do {
			let draft = try await library.draftBudget(budget)
			let desk: WorkspaceModel
			do {
				desk = try await Self.desk(for: draft, library: library)
			} catch {
				await draft.discard()
				throw error
			}
			let review = CsvImportModel(workspace: desk, file: file, fileName: fileName, source: .app(expected: preset)) { [weak self] in
				self?.closeCsvSheetForYnabImport()
			}
			opensYnabPickerAfterCsv = false
			csvDraft = CsvDraft(name: budget.name, file: file, budget: draft, desk: desk, review: review)
			csvImport = review
		} catch {
			present(error, during: .creating) { [weak self] in await self?.startBudget(fromAppCsv: file, named: fileName, expecting: preset) }
		}
	}

	/// A budget that isn't saved yet, open for one import and nothing else: no window, no maintenance, no recent file.
	private static func desk(for draft: any BudgetDraft, library: any BudgetLibrary) async throws -> WorkspaceModel {
		let desk = WorkspaceModel(library: library, bridgeRoot: nil)
		desk.apply(try await draft.session.overview())
		desk.session = draft.session
		desk.phase = .open
		return desk
	}

	/// The sheet is done with the draft, and nothing else has the window.
	private func finishCsvDraft() {
		guard let csvDraft, csvImport == nil, onboarding == nil else { return }
		Task { if csvDraft.review.wroteImport { await saveCsvDraft(csvDraft) } else { await giveUp(csvDraft) } }
	}

	/// The import is in the unsaved budget, so it goes on to the save step, where leaving still makes nothing.
	private func saveCsvDraft(_ made: CsvDraft) async {
		await startImport(from: .appCsv, file: made.file, named: made.name, reading: { made.budget })
		if onboarding == nil { await giveUp(made) }
	}

	private func giveUp(_ made: CsvDraft) async {
		csvDraft = nil
		await made.budget.discard()
		openWaitingDocument()
	}

	/// CSV-9.7: closes the CSV sheet. The window calls `csvSheetDismissed()` once it is off the screen.
	func closeCsvSheetForYnabImport() {
		guard canImportYnab else { return }
		opensYnabPickerAfterCsv = true
		csvImport = nil
	}

	/// Runs after the CSV sheet has gone, so the file panel doesn't race the sheet off the window.
	public func csvSheetDismissed() {
		finishCsvDraft()
		guard opensYnabPickerAfterCsv else { return }
		opensYnabPickerAfterCsv = false
		isYnabPickerShown = true
	}

	/// File, "Import from YNAB…" makes a new budget, so it works from any window, open or not.
	public var canImportYnab: Bool { phase != .working && !isImportingBudget }

	/// `answered` takes the sheet's answers once it has closed; without one the import starts on the save step. `cancelled` runs when the person closes the sheet.
	public func reviewYnabFiles(_ files: [YnabFile], answered: (@MainActor (YnabRequest, String) async -> Void)? = nil, cancelled: (@MainActor () -> Void)? = nil) {
		guard canImportYnab, !files.isEmpty else { return }
		dropFailure()
		ynabImport = YnabImportModel(workspace: self, library: library, files: files, answered: answered, cancelled: cancelled)
	}

	/// Reads the files the person chose. A file that can't be read is shown here and none are returned.
	public func ynabFiles(at urls: [URL]) -> [YnabFile]? {
		var files: [YnabFile] = []
		for url in urls {
			let scoped = url.startAccessingSecurityScopedResource()
			defer { if scoped { url.stopAccessingSecurityScopedResource() } }
			do {
				files.append(YnabFile(name: url.lastPathComponent, bytes: try Data(contentsOf: url)))
			} catch {
				alert = ErrorAlert(title: DocumentWords.cannotRead(url.lastPathComponent), message: DocumentWords.cannotReadAdvice)
				return nil
			}
		}
		return files
	}

	public func showCsvMappings() {
		guard phase == .open else { return }
		csvMappings = CsvMappingsModel(workspace: self)
	}

	var budgetTitle: String { overview?.name ?? "Budget" }

	/// Has the core write an export without saving it, so the shell can show
	/// what the file leaves out before the user picks where it goes (XPR-2).
	/// A failure is shown here and gives `nil`.
	public func prepareExport(_ make: @Sendable (any BudgetSession) async throws -> ExportedFile) async -> ExportedFile? {
		guard let session else { return nil }
		do {
			let file = try await working.run(WorkingWords.exporting(budgetTitle)) { _ in try await make(session) }
			return self.session === session ? file : nil
		} catch {
			presentHoldingForConflict(error, about: session, during: .export)
			return nil
		}
	}

	/// D86: the whole budget as `veritas.export/1`.
	public func prepareJsonExport() async -> ExportedFile? {
		await prepareExport { try await $0.exportJson() }
	}

	/// D86: the CSV files and their README, in a zip.
	public func prepareCsvExport() async -> ExportedFile? {
		let today = Self.today()
		return await prepareExport { try await $0.exportCsv(today: today) }
	}

	/// D86 phase 5: the YNAB-compatible CSV zip, with the Budget screen's figures in its plan file.
	public func prepareYnabExport() async -> ExportedFile? {
		let today = Self.today()
		return await prepareExport { try await $0.exportYnabCsv(today: today) }
	}

	/// D86 phase 5: OFX 2.2, stamped with the app clock's instant.
	public func prepareOfxExport() async -> ExportedFile? {
		let now = Int64(AppClock.shared.now.timeIntervalSince1970)
		return await prepareExport { try await $0.exportOfx(now: now) }
	}

	/// Writes a prepared export where the user chose. A failure is shown here.
	@discardableResult
	public func write(_ file: ExportedFile, to destination: URL) -> Bool {
		do {
			try file.bytes.write(to: destination, options: .atomic)
			working.show(WorkingJobs.Saved(destination))
			return true
		} catch {
			present(
				FfiError.Io(message: DocumentWords.exportNotSaved(destination.lastPathComponent)),
				during: .export
			)
			return false
		}
	}

	/// Budget › Upgrade to Veritas Features…, for any budget at any time.
	public func showUpgrade() {
		guard phase == .open else { return }
		upgrade = UpgradeModel(workspace: self)
	}

	/// MIG-1.1: opens the list for an import whose page never showed, once per file. It's
	/// recorded outside undo (MIG-1.8) as it shows, so it never opens by itself again,
	/// even after an export and a new import.
	/// A budget can turn read-only first, such as after a failed background check; the
	/// core never offers one, so it drops.
	public func presentPendingUpgrade() async {
		guard upgradeOfferPending, phase == .open, !isImportFollowUpPending else { return }
		upgradeOfferPending = false
		guard readOnly == nil else { return }
		await change(outsideUndo: true) { try await $0.markMigrationOffered() }
		upgrade = UpgradeModel(workspace: self)
	}

	/// Every New Budget button: the conversation takes over the window and
	/// opens on the experience question, past hello and the source question.
	public func startNewBudget() {
		startNewBudget(from: .fresh)
	}

	#if DEBUG
	/// The conversation from hello, as the first launch shows it, without the
	/// first launch's conditions.
	public func startNewBudgetAtHello() {
		startOnboarding(.newBudget)
	}
	#endif

	/// The first screen's and onboarding's answer to where a budget comes from.
	public func start(from source: OnboardingFlow.Source) {
		dropFailure()
		documentWaiting = nil
		chosenSource = source
		switch source {
		case .fresh, .bankFile: startNewBudget(from: source)
		case .actual: isImportPanelShown = true
		case .ynab: isYnabPickerShown = true
		case .appCsv:
			csvStartsBudget = true
			isAppCsvPickerShown = true
		case .veritas: showOpenPicker()
		}
	}

	/// Files dropped on the first screen choose their own source and go on with it.
	@discardableResult
	public func start(withDropped urls: [URL]) -> Bool {
		guard phase == .empty, !isImportingBudget, onboarding == nil, let source = BudgetSourceFiles.source(of: urls), let first = urls.first else { return false }
		dropFailure()
		chosenSource = source
		switch source {
		case .fresh: return false
		case .actual: Task { await startImport(ofActualZip: first) }
		case .veritas: Task { await openDocument(first) }
		case .ynab:
			guard let files = ynabFiles(at: urls) else { return true }
			reviewYnabFiles(files)
		case .bankFile:
			guard offersBankFile, let file = contents(of: first) else { return offersBankFile }
			startNewBudget(from: .bankFile)
			onboarding?.holdBankFile(file, named: first.lastPathComponent)
		case .appCsv:
			guard let file = contents(of: first) else { return true }
			csvStartsBudget = true
			reviewAppCsv(file, named: first.lastPathComponent)
		}
		return true
	}

	/// A file the person chose, or an alert saying it can't be read.
	private func contents(of file: URL) -> Data? {
		ynabFiles(at: [file])?.first?.bytes
	}

	/// The CSV panel closed with nothing chosen.
	public func appCsvPickerCancelled() {
		csvStartsBudget = false
	}

	/// Something else begins, so a failure still on the first screen, and its Try Again, no longer apply.
	private func dropFailure() {
		alert = nil
		retry = nil
	}

	/// With no budget open, a failure shows on the first screen itself, unless something covers it.
	public var showsAlertOnFirstScreen: Bool {
		phase == .empty && !isOnboardingActive && !isOpenPickerShown && ynabImport == nil && csvImport == nil
	}

	/// A new budget whose source is already known, so the conversation starts
	/// past the source question. A bank file ends by reading it into its account.
	public func startNewBudget(from source: OnboardingFlow.Source) {
		startOnboarding(.newBudget)
		onboarding?.begin(from: source)
	}

	public var offersBankFileImport: Bool { offersBankFile }

	/// The first time Veritas opens, with no budget to reopen, the conversation
	/// replaces the welcome screen. It never comes back by itself once seen.
	public func startOnboardingIfFirstLaunch() {
		guard let hints, phase == .empty, onboarding == nil, !hints.hasSeenOnboarding, recents.entries.isEmpty else { return }
		startOnboarding(.firstLaunch)
	}

	/// The Budget screen's offer to place the month's money.
	public func startFinishingSetup() async {
		guard phase == .open, onboarding == nil else { return }
		let flow = makeOnboarding(.finishSetup)
		onboarding = flow
		await flow.startAtAssignment()
	}

	/// Help, Replay the budgeting lesson: one household's month again, with no budget of the person's involved.
	public func replayLesson() {
		guard onboarding == nil, lessonReplay == nil else { return }
		dropFailure()
		lessonReplay = BudgetLesson()
	}

	public func endLessonReplay() {
		lessonReplay = nil
		openWaitingDocument()
	}

	/// Settings, Nudges: every first-time hint and coach mark comes back.
	public func resetAllHints() {
		hints?.resetAll()
	}

	public var canResetHints: Bool { hints != nil }

	/// Onboarding's experience answer decides how much help the screens show.
	public func rememberExperience(_ level: ExperienceLevel) {
		hints?.experienceLevel = level
		DetailsKind.forgetChoices()
	}

	/// Someone who came with a budget of their own has budgeted before, so an import answers the experience question for them.
	func rememberImported() {
		if asksExperience { rememberExperience(.some) }
	}

	private func startOnboarding(_ entry: OnboardingFlow.Entry) {
		guard onboarding == nil else { return }
		dropFailure()
		let flow = makeOnboarding(entry)
		onboarding = flow
		Task { await flow.loadCurrencies() }
	}

	private func makeOnboarding(_ entry: OnboardingFlow.Entry) -> OnboardingFlow {
		let flow = OnboardingFlow(entry: entry, workspace: self, library: library, offersBankFile: offersBankFile)
		flow.finished = { [weak self] outcome in self?.finishOnboarding(outcome) }
		return flow
	}

	private func finishOnboarding(_ outcome: OnboardingFlow.Outcome) {
		if onboarding?.source == .appCsv { csvDraft = nil }
		onboarding = nil
		finishCsvDraft()
		if let document = documentWaiting, isOpen(document) { documentWaiting = nil }
		// The pairs are only ever offered now, so a waiting file opens after them.
		defer { if ynabPairs == nil { openWaitingDocument() } }
		hints?.hasSeenOnboarding = true
		guard outcome != .dismissed, overview != nil else {
			heldYnabPairs = nil
			return
		}
		if outcome != .brought {
			setSetupPending(outcome == .setUpLater)
			go(to: .screen(.budget))
		}
		guard documentWaiting == nil || heldYnabPairs != nil else { return }
		if let held = heldYnabPairs {
			heldYnabPairs = nil
			ynabPairs = held
		}
	}

	private func setSetupPending(_ pending: Bool) {
		guard let document = settingsDocument else { return }
		localSettings.setSetupPending(pending, for: document)
		isSetupPending = pending
	}

	/// The Budget screen found nothing left to assign, so the offer goes away.
	public func setupFinished() {
		guard isSetupPending else { return }
		setSetupPending(false)
	}

	/// A retry saves to the same file, so it never makes a second budget.
	public func createBudget(_ budget: NewBudget) async {
		let library = library
		guard let document = await saveLocation(for: budget.name), await mayReplaceBudget() else { return }
		dropFailure()
		isImportingBudget = true
		await open(during: .creating, then: { [weak self] in self?.isImportingBudget = false }) { [weak self] in
			self?.isImportingBudget = true
			return try await library.createBudget(budget, saveAs: document)
		}
		isImportingBudget = false
	}

	/// EXA-13: what to show before an Actual export is saved. `nil` when it
	/// couldn't be read, which is shown here.
	public func prepareActualExport() async -> ActualExport? {
		guard let session, canExport else { return nil }
		let hasPages = settingsDocument.map(localSettings.hasStatementPackets) ?? false
		do {
			let review = try await session.actualExportReview(hasStatementPages: hasPages)
			return self.session === session ? ActualExport(session: session, review: review) : nil
		} catch {
			presentHoldingForConflict(error, about: session, during: .export)
			return nil
		}
	}

	/// `reviewed` is the budget a review was about. If the window has moved on
	/// to another since, this says it's closed instead of exporting the other one.
	public func exportActualZip(to destination: URL, from reviewed: (any BudgetSession)? = nil, addingNotes: Bool = true) async {
		guard let session = reviewed ?? session, canExport || reviewed != nil else { return }
		let document = self.session === session ? overview?.document : nil
		do {
			let findings = try await working.run(WorkingWords.exporting(budgetTitle), saving: { _ in WorkingJobs.Saved(destination) }) { _ in
				try await session.exportActualZip(to: destination, options: .following(DatePreferences.format, DatePreferences.weekStart, addingNotes: addingNotes))
			}
			if !findings.isEmpty {
				integrityReport = .export(findings: findings)
				sheet = .integrityReport
			}
		} catch {
			present(error, during: .export, retry: ifStillOpen(session, at: document) { [weak self] in await self?.exportActualZip(to: destination, addingNotes: addingNotes) })
		}
	}

	/// The open budget's own check. Findings arrive when the background check finishes.
	public func showIntegrityReport() {
		integrityReport = .budget(findings: nil)
		sheet = .integrityReport
		guard let session else { return }
		isCheckingBudget = true
		Task {
			defer { isCheckingBudget = false }
			do {
				integrityReport = .budget(findings: try await session.integrityFindings())
			} catch {
				if sheet == .integrityReport { sheet = nil }
				present(error)
			}
		}
	}

	public var numberStyle: NumberStyle {
		overview?.numberStyle ?? .commaDot
	}

	public func refreshBudgetRange() async {
		guard let session else { return }
		do {
			try await session.refreshBudgetRange(today: Self.today())
		} catch {
			present(error, isRefresh: true)
		}
	}

	public func budgetMonth(_ month: Month) async -> BudgetMonth? {
		guard let session else { return nil }
		do {
			return try await session.budgetMonth(month, today: Self.today())
		} catch {
			present(error, isRefresh: true)
			return nil
		}
	}

	/// The popover is secondary to the Budget screen, whose own read reports
	/// any problem, so a failure here only leaves the popover without actions.
	public func toBudgetActions(_ month: Month) async -> ToBudgetActions? {
		guard let session else { return nil }
		return try? await session.toBudgetActions(month, today: Self.today())
	}

	public func holdPreview(_ month: Month, amount: Int64) async -> HoldPreview? {
		guard let session else { return nil }
		return try? await session.holdPreview(month, amount: amount, today: Self.today())
	}

	/// After the user adds a split from the register (TB-12.1): asks the core
	/// whether the paycheck has withholding to assign. The sheet opens when the
	/// editor that added it has closed: the editor's host calls `presentWithholdingOffer`
	/// from its sheet's `onDismiss`. The offer is for the step that saved the
	/// paycheck, so it goes if another step comes first.
	public func offerWithholding(forAddedTransaction id: String) async {
		pendingWithholding = nil
		let step = stepCount
		guard let session, let offer = try? await session.withholdingOffer(transactionID: id, today: Self.today()), step == stepCount else { return }
		pendingWithholding = (WithholdingModel(workspace: self, transactionID: id, offer: offer), step)
	}

	public func presentWithholdingOffer() {
		defer { pendingWithholding = nil }
		guard let pendingWithholding, pendingWithholding.step == stepCount else { return }
		withholding = pendingWithholding.model
	}

	/// The result line counts what the command wrote: the sheet's To Budget and
	/// each envelope's budgeted amount before and after, as `BudgetScreenModel.quickAction` does.
	func assignWithholding(_ model: WithholdingModel) async {
		withholding = nil
		let month = model.offer.month
		let before = await budgetMonth(month)
		guard await perform(.assignWithholding(transactionId: model.transactionID)) else { return }
		let step = stepCount
		guard let before, let after = await budgetMonth(month) else { return }
		let budgeted = { (month: BudgetMonth) in
			Dictionary(month.groups.flatMap(\.envelopes).map { ($0.id, $0.budgeted) }, uniquingKeysWith: { first, _ in first })
		}
		let was = budgeted(before)
		let written = budgeted(after).filter { id, amount in amount != (was[id] ?? 0) }.count
		withholdingStep = (WithholdingWords.result(assigned: before.toBudget - after.toBudget, count: written, format: format), step)
	}

	/// TB-12.7's result line, until another step is taken or it is dismissed.
	public var withholdingResult: String? {
		guard let withholdingStep, withholdingStep.step == stepCount else { return nil }
		return withholdingStep.text
	}

	public func undoWithholding() async {
		guard withholdingResult != nil else { return }
		withholdingStep = nil
		await undo()
	}

	public func dismissWithholdingResult() {
		withholdingStep = nil
	}

	public func goals() async -> [GoalSummary] {
		await goalList().goals
	}

	/// The goals with the core's old-scale notice, for the Goals screen.
	public func goalList() async -> GoalList {
		let none = GoalList(goals: [], oldScaleNotice: nil)
		guard let session else { return none }
		do {
			return try await session.goals(today: Self.today())
		} catch {
			present(error, isRefresh: true)
			return none
		}
	}

	public func taxSetup() async -> TaxSetup? {
		guard let session else { return nil }
		do {
			return try await session.taxSetup()
		} catch {
			present(error, isRefresh: true)
			return nil
		}
	}

	public func categoryHistory(_ categoryID: String) async -> CategoryHistory? {
		guard let session else { return nil }
		do {
			return try await session.categoryHistory(categoryID)
		} catch {
			present(error)
			return nil
		}
	}

	/// A report read against the open budget. A failure is shown here and
	/// comes back as `nil`; a cancelled read, as a screen moves on, is quiet.
	public func report<T: Sendable>(_ read: @Sendable (any BudgetSession) async throws -> T) async -> T? {
		guard let session else { return nil }
		do {
			return try await read(session)
		} catch FfiError.Cancelled {
			return nil
		} catch {
			present(error, isRefresh: true)
			return nil
		}
	}

	/// A read whose failure the caller shows itself, next to the field that
	/// caused it, so no alert repeats it.
	public func quietly<T: Sendable>(_ read: @Sendable (any BudgetSession) async throws -> T) async throws -> T? {
		guard let session else { return nil }
		return try await read(session)
	}

	/// A read whose error the caller shows where it happened, such as the
	/// report editor's preview. Nil when no budget is open, it was cancelled, or
	/// another budget opened meanwhile.
	public func attempt<T: Sendable>(_ read: @Sendable (any BudgetSession) async throws -> T) async -> Result<T, any Error>? {
		guard let session else { return nil }
		#if DEBUG
		if let sampleReadFailure { return .failure(sampleReadFailure) }
		#endif
		let result: Result<T, any Error>
		do {
			result = .success(try await read(session))
		} catch FfiError.Cancelled {
			return nil
		} catch {
			result = .failure(error)
		}
		return self.session === session ? result : nil
	}

	/// A write that isn't a `Command`, such as a dashboard edit. Like
	/// `perform`, it shows its own error and refreshes on success. One `outsideUndo` changes no
	/// card, and the core still has what the last undoable change did to them.
	@discardableResult
	public func change<T: Sendable>(outsideUndo: Bool = false, _ write: @Sendable (any BudgetSession) async throws -> T) async -> T? {
		guard let session else { return nil }
		let before = commits.value
		do {
			let result = try await write(session)
			showOwnCommit(since: before)
			stepCount += 1
			let effects = outsideUndo ? nil : await cardEffects(in: session)
			await refresh()
			noteCards(effects)
			return result
		} catch {
			present(error, saved: savedNothing(since: before))
			return nil
		}
	}

	/// A write whose page says for itself why nothing was saved. Any other failure still shows as an alert.
	public func change<T: Sendable>(unsaved: (any Error) -> Void, _ write: @Sendable (any BudgetSession) async throws -> T) async -> T? {
		guard let session else { return nil }
		let before = commits.value
		do {
			let result = try await write(session)
			showOwnCommit(since: before)
			stepCount += 1
			let effects = await cardEffects(in: session)
			await refresh()
			noteCards(effects)
			return result
		} catch {
			let saved = savedNothing(since: before)
			if saved == false, ErrorPresentation(error) != .nothing { unsaved(error) } else { present(error, saved: saved) }
			if case .readOnly(let kind) = ErrorPresentation(error) { readOnly = kind }
			return nil
		}
	}

	/// A write that isn't a `Command`, from a sheet that shows the core's
	/// `Invalid` message beside its own fields, as `perform(_:inline:)` does.
	@discardableResult
	public func change<T: Sendable>(_ write: @Sendable (any BudgetSession) async throws -> T, inline: (String) -> Void) async -> T? {
		guard let session else { return nil }
		let before = commits.value
		do {
			let result = try await write(session)
			showOwnCommit(since: before)
			stepCount += 1
			let effects = await cardEffects(in: session)
			await refresh()
			noteCards(effects)
			return result
		} catch {
			if case .inline(let message) = ErrorPresentation(error) {
				inline(message)
			} else {
				present(error, saved: savedNothing(since: before))
			}
			return nil
		}
	}

	public var canEditDashboards: Bool { session?.canEditDashboards ?? false }
	public var canPlanTransfers: Bool { session?.canPlanTransfers ?? false }

	/// The account a register or Move money last used: one opened, or one a transaction was added to.
	public private(set) var lastUsedAccountID: String?

	public func noteUsed(account id: String) {
		if lastUsedAccountID != id { lastUsedAccountID = id }
	}

	/// The account on screen. `nil` in the combined registers and everywhere else.
	public var accountOnScreen: String? {
		if case .account(let id) = destination { return id }
		return nil
	}

	/// Where Move money starts: the account on screen, else the last one used, else the first in the sidebar.
	public var currentAccountID: String {
		if let accountOnScreen { return accountOnScreen }
		let open = overview?.accounts.filter { !$0.isInactive } ?? []
		if let lastUsedAccountID, open.contains(where: { $0.id == lastUsedAccountID }) { return lastUsedAccountID }
		return open.first?.id ?? ""
	}

	/// What every budget-cell, hold and goal amount field asks the core: it
	/// opens on the open budget's currency. Fields build it when they open,
	/// never earlier, so it is never another budget's.
	public var budgetAmountReader: any AmountReader {
		CoreAmountReader(isBudgetField: true, currency: overview?.currencyCode, hideDecimals: format.hidesDecimals)
	}

	/// Stamps the budget as one-scale, which hides the notice and the audit's
	/// `oldScaleAmounts` finding, and reloads what shows them (CLS-12.20).
	public func dismissOldScaleNotice() async {
		guard await change(outsideUndo: true, { try await $0.dismissOldScaleNotice() }) != nil else { return }
		if case .budget(.some) = integrityReport {
			integrityReport = .budget(findings: nil)
			await refresh()
		}
	}

	/// A Try Again for the budget the error came from. Another budget in the window means there's
	/// nothing to try, and the same one loaded again still counts.
	func ifStillOpen(_ retry: @escaping @MainActor (WorkspaceModel) async -> Void) -> (@MainActor () async -> Void)? {
		guard let session else { return nil }
		return ifStillOpen(session, at: overview?.document) { [weak self] in
			if let self { await retry(self) }
		}
	}

	private func ifStillOpen(_ session: any BudgetSession, at document: URL?, retry: (@MainActor () async -> Void)?) -> (@MainActor () async -> Void)? {
		let isStillOpen: @MainActor () -> Bool = { [weak self] in
			guard let self, let open = self.session else { return false }
			return open === session || document.map(self.isOpen) == true
		}
		guard let retry, isStillOpen() else { return nil }
		return { if isStillOpen() { await retry() } }
	}

	/// Runs one command. Errors are shown here; `false` means nothing changed.
	@discardableResult
	public func perform(_ command: Command) async -> Bool {
		guard let session else { return false }
		let document = overview?.document
		switch await run(command) {
		case .done:
			await askAboutValuesBelowZero(after: command)
			return true
		case .noBudget:
			return false
		case .failed(let error, let saved):
			present(error, saved: saved, retry: ifStillOpen(session, at: document) { [weak self] in await self?.perform(command) })
			return false
		}
	}

	enum CommandResult {
		case done
		case noBudget
		case failed(any Error, saved: Bool?)
	}

	/// Runs one command and leaves its failure to the caller.
	func run(_ command: Command) async -> CommandResult {
		guard let session else { return .noBudget }
		let before = commits.value
		let holding = CardShelf.mayUseUp(command) ? cards.holdingMoney : []
		do {
			try await performed(command, in: session)
			cards.spent(from: holding)
			showOwnCommit(since: before)
			stepCount += 1
			ownEdit = Celebrations.mayReachGoal(after: command) ? (stepCount, changeCount) : nil
			let effects = await cardEffects(in: session)
			await refresh(rereadsPictures: CardShelf.mayChangePicture(command))
			noteCards(effects)
			return .done
		} catch {
			return .failed(error, saved: savedNothing(since: before))
		}
	}

	/// Read before anything else can change the budget. The names in the message need the refresh.
	private func cardEffects(in session: any BudgetSession) async -> (step: Int, CardEffects)? {
		let step = stepCount
		return (try? await session.cardEffects()).map { (step, $0) }
	}

	/// A card that came back or left with a change to something else says so, on the change's own toast.
	private func noteCards(_ effects: (step: Int, CardEffects)?) {
		guard let (step, effects) = effects, step == stepCount, let message = cards.news(of: effects, accounts: overview?.accounts ?? []) else { return }
		cardNews = CardNews(step: step, message: message)
	}

	private func askAboutValuesBelowZero(after command: Command) async {
		let saved: String? = switch command {
		case .addTransaction(let draft): draft.id
		case .editTransaction(let id, _): id
		case .saveTransactionWithEnvelope(_, let id, let draft): id ?? draft.id
		case .duplicateTransaction(_, let copy): copy
		default: nil
		}
		guard let saved, let session else { return }
		do {
			valuesBelowZero = try await session.valueBelowZero(saved)
		} catch {
			if case .inline(let message) = ErrorPresentation(error) {
				alert = ErrorAlert(title: Self.valueCheckFailed, message: message)
			} else {
				present(error)
			}
		}
	}

	static let valueCheckFailed = "We couldn't check the account's value"

	/// An import from a review sheet. VAL-8.4's prompts are worked out from the
	/// import before it is written and shown once it is. The check plans the
	/// same import, so when it fails, the import would too, and nothing is written.
	@discardableResult
	public func performImport(_ command: Command, inline: (String) -> Void) async -> Bool {
		guard let session else { return false }
		let prompts: [ValueBelowZero]
		do {
			prompts = try await session.valueBelowZeroForImport(command)
		} catch {
			show(error, saved: false, inline: inline)
			return false
		}
		guard await perform(command, inline: inline) else { return false }
		valuesBelowZero = prompts
		return true
	}

	/// "Continue": the next account's prompt, if any.
	public func dismissValueBelowZero() {
		if !valuesBelowZero.isEmpty { valuesBelowZero.removeFirst() }
	}

	/// "Update value…": the update sheet for the prompt's account, dated the row's date.
	/// The alert has already taken the prompt off the queue.
	public func updateValue(after prompt: ValueBelowZero) async {
		let today = Self.today()
		let name = (try? await session?.assetValueStatus(prompt.accountId, today: today))?.accountName ?? ""
		let editor = AssetValueEditorModel(workspace: self, accountID: prompt.accountId, accountName: name, editing: nil, today: today)
		if let day = CivilDate.date(prompt.date) { editor.date = day }
		belowZeroEditor = editor
	}

	/// What Settings, Currency lists: Actual's currencies, "None" first.
	public func currencyOptions() async -> [CurrencyOption] {
		do {
			return try await library.currencies()
		} catch {
			present(error)
			return []
		}
	}

	/// Settings, Currency (CLS-12.23). One undo step; only how amounts are shown changes.
	@discardableResult
	public func setCurrency(_ code: String) async -> Bool {
		await perform(.setCurrency(code: code))
	}

	/// Settings, Number format (CLS-12.24). One undo step; only how amounts are shown changes.
	@discardableResult
	public func setNumberFormat(_ style: NumberStyle) async -> Bool {
		await perform(.setNumberFormat(style: style))
	}

	/// Settings, Hide decimal places (CLS-12.24).
	@discardableResult
	public func setHideFraction(_ hidden: Bool) async -> Bool {
		await perform(.setHideFraction(hidden: hidden))
	}

	/// Settings, Symbol position (CLS-12.24).
	@discardableResult
	public func setSymbolFirst(_ symbolFirst: Bool) async -> Bool {
		await perform(.setSymbolPosition(symbolFirst: symbolFirst))
	}

	/// Settings, Add space between amount and symbol (CLS-12.24).
	@discardableResult
	public func setSymbolSpace(_ space: Bool) async -> Bool {
		await perform(.setSymbolSpace(space: space))
	}

	/// A command from a sheet that shows the core's `Invalid` message beside
	/// its own fields. Every other error is shown as `perform` shows it.
	@discardableResult
	public func perform(_ command: Command, retry: (@MainActor () async -> Void)? = nil, recorded: (Int) -> Void = { _ in }, inline: (String) -> Void) async -> Bool {
		guard let session else { return false }
		let document = overview?.document
		let before = commits.value
		let holding = CardShelf.mayUseUp(command) ? cards.holdingMoney : []
		do {
			#if DEBUG
			if let failure = sampleWriteFailure {
				sampleWriteFailure = nil
				throw failure
			}
			#endif
			let effect = try await performed(command, in: session).interest
			cards.spent(from: holding)
			showOwnCommit(since: before)
			stepCount += 1
			recorded(stepCount)
			if let effect { interestNews = InterestNews(step: stepCount, effect: effect) }
			ownEdit = Celebrations.mayReachGoal(after: command) ? (stepCount, changeCount) : nil
			let effects = await cardEffects(in: session)
			await refresh(rereadsPictures: CardShelf.mayChangePicture(command))
			noteCards(effects)
			await askAboutValuesBelowZero(after: command)
			return true
		} catch {
			show(error, saved: savedNothing(since: before), retry: ifStillOpen(session, at: document, retry: retry), inline: inline)
			return false
		}
	}

	/// Without a `retry` the alert only closes, and the form behind it still has its own button.
	func show(_ error: any Error, saved: Bool?, retry: (@MainActor () async -> Void)? = nil, inline: (String) -> Void) {
		if case .inline(let message) = ErrorPresentation(error) {
			inline(message)
		} else {
			present(error, saved: saved, retry: retry)
		}
	}

	/// The local civil date (PLAN §9 #14): time zones never shift it, and it
	/// is Gregorian whatever calendar `calendar` reads dates in.
	public nonisolated static func today(_ now: Date = AppClock.shared.now, calendar: Calendar = .current) -> String {
		let parts = calendar.civil.dateComponents([.year, .month, .day], from: now)
		return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 1, parts.day ?? 1)
	}

	/// The inverse of `today`: a `YYYY-MM-DD` civil date as a local-noon `Date`.
	public nonisolated static func date(fromCivil text: String, calendar: Calendar = .current) -> Date? {
		let parts = text.split(separator: "-").compactMap { Int($0) }
		guard parts.count == 3 else { return nil }
		return calendar.civil.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12))
	}

	/// The recent files, each looked for again, so one moved or deleted
	/// shows as missing or drops off.
	public func showOpenPicker() {
		dropFailure()
		recents.forgetMissing()
		isOpenPickerShown = true
	}

	public func openListedBudget(_ budget: RecentBudgets.Entry) async {
		isOpenPickerShown = false
		await openDocument(budget.document)
	}

	/// Closes this window's budget as Close Budget does, so its lock and
	/// snapshots settle, then opens the chosen one.
	public func switchTo(_ budget: RecentBudgets.Entry) async {
		guard phase != .working else { return }
		if overview.map({ RecentBudgets.key($0.document) }) == budget.id { return }
		guard await mayReplaceBudget() else { return }
		dropFailure()
		openingName = budget.name ?? DocumentNames.name(of: budget.document)
		defer { openingName = nil }
		await closeBudget()
		await reopen(document: budget.document, asking: true)
		if phase != .open { recents.forgetMissing() }
	}

	public func askToDelete(name: String?, document: URL) {
		guard !isOnboardingActive else { return }
		pendingDeletion = BudgetDeletion(name: name, document: document, isOpen: overview.map { RecentBudgets.key($0.document) } == RecentBudgets.key(document))
	}

	/// Moves the budget's file to the Trash, closing it first when this
	/// window has it open. A budget another window or process holds is left alone,
	/// and this window keeps it open too.
	public func confirmDeletion(_ deletion: BudgetDeletion) async {
		pendingDeletion = nil
		guard phase != .working else { return }
		let otherHolders = recents.holderCount(deletion.document) - (deletion.isOpen ? 1 : 0)
		guard !(deletion.isOpen && readOnly == .openElsewhere) else {
			present(FfiError.Io(message: "\(deletion.title) is open in another copy of Veritas. Close it there first."))
			return
		}
		guard otherHolders <= 0 else {
			present(FfiError.Io(message: "\(deletion.title) is open in another window. Close it there first."))
			return
		}
		if deletion.isOpen {
			await closeBudget()
			guard !recents.isHeld(deletion.document) else {
				present(FfiError.Io(message: "\(deletion.title) is open in another window. Close it there first."))
				return
			}
		}
		let job = working.begin(WorkingWords.deleting(deletion.title))
		var isDeleted = false
		defer { working.end(job, saying: isDeleted ? WorkingWords.finished : nil) }
		do {
			try await recents.withAccess(to: deletion.document) { [localSettings] url in try await library.trashBudget(document: url, settings: localSettings) }
			isDeleted = true
		} catch {
			present(error)
			return
		}
		recents.remove(deletion.document)
	}

	public func undo() async {
		guard canUndo else { return }
		await takeStep(WorkingWords.undoing, again: { await $0.undo() }) { try await $0.undoStep(of: $1) }
	}

	/// Closing the budget waits for a step on its way, as it does for a packet being saved.
	private func takeStep(
		_ line: String,
		again: @escaping @MainActor (WorkspaceModel) async -> Void,
		_ step: @escaping @MainActor (WorkspaceModel, any BudgetSession) async throws -> Void
	) async {
		guard let session, !isOnboardingActive else { return }
		let document = overview?.document
		let job = working.begin(line)
		let done = Locked(false)
		defer { working.end(job, saying: done.value ? WorkingWords.finished : nil) }
		await afterKeptWrites { model in
			guard model.session === session else { return }
			let before = model.commits.value
			do {
				try await step(model, session)
				model.showOwnCommit(since: before)
				model.stepCount += 1
				if !model.unseenPayoffs.isEmpty { model.unseenPayoffs = [] }
				model.invalidateCardTitles()
				done.set(true)
			} catch {
				model.present(error, saved: model.savedNothing(since: before), retry: model.ifStillOpen(session, at: document) { [weak model] in
					if let model { await again(model) }
				})
			}
		}.value
		if done.value { await refresh() }
	}

	/// A write whose refusal the caller shows itself, as `perform(_:inline:)` does.
	/// `wrote` says whether the answer means the budget changed, and `recorded` gets that change's step.
	@discardableResult
	public func change<T: Sendable>(
		inline: (String) -> Void,
		wrote: (T) -> Bool = { _ in true },
		recorded: (Int) -> Void = { _ in },
		_ write: @Sendable (any BudgetSession) async throws -> T
	) async -> T? {
		guard let session else { return nil }
		let before = commits.value
		do {
			let result = try await write(session)
			var effects: (step: Int, CardEffects)?
			if wrote(result) {
				showOwnCommit(since: before)
				stepCount += 1
				recorded(stepCount)
				effects = await cardEffects(in: session)
			}
			await refresh()
			noteCards(effects)
			return result
		} catch {
			if case .inline(let message) = ErrorPresentation(error) {
				inline(message)
			} else {
				present(error, saved: savedNothing(since: before))
			}
			return nil
		}
	}

	public func redo() async {
		guard canRedo else { return }
		await takeStep(WorkingWords.redoing, again: { await $0.redo() }) { try await $0.redoStep(of: $1) }
	}

	/// The window closed. Its sheets' models hold this model, so they go
	/// first, and the window's model can go with the window.
	public func closeWindow() async {
		documentWaiting = nil
		// Nobody is left to answer, and a save under way is waited for.
		answerReplacingDeleted(false)
		agreedToReplace = true
		await onboarding?.abandon()
		if let csvDraft { await giveUp(csvDraft) }
		await closeBudget()
		withholding = nil
		pendingWithholding = nil
		belowZeroEditor = nil
		valuesBelowZero = []
		onboarding = nil
		lessonReplay = nil
		transactionImport = nil
		csvImport = nil
		csvMappings = nil
		ynabImport = nil
		ynabPairs = nil
		heldYnabPairs = nil
		upgrade = nil
		reverting = nil
		retry = nil
		refreshing?.cancel()
		refreshing = nil
		refreshingID = nil
	}

	/// Working until the session has closed, so nothing opens or switches meanwhile.
	public func closeBudget() async {
		if !Self.isReloadingFromElsewhere { await finishKeptWrites() }
		answerReplacingDeleted(false)
		agreedToReplace = false
		phase = .working
		billReminder = nil
		wrappedStoryYear = nil
		exportReview = nil
		hold(nil)
		bridge?.stop()
		bridge = nil
		pendingProposalChanges = 0
		interest = nil
		interestFailed = false
		interestNews = nil
		unseenPayoffs = []
		lostLoanInterest = 0
		maintenance?.cancel()
		maintenance = nil
		upgradeOfferPending = false
		actualEdits = []
		heldYnabPairs = nil
		if let session {
			closingSession = (session, Task { await session.close() })
			self.session = nil
		}
		let closing = closingSession
		await closing?.closed.value
		if closingSession?.session === closing?.session { closingSession = nil }
		if !Self.isReloadingFromElsewhere { leaveBudget(closing?.session) }
		movedFromThisMac = nil
		overview = nil
		settingsDocument = nil
		readOnly = nil
		trouble = nil
		canExport = false
		settings = nil
		collapsedGroups = []
		pins = []
		packets = [:]
		unreadPackets = []
		isSetupPending = false
		cardTitles = [:]
		cardTitlesLoaded = false
		identities = .empty
		cards.clear()
		cardSecrets.clear()
		cardRequest = nil
		cardNews = nil
		tagDirectory = .empty
		integrityReport = nil
		sheet = nil
		comparedScenarios = []
		pendingBillID = nil
		pendingEnvelopeID = nil
		pendingNewBill = nil
		destination = .start
		backHistory = []
		forwardHistory = []
		pageBack = nil
		phase = .empty
	}

	/// The session has closed for good, so nothing more can be written to its budget.
	/// Keeping a conflict's other version opens the same budget again, under whatever sheet is open.
	private func leaveBudget(_ closed: (any BudgetSession)?, for next: URL? = nil) {
		// The conflict is asked about again next time, and the other version may be the one kept.
		if conflict != nil || closed?.closedInConflict == true { keepMovedOnThisMac() }
		keepUnwrittenOnThisMac(for: settingsDocument)
		movedFromThisMac = nil
		lastShown = [:]
		if let next, isOpen(next) { return }
		isPacketSheetOpen = false
		openBudget = UUID()
	}

	/// Commits announced since the last time `changeCount` moved: one bump
	/// and one refresh for however many arrived together.
	private func showAnnouncedCommits() async {
		let announced = commits.value
		guard announced != shownCommits else { return }
		shownCommits = announced
		noteChanged()
		await refresh(rereadsPictures: pictureSafeCommands == 0)
	}

	@discardableResult
	private func performed(_ command: Command, in session: any BudgetSession) async throws -> CommandNews {
		let isSafe = !CardShelf.mayChangePicture(command)
		if isSafe { pictureSafeCommands += 1 }
		defer { if isSafe { pictureSafeCommands -= 1 } }
		let news = try await session.performNoting(command)
		notePayoffs(news.paidOff)
		return news
	}

	/// After a write this window made. A session that announces commits has
	/// counted them by now; one that doesn't still moves `changeCount` once.
	private func showOwnCommit(since before: Int) {
		let announced = commits.value
		if announced > before, shownCommits >= announced { return }
		shownCommits = announced
		noteChanged()
	}

	/// `false` when a write that failed changed nothing. The core announces every commit before
	/// it answers, even when it hits a bug, so with one announced we can't be sure.
	func savedNothing(since before: Int) -> Bool? {
		commits.value == before ? false : nil
	}

	private func noteChanged() {
		changeCount += 1
		bridge?.noteChange()
		invalidateCardTitles()
	}

	/// One refresh at a time. A call while one runs waits for it, and it runs
	/// once more so the caller sees everything up to its call. The reopen
	/// after a reload runs inside the refresh and can't wait for itself, so
	/// its call only asks for that next round.
	public func refresh() async {
		await refresh(rereadsPictures: true)
	}

	private func refresh(rereadsPictures: Bool) async {
		self.rereadsPictures = self.rereadsPictures || rereadsPictures
		if let refreshing {
			refreshesAgain = true
			if Self.insideRefresh { return }
			await refreshing.value
			return
		}
		let id = UUID()
		let task = Task { [weak self] in
			guard let self else { return }
			repeat {
				self.refreshesAgain = false
				await self.refreshOnce()
			} while self.refreshesAgain
			if self.refreshingID == id {
				self.refreshing = nil
			}
		}
		refreshing = task
		refreshingID = id
		await task.value
	}

	private func refreshInterest(from session: any BudgetSession) async {
		do {
			let waiting = try await session.interestOverview(today: Self.today())
			guard self.session === session else { return }
			if waiting != interest { interest = waiting }
			if interestFailed { interestFailed = false }
		} catch FfiError.Cancelled {
			// Closing or reopening cut it short.
		} catch {
			guard self.session === session else { return }
			interest = nil
			interestFailed = true
		}
	}

	/// Reads the Wallet's cards again, as its page's Try Again does.
	public func refreshCards() async {
		guard let session else { return }
		await cards.refresh(from: session)
		await cardSecrets.refresh()
	}

	private func refreshOnce() async {
		// The reload refreshes once it has the new session.
		guard reloading == nil, let session else { return }
		do {
			let overview = try await session.overview()
			// A reload held for a sheet still leaves the window current.
			if overview.reloadNeeded, !holdsReload {
				await Self.$insideRefresh.withValue(true) { await reloadChangedDocument() }
				return
			}
			guard self.session === session else { return }
			await settle(session, at: overview.document)
			guard self.session === session else { return }
			let rereadsPictures = self.rereadsPictures
			self.rereadsPictures = false
			await cards.refresh(from: session, rereadsPictures: rereadsPictures)
			await cardSecrets.refresh()
			guard self.session === session else { return }
			apply(overview)
			// What held the reload can close while the lines above wait, and it saw the overview before this one.
			if overview.reloadNeeded, !holdsReload {
				await Self.$insideRefresh.withValue(true) { await reloadChangedDocument() }
				return
			}
			if let notice = overview.documentNotice { await session.noticeShown(notice) }
			// Solved, so the next one is news even when it reads the same. Until it has been
			// tried since opening, no problem says nothing.
			if hasMaintained, overview.unaddedEntries == nil { dismissals.restore(NoticeDismissals.schedules) }
			if !overview.isChecking, overview.snapshotProblem == nil { dismissals.restore(NoticeDismissals.snapshots) }
			pendingProposalChanges = Int((try? await session.proposalPendingChanges()) ?? 0)
			await refreshInterest(from: session)
			let lost = (try? await session.lostLoanInterest()) ?? 0
			if lost != lostLoanInterest { lostLoanInterest = lost }
			let upgraded = Set(try await session.appliedMigrations().filter { !$0.closed }.map(\.key))
			if upgraded != upgradedKeys { upgradedKeys = upgraded }
			let shown = try await Self.identities(of: session)
			if shown != identities { identities = shown }
			await refreshTags(of: session)
			try await readPacketsAndPins(of: session)
			if sheet == .integrityReport, integrityReport == .budget(findings: nil) {
				integrityReport = .budget(findings: try await session.integrityFindings())
			}
		} catch {
			// A conflict's choice ends with a refresh of its own.
			guard self.session === session, !isResolvingConflict else { return }
			present(error, isRefresh: true)
		}
	}

	/// A `NotFound` asks for a refresh, except from a refresh, which would loop.
	public func present(
		_ error: any Error,
		during operation: Operation = .change,
		isRefresh: Bool = false,
		saved: Bool? = nil,
		retry: (@MainActor () async -> Void)? = nil
	) {
		let operation = isRefresh && operation == .change ? .read : operation
		switch ErrorPresentation(error, during: operation, saved: operation == .read ? true : saved).withoutField {
		case .nothing, .inline:
			break
		case .refresh:
			if !isRefresh {
				Task { await refresh() }
			}
		case .readOnly(let kind):
			readOnly = kind
		case .integrityReport(let problems):
			if operation == .importing || operation == .importingYnab || session == nil {
				integrityReport = .refusedImport(problems: problems)
				sheet = .integrityReport
			} else {
				showIntegrityReport()
			}
		case .alert(let content):
			if operation == .read, isPageFailing { return }
			self.retry = content.offersRetry ? retry : nil
			if content.offersRetry, isRefresh, retry == nil {
				self.retry = { [weak self] in await self?.readAgain() }
			}
			isReadAlert = operation == .read
			alert = self.retry == nil ? content.withoutRetry : content
		}
	}

	func sayItKeepsChanging() {
		(retry, isReadAlert, alert) = (nil, false, ErrorPresentation.keepsChanging)
	}

	/// Every open screen reads its figures again, though nothing changed.
	func readAgain() async {
		changeCount += 1
		await refresh()
	}

	/// The page shows why it can't load, so no alert repeats it over the page.
	public func pageFails(_ isFailing: Bool) {
		isPageFailing = isFailing
		if isFailing, isReadAlert { alert = nil }
	}

	public func retryFailedAction() async {
		let action = retry
		retry = nil
		await action?()
	}

	/// A bill another screen asked Bills or Automations to open, such as a bill's rule on the Rules page.
	public var pendingBillID: String?
	/// An envelope another page asked Budget to select, such as a gift card's.
	public private(set) var pendingEnvelopeID: String?
	/// ⌘K's New Bill, New Paycheck or New Scheduled Transaction, waiting for its page to open the editor.
	public var pendingNewBill: BillFiling?

	/// Opens Budget on one envelope, which Budget selects once it has loaded.
	public func openEnvelope(_ id: String) {
		go(to: .screen(.budget), arrival: .drill)
		pendingEnvelopeID = id
	}

	func takePendingEnvelope() -> String? {
		defer { if pendingEnvelopeID != nil { pendingEnvelopeID = nil } }
		return pendingEnvelopeID
	}

	/// Opens a schedule on the page it's filed on (BL-7 rule 8).
	public func openBill(_ id: String) async {
		let today = Self.today()
		switch await attempt({ try await $0.bills(today: today) }) {
		case .success(let bills):
			guard let bill = bills.first(where: { $0.id == id }) else { return await readAgain() }
			go(to: .screen(bill.filing.page))
			pendingBillID = id
		case .failure(let error):
			present(error, isRefresh: true) { [weak self] in await self?.openBill(id) }
		case nil: break
		}
	}

	/// How the current page was reached, which picks its transition: a page
	/// opened from a row on another page pushes in, anything else fades through.
	public enum Arrival: Sendable {
		case peer
		case drill
		/// Back to the page a drill started from.
		case back
	}

	public private(set) var arrival = Arrival.peer
	@ObservationIgnored private var drilledFrom: Destination?

	/// Go › Back and Forward: the pages this window showed of the budget open in it, oldest first.
	public private(set) var backHistory: [Destination] = []
	public private(set) var forwardHistory: [Destination] = []
	public static let historyLimit = 50

	/// A step back within the page, such as shrinking an opened Reports card,
	/// taken before Back leaves the page. Showing another page drops it.
	public var pageBack: (@MainActor () -> Void)?

	public var canGoBack: Bool { pageBack != nil || !backHistory.isEmpty }
	public var canGoForward: Bool { !forwardHistory.isEmpty }

	public func go(to destination: Destination, arrival: Arrival = .peer) {
		if destination == .screen(.settings) {
			isFindShown = false
			isSettingsShown = true
			return
		}
		guard wrappedStoryYear == nil else { return }
		if overview != nil, destination != self.destination {
			backHistory = Array((backHistory + [self.destination]).suffix(Self.historyLimit))
			forwardHistory = []
		}
		show(destination, arrival: arrival)
	}

	/// The sidebar, the Go menu and the command palette open a section where it was last left.
	public func open(section: Screen) {
		go(to: .screen(section.opening(defaults: preferences)))
	}

	public func goBack() {
		guard wrappedStoryYear == nil else { return }
		if let pageBack {
			self.pageBack = nil
			pageBack()
			return
		}
		guard let previous = popReachable(&backHistory) else { return }
		forwardHistory.append(destination)
		show(previous, arrival: .back)
	}

	public func goForward() {
		guard wrappedStoryYear == nil, let next = popReachable(&forwardHistory) else { return }
		backHistory.append(destination)
		show(next, arrival: .peer)
	}

	/// The last page in `history` that's still there and isn't the one showing: an account deleted since is skipped.
	private func popReachable(_ history: inout [Destination]) -> Destination? {
		while let last = history.popLast() {
			if last == destination { continue }
			if case .account(let id) = last, let overview, !overview.accounts.contains(where: { $0.id == id }) { continue }
			return last
		}
		return nil
	}

	private func show(_ destination: Destination, arrival: Arrival) {
		isSettingsShown = false
		pageBack = nil
		pendingBillID = nil
		pendingEnvelopeID = nil
		pendingNewBill = nil
		Signposts.pageBegan(destination)
		if arrival == .drill {
			drilledFrom = self.destination
			self.arrival = .drill
		} else if self.arrival == .drill, destination == drilledFrom {
			drilledFrom = nil
			self.arrival = .back
		} else {
			drilledFrom = nil
			self.arrival = arrival
		}
		self.destination = destination
		if case .account(let id) = destination { noteUsed(account: id) }
		if case .screen(let screen) = destination { screen.rememberTab(defaults: preferences) }
		isFindShown = false
	}

	public func openWrappedStory(year: Int32) {
		isSettingsShown = false
		wrappedStoryYear = year
	}

	public func closeWrappedStory() {
		wrappedStoryYear = nil
		focusRequest += 1
	}

	public func perform(_ command: PaletteCommand) {
		guard !isPageCovered else { return }
		switch command {
		case .newBill: startNewBill(.bill)
		case .newPaycheck: startNewBill(.paycheck)
		case .newScheduledTransaction: startNewBill(.scheduled)
		case .addCard:
			go(to: .screen(.wallet))
			if readOnly == nil { cardRequest = .add }
		case .connectAIApp:
			openMagicMoney(.connection)
		case .copySnapshot:
			openMagicMoney(.snapshot)
		case .reviewSuggestions:
			openMagicMoney(.suggestions)
		case .pasteAIReply:
			pasteAIReply()
		case .newBudget:
			startNewBudget()
		case .openBudget:
			showOpenPicker()
		case .importActual:
			isImportPanelShown = true
		case .importYnab:
			if canImportYnab { isYnabPickerShown = true }
		case .importBankFile:
			if importTargetAccount != nil { isTransactionFilePickerShown = true }
		case .importAppCsv:
			if canImportAppCsv { isAppCsvPickerShown = true }
		case .csvMappings:
			if readOnly == nil { showCsvMappings() }
		case .renameBudget:
			startRenamingBudget()
		case .watchFolder:
			Task { await chooseFolderToWatch() }
		case .checkBudget:
			showIntegrityReport()
		case .upgrade:
			if readOnly == nil { showUpgrade() }
		case .closeBudget:
			Task { await closeBudget() }
		default:
			sheet = command.sheet
		}
	}

	private func startNewBill(_ filing: BillFiling) {
		go(to: .screen(filing.page))
		pendingNewBill = readOnly == nil ? filing : nil
	}

	public func openMagicMoney(_ part: MagicMoneyPart) {
		magicMoneyPart = part
		go(to: .screen(.magicMoney))
	}

	/// Opens Magic Money and has it read what an AI app's reply left on the clipboard.
	public func pasteAIReply() {
		guard readOnly == nil else { return }
		openMagicMoney(.suggestions)
		isReplyPastePending = true
	}

	/// Opens the card's account, or the Wallet with the card picked for one that has none.
	public func openCard(_ id: String) {
		guard let card = cards.card(id) else { return }
		guard let account = card.account else {
			pendingCardID = id
			go(to: .screen(.wallet))
			return
		}
		go(to: .account(id: account.id), arrival: .drill)
	}

	public func showSettings(target: String) {
		settingsTarget = target
		go(to: .screen(.settings))
	}

	public func activate(_ item: PaletteItem) {
		isPaletteShown = false
		switch item.target {
		case .go(.screen(let screen)): open(section: screen)
		case .go(let destination): go(to: destination)
		case .card(let id): openCard(id)
		case .cardAction(let id, let action):
			openCard(id)
			cardRequest = .money(cardID: id, action)
		case .perform(let command): perform(command)
		}
	}

	func remindAboutBills(in session: any BudgetSession, defaults: UserDefaults? = nil) async {
		let defaults = defaults ?? preferences
		billReminder = nil
		guard NudgePreferences.remindsAboutBills(defaults: defaults) else { return }
		let days = NudgePreferences.billReminderDays(defaults: defaults)
		let today = Self.today()
		let due = (try? await session.upcoming(days: UInt32(days), today: today)) ?? []
		let reminder = BillWords.reminder(due, today: today, days: days)
		if let reminder, dismissals.hides("billReminder", saying: "\(reminder)|\(today)") { return }
		billReminderPage = BillWords.reminderBills(due).allSatisfy { $0.filing == .scheduled } ? .automations : .bills
		billReminder = reminder
	}

	/// Until the next day with something due.
	public func dismissBillReminder() {
		if let billReminder { dismissals.dismiss("billReminder", saying: "\(billReminder)|\(Self.today())", lasts: .untilItChanges) }
		billReminder = nil
	}

	public func setCollapsedGroups(_ groups: Set<String>) {
		collapsedGroups = groups
		if let document = settingsDocument {
			localSettings.setCollapsedGroups(groups, for: document)
		}
	}

	public func registerColumnWidths(_ scope: RegisterScope) -> RegisterColumnWidths {
		guard let document = settingsDocument else { return RegisterColumnWidths() }
		return localSettings.registerColumnWidths(for: document, register: scope.settingsKey)
	}

	private func registerTotalsKey(_ scope: RegisterScope) -> String? {
		settingsDocument.map { "\($0.path(percentEncoded: false))|\(scope.settingsKey)" }
	}

	var registerTotalsStamp: RegisterTotalsStamp {
		RegisterTotalsStamp(session: sessionsOpened, change: changeCount)
	}

	public func seenRegisterTotals(_ scope: RegisterScope) -> RegisterTotals? {
		guard let key = registerTotalsKey(scope), let seen = registerTotalsSeen[key] else { return nil }
		guard seen.stamp == registerTotalsStamp else {
			registerTotalsSeen[key] = nil
			return nil
		}
		return seen.totals
	}

	/// `stamp` is taken when the read began, so a read an edit or a reopen overtook is never kept.
	func rememberRegisterTotals(_ totals: RegisterTotals, for scope: RegisterScope, readAt stamp: RegisterTotalsStamp) {
		guard let key = registerTotalsKey(scope), stamp == registerTotalsStamp else { return }
		registerTotalsSeen[key] = (totals, stamp)
	}

	/// Reads a combined register's totals before it's opened, and again after each edit. A failure
	/// stays quiet and keeps nothing, so the register shows loading and reads them itself.
	public func preloadRegisterTotals(_ scope: RegisterScope) async {
		guard seenRegisterTotals(scope) == nil else { return }
		let stamp = registerTotalsStamp
		if case .success(let read)? = await attempt({ try await $0.registerTotals(scope, filter: RegisterModel.unfiltered) }) {
			rememberRegisterTotals(read, for: scope, readAt: stamp)
		}
	}

	public func rememberRegisterColumnWidths(_ widths: RegisterColumnWidths, for scope: RegisterScope) {
		guard let document = settingsDocument else { return }
		localSettings.setRegisterColumnWidths(widths, for: document, register: scope.settingsKey)
	}

	public func toggleDense() {
		guard canToggleDense else { return }
		setDense(!isDense)
	}

	public func setDense(_ dense: Bool) {
		isDense = dense
		preferences.set(dense, forKey: BudgetPreferences.denseKey)
	}

	public func chooseMonthCount(_ count: Int?) {
		BudgetMonthCount.choose(count, defaults: preferences)
		chosenMonthCount = BudgetMonthCount.chosen(defaults: preferences)
	}

	/// `failed` takes the error, for a place that shows it itself, with no alert.
	/// `copying` is the file being opened: one that turns out to be a copy
	/// of a budget this Mac has asks first instead of failing. `original` is
	/// where the budget it's a copy of keeps its settings.
	@discardableResult
	private func open(
		during operation: Operation,
		copying document: URL? = nil,
		copyingSettingsOf original: URL? = nil,
		then: (@MainActor () async -> Void)? = nil,
		failed: ((any Error) -> Void)? = nil,
		_ opening: @escaping @MainActor () async throws -> any BudgetSession
	) async -> Bool {
		Signposts.openBegan()
		let previousPhase = phase
		let previousDocument = overview?.document
		phase = .working
		wrappedStoryYear = nil
		// An offer queued for the budget this replaces never shows over the next.
		upgradeOfferPending = false
		actualEdits = []
		heldYnabPairs = nil
		defer { agreedToReplace = false }
		await followMovedBudgets()
		do {
			let opened = try await openingMeter.measure(opening)
			let overview: BudgetOverview
			do {
				overview = try await opened.overview()
				let commits = commits
				// Quirk: the core calls back on its own threads, which don't carry a test's day.
				let clock = AppClock.override
				try await opened.observeChanges { [weak self] in
					commits.update { $0 += 1 }
					Task { @MainActor in await AppClock.$override.withValue(clock) { await self?.showAnnouncedCommits() } }
				}
				await opened.observeNotices { [weak self] in
					Task { @MainActor in await AppClock.$override.withValue(clock) { await self?.refresh() } }
				}
			} catch {
				await opened.close()
				throw error
			}
			let kept = await library.settleSettings(of: opened, at: overview.document, from: nil) { [localSettings] in localSettings.moved($0) }
			if let original { localSettings.copied(from: original, to: kept) }
			// The core forgets retention between opens. It's handed over before
			// anything can reach the session, so no prune uses the default.
			if let retention = localSettings.snapshotRetention(for: kept) {
				do {
					try await opened.setRetention(retention)
				} catch {
					present(error)
				}
			}
			// The open budget's file can be deleted while the next one is made.
			if let session, session !== opened, trouble?.isDeleted == true {
				phase = previousPhase
				guard await mayReplaceBudget() else {
					await opened.close()
					return false
				}
				phase = .working
			}
			// A reload runs inside a write's own refresh, so it can't wait for that write.
			if !Self.isReloadingFromElsewhere { await finishKeptWrites() }
			let closing = session
			if let closing, closing !== opened {
				session = nil
				await closing.close()
			}
			if !Self.isReloadingFromElsewhere { leaveBudget(closing, for: overview.document) }
			lastSavedVisit = nil
			bridge?.stop()
			session = opened
			exportReview = nil
			trouble = nil
			canExport = opened.canExport
			apply(overview)
			settingsDocument = kept
			if overview.document != previousDocument {
				backHistory = []
				forwardHistory = []
			}
			collapsedGroups = localSettings.collapsedGroups(for: kept)
			foldsGroupsOnNextLoad = !Self.isReloadingFromElsewhere && BudgetPreferences.bool(BudgetPreferences.groupsStartCollapsedKey, defaults: preferences, default: false)
			try? await readPacketsAndPins(of: opened)
			if !Self.isReloadingFromElsewhere {
				dismissals = NoticeDismissals(kept: localSettings.dismissedNotices(for: kept)) { [weak self] notices in
					guard let self, let document = settingsDocument else { return }
					localSettings.setDismissedNotices(notices, for: document)
				}
			}
			isSetupPending = localSettings.isSetupPending(for: kept)
			identities = (try? await Self.identities(of: opened)) ?? .empty
			cards.clear()
			cardSecrets.clear()
			await cards.refresh(from: opened)
			await cardSecrets.refresh()
			await refreshTags(of: opened)
			billReminder = nil
			phase = .open
			if let notice = overview.documentNotice { await opened.noticeShown(notice) }
			chosenSource = nil
			hold(overview.document)
			recents.opened(name: overview.name, document: overview.document)
			let settings = BudgetSettingsModel(session: opened, local: localSettings, budget: kept) { [weak self, weak opened] error in
				guard let self, let opened else { return }
				presentHoldingForConflict(error, about: opened)
			}
			settings.onBackupRead = { [weak self, weak settings] backup in
				if backup.lastAt != nil, backup.lastProblem == nil, backup.lastNote == nil { self?.dismissals.restore(NoticeDismissals.backup) }
				if settings?.folderState.url != nil { self?.dismissals.restore(NoticeDismissals.backupFolderUnavailable) }
			}
			self.settings = settings
			startBridge(for: opened)
			// A reload can run inside the write this would wait for.
			if !Self.isReloadingFromElsewhere { await movePacketsAndPinsIntoFile() }
			(hasMaintained, saidNotAdded) = (false, [])
			do {
				noteInterest(try await opened.maintainAddingInterest())
				hasMaintained = true
			} catch {
				present(error, during: .maintaining)
				saidNotAdded.insert(Self.notAdded(error))
			}
			// maintain() may have changed state(): a failed schedule run or snapshot shows its banner now.
			await refresh()
			await remindAboutBills(in: opened)
			startMaintenance(of: opened)
			await settings.connectBackupFolder()
			await settings.startDailyBackups()
			readFolderWatchState()
			return true
		} catch {
			phase = previousPhase == .open ? .open : .empty
			if let document, case DocumentError.copyOf(let name, let settings) = error {
				pendingCopy = PendingCopy(document: document, original: name, settings: settings)
				return false
			}
			if let document, case DocumentError.earlierFileOf(let name, let folder, let settings) = error {
				pendingCopy = PendingCopy(document: document, original: name, settings: settings, upToDateFolder: folder)
				return false
			}
			if let document, case DocumentError.leasedElsewhere(let device, let since) = error {
				pendingLease = PendingLease(document: document, device: device, since: since)
				return false
			}
			if let failed {
				failed(error)
				return false
			}
			present(error, during: operation) { [weak self] in
				guard let self else { return }
				if await self.open(during: operation, copying: document, copyingSettingsOf: original, then: then, opening) {
					await then?()
				} else {
					self.isImportingBudget = false
				}
			}
			return false
		}
	}

	/// Whether this Mac has a default backup folder, as onboarding asks before it offers the step.
	public var hasBackupFolder: Bool { localSettings.hasChosenBackupFolder() }

	/// The list behind Settings › Backups › Budgets on this Mac.
	public func makeStorageModel() -> StorageModel {
		StorageModel(library: library, localSettings: localSettings)
	}

	/// Sets the Mac's default backup folder. A budget that is open hands it to the core now; one opened later gets it then.
	public func chooseBackupFolder(_ folder: URL) async {
		if let settings {
			await settings.chooseDefaultBackupFolder(folder)
		} else {
			try? localSettings.rememberBackupFolder(folder)
		}
	}

	/// Keeping a conflict's other version closes this session, which can fail
	/// a call that was running. So a failure meanwhile waits to see whether
	/// the window still shows this budget. What the person asked for comes
	/// before a check, which runs again.
	private func presentHoldingForConflict(_ error: any Error, about session: any BudgetSession, during operation: Operation = .change) {
		guard self.session === session else { return }
		if isResolvingConflict {
			if heldFailure == nil || heldFailure?.operation == .maintaining { heldFailure = (error, session, operation) }
		} else {
			present(error, during: operation)
			if operation == .maintaining { saidNotAdded.insert(Self.notAdded(error)) }
		}
	}

	/// An alert about the choice itself comes first. The next check reports again what still fails.
	private func presentHeldFailure() {
		guard let held = heldFailure else { return }
		heldFailure = nil
		guard session === held.session, alert == nil else { return }
		present(held.error, during: held.operation)
		if held.operation == .maintaining { saidNotAdded.insert(Self.notAdded(held.error)) }
	}

	private static func notAdded(_ error: any Error) -> ErrorPresentation { ErrorPresentation(error, during: .maintaining).kind }

	private func startMaintenance(of session: any BudgetSession) {
		maintenance?.cancel()
		maintenance = Task { [weak self] in
			await Self.$insideRefresh.withValue(false) {
				while !Task.isCancelled {
					let interval = self?.overview?.isChecking == true ? self?.checkingInterval : self?.maintenanceInterval
					guard let interval else { return }
					try? await Task.sleep(for: interval)
					guard !Task.isCancelled, let self, self.session === session else { return }
					do {
						let added = try await session.maintainAddingInterest()
						guard !Task.isCancelled, self.session === session else { return }
						self.saidNotAdded = []
						if self.heldFailure?.operation == .maintaining { self.heldFailure = nil }
						self.noteInterest(added)
						await self.refresh()
					} catch {
						// Closing or reopening can cut a call short, and that isn't worth an alert.
						if !Task.isCancelled, !self.saidNotAdded.contains(Self.notAdded(error)) { self.presentHoldingForConflict(error, about: session, during: .maintaining) }
					}
				}
			}
		}
	}

	private func noteInterest(_ added: InterestAdded?) {
		guard let added, added.entries > 0 else { return }
		stepCount += 1
		noteInterest(.added(added), step: stepCount)
	}

	func noteInterest(_ effect: InterestEffect, step: Int) {
		interestNews = InterestNews(step: step, effect: effect)
	}

	private func refreshTags(of session: any BudgetSession) async {
		let loaded = TagDirectory(tags: (try? await session.tags()) ?? [])
		if loaded != tagDirectory { tagDirectory = loaded }
	}

	private static func identities(of session: any BudgetSession) async throws -> IdentityDirectory {
		IdentityDirectory(accounts: try await session.accountIdentities(), categories: try await session.categoryEmojis())
	}

	private func apply(_ overview: BudgetOverview) {
		if self.overview != overview { self.overview = overview }
		if readOnly != overview.readOnly { readOnly = overview.readOnly }
		follow(overview)
		recents.renamed(overview.name, document: overview.document)
		// A put-away card isn't in the list, and its page stays open.
		if case .account(let id) = destination, !overview.accounts.contains(where: { $0.id == id }), cards.card(forAccount: id) == nil {
			destination = .screen(.accounts)
		}
	}
}

public extension WorkspaceModel {
	/// A tag's chip color: `nil` is the theme's. Works for a tag only written in notes.
	func setTagColor(_ tag: String, _ color: String?) async {
		await perform(.setTagColor(tag: tag, color: color))
	}

	func setTagHidden(_ tag: String, _ hidden: Bool) async {
		await perform(.setTagHidden(tag: tag, hidden: hidden))
	}

	func deleteTag(_ tag: String) async {
		await perform(.deleteTag(tag: tag))
	}
}
