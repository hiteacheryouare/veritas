import Foundation
import Observation
import VeritasCore

/// A bill open in the editor. Amounts are magnitudes, and the core works out
/// their sign from `parties` (BL-9).
public struct BillEditing: Hashable, Sendable {
	private struct Dropped: Hashable, Sendable {
		let envelope: String?
	}

	/// Tells this editor from the next one, also when both are new or for the same bill.
	let opening = UUID()
	/// Nil for a new bill.
	public let id: String?
	public var draft: BillDraft
	/// Who the money goes between.
	public var parties: BillParties
	/// `parties` when it was opened.
	public let opened: BillParties
	/// What the core says to show for it as it stands.
	public private(set) var form: BillForm?
	/// The envelope a change cleared, for changing back.
	private var dropped: Dropped?
	/// The next dates and Paid's rule, for a saved bill.
	public var detail: BillDetail?
	/// The core's `Invalid` message, shown beside the fields.
	public var problem: String?
	/// v64, BL-2: the rule's other conditions and actions, edited with the
	/// rules editor's rows. `nil` when they can't be edited here, and
	/// `fixedParts` says whether there are any.
	public var extras: RuleEditing?
	public var fixedParts = false
	/// Where the person filed it in this editor, or where a new one was made (BL-7 rule 7).
	public var pickedFiling: BillFiling?
	/// The tile as edited; `nil` until it is changed here.
	public var icon: IconChoice?
	/// The tile as stored, or a new bill's suggestion.
	public var shownIcon = IconChoice.letter
	/// The person picked an icon, so the name no longer suggests one.
	public var hasPickedIcon = false

	public var isNew: Bool { id == nil }

	public init(id: String?, draft: BillDraft, parties: BillParties, detail: BillDetail? = nil, extras: RuleEditing? = nil, fixedParts: Bool = false) {
		self.id = id
		self.draft = draft
		self.parties = parties
		opened = parties
		self.detail = detail
		self.extras = extras
		self.fixedParts = fixedParts
	}

	/// Where Type says it is.
	public var filing: BillFiling { pickedFiling ?? form?.filing ?? .bill }

	/// The money goes into the bill's own account.
	public var receives: Bool { form?.receives ?? (parties.happens == .getPaid) }

	/// The bill's own side: the account its transactions go in.
	public var own: BillParty? {
		get { receives ? parties.to : parties.from }
		set { if receives { parties.to = newValue } else { parties.from = newValue } }
	}

	/// Who or what is on the other side.
	public var other: BillParty? {
		get { receives ? parties.from : parties.to }
		set { if receives { parties.from = newValue } else { parties.to = newValue } }
	}

	/// Between two accounts, so having no envelope isn't something to fix.
	public var movesMoney: Bool {
		if case .account = parties.from, case .account = parties.to { true } else { false }
	}

	/// BL-9 rule 8: another choice under What happens.
	public mutating func turn(to happens: BillHappens) {
		parties = switchBill(parties: parties, to: happens)
	}

	/// The core's answer for the form as it stands. An envelope that no longer fits is cleared, and comes back when it does.
	/// The stored one stays as long as nobody changed who the money goes between.
	mutating func take(_ form: BillForm, isIncome: (String?) -> Bool) {
		parties = form.parties
		self.form = form
		let hasChanged = isNew || parties.from != opened.from || parties.to != opened.to
		func fits(_ envelope: String?) -> Bool { !hasChanged || form.envelopes != .noIncome || !isIncome(envelope) }
		if let before = dropped, !form.dropsEnvelope, fits(before.envelope) {
			if !isNew || draft.categoryId == nil { draft.categoryId = before.envelope }
			dropped = nil
		} else if dropped == nil, form.dropsEnvelope || !fits(draft.categoryId) {
			dropped = Dropped(envelope: draft.categoryId)
			draft.categoryId = nil
		}
		if !fits(draft.categoryId) { draft.categoryId = nil }
	}

	/// Takes the core's `answered` copy of this form as it was when `asked`.
	public mutating func answer(from answered: BillEditing, to asked: BillEditing) {
		if draft.categoryId == asked.draft.categoryId { draft.categoryId = answered.draft.categoryId }
		form = answered.form
		parties = answered.parties
		dropped = answered.dropped
	}

