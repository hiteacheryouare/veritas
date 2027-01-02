import Foundation
import Observation
import VeritasCore

extension InterestEntry: Identifiable {
	/// Unpaid interest the person typed can have the same date as a month's, or as another of its kind.
	public var id: String { [accountId, end, unpaidId].compactMap(\.self).joined(separator: ".") }
	/// Something to know before adding it, in place of its rates.
	public var hasNote: Bool { reconciledPast != nil || noRate != nil || mayBePaid != nil }
	/// Unpaid interest the person typed isn't: it is exactly what brings the loan to their figure.
	public var isEstimate: Bool { unpaidId == nil }
}

extension InterestRevision: Identifiable {
	public var id: String { ["revised", end, unpaidId].compactMap(\.self).joined(separator: ".") }
}

/// A row in Needs you: one of the entries, or what stands for the ones left out.
public enum ShortenedRow<Entry, Rest> {
	case entry(Entry)
	case rest(Rest)
}

extension ShortenedRow: Equatable where Entry: Equatable, Rest: Equatable {}

extension ShortenedRow where Entry == InterestEntry {
	public var id: String { if case .entry(let entry) = self { entry.id } else { "rest" } }
}

extension ShortenedRow where Entry == InterestRevision {
	public var id: String { if case .entry(let revision) = self { revision.id } else { "revised.rest" } }
}

extension AccountInterest {
	/// What waits, oldest first. The core says which entries can be left out (INT-6.14).
	public func waitingRows(all: Bool) -> [ShortenedRow<InterestEntry, InterestHidden>] {
		Self.shortened(waiting, leavingOut: all ? nil : hidden) { $0.unpaidId == nil && $1.ends.contains($0.end) }
	}

	public func revisedRows(all: Bool) -> [ShortenedRow<InterestRevision, InterestHiddenRevisions>] {
		Self.shortened(revised, leavingOut: all ? nil : hiddenRevised) { $0.unpaidId == nil && $1.ends.contains($0.end) }
	}

	/// The rest stands where the first one left out would be.
	private static func shortened<Entry, Rest>(_ entries: [Entry], leavingOut rest: Rest?, isOut: (Entry, Rest) -> Bool) -> [ShortenedRow<Entry, Rest>] {
		guard let rest else { return entries.map { .entry($0) } }
		var rows: [ShortenedRow<Entry, Rest>] = [], isPlaced = false
		for entry in entries {
			if !isOut(entry, rest) {
				rows.append(.entry(entry))
			} else if !isPlaced {
				rows.append(.rest(rest))
				isPlaced = true
			}
		}
		return rows
	}
}

/// Answers interest that waits, from any page that shows it (docs/finance/interest.md INT-6).
@MainActor
@Observable
public final class InterestAnswers {
	/// Something was recorded, with what to say about it and the step that takes it back.
	public struct Added: Equatable, Sendable {
		public let step: Int
		public let message: String
		public let spoken: String
	}

	public private(set) var isBusy = false
	/// Why an account's last answer wasn't taken.
	public private(set) var problems: [String: String] = [:]
	/// What an answer does to interest already on a loan, waiting for a yes.
	public var review: InterestReview?
	/// Payments kept whole from this one on, waiting for a yes to what that adds.
	public var keeping: KeepingWhole?

	public struct KeepingWhole: Equatable, Sendable {
		public let accountID: String
		public let payment: LoanWholePayment
		public let method: LoanInterestMethod
		public let adds: LoanInterestToAdd?
		/// It adds something else than when they were last asked.
		public let hasChanged: Bool
	}

	@ObservationIgnored public let workspace: WorkspaceModel
	/// Reads the page again before another answer is taken, so none lands on the month after it.
	@ObservationIgnored var reload: () async -> Void = {}

	public init(workspace: WorkspaceModel) {
		self.workspace = workspace
	}

	/// The day the page's figures were read, which its dates are worded from.
	fileprivate var day: String?

	public var words: InterestWords { InterestWords(format: workspace.format, style: workspace.numberStyle, today: day ?? WorkspaceModel.today()) }
	public var canAnswer: Bool { !isBusy && workspace.readOnly == nil }

	public func add(_ entry: InterestEntry) async -> Added? {
		await adding(.add(accountId: entry.accountId, end: entry.end, unpaidId: entry.unpaidId), to: entry.accountId, saying: words.added(entry, on: entry.end))
	}

