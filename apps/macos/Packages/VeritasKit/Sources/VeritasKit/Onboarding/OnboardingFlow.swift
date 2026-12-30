import Foundation
import Observation
import VeritasCore

/// What an import found, for the person to confirm before going on.
public struct ImportSummary: Hashable, Sendable {
	public let accounts: Int
	public let envelopes: Int
	public let bills: Int
}

/// The conversation that takes over the window to set a budget up: where the
/// person is, what they have answered, and what each step does to the budget.
/// Business rules stay in the core; this holds the order and the answers.
@MainActor
@Observable
public final class OnboardingFlow: Identifiable {
	public enum Entry: Hashable, Sendable {
		/// The first time Veritas opens, replacing the welcome screen.
		case firstLaunch
		/// File, New Budget.
		case newBudget
		/// The Budget screen's offer to place the first month's money.
		case finishSetup
		/// A budget is coming in from a file, and the experience question hasn't been answered on this Mac.
		case bringing
	}

	public enum Outcome: Hashable, Sendable {
		/// Left before there was a budget.
		case dismissed
		/// Ended on the Budget screen with the first month assigned, or an import confirmed.
		case landed
		/// Ended with a budget but without the first assignment.
		case setUpLater
		/// The experience question was answered or closed, and the budget from the file is open.
		case brought
	}

	public enum Step: Hashable, CaseIterable, Sendable {
		case hello
		case source
		case importFile
		case ready
		case experience
		case lesson
		case basics
		case income
		case paycheckSavings
		case accounts
		case envelopes
		case bankFile
		/// Where backups go. Skipping it leaves a banner asking until a folder is set.
		case backups
		case assign
	}

	/// The ways a budget can start, in the order both screens that ask offer them.
	public enum Source: String, CaseIterable, Identifiable, Sendable {
		case fresh
		case actual
		case ynab
		case bankFile
		case appCsv
		case veritas

		public var id: String { rawValue }

		/// Picked in a file panel, with nothing more for the conversation to ask first.
		var opensFilePanel: Bool { self == .appCsv || self == .veritas }
	}

	public enum Experience: Hashable, CaseIterable, Sendable {
		case experienced
		case some
		case new
	}

	public let entry: Entry
	public let setup: NewBudgetSetup
	public let lesson = BudgetLesson()
	public let picks = EnvelopePicks()
	public private(set) var assign: AssignModel?
	public private(set) var step: Step
	public var source = Source.fresh
	public var experience = Experience.new
	public var paycheckText = ""
	public var cadence = DepositCadence.everyTwoWeeks { didSet { checkPayday() } }
	public private(set) var paycheckProblem: String?
	/// Off until the person says they know the next payday, so no date reads as an answer they didn't give.
	public var picksNextPayday = false { didSet { checkPayday() } }
	public var nextPayday = AppClock.shared.now { didSet { checkPayday() } }
	/// What the core makes of the picked payday (docs/finance/bills.md BL-5 rules 16 and 17).
	public private(set) var payday: PaycheckDates?
	public private(set) var paydayProblem: String?
	/// The paycheck bill the core made from the answer (docs/finance/bills.md BL-5), once the budget exists.
	public private(set) var paycheckBill: BillSummary?
	public private(set) var found: ImportSummary?
	/// The line the ready screen says about the month that was imported.
	public private(set) var readyLine: String?
	public private(set) var isWorking = false
	/// The name of the file a budget is coming in from.
	public let bringing: String?
	/// The experience question is answered and the budget is still coming in.
	public private(set) var isWaitingForBudget = false

	/// The flow is working, or the workspace is opening a budget for it, such as a retry from the error alert.
	public var isBusy: Bool { isWorking || workspace.phase == .working || workspace.isImportingBudget }
	public private(set) var problem: String?
	/// A budget exists, so the steps that made it can't be walked back through.
	public private(set) var hasBudget = false
	public var customEnvelopeName = ""
	/// The bank file's review, once the person has chosen a file for the bank file step.
	public private(set) var bankImport: ImportTransactionsModel?
	/// Where the bank file goes. Unset means the account the paycheck lands in, else the first one.
	public var bankFileAccountID: String?