	/// What a save sends.
	public var savedDraft: BillDraft {
		var draft = draft
		draft.parties = parties
		draft.filedAs = pickedFiling
		draft.icon = icon?.pick
		draft.extras = extras.map { BillExtras(conditions: $0.draft.conditions, actions: $0.draft.actions, conditionsOp: $0.draft.conditionsOp) }
		return draft
	}

	/// BL-2 rule 4: why Actual would never link a payment to the bill, beside the condition.
	public func warning(forExtraCondition index: Int) -> String? {
		guard let extras, extras.draft.conditions.indices.contains(index) else { return nil }
		let condition = extras.draft.conditions[index]
		return (try? billExtraWarning(amount: draft.amount.signed(isIncome: receives), condition: condition, conditionsOp: extras.draft.conditionsOp)) ?? nil
	}

	static func extras(of bill: BillSummary?) -> RuleEditing? {
		guard bill?.extrasEditable ?? true else { return nil }
		let extras = bill?.extras
		return RuleEditing(id: nil, draft: RuleDraft(stage: .default, conditionsOp: extras?.conditionsOp ?? .and, conditions: extras?.conditions ?? [], actions: extras?.actions ?? []))
	}
}

/// The editor's fields over the draft's enums: switching once to repeating
/// keeps the date as the start, and back again keeps the start.
public extension BillEditing {
	var repeats: Bool {
		get { rule != nil }
		set {
			switch (newValue, draft.date) {
			case (true, .once(let date)):
				draft.date = .repeat(repeat: BillRepeat(start: date, interval: 1, frequency: .monthly, patterns: [], weekend: nil, end: .never))
			case (false, .repeat(let rule)):
				draft.date = .once(date: rule.start)
			default:
				break
			}
		}
	}

	/// Nil for a one-time bill. Setting it on a one-time bill does nothing.
	var rule: BillRepeat? {
		get {
			if case .repeat(let rule) = draft.date { return rule }
			return nil
		}
		set {
			guard let newValue, repeats else { return }
			draft.date = .repeat(repeat: newValue)
		}
	}

	/// The one-time date, or the repeating bill's start.
	var firstDate: String {
		get {
			switch draft.date {
			case .once(let date): date
			case .repeat(let rule): rule.start
			}
		}
		set {
			switch draft.date {
			case .once: draft.date = .once(date: newValue)
			case .repeat(var rule):
				rule.start = newValue
				draft.date = .repeat(repeat: rule)
			}
		}
	}
}

public extension BillAmount {
	init(kind: BillAmountKind, low: Int64, high: Int64) {
		switch kind {
		case .exact: self = .exact(amount: low)
		case .about: self = .about(amount: low)
		case .between: self = .between(low: low, high: high)
		}
	}

	var kind: BillAmountKind {
		switch self {
		case .exact: .exact
		case .about: .about
		case .between: .between
		}
	}

	/// The single amount, or a range's low end.
	var low: Int64 {
		switch self {
		case .exact(let amount), .about(let amount): amount
		case .between(let low, _): low
		}
	}

	/// A range's high end, or the single amount.
	var high: Int64 {
		switch self {
		case .exact(let amount), .about(let amount): amount
		case .between(_, let high): high
		}
	}

	var magnitudes: BillAmount {
		switch self {
		case .exact(let amount): .exact(amount: abs(amount))
		case .about(let amount): .about(amount: abs(amount))
		case .between(let low, let high): .between(low: abs(low), high: abs(high))
		}
	}

	func signed(isIncome: Bool) -> BillAmount {
		let sign: Int64 = isIncome ? 1 : -1
		switch magnitudes {
		case .exact(let amount): return .exact(amount: sign * amount)
		case .about(let amount): return .about(amount: sign * amount)
		case .between(let low, let high): return .between(low: sign * low, high: sign * high)
		}
	}

	/// "About" and "between" amounts are estimates: auto-posting one books a guess.
	var isEstimate: Bool {
		if case .exact = self { return false }
		return true
	}
}

/// The two pages a schedule can be on (BL-7 rule 8).
public enum BillsPage: Sendable {
	case bills
	case automations
}

public extension BillFiling {
	var page: Screen { self == .scheduled ? .automations : .bills }
}