	/// The figure and date the person knows.
	public func add(_ entry: InterestEntry, amount: Int64, on date: String) async -> Added? {
		await adding(.addOwn(accountId: entry.accountId, end: entry.end, date: date, amount: amount, unpaidId: entry.unpaidId), to: entry.accountId, saying: words.added(entry, on: date))
	}

	/// Every account's, or one's.
	public func addAll(in accountID: String?, count: InterestAdded) async -> Added? {
		guard count.entries > 0 else { return nil }
		return await adding(.addAll(accountId: accountID), to: accountID, saying: InterestWords.added(count, today: words.today))
	}

	@discardableResult
	public func skip(_ entry: InterestEntry) async -> Bool {
		await answer(.skip(accountId: entry.accountId, end: entry.end, unpaidId: entry.unpaidId), about: entry.accountId)
	}

	@discardableResult
	public func confirm(_ entry: InterestEntry) async -> Bool {
		guard let candidate = entry.candidate else { return false }
		return await answer(.confirm(accountId: entry.accountId, end: entry.end, transactionId: candidate.transactionId, unpaidId: entry.unpaidId), about: entry.accountId)
	}

	@discardableResult
	public func alwaysAdd(_ accountID: String) async -> Bool {
		await answer(.alwaysAdd(accountId: accountID), about: accountID)
	}

	@discardableResult
	public func keep(_ revision: InterestRevision, in accountID: String) async -> Bool {
		await answer(.keep(accountId: accountID, end: revision.end, unpaidId: revision.unpaidId), about: accountID)
	}

	@discardableResult
	public func useNew(_ revision: InterestRevision, in accountID: String) async -> Bool {
		await answer(.useNew(accountId: accountID, end: revision.end, unpaidId: revision.unpaidId), about: accountID)
	}

	@discardableResult
	public func justThisOnce(_ accountID: String) async -> Bool {
		await answer(.justThisOnce(accountId: accountID), about: accountID)
	}

	/// A row the person typed, filed as the account's interest.
	public func mark(_ transactionID: String) async {
		await workspace.perform(.interest(command: .mark(transactionId: transactionID), today: WorkspaceModel.today()))
	}

	@discardableResult
	public func stillPaying(_ accountID: String) async -> Bool {
		await answer(.stillPaying(accountId: accountID), about: accountID)
	}

	/// Payments stay whole from this one on, so their interest is added to the balance (INT-4.1d). It goes on from then, so
	/// it always asks first: with `review` when interest already there changes, and with `keeping` when it doesn't.
	public func askToKeepWhole(_ payment: LoanWholePayment, in accountID: String) async {
		guard canAnswer else { return }
		isBusy = true
		defer { isBusy = false }
		problems[accountID] = nil
		let today = WorkspaceModel.today()
		guard let method = await method(of: accountID, today: today) else { return }
		switch await workspace.changes(Self.keepWhole(payment, in: accountID), as: .keepWhole, on: name(of: accountID), today: today, inline: { problems[accountID] = $0 }) {
		case .asks(let changes): review = changes
		case .adds(let adds): keeping = KeepingWhole(accountID: accountID, payment: payment, method: method, adds: adds, hasChanged: false)
		case .saved, .refused: await reload()
		}
	}

	private static func keepWhole(_ payment: LoanWholePayment, in accountID: String) -> InterestCommand {
		let stretch = LoanStretch(from: payment.date, until: nil, chargedFrom: nil, reason: .wholePayments)
		return .setStretch(accountId: accountID, old: nil, stretch: stretch, toPrincipal: nil)
	}

	private func method(of accountID: String, today: String = WorkspaceModel.today()) async -> LoanInterestMethod? {
		await workspace.report { try await $0.loanDetails(accountID, today: today) }?.details.method
	}

	/// The page no longer offers the payment they are being asked about.
	fileprivate func dropKeeping(unless payment: LoanWholePayment?) {
		if let asked = keeping?.payment, (asked.transactionId, asked.date) != (payment?.transactionId, payment?.date) { keeping = nil }
	}

	private func name(of accountID: String) -> String { workspace.overview?.accounts.first { $0.id == accountID }?.name ?? "" }