	/// The sources the first question offers. The bank file joins when the app can import one.
	public let sources: [Source]
	public var finished: (Outcome) -> Void = { _ in }
	/// The folder chosen on the backups step. Nothing until the person picks one.
	public private(set) var backupFolder: URL?
	/// Whether this flow asks for a backup folder: the Mac has none yet.
	public let asksForBackupFolder: Bool
	/// Another window can answer it meanwhile, and a step can't leave the path while it shows.
	private let asksExperience: Bool

	@ObservationIgnored private let workspace: WorkspaceModel
	@ObservationIgnored private let library: any BudgetLibrary
	/// Observed: `canGoBack` reads it.
	private var history: [Step] = []
	/// The one budget this flow made or imported. It only trashes, hides envelopes in or assigns into that one.
	@ObservationIgnored private var ownedDocument: URL?
	/// The budget that was open when New Budget started, so turning an import down can bring it back.
	@ObservationIgnored private var previousDocument: URL?
	@ObservationIgnored private var depositAccountID: String?
	@ObservationIgnored private var heldBankFile: (data: Data, name: String)?
	private var didImport = false
	private var pickedSheet: BudgetMonth?
	@ObservationIgnored private var isAdvancing = false
	/// The person answered the experience question. It's kept once the flow finishes.
	@ObservationIgnored private var choseExperience = false

	public init(entry: Entry, workspace: WorkspaceModel, library: any BudgetLibrary, offersBankFile: Bool = false, bringing: String? = nil, preferredCurrencyCode: String = Locale.current.currency?.identifier ?? "USD") {
		self.entry = entry
		self.bringing = bringing
		self.workspace = workspace
		self.library = library
		setup = NewBudgetSetup(library: library, preferredCurrencyCode: preferredCurrencyCode)
		sources = Self.sources(offeringBankFile: offersBankFile)
		asksExperience = workspace.asksExperience
		asksForBackupFolder = entry != .finishSetup && entry != .bringing && !workspace.hasBackupFolder
		step = switch entry {
		case .firstLaunch, .newBudget: .hello
		case .finishSetup: .assign
		case .bringing: .experience
		}
		hasBudget = entry == .finishSetup
		let open = workspace.phase == .open ? workspace.overview?.document : nil
		if entry == .finishSetup {
			ownedDocument = open
		} else {
			previousDocument = open
		}
	}

	public static func sources(offeringBankFile: Bool) -> [Source] {
		Source.allCases.filter { $0 != .bankFile || offeringBankFile }
	}

	/// How the open budget writes money, for the preview.
	public var format: MoneyFormat { workspace.format }

	/// The accounts of the budget this flow made, as the sidebar groups them.
	public var createdAccountGroups: [SidebarGroup]? {
		ownsOpenBudget ? workspace.overview?.accountGroups : nil
	}

	/// The first month of the budget this flow made, as the core last read it.
	public var previewSheet: BudgetMonth? {
		guard ownsOpenBudget else { return nil }
		return assign?.sheet ?? pickedSheet
	}

	/// Whether the budget that is open is the one this flow made or imported.
	public var ownsOpenBudget: Bool {
		guard workspace.phase == .open, let owned = ownedDocument, let open = workspace.overview?.document else { return false }
		return owned.standardizedFileURL == open.standardizedFileURL
	}

	private func requireOwnBudget() -> Bool {
		guard ownsOpenBudget else {
			problem = OnboardingWords.Chrome.budgetChanged
			return false
		}
		return true
	}

	/// The file of a budget that just opened, or `nil` when the open failed and the old one is still showing.
	private func newlyOpenedDocument(since before: URL?) -> URL? {
		guard workspace.phase == .open, let now = workspace.overview?.document else { return nil }
		guard now.standardizedFileURL != before?.standardizedFileURL else { return nil }
		return now
	}

	/// The steps this person will see, given what they have answered so far.
	public var path: [Step] {
		if entry == .finishSetup { return [.assign] }
		if entry == .bringing { return [.experience] }
		var path: [Step] = [.hello, .source]
		let backups: [Step] = asksForBackupFolder ? [.backups] : []
		if isImport {
			let experience: [Step] = asksExperience ? [.experience] : []
			return path + [.importFile] + experience + backups + [.ready]
		}
		path.append(.experience)
		if experience != .experienced { path.append(.lesson) }
		path += [.basics, .income, .paycheckSavings, .accounts, .envelopes]
		if source == .bankFile { path.append(.bankFile) }
		path += backups
		path.append(.assign)
		return path
	}