/// The Bills page's figures and cards (BL-6), or the Automations page's
/// scheduled transactions (BL-7), and the editor both share (R-BILL-1 to R-BILL-5).
@MainActor
@Observable
public final class BillsModel {

	/// docs/finance/bills.md BL-5 rule 13: every active income bill carries the note, read from the bill as the core describes it.
	public static func warnsOfDoubleCount(_ bill: BillSummary) -> Bool {
		bill.isIncome && bill.state == .active && !bill.isEnded
	}

	public private(set) var bills: [BillSummary] = []
	/// Income bills whose counted-twice notice was dismissed. Never stored, so it comes back next launch.
	public var dismissedCountedTwice: Set<String> = []
	/// False until the first load has finished, so the screen can show it's loading.
	public private(set) var hasLoaded = false
	/// BL-6: the three figures and the cards, as of `today`.
	public private(set) var overview: BillsOverview?
	public private(set) var automations: AutomationsOverview?
	/// Why the page couldn't be read, until a read works.
	public private(set) var failure: LoadFailure?
	private var pictures: [String: Data] = [:]
	public private(set) var names = BudgetNames.empty
	public var editing: BillEditing?
	/// The bill whose icon picker is open, and the one Delete… asks about.
	public var pickingIcon: String?
	public var deleting: Doomed?
	/// The one date whose amount is being changed (LN-5.9).
	public var amending: Amending?
	private var problems: [String: (message: String, isFiling: Bool)] = [:]
	/// The date each bill was last marked paid for here.
	@ObservationIgnored private var paidDates: [String: String] = [:]
	@ObservationIgnored private var acting: [String: Task<Bool, Never>] = [:]

	@ObservationIgnored public let workspace: WorkspaceModel
	@ObservationIgnored private var asked = 0
	public let page: BillsPage

	/// MIG-1.5: the upgrade named this bill in Veritas, so its editor offers
	/// Revert.
	public func hasUpgrade(_ billID: String) -> Bool {
		workspace.isUpgraded("bill:\(billID)")
	}

	/// Reverts the bill and closes its editor. Another one opened meanwhile stays open.
	public func revertUpgrade(_ editing: BillEditing) async {
		guard let id = editing.id else { return }
		await workspace.revertUpgrade("bill:\(id)")
		if self.editing?.opening == editing.opening { self.editing = nil }
	}

	/// Bill amounts are transaction amounts: cents, read as the register reads them.
	@ObservationIgnored public let reader: any AmountReader

	public init(workspace: WorkspaceModel, page: BillsPage = .bills, reader: any AmountReader = CoreAmountReader()) {
		self.workspace = workspace
		self.page = page
		self.reader = reader
	}

	public var format: MoneyFormat { workspace.format }
	public var isReadOnly: Bool { workspace.readOnly != nil }
	public var numberStyle: NumberStyle { workspace.numberStyle }
	public var today: String { WorkspaceModel.today() }

	/// A slow answer to an earlier load is dropped, so a paid bill never shows as unpaid again.
	public func load() async {
		asked += 1
		let ask = asked
		let today = today
		let page = page
		async let names = workspace.budgetNames()
		let loaded = await workspace.attempt { session in
			async let bills = session.bills(today: today)
			async let pictures = session.billPictures()
			async let overview = page == .bills ? session.billsOverview(today: today) : nil
			async let automations = page == .automations ? session.automationsOverview(today: today) : nil
			return try await (bills: bills, pictures: pictures, overview: overview, automations: automations)
		}
		let read = await names
		guard ask == asked else { return }
		self.names = read
		hasLoaded = true
		switch loaded {
		case .success(let loaded):
			bills = loaded.bills
			pictures = Dictionary(loaded.pictures.map { ($0.billId, $0.png) }, uniquingKeysWith: { first, _ in first })
			overview = loaded.overview
			automations = loaded.automations
			failure = nil
			problems = problems.filter { bill($0.key) != nil }
		case .failure(let error):
			failure = LoadFailure(error, loading: page == .bills ? .bills : .automations, after: failure)
			return
		case nil: return
		}
		if let pending = workspace.pendingBillID {
			workspace.pendingBillID = nil
			if let bill = bill(pending) { await edit(bill) }
		}
		await startNewIfAsked()
	}