	/// They said yes to `asked`. When it adds something else by now, nothing is saved and they are asked again.
	@discardableResult
	public func keepWhole(_ asked: KeepingWhole) async -> Bool {
		guard canAnswer else { return false }
		let accountID = asked.accountID
		isBusy = true
		defer { isBusy = false }
		problems[accountID] = nil
		let command = Self.keepWhole(asked.payment, in: accountID)
		switch await workspace.start(command, as: .keepWhole, on: name(of: accountID), saying: asked.adds, inline: { problems[accountID] = $0 }) {
		case .saved:
			await reload()
			return true
		case .refused:
			await reload()
			return false
		case .asks(let changes):
			review = changes
			return false
		case .adds(let now):
			guard let method = await method(of: accountID) else { return false }
			keeping = KeepingWhole(accountID: accountID, payment: asked.payment, method: method, adds: now, hasChanged: true)
			return false
		}
	}

	/// What `review` showed was saved.
	public func reviewed() async { await reload() }

	/// Today's rate, to change from a row that waits on it.
	public func rateEditor(for accountID: String) async -> RateEditorModel? {
		let page = AccountInterestModel(workspace: workspace, accountID: accountID)
		await page.load()
		return page.editsRate ? page.rateEditor() : nil
	}

	private func adding(_ command: InterestCommand, to accountID: String?, saying message: String) async -> Added? {
		var step: Int?
		guard await answer(command, about: accountID, recorded: { step = $0 }), let step else { return nil }
		let balance = accountID.flatMap { id in workspace.overview?.accounts.first { $0.id == id }?.balance }
		return Added(step: step, message: message, spoken: words.spokenAdded(message, balance: balance))
	}

	private func answer(_ command: InterestCommand, about accountID: String?, recorded: (Int) -> Void = { _ in }) async -> Bool {
		guard canAnswer else { return false }
		isBusy = true
		defer { isBusy = false }
		let key = accountID ?? ""
		problems[key] = nil
		let done = await workspace.perform(.interest(command: command, today: WorkspaceModel.today()), recorded: recorded, inline: { problems[key] = $0 })
		await reload()
		return done
	}
}

/// What an account's page shows about interest.
@MainActor
@Observable
public final class AccountInterestModel {
	public let accountID: String
	public private(set) var interest: AccountInterest?
	/// Why it couldn't be worked out. The balance and the table still show.
	public private(set) var failure: String?
	public private(set) var hasFailed = false
	/// Only a loan whose interest builds every day can have some of it forgiven (INT-4.11). `nil` until that is read.
	public private(set) var canForgive: Bool?
	public let answers: InterestAnswers

	@ObservationIgnored public let workspace: WorkspaceModel

	public init(workspace: WorkspaceModel, accountID: String) {
		self.workspace = workspace
		self.accountID = accountID
		answers = InterestAnswers(workspace: workspace)
		answers.reload = { [weak self] in await self?.load() }
	}

	public var words: InterestWords { answers.words }
	public var isReadOnly: Bool { workspace.readOnly != nil }

	public func load() async {
		let id = accountID, today = WorkspaceModel.today()
		switch await workspace.attempt({ try await $0.accountInterest(id, today: today) }) {
		case .success(let found)?:
			interest = found
			answers.day = today
			answers.dropKeeping(unless: found.loan?.wholePayment)
			(hasFailed, failure) = (false, nil)
			if found.loan != nil, let details = await workspace.report({ try await $0.loanDetails(id, today: today) }) {
				canForgive = details.details.method != .monthly
			}
		case .failure(let error)?:
			interest = nil
			answers.dropKeeping(unless: nil)
			hasFailed = true
			failure = if case .inline(let message) = ErrorPresentation(error) { message } else { nil }
		case nil:
			break
		}
	}

	public var loan: LoanInterest? { interest?.loan }
	public var isLoan: Bool { loan != nil }
	public var waiting: [InterestEntry] { interest?.waiting ?? [] }
	/// "Add All 3" and what its toast says, once there is more than one to add.
	public var canAddAll: InterestAdded? {
		interest.map(\.canAdd).flatMap { $0.entries > 1 ? $0 : nil }
	}

	/// A savings account or loan without a rate offers one where the figure would be (§23, No rate).
	public var offersRateInPlace: Bool {
		guard let interest, interest.rate == nil, interest.nextRate == nil, interest.finding == nil else { return false }
		switch interest.home {
		case .savings(let usual): return usual
		case .loan: return true
		case .none, .budgetLoan: return false
		}
	}