	/// The budget comes from another app's export, whole.
	public var isImport: Bool { entry == .bringing || source == .actual || source == .ynab }

	/// How far along the path the person is, 0 to 1.
	public var progress: Double {
		let path = path
		guard path.count > 1, let index = path.firstIndex(of: step) else { return 0 }
		return Double(index) / Double(path.count - 1)
	}

	public var canGoBack: Bool {
		guard !isBusy, let previous = history.last else { return false }
		return !(hasBudget && Self.makesTheBudget.contains(previous))
	}

	public var canContinue: Bool {
		if entry == .bringing { return !isWaitingForBudget }
		guard !isBusy else { return false }
		switch step {
		case .basics: return setup.hasValidName && setup.canCreate
		case .importFile: return found != nil
		default: return true
		}
	}

	public var isLastStep: Bool { path.last == step }

	private static let makesTheBudget: Set<Step> = [.hello, .source, .importFile, .ready, .experience, .lesson, .basics, .income, .paycheckSavings, .accounts]

	public func loadCurrencies() async {
		await setup.loadCurrencies()
	}

	/// The person's one action on the current step: Continue, or its last-step equivalent.
	/// `from` is the step the person was looking at. A second Return from that same screen, such as a
	/// field's submit and the default button together, arrives after the step changed and is dropped.
	public func advance(from shown: Step? = nil) async {
		guard canContinue, !isAdvancing, shown == nil || shown == step else { return }
		isAdvancing = true
		defer { isAdvancing = false }
		problem = nil
		switch step {
		case .income:
			guard await checkPaycheck() else { return }
			moveOn()
		case .accounts:
			await createBudget()
		case .envelopes:
			await applyPicks()
		case .bankFile:
			guard requireOwnBudget() else { return }
			moveOn()
		case .assign:
			guard await assign?.commitAll() != false else { return }
			finish(assign?.isAllAssigned == true ? .landed : .setUpLater)
		case .ready:
			finish(.landed)
		case .source where source.opensFilePanel:
			finish(.dismissed)
			workspace.start(from: source)
		case .experience:
			choseExperience = true
			if entry == .bringing { answered() } else { moveOn() }
		default:
			moveOn()
		}
	}

	/// The person picked a folder for backups. It becomes the Mac's backup folder at once.
	public func chooseBackupFolder(_ folder: URL) async {
		guard step == .backups, !isBusy else { return }
		isWorking = true
		defer { isWorking = false }
		await workspace.chooseBackupFolder(folder)
		backupFolder = folder
	}

	/// "Skip for now": the budget is made without a backup folder.
	public func skipBackupFolder() {
		guard step == .backups, !isBusy else { return }
		moveOn()
	}

	/// "I'll do this later": ends with the budget made and the first assignment left for the Budget screen.
	/// An amount still in its field is saved, and one that can't be read doesn't keep the person here.
	public func skipAssignment() async {
		guard step == .assign, !isAdvancing else { return }
		isAdvancing = true
		defer { isAdvancing = false }
		_ = await assign?.commitAll()
		finish(assign?.isAllAssigned == true ? .landed : .setUpLater)
	}

	public func goBack() async {
		guard canGoBack, let previous = history.popLast() else { return }
		problem = nil
		step = previous
	}

	/// Leaving early. With a budget made, the first assignment is left for the Budget screen.
	public func close() {
		if entry == .bringing {
			guard !isWaitingForBudget else { return }
			experience = .some
			return answered()
		}
		guard !isBusy else { return }
		if isImport, step == .experience { choose(experience: .some) }
		guard hasBudget, entry != .finishSetup else { return finish(.dismissed) }
		finish(didImport ? .landed : .setUpLater)
	}

	public func choose(source: Source) {
		self.source = source
	}

	/// The "Import from…" screen already asked where the budget comes from, so
	/// the conversation starts after that question. Back still reaches it.
	public func begin(from source: Source) {
		guard step == .hello, sources.contains(source) else { return }
		self.source = source
		history = [.hello]
		step = .source
		moveOn()
	}

	public func choose(experience: Experience) {
		self.experience = experience
		choseExperience = true
	}

	// MARK: A budget from a file

	/// The person answered while the file was still being read, or after.
	private func answered() {
		workspace.rememberExperience(ExperienceLevel(experience))
		guard !hasBudget else { return finish(.brought) }
		isWaitingForBudget = true
	}