	/// One date's amount, changed from the ⋯ of the card or row `source` names.
	public struct Amending: Equatable, Sendable {
		public let source: String
		public let billId: String
		public let name: String
		public let date: String
		public let amount: Int64

		public init(source: String, billId: String, name: String, date: String, amount: Int64) {
			self.source = source
			self.billId = billId
			self.name = name
			self.date = date
			self.amount = amount
		}
	}

	/// What Delete… asks about, as it was when it was asked.
	public struct Doomed: Equatable, Sendable {
		public let id: String
		public let name: String
		public let filing: BillFiling
	}

	public func askToDelete(_ billId: String) {
		deleting = bill(billId).map { Doomed(id: $0.id, name: $0.nameInSentence, filing: $0.filing) }
	}

	public func bill(_ id: String) -> BillSummary? {
		bills.first { $0.id == id }
	}

	/// The bill's card on this page, if it has an unpaid date.
	public func card(_ billId: String) -> BillCard? {
		cards.first { $0.billId == billId }
	}

	/// Every card with an unpaid date, in the page's order.
	public var cards: [BillCard] {
		if let automations { return automations.needsYou + automations.comingUp }
		guard let overview else { return [] }
		return overview.needsYou + overview.comingUp + overview.paychecks
	}

	/// Nothing on this page yet: no bill or paycheck, or no scheduled transaction.
	public var isEmpty: Bool {
		bills.allSatisfy { ($0.filing == .scheduled) != (page == .automations) } && (overview?.paidCards.isEmpty ?? true)
	}

	/// A bill's symbol, emoji, picture or letter.
	public func icon(_ billId: String, stored icon: String?) -> IconChoice {
		if let png = pictures[billId] { return .image(png) }
		return icon.map(IconChoice.icon) ?? .letter
	}

	/// "Checking → Rent": the account, then the envelope, or the payee when
	/// no envelope counts, such as a transfer. Income reads the other way.
	public func route(_ bill: BillSummary) -> String {
		let account = bill.accountName ?? names.account(bill.accountId) ?? "No account"
		guard let other = (bill.usesEnvelope ? names.category(bill.categoryId) : nil) ?? bill.payeeName ?? names.payee(bill.payeeId) else { return account }
		return Self.receives(bill.scheduledAmount) ? "\(other) → \(account)" : "\(account) → \(other)"
	}

	/// Opens a new one's editor when ⌘K brought the person here for it.
	public func startNewIfAsked() async {
		guard let filing = workspace.pendingNewBill, (filing.page == .automations) == (page == .automations) else { return }
		workspace.pendingNewBill = nil
		if !isReadOnly, editing == nil { await startNew(filing) }
	}

	/// A bill or paycheck starts out monthly, and a scheduled transaction once. It is filed where it was made (BL-7 rule 7).
	public func startNew(_ filing: BillFiling, on date: String? = nil) async {
		let start = date ?? today
		let when: BillDate = filing == .scheduled ? .once(date: start)
			: .repeat(repeat: BillRepeat(start: start, interval: 1, frequency: .monthly, patterns: [], weekend: nil, end: .never))
		let draft = BillDraft(name: nil, payeeId: nil, accountId: nil, amount: .exact(amount: 0), date: when, categoryId: nil, autoPost: false)
		let parties = BillParties(happens: filing == .paycheck ? .getPaid : .paySomeone, from: nil, to: nil)
		var editing = BillEditing(id: nil, draft: draft, parties: parties, extras: BillEditing.extras(of: nil))
		editing.pickedFiling = filing
		await read(&editing)
		self.editing = editing
	}

	/// Asks the core what to show for `editing` as it stands (BL-9). False when it couldn't say or was overtaken, which changes nothing.
	@discardableResult
	public func read(_ editing: inout BillEditing) async -> Bool {
		let (id, draft, today) = (editing.id, editing.savedDraft, today)
		guard let form = (try? await workspace.quietly({ try await $0.billForm(id, draft, today: today) })) ?? nil, !Task.isCancelled else { return false }
		editing.take(form, isIncome: names.isIncome)
		return true
	}

	/// The same just before Save. When the interest can't be split off anymore, nothing is saved and the core says why.
	public func readForSaving(_ editing: inout BillEditing) async -> Bool {
		let splits = editing.parties.splitsInterest
		guard await read(&editing) else { return false }
		guard splits, !editing.parties.splitsInterest else { return true }
		var refused = editing
		refused.parties.splitsInterest = true
		await save(refused)
		return false
	}