	/// ⋯ offers it on every account that can have interest and has no rate.
	public var offersRateInMenu: Bool {
		guard let interest, interest.rate == nil, interest.nextRate == nil else { return false }
		switch interest.home {
		case .savings, .loan: return true
		case .none, .budgetLoan: return false
		}
	}

	/// Interest is added without asking.
	public var addsItself: Bool { interest?.savings?.interest.posting == .addIt }

	public var hasSavingsSettings: Bool {
		guard let interest, case .savings = interest.home else { return false }
		return interest.savings?.hasRate == true
	}

	/// Anything at all for Needs you.
	public var needsAnswer: Bool {
		guard let interest else { return false }
		return !interest.waiting.isEmpty || !interest.revised.isEmpty || interest.finding?.isDue == true
			|| interest.loan?.question != nil || interest.loan?.wholePayment != nil
	}

	public var editsRate: Bool { interest?.rate != nil && !isReadOnly }

	public func rateEditor() -> RateEditorModel {
		RateEditorModel(workspace: workspace, accountID: accountID, current: interest?.rate, isLoan: isLoan, canForgive: canForgive)
	}

	public func rates(named name: String) -> InterestRatesModel {
		InterestRatesModel(workspace: workspace, accountID: accountID, accountName: name, isLoan: isLoan, canForgive: canForgive)
	}

	/// One line about a loan nobody is paying.
	public var context: String? {
		guard let interest, interest.loan?.notPaying != nil else { return nil }
		return isGrowing ? InterestWords.addingInterest : InterestWords.notPayingNow
	}

	/// Interest builds on it today, as a 0% rate doesn't.
	public var isGrowing: Bool { interest?.rate.map { $0.rateE8 > 0 } ?? false }
}

/// Changing or adding one rate, from the rate's popover or All Rates.
@MainActor
@Observable
public final class RateEditorModel: Identifiable {
	public let id = UUID()
	public let accountID: String
	/// The rate being changed, or `nil` for a new one.
	public let editing: InterestRate?
	public let isLoan: Bool
	/// Only a loan whose interest builds every day can have it forgiven (INT-4.11). `nil` when that couldn't be read.
	public let canForgive: Bool?
	public let basis: InterestBasis
	public var rateText: String {
		didSet { if rateText != oldValue { question.typedAnother() } }
	}
	public var from: Date
	public var forgives: Bool
	public private(set) var problem: String?
	public private(set) var isSaving = false
	private var question: LoanRateQuestion

	@ObservationIgnored private let workspace: WorkspaceModel

	public init(workspace: WorkspaceModel, accountID: String, current: InterestRate?, editing: InterestRate? = nil, isLoan: Bool, canForgive: Bool?) {
		self.workspace = workspace
		self.accountID = accountID
		self.editing = editing
		self.isLoan = isLoan
		self.canForgive = canForgive
		let opened = editing ?? current
		question = LoanRateQuestion(known: opened?.rateE8)
		basis = isLoan ? .interestRate : opened?.basis ?? .apy
		rateText = opened.map { interestRateText(rateE8: $0.rateE8, style: workspace.numberStyle) } ?? ""
		forgives = opened?.forgivesUnpaid ?? false
		from = editing?.from.flatMap { CivilDate.date($0) } ?? CivilDate.date(WorkspaceModel.today()) ?? AppClock.shared.now
	}

	public var words: InterestWords { InterestWords(workspace) }
	/// A loan's rate above 100%, once they have tried to save it.
	public var rateWarning: String? { question.asked.map(words.aboveAHundred) }
	/// The first rate covers every day before the next, so it has no date to change.
	public var hasDate: Bool { editing == nil || editing?.from != nil }
	public var startsToday: Bool { CivilDate.text(from) == WorkspaceModel.today() }

	public var linesToRead: LinesToRead { LinesToRead(warnings: ["rate": rateWarning]) }