	/// The budget from the file opened, or couldn't. The question stays up until it's answered.
	func broughtIn(opened: Bool) async {
		guard entry == .bringing, !hasBudget else { return }
		guard opened, let document = workspace.overview?.document else { return finish(.dismissed) }
		ownedDocument = document
		hasBudget = true
		guard !isWaitingForBudget else { return finish(.brought) }
		pickedSheet = await workspace.budgetMonth(BudgetScreenModel.currentMonth())
	}

	// MARK: Import

	public func importActualZip(_ zip: URL) async {
		guard step == .importFile, !isBusy else { return }
		isWorking = true
		defer { isWorking = false }
		let before = workspace.overview?.document
		let finish: @MainActor () async -> Void = { [weak self] in await self?.finishImport(since: before) }
		await workspace.importActualZip(zip, then: finish)
		await finish()
	}

	/// Opens the file picker. The window hands the chosen files back through `reviewYnabFiles`.
	public func chooseYnabFiles() {
		guard canTakeYnabFiles else { return }
		workspace.isYnabPickerShown = true
	}

	public func dropYnabFiles(_ urls: [URL]) {
		guard canTakeYnabFiles, let files = workspace.ynabFiles(at: urls) else { return }
		reviewYnabFiles(files)
	}

	private var canTakeYnabFiles: Bool {
		step == .importFile && source == .ynab && !isBusy && !didImport
	}

	/// The YNAB sheet asks the questions the basics step would, and makes the budget. Closing it returns to the source question.
	public func reviewYnabFiles(_ files: [YnabFile]) {
		guard canTakeYnabFiles else { return }
		let before = workspace.overview?.document
		workspace.reviewYnabFiles(
			files,
			then: { [weak self] in await self?.finishImport(since: before) },
			cancelled: { [weak self] in self?.returnToSource() }
		)
	}

	private func returnToSource() {
		guard step == .importFile, !hasBudget, let previous = history.popLast() else { return }
		step = previous
	}

	/// Takes the budget the import opened as this flow's own. A retry from the error alert arrives here too.
	private func finishImport(since before: URL?) async {
		guard step == .importFile, !didImport, let imported = newlyOpenedDocument(since: before) else { return }
		isWorking = true
		defer { isWorking = false }
		ownedDocument = imported
		didImport = true
		hasBudget = true
		found = await summarize()
		readyLine = await readyLineForImport()
	}

	/// "Choose a different file": the budget just read is sent to the Trash, not kept beside the next.
	/// The budget that was open before New Budget started comes back.
	public func discardImport() async {
		guard !isBusy, didImport, ownsOpenBudget else { return }
		isWorking = true
		defer { isWorking = false }
		await workspace.discardOpenBudget()
		hasBudget = false
		didImport = false
		ownedDocument = nil
		found = nil
		readyLine = nil
		if let previousDocument {
			await workspace.reopen(document: previousDocument)
		}
	}

	private func summarize() async -> ImportSummary? {
		guard let overview = workspace.overview else { return nil }
		let today = WorkspaceModel.today()
		let sheet = await workspace.budgetMonth(BudgetScreenModel.currentMonth())
		let bills = await workspace.report { try await $0.bills(today: today) }?.count ?? 0
		return ImportSummary(
			accounts: overview.accountGroups.reduce(0) { $0 + $1.accounts.count },
			envelopes: sheet?.groups.filter { !$0.isIncome && !$0.hidden }.reduce(0) { $0 + $1.envelopes.filter { !$0.hidden }.count } ?? 0,
			bills: bills
		)
	}

	private func readyLineForImport() async -> String? {
		let month = BudgetScreenModel.currentMonth()
		guard let sheet = await workspace.budgetMonth(month) else { return nil }
		let name = month.date()?.formatted(.dateTime.month(.wide)) ?? ""
		return OnboardingWords.Ready.line(toBudget: workspace.format.currency(abs(sheet.toBudget)), month: name, isAssigned: sheet.toBudget == 0, isOver: sheet.toBudget < 0)
	}

	// MARK: Setup

	/// Asks the core about the picked payday as it changes, so a refusal shows at the question.
	private func checkPayday() {
		payday = nil
		paydayProblem = nil
		guard let picked = pickedPayday else { return }
		do {
			payday = try paycheckDates(cadence: cadence, nextPayday: picked, today: WorkspaceModel.today())
		} catch FfiError.Invalid(let reason) {
			paydayProblem = reason
		} catch {
			paydayProblem = OnboardingWords.Income.cannotCheckPayday
		}
	}