	@discardableResult
	public func file(_ billId: String, as filing: BillFiling, saved: @escaping SavedStep = { _ in }) async -> Bool {
		await act(billId, .fileBill(billId: billId, filing: filing), saved: saved)
	}

	/// Saves a tile picked outside the editor. A refusal comes back in `inline`.
	@discardableResult
	public func setIcon(_ billId: String, _ choice: IconChoice, inline: (String) -> Void) async -> Bool {
		let saved = await workspace.perform(.setBillIcon(billId: billId, pick: choice.pick), inline: inline)
		if saved { await load() }
		return saved
	}

	/// A bill Actual holds in a shape Veritas can't show has no draft and stays read-only.
	public func edit(_ bill: BillSummary) async {
		guard let stored = bill.draft else { return }
		var draft = stored
		draft.amount = draft.amount.magnitudes
		let today = today
		guard let form = await workspace.report({ try await $0.billForm(bill.id, stored, today: today) }) else { return }
		let detail = await workspace.report { try await $0.bill(bill.id, today: today) }
		var editing = BillEditing(
			id: bill.id, draft: draft, parties: form.parties, detail: detail,
			extras: BillEditing.extras(of: bill), fixedParts: !bill.extrasEditable && bill.customRule
		)
		editing.take(form, isIncome: names.isIncome)
		editing.shownIcon = icon(bill.id, stored: bill.icon)
		self.editing = editing
	}

	public func cancelEditing() {
		editing = nil
	}

	/// Saves `edited`, or the open editor's bill. Another editor opened meanwhile stays open.
	/// `principal` is the answer in Principal, for a bill that pays a loan.
	@discardableResult
	public func save(_ edited: BillEditing? = nil, principal: TransferPurposeModel? = nil) async -> Bool {
		guard let editing = edited ?? editing else { return false }
		let isOpen = { self.editing?.opening == editing.opening }
		if isOpen() { self.editing = editing }
		let command: Command = if let envelope = principal?.envelopeChange {
			.saveBillWithEnvelope(envelope: envelope, billId: editing.id, bill: editing.savedDraft)
		} else if let id = editing.id {
			.editBill(billId: id, bill: editing.savedDraft)
		} else {
			.createBill(billId: nil, bill: editing.savedDraft)
		}
		if isOpen() { self.editing?.problem = nil }
		let saved = await workspace.perform(command) { if isOpen() { self.editing?.problem = $0 } }
		if saved {
			if isOpen() { self.editing = nil }
			await load()
		}
		return saved
	}

	/// The bill's own account takes money in: a deposit, or the receiving side
	/// of a move. It sets the sign a save or a payment writes, which
	/// `isIncome` (BL-6 rule 3's direction) can't.
	public nonisolated static func receives(_ scheduledAmount: Int64?) -> Bool {
		(scheduledAmount ?? 0) > 0
	}

	/// Money in, or a move whose own account receives it.
	nonisolated static func receives(flow: BillFlow, amount: Int64?) -> Bool {
		flow == .in || (flow == .move && receives(amount))
	}

	/// An amount in the bill's direction.
	func signed(_ magnitude: Int64, for card: BillCard) -> Int64 {
		card.postsAmount.map { $0 > 0 } ?? (card.flow == .in) ? magnitude : -magnitude
	}

	/// Mark Paid. A refusal lands in `problem(for:)`.
	@discardableResult
	func pay(_ payment: BillPayment, for card: BillCard, saved: @escaping SavedStep = { _ in }) async -> Bool {
		await act(card.billId, .payBill(payment: payment)) { [weak self] step in
			self?.paidDates[card.billId] = card.date
			saved(step)
		}
	}

	/// An action refused before anything was written. The page can be behind, as in `act`.
	func refuse(_ billId: String, _ error: any Error) async {
		problems = [:]
		workspace.show(error, saved: false) { problems[billId] = ($0, false) }
		await load()
	}

	/// The core's message for this bill's last refused action.
	public func problem(for billId: String) -> String? { problems[billId]?.message }

	/// The refused action, or why a bill set to post itself won't.
	public func cardProblem(for billId: String) -> String? {
		problem(for: billId) ?? bill(billId).flatMap { $0.autoPost ? $0.accountRefusal : nil }
	}

