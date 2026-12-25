import Foundation
import Observation
import VeritasCore

/// A bill open in the editor. Amounts are kept as magnitudes while editing;
/// `isIncome` gives them their sign when saved (R-BILL-5).
public struct BillEditing: Hashable, Sendable {
	/// Nil for a new bill.
	public let id: String?
	public var draft: BillDraft
	public var isIncome: Bool
	/// The next dates and Paid's rule, for a saved bill.
	public var detail: BillDetail?
	/// The core's `Invalid` message, shown beside the fields.
	public var problem: String?
	/// v64, BL-2: the rule's other conditions and actions, edited with the
	/// rules editor's rows. `nil` when they can't be edited here, and
	/// `fixedParts` says whether there are any.
	public var extras: RuleEditing?
	public var fixedParts = false

	public var isNew: Bool { id == nil }

	/// The draft with the sign the core expects: negative for a bill, positive for income.
	public var signedDraft: BillDraft {
		var draft = draft
		draft.amount = draft.amount.signed(isIncome: isIncome)
		draft.extras = extras.map { BillExtras(conditions: $0.draft.conditions, actions: $0.draft.actions, conditionsOp: $0.draft.conditionsOp) }
		return draft
	}

	/// BL-2 rule 4: why Actual would never link a payment to the bill, beside the condition.
	public func warning(forExtraCondition index: Int) -> String? {
		guard let extras, extras.draft.conditions.indices.contains(index) else { return nil }
		let condition = extras.draft.conditions[index]
		return (try? billExtraWarning(amount: draft.amount.signed(isIncome: isIncome), condition: condition, conditionsOp: extras.draft.conditionsOp)) ?? nil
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

/// The Bills screen: the figures and cards (BL-6), the timeline, paused and
/// ended bills, and the editor (R-BILL-1 to R-BILL-5).
@MainActor
@Observable
public final class BillsModel {
	public static let timelineDays: UInt32 = 60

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
	public private(set) var timeline: [UpcomingBill] = []
	public private(set) var names = BudgetNames.empty
	public var editing: BillEditing?
	/// The core's message for the last Paid, Skip or Post now that failed inline.
	public private(set) var actionProblem: (billId: String, message: String)?

	@ObservationIgnored public let workspace: WorkspaceModel

	/// MIG-1.5: the upgrade named this bill in Veritas, so its editor offers
	/// Revert.
	public func hasUpgrade(_ billID: String) -> Bool {
		workspace.isUpgraded("bill:\(billID)")
	}

	public func revertUpgrade(_ billID: String) async {
		await workspace.revertUpgrade("bill:\(billID)")
	}

	public init(workspace: WorkspaceModel) {
		self.workspace = workspace
	}

	public var format: MoneyFormat { workspace.format }
	public var isReadOnly: Bool { workspace.readOnly != nil }
	/// Bill amounts are transaction amounts: cents, read as the register reads them.
	public var reader: any AmountReader { CoreAmountReader() }
	public var numberStyle: NumberStyle { workspace.numberStyle }
	public var today: String { WorkspaceModel.today() }

	public func load() async {
		defer { hasLoaded = true }
		let today = today
		async let names = workspace.budgetNames()
		let loaded = await workspace.report { session in
			async let bills = session.bills(today: today)
			async let overview = session.billsOverview(today: today)
			async let timeline = session.upcoming(days: Self.timelineDays, today: today)
			return try await (bills, overview, timeline)
		}
		self.names = await names
		guard let loaded else { return }
		bills = loaded.0
		overview = loaded.1
		timeline = loaded.2
		if let pending = workspace.pendingBillID {
			workspace.pendingBillID = nil
			if let bill = bill(pending) { await edit(bill) }
		}
		startNewIfAsked()
	}

	public func bill(_ id: String) -> BillSummary? {
		bills.first { $0.id == id }
	}

	/// The bill's card in Needs you or Coming up, if it has an unpaid date.
	public func card(_ billId: String) -> BillCard? {
		guard let overview else { return nil }
		return (overview.needsYou + overview.comingUp).first { $0.billId == billId }
	}

	/// The core decides which bill is `isEnded`.
	public var activeBills: [BillSummary] { bills.filter { $0.state == .active && !$0.isEnded } }
	public var pausedBills: [BillSummary] { bills.filter { $0.state == .paused && !$0.isEnded } }
	public var endedBills: [BillSummary] { bills.filter(\.isEnded) }

	/// The timeline in the core's order, split at each month.
	public var timelineMonths: [(month: String, bills: [UpcomingBill])] {
		var months: [(month: String, bills: [UpcomingBill])] = []
		for item in timeline {
			let month = String(item.date.prefix(7))
			if months.last?.month == month {
				months[months.count - 1].bills.append(item)
			} else {
				months.append((month, [item]))
			}
		}
		return months
	}

	/// "Checking → Rent": the account, then the category, or the payee when
	/// there's no category, such as a transfer. Income reads the other way.
	public func route(_ bill: BillSummary) -> String {
		let account = bill.accountName ?? names.account(bill.accountId) ?? "No account"
		guard let other = names.category(bill.categoryId) ?? bill.payeeName ?? names.payee(bill.payeeId) else { return account }
		return Self.receives(bill.scheduledAmount) ? "\(other) → \(account)" : "\(account) → \(other)"
	}

	/// Opens a new bill's editor when ⌘K's New bill brought the person here.
	public func startNewIfAsked() {
		guard workspace.pendingNewBill else { return }
		workspace.pendingNewBill = false
		if !isReadOnly, editing == nil { startNew() }
	}

	public func startNew(isIncome: Bool = false) {
		let start = BillRepeat(start: today, interval: 1, frequency: .monthly, patterns: [], weekend: nil, end: .never)
		let draft = BillDraft(name: nil, payeeId: nil, accountId: nil, amount: .exact(amount: 0), date: .repeat(repeat: start), categoryId: nil, autoPost: false)
		editing = BillEditing(id: nil, draft: draft, isIncome: isIncome, extras: BillEditing.extras(of: nil))
	}

	/// A bill Actual holds in a shape Veritas can't show has no draft and stays read-only.
	public func edit(_ bill: BillSummary) async {
		guard var draft = bill.draft else { return }
		draft.amount = draft.amount.magnitudes
		let today = today
		let detail = await workspace.report { try await $0.bill(bill.id, today: today) }
		editing = BillEditing(
			id: bill.id, draft: draft, isIncome: Self.receives(bill.scheduledAmount), detail: detail,
			extras: BillEditing.extras(of: bill), fixedParts: !bill.extrasEditable && bill.customRule
		)
	}

	public func cancelEditing() {
		editing = nil
	}

	@discardableResult
	public func save() async -> Bool {
		guard let editing else { return false }
		let command: Command = if let id = editing.id {
			.editBill(billId: id, bill: editing.signedDraft)
		} else {
			.createBill(billId: nil, bill: editing.signedDraft)
		}
		self.editing?.problem = nil
		let saved = await workspace.perform(command) { self.editing?.problem = $0 }
		if saved {
			self.editing = nil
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

	/// Mark Paid, with the amount and date typed. `magnitude` takes the
	/// bill's sign. A refusal lands in `actionProblem`.
	@discardableResult
	public func pay(_ card: BillCard, magnitude: Int64, date: String) async -> Bool {
		let positive = card.postsAmount.map { $0 > 0 } ?? (card.flow == .in)
		return await act(card.billId, .payBill(billId: card.billId, amount: positive ? magnitude : -magnitude, date: date))
	}

	/// The core's message for this bill's last refused action.
	public func problem(for billId: String) -> String? {
		guard let actionProblem, actionProblem.billId == billId else { return nil }
		return actionProblem.message
	}

	@discardableResult
	public func skip(_ billId: String) async -> Bool { await act(billId, .skipBill(billId: billId)) }
	@discardableResult
	public func postNow(_ billId: String, datedToday: Bool) async -> Bool { await act(billId, .postBillNow(billId: billId, datedToday: datedToday)) }
	@discardableResult
	public func pause(_ billId: String) async -> Bool { await act(billId, .pauseBill(billId: billId)) }
	@discardableResult
	public func end(_ billId: String) async -> Bool { await act(billId, .endBill(billId: billId)) }
	@discardableResult
	public func resume(_ billId: String) async -> Bool { await act(billId, .resumeBill(billId: billId)) }

	private func act(_ billId: String, _ command: Command) async -> Bool {
		actionProblem = nil
		let done = await workspace.perform(command) { self.actionProblem = (billId, $0) }
		if done { await load() }
		return done
	}
}

public extension BillCard {
	/// The household takes this money in, so its words say Received.
	var receives: Bool { BillsModel.receives(flow: flow, amount: postsAmount) }
}

public extension UpcomingBill {
	var receives: Bool { BillsModel.receives(flow: flow, amount: scheduledAmount) }
}