	public func save(having read: LinesToRead) async -> Bool {
		guard !isSaving else { return false }
		let typed = isLoan ? readLoanRate(text: rateText) : readInterestRate(text: rateText)
		guard case .rate(let rateE8) = typed else {
			problem = InterestWords.problem(typed, typed: rateText, isLoan: isLoan)
			return false
		}
		problem = nil
		if isLoan { question.ask(about: rateE8) }
		guard !linesToRead.stops(read) else { return false }
		isSaving = true
		defer { isSaving = false }
		let draft = InterestRateDraft(from: hasDate ? CivilDate.text(from) : nil, rateE8: rateE8, basis: basis, forgivesUnpaid: canForgive != false && forgives)
		let command: InterestCommand = if let editing {
			.replaceRate(accountId: accountID, from: editing.from, rate: draft)
		} else {
			.setRate(accountId: accountID, rate: draft)
		}
		return await workspace.perform(.interest(command: command, today: WorkspaceModel.today()), inline: { problem = $0 })
	}
}

/// All Rates: every rate an account has had, and the stretches a loan wasn't being paid.
@MainActor
@Observable
public final class InterestRatesModel: Identifiable {
	/// A stretch as it is being changed.
	@MainActor
	@Observable
	public final class StretchEditor: Identifiable {
		public nonisolated let stretch: LoanStretch
		public var from: Date
		public var until: Date
		public var isStillGoing: Bool
		public fileprivate(set) var problem: String?
		/// A later payment's interest covers some of its days, so saving asks what to do with it.
		public fileprivate(set) var overlap: LoanStretchOverlap?
		/// The dates `overlap` is about.
		@ObservationIgnored fileprivate var overlapping: LoanStretch?
		/// What saving these dates adds, when that is all it does to the interest there.
		public fileprivate(set) var adds: LoanInterestToAdd?

		fileprivate let words: InterestWords

		init(_ stretch: LoanStretch, words: InterestWords) {
			self.stretch = stretch
			self.words = words
			from = CivilDate.date(stretch.from) ?? AppClock.shared.now
			until = stretch.until.flatMap { CivilDate.date($0) } ?? CivilDate.date(WorkspaceModel.today()) ?? AppClock.shared.now
			isStillGoing = stretch.until == nil
		}

		public nonisolated var id: String { stretch.from }
		public var linesToRead: LinesToRead { LinesToRead(notes: [
			"overlap": overlap.map { .init($0, says: words.overlaps($0)) }, "adds": adds.map { .init($0, says: words.savingAdds($0)) }
		]) }

		/// Other dates ask again.
		public func datesChanged() {
			overlap = nil
			problem = nil
		}

		public var changed: LoanStretch {
			var new = stretch
			new.from = CivilDate.text(from)
			new.until = isStillGoing ? nil : CivilDate.text(until)
			return new
		}
	}

	public nonisolated let id = UUID()
	public let accountID: String
	public let accountName: String
	public let isLoan: Bool
	public let canForgive: Bool?
	public private(set) var rates: InterestRates?
	public private(set) var problem: String?
	/// What a change to a stretch does to interest already on the loan, waiting for a yes.
	public var review: InterestReview?
	/// The stretch as it was being changed when `review` took its place.
	@ObservationIgnored private var reviewed: StretchEditor?

	@ObservationIgnored public let workspace: WorkspaceModel

	public init(workspace: WorkspaceModel, accountID: String, accountName: String, isLoan: Bool, canForgive: Bool?) {
		self.workspace = workspace
		self.accountID = accountID
		self.accountName = accountName
		self.isLoan = isLoan
		self.canForgive = canForgive
	}

	public var words: InterestWords { InterestWords(workspace) }
	public var isReadOnly: Bool { workspace.readOnly != nil }

	public func load() async {
		let id = accountID
		if let found = await workspace.report({ try await $0.interestRates(id) }) { rates = found }
	}

	public func editor(_ rate: InterestRate? = nil) -> RateEditorModel {
		RateEditorModel(workspace: workspace, accountID: accountID, current: rates?.rates.first, editing: rate, isLoan: isLoan, canForgive: canForgive)
	}

	public func delete(_ rate: InterestRate) async -> Deleted? {
		let id = accountID
		let turnsOff = try? await workspace.quietly { try await $0.interestRates(id) }?.deletingTurnsOff
		guard await perform(.deleteRate(accountId: id, from: rate.from)) else { return nil }
		return InterestWords.deletedRate(turnsOff: turnsOff == true ? accountName : nil)
	}