	/// The picked payday as the core takes it, when there's one to send.
	private var pickedPayday: String? {
		picksNextPayday && cadence != .varies ? CivilDate.text(nextPayday) : nil
	}

	/// The picked payday checked again when the bill is made, a step or more
	/// after the question. A pick that went stale in between, such as today's
	/// date once midnight passes, falls back to the core's guess (rule 5)
	/// instead of a refusal after the budget already exists.
	private var paydayStillGood: String? {
		guard let picked = pickedPayday else { return nil }
		let dates = try? paycheckDates(cadence: cadence, nextPayday: picked, today: WorkspaceModel.today())
		return dates == nil ? nil : picked
	}

	private func checkPaycheck() async -> Bool {
		guard paydayProblem == nil || paycheckText.trimmingCharacters(in: .whitespaces).isEmpty else { return false }
		paycheckProblem = nil
		let text = paycheckText.trimmingCharacters(in: .whitespaces)
		guard !text.isEmpty else { return true }
		do {
			guard try await library.evaluateAmount(text, style: setup.numberStyle) > 0 else {
				paycheckProblem = OnboardingWords.Income.notOneAmount
				return false
			}
			return true
		} catch {
			paycheckProblem = OnboardingWords.Income.cannotRead(text)
			return false
		}
	}

	/// What the core reads a typed amount as, for the preview. `nil` when it can't read it.
	public func evaluate(_ text: String) async -> Int64? {
		let text = text.trimmingCharacters(in: .whitespaces)
		guard !text.isEmpty else { return nil }
		return try? await library.evaluateAmount(text, style: setup.numberStyle)
	}

	/// The net amount that lands in the account per paycheck, in minor units, when one was given.
	private func paycheckAmount() async -> Int64? {
		let text = paycheckText.trimmingCharacters(in: .whitespaces)
		guard !text.isEmpty, let amount = try? await library.evaluateAmount(text, style: setup.numberStyle), amount > 0 else { return nil }
		return amount
	}

	/// The first checking account the person kept, which is where a paycheck most likely lands.
	private func depositAccount() async -> String? {
		let kept = setup.accounts.filter { $0.isOn && !$0.isBlank }
		guard let index = kept.firstIndex(where: { $0.type == .checking }) else { return nil }
		let name = kept[index].name.trimmingCharacters(in: .whitespaces)
		let rank = kept[..<index].filter { $0.name.trimmingCharacters(in: .whitespaces) == name && Self.isOnBudget($0.type) }.count
		guard let list = await workspace.report({ try await $0.accounts() }) else { return nil }
		let created = list.accounts.filter { $0.name == name && !$0.offBudget && !$0.closed }
		return created.indices.contains(rank) ? created[rank].id : nil
	}

	private static func isOnBudget(_ type: NewAccountKind) -> Bool {
		type.group == .cash || type.group == .credit
	}

	private func createBudget() async {
		isWorking = true
		defer { isWorking = false }
		guard let budget = await setup.budget() else { return }
		let amount = await paycheckAmount()
		let before = workspace.overview?.document
		let finish: @MainActor () async -> Void = { [weak self] in await self?.finishCreating(since: before, depositing: amount) }
		await workspace.createBudget(budget, then: finish)
		await finish()
	}

	/// Takes the budget that was just created as this flow's own and moves on. A retry from the error alert arrives here too.
	private func finishCreating(since before: URL?, depositing amount: Int64?) async {
		guard step == .accounts, !hasBudget, let created = newlyOpenedDocument(since: before) else { return }
		isWorking = true
		defer { isWorking = false }
		ownedDocument = created
		hasBudget = true
		depositAccountID = await depositAccount()
		if let amount {
			_ = await workspace.perform(.createPaycheckBill(amount: amount, cadence: cadence, accountId: depositAccountID, nextPayday: paydayStillGood))
			paycheckBill = await workspace.report { try await $0.bills(today: WorkspaceModel.today()) }?
				.first { $0.isIncome && $0.name == OnboardingWords.paycheckBillName }
		}
		await loadPicks()
		moveOn()
	}

	private func loadPicks() async {
		guard let sheet = await workspace.budgetMonth(BudgetScreenModel.currentMonth()) else { return }
		pickedSheet = sheet
		picks.load(from: sheet, keepingChoices: true, alsoPicking: loanEnvelopes)
	}