	/// A File As the core refused, for a paid card: its bill's other card says the rest.
	public func filingProblem(for billId: String) -> String? {
		problems[billId].flatMap { $0.isFiling ? $0.message : nil }
	}

	/// A save that ends late leaves another date's popover open.
	public func amendingEnded(_ done: Amending) {
		if amending == done { amending = nil }
	}

	public func forgetProblem(for billId: String) {
		problems[billId] = nil
	}

	/// Mark Paid's popover closed. A card that moves on takes its popover with it, so the card says why.
	public func payingEnded(_ opened: BillCard) {
		guard let live = card(opened.billId), live.date != opened.date else { return forgetProblem(for: opened.billId) }
		if problems[opened.billId] == nil, paidDates[opened.billId] != opened.date {
			problems[opened.billId] = (BillWords.dateMovedOn(opened.date), false)
		}
	}

	/// Skips the card's date, or lets the rest of it go when it's paid in part (LN-5.2).
	@discardableResult
	public func skip(_ card: BillCard) async -> Bool { await act(card.billId, .skipBill(billId: card.billId, occurrence: card.date)) }
	/// One coming date's own amount, a magnitude (LN-5.9).
	@discardableResult
	public func setAmount(_ amount: Int64, of billId: String, on date: String) async -> Bool {
		await act(billId, .setBillDateAmount(billId: billId, date: date, amount: amount))
	}
	/// Adds the transaction for the card's date, dated that day or today.
	@discardableResult
	public func post(_ card: BillCard, datedToday: Bool, saved: @escaping SavedStep = { _ in }) async -> Bool {
		await act(card.billId, .postBillNow(billId: card.billId, occurrence: card.date, showed: card.dateLeft, datedToday: datedToday), saved: saved)
	}
	@discardableResult
	public func pause(_ billId: String) async -> Bool { await act(billId, .pauseBill(billId: billId)) }
	@discardableResult
	public func end(_ billId: String, saved: @escaping SavedStep = { _ in }) async -> Bool { await act(billId, .endBill(billId: billId), saved: saved) }
	/// Confirmed in a dialog, so it waits its turn where another action would be dropped.
	@discardableResult
	public func delete(_ billId: String, saved: @escaping SavedStep = { _ in }) async -> Bool {
		while let running = acting[billId] {
			_ = await running.value
			guard bill(billId) != nil else { return false }
		}
		return await act(billId, .deleteBill(billId: billId), saved: saved)
	}
	@discardableResult
	public func resume(_ billId: String) async -> Bool { await act(billId, .resumeBill(billId: billId)) }

	/// Gets the undo step an action was saved as, for its toast.
	public typealias SavedStep = @MainActor (Int) -> Void

	/// One at a time for each bill: another asked for before the page shows the first, as a double-click asks, is dropped.
	/// A refusal can mean the page is behind, so it's read again either way.
	private func act(_ billId: String, _ command: Command, saved: @escaping SavedStep = { _ in }) async -> Bool {
		guard acting[billId] == nil else { return false }
		problems = [:]
		let isFiling = if case .fileBill = command { true } else { false }
		let action = Task {
			defer { acting[billId] = nil }
			let done = await workspace.perform(command, recorded: saved) { problems[billId] = ($0, isFiling) }
			await load()
			return done
		}
		acting[billId] = action
		return await action.value
	}
}

public extension BillSummary {
	private var ownName: String? { [displayName, name, payeeName].compactMap(\.self).first { !$0.isEmpty } }
	var shownName: String { ownName ?? BillWords.unnamed(filing) }
	/// For the middle of a sentence: "Ended the bill".
	var nameInSentence: String { ownName ?? BillWords.unnamedInSentence(filing) }
}

public extension PaidBillCard {
	var shownName: String { name ?? payeeName ?? BillWords.unnamed(filing) }
}

public extension BillCard {
	var shownName: String { name ?? payeeName ?? BillWords.unnamed(filing) }
	var nameInSentence: String { name ?? payeeName ?? BillWords.unnamedInSentence(filing) }
	/// The household takes this money in, so its words say Received.
	var receives: Bool { BillsModel.receives(flow: flow, amount: postsAmount) }
}