	public func edit(_ stretch: LoanStretch) -> StretchEditor { StretchEditor(stretch, words: words) }

	/// The view reads what saving would add whenever the dates change.
	public func refreshAdds(_ editor: StretchEditor) async {
		let new = editor.changed
		let adds = await workspace.onlyAdds(.setStretch(accountId: accountID, old: editor.stretch.from, stretch: new, toPrincipal: nil))
		if editor.changed == new, !Task.isCancelled { editor.adds = adds }
	}

	/// Saves at once, or shows what changes first when that touches interest already there. `false` keeps the editor open.
	public func save(_ editor: StretchEditor, having read: LinesToRead) async -> Bool {
		guard let new = await checked(editor), editor.overlap == nil, !editor.linesToRead.stops(read) else { return false }
		return await change(editor.stretch, to: new, from: editor, saying: editor.adds) { editor.problem = $0 }
	}

	/// The dates to save, once the core has said what they overlap and add. `nil` when it refused, with `problem` or an alert saying why.
	private func checked(_ editor: StretchEditor) async -> LoanStretch? {
		let id = accountID, old = editor.stretch.from, today = WorkspaceModel.today()
		var found: Result<LoanStretchOverlap?, any Error>?
		let new = await workspace.checked({ editor.changed }) {
			let asked = editor.changed
			found = await workspace.attempt { try await $0.loanStretchOverlap(id, old: old, stretch: asked, today: today) }
			await refreshAdds(editor)
		}
		editor.problem = nil
		guard let new else { return nil }
		switch found {
		case .success(let overlap)?:
			(editor.overlap, editor.overlapping) = (overlap, overlap == nil ? nil : new)
			return new
		case .failure(let error)?:
			if case .inline(let message) = ErrorPresentation(error) { editor.problem = message } else { workspace.present(error) }
			return nil
		case nil:
			return nil
		}
	}

	/// Answers the overlap: the payment's interest stays as it is, or only what built up counts.
	public func save(_ editor: StretchEditor, usingBuilt: Bool, having read: LinesToRead) async -> Bool {
		// Other dates ask again.
		guard editor.overlapping == editor.changed else { return await save(editor, having: read) }
		guard let new = await checked(editor), !editor.linesToRead.stops(read) else { return false }
		let moved = editor.overlap.flatMap { overlap in
			overlap.transactionId.map { InterestToPrincipal(transactionId: $0, amount: overlap.countedTwice) }
		}
		return await change(editor.stretch, to: new, toPrincipal: usingBuilt ? moved : nil, from: editor, saying: editor.adds) { editor.problem = $0 }
	}

	public func delete(_ stretch: LoanStretch) async {
		problem = nil
		if await change(stretch, to: nil, refused: { problem = $0 }) { await load() }
	}

	private func change(
		_ old: LoanStretch, to new: LoanStretch?, toPrincipal: InterestToPrincipal? = nil, from editor: StretchEditor? = nil, saying said: LoanInterestToAdd? = nil, refused: (String) -> Void
	) async -> Bool {
		let command = InterestCommand.setStretch(accountId: accountID, old: old.from, stretch: new, toPrincipal: toPrincipal)
		let start = if editor != nil {
			await workspace.start(command, as: .save, on: accountName, saying: said, inline: refused)
		} else {
			await workspace.start(command, as: .deleteStretch, on: accountName, inline: refused)
		}
		switch start {
		case .saved: return true
		case .refused: return false
		case .adds(let now):
			editor?.adds = now
			return false
		case .asks(let changes):
			reviewed = editor
			review = changes
			return true
		}
	}

	/// What `review` showed was saved, so there is no stretch to go back to.
	public func forgetReviewed() { reviewed = nil }

	/// The stretch to go on changing after Back, with the dates typed into it.
	public func takeReviewed() -> StretchEditor? {
		defer { reviewed = nil }
		return reviewed
	}

	@discardableResult
	private func perform(_ command: InterestCommand) async -> Bool {
		problem = nil
		let done = await workspace.perform(.interest(command: command, today: WorkspaceModel.today()), inline: { problem = $0 })
		if done { await load() }
		return done
	}
}

extension AccountInterestWaiting {
	/// A rate to check is asked for under Update values, not here.
	public var needsAnswer: Bool { !waiting.isEmpty || question != nil || balanceDue != nil }
}