	/// A loan's payment writes into Loan Principal and Interest and Fees, so they are picked with the first loan.
	private var loanEnvelopes: Set<String> {
		let loans = setup.accounts.filter { $0.isOn && !$0.isBlank && $0.type.group == .loans }
		guard !loans.isEmpty else { return [] }
		var names: Set<String> = ["Loan Principal", "Interest and Fees"]
		if loans.contains(where: { $0.type == .mortgage }) { names.insert("Mortgage Escrow") }
		return names
	}

	/// Hides what was not picked, then opens the assignment on what was.
	private func applyPicks() async {
		guard requireOwnBudget() else { return }
		isWorking = true
		defer { isWorking = false }
		for command in picks.commands {
			guard await workspace.perform(command) else { return }
		}
		await loadPicks()
		await startAssign()
		moveOn()
	}

	/// A new envelope joins the picks, in the group that holds Miscellaneous or else the last one.
	public func addCustomEnvelope() async {
		let name = customEnvelopeName.trimmingCharacters(in: .whitespaces)
		guard !name.isEmpty, requireOwnBudget(), let group = picks.groups.first(where: { $0.envelopes.contains { $0.name == "Miscellaneous" } }) ?? picks.groups.last else { return }
		guard await workspace.perform(.createCategory(groupId: group.id, name: name)) else { return }
		customEnvelopeName = ""
		await loadPicks()
		if let created = picks.groups.flatMap(\.envelopes).last(where: { $0.name == name }), !created.isPicked {
			picks.toggle(created.id)
		}
	}

	private func startAssign() async {
		guard requireOwnBudget() else { return }
		let model = AssignModel(workspace: workspace, ownsBudget: { [weak self] in self?.ownsOpenBudget == true })
		assign = model
		await model.load()
	}

	/// For the Budget screen's offer: opens straight on the assignment.
	public func startAtAssignment() async {
		guard entry == .finishSetup else { return }
		await startAssign()
	}

	// MARK: Bank file

	/// The accounts a bank file can go into, which are the ones the budget just made.
	public var bankFileAccounts: [(id: String, name: String)] {
		(workspace.overview?.accounts ?? []).filter { !$0.isInactive }.map { ($0.id, $0.name) }
	}

	public var bankFileTarget: (id: String, name: String)? {
		let accounts = bankFileAccounts
		return accounts.first { $0.id == bankFileAccountID } ?? accounts.first { $0.id == depositAccountID } ?? accounts.first
	}

	public static let statementFileExtensions = ["ofx", "qfx", "qif"]

	/// Opens the file picker. The window hands the chosen file back through `reviewBankFile`.
	public func chooseBankFile() {
		guard step == .bankFile, requireOwnBudget() else { return }
		workspace.isTransactionFilePickerShown = true
	}

	/// Opens the review for the chosen file, into the account the person picked.
	public func reviewBankFile(_ file: Data, named name: String) {
		guard step == .bankFile, requireOwnBudget(), let target = bankFileTarget else { return }
		guard !CsvWords.isCsvFile(file, named: name) else {
			problem = OnboardingWords.BankFile.csvElsewhere
			return
		}
		problem = nil
		let model = ImportTransactionsModel(workspace: workspace, file: file, fileName: name, accountID: target.id, accountName: target.name)
		bankImport = model
		workspace.transactionImport = model
	}

	/// What the review wrote, once the person applied it.
	public var bankFileResult: String? {
		guard let bankImport, let count = bankImport.appliedCount else { return nil }
		return OnboardingWords.BankFile.added(count, into: bankImport.accountName)
	}

	/// A bank file dropped on the first screen, reviewed once there's an account for it.
	func holdBankFile(_ file: Data, named name: String) {
		heldBankFile = (file, name)
	}

	private func moveOn() {
		let path = path
		guard let index = path.firstIndex(of: step), index + 1 < path.count else { return }
		history.append(step)
		step = path[index + 1]
		if step == .bankFile, let held = heldBankFile {
			heldBankFile = nil
			reviewBankFile(held.data, named: held.name)
		}
	}

	private func finish(_ outcome: Outcome) {
		if outcome != .dismissed, outcome != .brought, choseExperience {
			workspace.rememberExperience(ExperienceLevel(experience))
		}
		finished(outcome)
	}
}
