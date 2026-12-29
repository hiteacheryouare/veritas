import Foundation
import Observation
import VeritasCore

extension InterestEntry: Identifiable {
	public var id: String { "\(accountId).\(end)" }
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
	public var id: String { if case .entry(let revision) = self { "revised.\(revision.end)" } else { "revised.rest" } }
}

extension AccountInterest {
	/// What waits, oldest first. The core says which entries can be left out (INT-6.14).
	public func waitingRows(all: Bool) -> [ShortenedRow<InterestEntry, InterestHidden>] {
		Self.shortened(waiting, leavingOut: all ? nil : hidden, ends: hidden?.ends, end: \.end)
	}

	public func revisedRows(all: Bool) -> [ShortenedRow<InterestRevision, InterestHiddenRevisions>] {
		Self.shortened(revised, leavingOut: all ? nil : hiddenRevised, ends: hiddenRevised?.ends, end: \.end)
	}

	/// The rest stands where the first one left out would be.
	private static func shortened<Entry, Rest>(_ entries: [Entry], leavingOut rest: Rest?, ends: [String]?, end: KeyPath<Entry, String>) -> [ShortenedRow<Entry, Rest>] {
		guard let rest, let ends else { return entries.map { .entry($0) } }
		let isOut = Set(ends)
		var rows: [ShortenedRow<Entry, Rest>] = [], isPlaced = false
		for entry in entries {
			if !isOut.contains(entry[keyPath: end]) {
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
		await adding(.add(accountId: entry.accountId, end: entry.end), to: entry.accountId, saying: InterestWords.added(entry.end))
	}

	/// The figure and date the person knows.
	public func add(_ entry: InterestEntry, amount: Int64, on date: String) async -> Added? {
		await adding(.addOwn(accountId: entry.accountId, end: entry.end, date: date, amount: amount), to: entry.accountId, saying: InterestWords.added(entry.end))
	}

	/// Every account's, or one's.
	public func addAll(in accountID: String?, count: InterestAdded) async -> Added? {
		guard count.entries > 0 else { return nil }
		return await adding(.addAll(accountId: accountID), to: accountID, saying: InterestWords.added(count))
	}

	@discardableResult
	public func skip(_ entry: InterestEntry) async -> Bool {
		await answer(.skip(accountId: entry.accountId, end: entry.end), about: entry.accountId)
	}

	@discardableResult
	public func confirm(_ entry: InterestEntry) async -> Bool {
		guard let candidate = entry.candidate else { return false }
		return await answer(.confirm(accountId: entry.accountId, end: entry.end, transactionId: candidate.transactionId), about: entry.accountId)
	}

	@discardableResult
	public func alwaysAdd(_ accountID: String) async -> Bool {
		await answer(.alwaysAdd(accountId: accountID), about: accountID)
	}

	@discardableResult
	public func keep(_ revision: InterestRevision, in accountID: String) async -> Bool {
		await answer(.keep(accountId: accountID, end: revision.end), about: accountID)
	}

	@discardableResult
	public func useNew(_ revision: InterestRevision, in accountID: String) async -> Bool {
		await answer(.useNew(accountId: accountID, end: revision.end), about: accountID)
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

	/// Payments stay whole from this one on, so their interest is added to the balance (INT-4.1d).
	@discardableResult
	public func keepWhole(_ payment: LoanWholePayment, in accountID: String) async -> Bool {
		let stretch = LoanStretch(from: payment.date, until: nil, chargedFrom: nil, reason: .wholePayments)
		return await answer(.setStretch(accountId: accountID, old: nil, stretch: stretch, toPrincipal: nil), about: accountID)
	}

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
			(hasFailed, failure) = (false, nil)
			if found.loan != nil, let details = await workspace.report({ try await $0.loanDetails(id, today: today) }) {
				canForgive = details.details.method != .monthly
			}
		case .failure(let error)?:
			interest = nil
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
		guard let interest, interest.canAdd > 1 else { return nil }
		let ends = interest.waiting.prefix(Int(interest.canAdd)).map(\.end)
		let months = Set(ends.map { $0.prefix(7) }).count
		return InterestAdded(entries: interest.canAdd, months: UInt32(months), month: months == 1 ? ends.first : nil)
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
	public var rateText: String
	public var from: Date
	public var forgives: Bool
	public private(set) var problem: String?
	public private(set) var isSaving = false

	@ObservationIgnored private let workspace: WorkspaceModel

	public init(workspace: WorkspaceModel, accountID: String, current: InterestRate?, editing: InterestRate? = nil, isLoan: Bool, canForgive: Bool?) {
		self.workspace = workspace
		self.accountID = accountID
		self.editing = editing
		self.isLoan = isLoan
		self.canForgive = canForgive
		let opened = editing ?? current
		basis = isLoan ? .interestRate : opened?.basis ?? .apy
		rateText = opened.map { interestRateText(rateE8: $0.rateE8, style: workspace.numberStyle) } ?? ""
		forgives = opened?.forgivesUnpaid ?? false
		from = editing?.from.flatMap { CivilDate.date($0) } ?? CivilDate.date(WorkspaceModel.today()) ?? AppClock.shared.now
	}

	public var words: InterestWords { InterestWords(workspace) }
	/// The first rate covers every day before the next, so it has no date to change.
	public var hasDate: Bool { editing == nil || editing?.from != nil }
	public var startsToday: Bool { CivilDate.text(from) == WorkspaceModel.today() }

	public func save() async -> Bool {
		guard !isSaving else { return false }
		let read = readInterestRate(text: rateText)
		guard case .rate(let rateE8) = read else {
			problem = InterestWords.problem(read, typed: rateText)
			return false
		}
		problem = nil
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

		init(_ stretch: LoanStretch) {
			self.stretch = stretch
			from = CivilDate.date(stretch.from) ?? AppClock.shared.now
			until = stretch.until.flatMap { CivilDate.date($0) } ?? CivilDate.date(WorkspaceModel.today()) ?? AppClock.shared.now
			isStillGoing = stretch.until == nil
		}

		public nonisolated var id: String { stretch.from }

		/// Other dates ask again.
		public func datesChanged() {
			overlap = nil
			problem = nil
		}

		var changed: LoanStretch {
			var new = stretch
			new.from = CivilDate.text(from)
			new.until = isStillGoing ? nil : CivilDate.text(until)
			return new
		}
	}

	/// A change to a stretch that takes interest out, waiting for a yes.
	public struct Removal: Identifiable, Equatable {
		public let old: String
		public let stretch: LoanStretch?
		let toPrincipal: InterestToPrincipal?
		public let title: String
		public let message: String
		public var id: String { old }
	}

	public nonisolated let id = UUID()
	public let accountID: String
	public let accountName: String
	public let isLoan: Bool
	public let canForgive: Bool?
	public private(set) var rates: InterestRates?
	public private(set) var problem: String?
	public var removal: Removal?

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

	@discardableResult
	public func delete(_ rate: InterestRate) async -> Bool {
		await perform(.deleteRate(accountId: accountID, from: rate.from))
	}

	public func edit(_ stretch: LoanStretch) -> StretchEditor { StretchEditor(stretch) }

	/// Saves at once, or asks first when it takes interest out. `false` keeps the editor open.
	public func save(_ editor: StretchEditor) async -> Bool {
		editor.problem = nil
		return await change(editor.stretch, to: editor.changed, overlaps: { editor.overlap = $0 }) { editor.problem = $0 }
	}

	/// Answers the overlap: the payment's interest stays as it is, or only what built up counts.
	public func save(_ editor: StretchEditor, usingBuilt: Bool) async -> Bool {
		editor.problem = nil
		let moved = editor.overlap.flatMap { overlap in
			overlap.transactionId.map { InterestToPrincipal(transactionId: $0, amount: overlap.countedTwice) }
		}
		return await change(editor.stretch, to: editor.changed, toPrincipal: usingBuilt ? moved : nil) { editor.problem = $0 }
	}

	public func delete(_ stretch: LoanStretch) async {
		problem = nil
		_ = await change(stretch, to: nil) { problem = $0 }
	}

	private func change(
		_ old: LoanStretch, to new: LoanStretch?, toPrincipal: InterestToPrincipal? = nil,
		overlaps: ((LoanStretchOverlap) -> Void)? = nil, refused: (String) -> Void
	) async -> Bool {
		let id = accountID, today = WorkspaceModel.today()
		switch await workspace.attempt({ try await $0.loanStretchPreview(id, old: old.from, stretch: new, today: today) }) {
		case .success(let preview)?:
			if let overlap = preview.overlap, let overlaps {
				overlaps(overlap)
				return false
			}
			let removes = preview.removes.flatMap { removed in
				[words.removes(removed, also: true), words.unsplit(removed)].compactMap(\.self).joined(separator: " ")
			}
			if let removes, !removes.isEmpty {
				removal = Removal(old: old.from, stretch: new, toPrincipal: toPrincipal, title: InterestWords.changeStretchTitle(deletes: new == nil), message: removes)
				return true
			}
			return await workspace.perform(.interest(command: .setStretch(accountId: id, old: old.from, stretch: new, toPrincipal: toPrincipal), today: today), inline: refused)
		case .failure(let error)?:
			if case .inline(let message) = ErrorPresentation(error) { refused(message) } else { workspace.present(error) }
			return false
		case nil:
			return false
		}
	}

	public func confirm(_ removal: Removal) async {
		await perform(.setStretch(accountId: accountID, old: removal.old, stretch: removal.stretch, toPrincipal: removal.toPrincipal))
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
