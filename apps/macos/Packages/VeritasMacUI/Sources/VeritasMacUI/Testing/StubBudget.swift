#if DEBUG
import Foundation
import VeritasCore
import VeritasKit

/// The approved mockup's November 2026, kept in memory so UI tests can budget,
/// move and cover against known numbers. Only debug builds have it.
final class StubBudget: @unchecked Sendable {
	struct Envelope {
		let id: String
		var name: String
		var budgeted: Int64
		var spent: Int64
		let carriedIn: Int64
		var note: String?
		var carryover = false
		var hidden = false
	}

	struct Group {
		let id: String
		var name: String
		let isIncome: Bool
		var envelopes: [Envelope]
		var hidden = false
		var note: String?
	}

	static let month = Month(year: 2026, month: 11)

	private let lock = NSLock()
	private var groups: [Group] = [
		Group(id: "everyday", name: "Everyday", isIncome: false, envelopes: [
			Envelope(id: "groceries", name: "Groceries", budgeted: 41_200, spent: -31_862, carriedIn: 0),
			Envelope(id: "dining", name: "Dining out", budgeted: 18_000, spent: -21_475, carriedIn: 0),
			Envelope(id: "gas", name: "Gas", budgeted: 14_000, spent: -9_610, carriedIn: 0),
			Envelope(id: "household", name: "Household", budgeted: 6_000, spent: -5_120, carriedIn: 0)
		]),
		Group(id: "housing", name: "Housing and utilities", isIncome: false, envelopes: [
			Envelope(id: "rent", name: "Rent", budgeted: 165_000, spent: -165_000, carriedIn: 0),
			Envelope(id: "electric", name: "Electric", budgeted: 9_000, spent: 0, carriedIn: 0),
			Envelope(id: "internet", name: "Internet", budgeted: 7_000, spent: -7_000, carriedIn: 0),
			Envelope(id: "landline", name: "Landline", budgeted: 0, spent: 0, carriedIn: 0, hidden: true)
		]),
		Group(id: "personal", name: "Personal", isIncome: false, envelopes: [
			Envelope(id: "hobbies", name: "Hobbies", budgeted: 7_500, spent: -1_299, carriedIn: 0),
			Envelope(id: "gifts", name: "Gifts", budgeted: 4_000, spent: 0, carriedIn: 8_000, note: "Mom's birthday in December")
		]),
		Group(id: "savingsdebt", name: "Savings and debt", isIncome: false, envelopes: [
			Envelope(id: "principal", name: "Car loan payment", budgeted: 0, spent: 0, carriedIn: 0),
			Envelope(id: "interest", name: "Loan interest", budgeted: 0, spent: 0, carriedIn: 0),
			Envelope(id: "savingsfund", name: "Savings", budgeted: 0, spent: 0, carriedIn: 0),
			Envelope(id: "investing", name: "Investments", budgeted: 0, spent: 0, carriedIn: 0)
		]),
		Group(id: "income", name: "Income", isIncome: true, envelopes: [
			Envelope(id: "paycheck", name: "Paycheck", budgeted: 0, spent: 512_640, carriedIn: 0)
		])
	]
	private var held: Int64 = 0
	/// Shows a plan before To Budget's quick actions, as a budget with amounts from another currency does. Fund Goals then has one too.
	var asksFirst = false
	private var oldGym: Int64 = -1_250
	/// What Set Budget wrote in months other than November, which otherwise show November's figures.
	private var otherMonths: [Month: [String: Int64]] = [:]
	private var created = 0
	/// The lines of each split the register added, so TB-12's offer can find a paycheck's withholding.
	private var splits: [String: [(category: String?, amount: Int64)]] = [:]
	private var goalList: [GoalSummary] = [
		StubBudget.goal("laptop", "New laptop", target: 150_000, available: 112_000, date: "2027-03-01", state: .active, monthly: 7_600, pace: .onTrack(etaMonth: Month(year: 2027, month: 3)), icon: "laptopcomputer"),
		StubBudget.goal("japan", "Japan trip", target: 600_000, available: 231_000, date: "2027-09-01", state: .active, monthly: 33_546, monthsLeft: 11, pace: .behind(neededMonthly: 33_546), icon: "🗾"),
		StubBudget.goal("tires", "Winter tires", target: 85_000, available: 2_000, date: nil, state: .reachedSpent, spent: 83_000),
		StubBudget.goal("vet", "Vet bill", target: 120_418, available: 0, date: nil, state: .closed, spent: 120_418, closed: Month(year: 2026, month: 8))
	]
	/// Envelopes the stub says have history, so delete turns into Archive.
	private let withHistory: Set<String> = ["groceries", "dining", "gas", "household", "rent", "electric", "internet", "hobbies", "gifts"]
	/// Gifts is charitable, so moving its history elsewhere shows TAX-8's warning.
	private let taxBuckets: [String: String] = ["gifts": "charitable"]

	func createEnvelope(in groupID: String, name: String) throws -> String {
		try perform(.createCategory(groupId: groupID, name: name))
		return lock.withLock { "new-\(created)" }
	}

	/// The stub has one set of figures, shown for whichever 2026 month is asked.
	static func clamped(_ month: Month) -> Month {
		guard month.year == 2026 else { return month.year < 2026 ? Month(year: 2026, month: 1) : Month(year: 2026, month: 12) }
		return month
	}

	/// The core's window inside 2026: `count` months from `first`, moved back so the last is December.
	func months(from first: Month, count: Int) -> [BudgetMonth] {
		let last = Month(year: 2026, month: 12)
		let count = min(max(count, 1), 12)
		let start = min(Self.clamped(first), last.adding(months: -(count - 1)))
		return (0..<count).map { month(start.adding(months: $0)) }
	}

	func month(_ month: Month) -> BudgetMonth {
		lock.withLock {
			let written = otherMonths[Self.clamped(month)] ?? [:]
			let groups = self.groups.map { group in
				var group = group
				for index in group.envelopes.indices {
					if let budgeted = written[group.envelopes[index].id] { group.envelopes[index].budgeted = budgeted }
				}
				return group
			}
			let rows = groups.map { group in
				EnvelopeGroup(
					id: group.id, name: group.name, isIncome: group.isIncome, hidden: group.hidden,
					budgeted: group.envelopes.reduce(0) { $0 + $1.budgeted },
					spent: group.envelopes.reduce(0) { $0 + $1.spent },
					available: group.isIncome ? 0 : group.envelopes.reduce(0) { $0 + available($1) },
					envelopes: group.envelopes.map { row($0, isIncome: group.isIncome) },
					note: group.note
				)
			}
			let income = groups.filter(\.isIncome).flatMap(\.envelopes).reduce(0) { $0 + $1.spent }
			let budgeted = groups.filter { !$0.isIncome }.flatMap(\.envelopes).reduce(0) { $0 + $1.budgeted }
			return BudgetMonth(
				month: Self.clamped(month), firstMonth: Month(year: 2026, month: 1), lastMonth: Month(year: 2026, month: 12),
				toBudget: income - budgeted - held, toBudgetTone: Self.toBudgetTone(income - budgeted - held),
				income: income, fromLastMonth: 0, overspentLastMonth: 0,
				budgeted: budgeted, forNextMonth: held, spent: 0, available: 0, groups: rows, oldScaleNotice: nil,
				availableFunds: income, budgetedTotal: budgeted,
				allocation: Self.allocation(rows, held: held, toBudget: income - budgeted - held, money: income),
				allAssigned: income - budgeted - held == 0 && (budgeted > 0 || held > 0)
			)
		}
	}

	/// What the core builds for the allocation bar (TB-11.2), for the stub's figures.
	static func allocation(_ groups: [EnvelopeGroup], held: Int64, toBudget: Int64, money: Int64) -> [AllocationSegment] {
		var segments = groups.filter { !$0.isIncome && $0.budgeted > 0 }.map {
			AllocationSegment(kind: .group, groupId: $0.id, label: $0.hidden ? "\($0.name) (hidden)" : $0.name, amount: $0.budgeted, weight: 0)
		}
		if held > 0 { segments.append(AllocationSegment(kind: .held, groupId: nil, label: "Held for next month", amount: held, weight: 0)) }
		if toBudget > 0 { segments.append(AllocationSegment(kind: .toBudget, groupId: nil, label: "To Budget", amount: toBudget, weight: 0)) }
		var remaining = max(money, 0)
		for index in segments.indices {
			segments[index].weight = min(segments[index].amount, remaining)
			remaining -= segments[index].weight
		}
		let reduced = groups.filter { !$0.isIncome && $0.budgeted < 0 }.reduce(0) { $0 - $1.budgeted }
		if reduced > 0 { segments.append(AllocationSegment(kind: .reduced, groupId: nil, label: "Reduced by", amount: reduced, weight: 0)) }
		if toBudget < 0 { segments.append(AllocationSegment(kind: .over, groupId: nil, label: "Overbudgeted", amount: -toBudget, weight: 0)) }
		return segments
	}

	/// The To Budget popover (TB-10.1): Assign to underfunded covers the stub's
	/// overspent envelopes; the stub has no stored monthly goals, and Fund goals'
	/// monthly has nothing to fund.
	func toBudgetActions(_ month: Month) -> ToBudgetActions {
		let sheet = self.month(month)
		let fills = lock.withLock { overspentFills(toBudget: sheet.toBudget) }
		let empty: ToBudgetBlock? = sheet.toBudget < 0 ? .overbudgeted(amount: -sheet.toBudget) : sheet.toBudget == 0 ? .zero : nil
		let assign = ToBudgetPlanView(
			block: empty ?? (fills.isEmpty ? .nothingUnderfunded : nil),
			fills: empty == nil ? fills : [],
			envelopes: empty == nil ? UInt32(fills.count) : 0,
			total: empty == nil ? fills.reduce(0) { $0 + $1.amount } : 0,
			hiddenLeftOut: 0,
			skipped: [],
			requiresConfirm: asksFirst
		)
		let goals = asksFirst ? assign : ToBudgetPlanView(block: empty ?? .noGoalNeedsFunding, fills: [], envelopes: 0, total: 0, hiddenLeftOut: 0, skipped: [], requiresConfirm: false)
		return ToBudgetActions(
			month: sheet.month,
			toBudget: sheet.toBudget,
			state: sheet.toBudget < 0 ? .overbudgeted : sheet.toBudget == 0 ? .zero : .positive,
			assign: assign,
			fundGoals: goals,
			hold: ToBudgetHold(offered: true, block: empty, defaultAmount: max(sheet.toBudget, 0), held: sheet.forNextMonth, autoHeld: 0, canReset: sheet.forNextMonth != 0, requiresConfirm: asksFirst)
		)
	}

	func holdPreview(_ month: Month, amount: Int64) -> HoldPreview? {
		let sheet = self.month(month)
		return asksFirst ? HoldPreview(change: amount, heldAfter: sheet.forNextMonth + amount, toBudgetAfter: sheet.toBudget - amount) : nil
	}

	/// Overspent expense envelopes in screen order, each covered from what To
	/// Budget has left. The caller holds the lock.
	private func overspentFills(toBudget: Int64) -> [ToBudgetFill] {
		var left = max(toBudget, 0)
		var fills: [ToBudgetFill] = []
		for envelope in groups.filter({ !$0.isIncome && !$0.hidden }).flatMap(\.envelopes) where !envelope.hidden {
			let need = -available(envelope)
			let amount = min(need, left)
			guard need > 0, amount > 0 else { continue }
			left -= amount
			fills.append(ToBudgetFill(categoryId: envelope.id, name: envelope.name, reason: .overspent, goalId: nil, need: need, amount: amount))
		}
		return fills
	}

	/// A split the register added: its lines move the envelopes they name, as
	/// the core's sheet would, and the lines are kept for `withholdingOffer`.
	func book(_ id: String, lines: [(category: String?, amount: Int64)]) {
		lock.withLock {
			splits[id] = lines
			for line in lines {
				guard let category = line.category else { continue }
				try? update(category) { $0.spent += line.amount }
			}
		}
	}

	/// TB-12.10 for the stub: a split with a positive line in an income envelope and a negative one in
	/// an expense or savings envelope, planned over the withholding envelopes as the core plans it.
	/// `nil` when it doesn't qualify or the plan totals 0.
	func withholdingOffer(for id: String, kinds: (String) -> CategoryKind) -> WithholdingOffer? {
		lock.withLock { withholding(id, kinds: kinds) }?.offer
	}

	private func withholding(_ id: String, kinds: (String) -> CategoryKind) -> (offer: WithholdingOffer, writes: [(String, Int64)])? {
		guard let lines = splits[id] else { return nil }
		let income = Set(groups.filter(\.isIncome).flatMap(\.envelopes).map(\.id))
		var withheld: [String: Int64] = [:]
		var earns = false
		var spends = false
		for line in lines {
			guard let category = line.category else { continue }
			if line.amount > 0, income.contains(category) { earns = true }
			if line.amount < 0, !income.contains(category) {
				withheld[category, default: 0] -= line.amount
				spends = spends || [.expense, .savings].contains(kinds(category))
			}
		}
		guard earns, spends else { return nil }
		let toBudget = groups.filter(\.isIncome).flatMap(\.envelopes).reduce(0) { $0 + $1.spent }
			- groups.filter { !$0.isIncome }.flatMap(\.envelopes).reduce(0) { $0 + $1.budgeted } - held
		var left = max(toBudget, 0)
		var rows: [WithholdingRow] = []
		var writes: [(String, Int64)] = []
		for group in groups where !group.isIncome {
			for envelope in group.envelopes {
				guard let took = withheld[envelope.id], available(envelope) < 0 else { continue }
				let need = min(-available(envelope), took)
				let amount = min(need, left)
				left -= amount
				writes.append((envelope.id, amount))
				rows.append(WithholdingRow(categoryId: envelope.id, name: envelope.name, hidden: group.hidden || envelope.hidden, amount: amount, shortBy: need - amount))
			}
		}
		let total = rows.reduce(0) { $0 + $1.amount }
		guard total > 0 else { return nil }
		let offer = WithholdingOffer(
			month: Self.month, rows: rows.filter { $0.amount > 0 || $0.shortBy > 0 }, total: total,
			envelopes: UInt32(rows.filter { $0.amount > 0 }.count), toBudgetAfter: toBudget - total, requiresConfirm: false
		)
		return (offer, writes)
	}

	func categoryNames() -> [(id: String, name: String)] {
		lock.withLock { groups.flatMap(\.envelopes).map { ($0.id, $0.name) } }
	}

	func perform(_ command: Command, kinds: (String) -> CategoryKind = { _ in .expense }) throws {
		try lock.withLock {
			switch command {
			case .assignToUnderfunded, .fundGoalsMonthly where asksFirst:
				let income = groups.filter(\.isIncome).flatMap(\.envelopes).reduce(0) { $0 + $1.spent }
				let budgeted = groups.filter { !$0.isIncome }.flatMap(\.envelopes).reduce(0) { $0 + $1.budgeted }
				let fills = overspentFills(toBudget: income - budgeted - held)
				guard !fills.isEmpty else { throw FfiError.Invalid(message: "Nothing is underfunded.") }
				for fill in fills {
					try update(fill.categoryId) { $0.budgeted += fill.amount }
				}
			case .fundGoalsMonthly:
				throw FfiError.Invalid(message: "No active goal needs funding.")
			case .assignWithholding(let id):
				guard splits[id] != nil else { throw FfiError.NotFound(entity: "transaction", id: id) }
				guard let plan = withholding(id, kinds: kinds) else { throw FfiError.Invalid(message: "There's nothing to assign right now.") }
				for (category, amount) in plan.writes where amount > 0 {
					try update(category) { $0.budgeted += amount }
				}
			case .setBudget(let month, let id, let amount):
				if Self.clamped(month) == Self.month {
					try update(id) { $0.budgeted = amount }
				} else {
					guard envelope(id) != nil else { throw FfiError.NotFound(entity: "category", id: id) }
					otherMonths[Self.clamped(month), default: [:]][id] = amount
				}
			case .moveBudget(_, let amount, let from, let to):
				if let from { try update(from) { $0.budgeted -= amount } }
				if let to { try update(to) { $0.budgeted += amount } }
			case .coverOverspending(_, let id, let from, _):
				guard let need = envelope(id).map({ -available($0) }), need > 0 else { return }
				if let from { try update(from) { $0.budgeted -= need } }
				try update(id) { $0.budgeted += need }
			case .holdForNextMonth(_, let amount):
				held += amount
			case .resetHold:
				held = 0
			case .setCarryover(_, let id, let carryover):
				try update(id) { $0.carryover = carryover }
			case .setCategoryGroupNote(let id, let text):
				let note = text.trimmingCharacters(in: .whitespacesAndNewlines)
				guard let g = groups.firstIndex(where: { $0.id == id }) else { throw FfiError.NotFound(entity: "group", id: id) }
				groups[g].note = note.isEmpty ? nil : note
			case .setCategoryNote(let id, let text):
				let note = text.trimmingCharacters(in: .whitespacesAndNewlines)
				try update(id) { $0.note = note.isEmpty ? nil : note }
			case .createCategory(let groupID, let name):
				created += 1
				guard let g = groups.firstIndex(where: { $0.id == groupID }) else { throw FfiError.NotFound(entity: "group", id: groupID) }
				groups[g].envelopes.insert(Envelope(id: "new-\(created)", name: name, budgeted: 0, spent: 0, carriedIn: 0), at: 0)
			case .renameCategory(let id, let name):
				try update(id) { $0.name = name }
			case .setCategoryHidden(let id, let hidden):
				try update(id) { $0.hidden = hidden }
			case .archiveCategory(let id):
				try update(id) { $0.hidden = true }
			case .deleteCategory(let id):
				guard !withHistory.contains(id) else { throw FfiError.Invalid(message: "That envelope has history. Archive it instead.") }
				_ = try remove(id)
			case .deleteCategoryMovingHistory(let id, let to):
				let gone = try remove(id)
				try update(to) { $0.budgeted += gone.budgeted }
			case .moveCategory(let id, let groupID, let before):
				let moving = try remove(id)
				guard let g = groups.firstIndex(where: { $0.id == groupID }) else { throw FfiError.NotFound(entity: "group", id: groupID) }
				let at = before.flatMap { b in groups[g].envelopes.firstIndex { $0.id == b } } ?? groups[g].envelopes.count
				groups[g].envelopes.insert(moving, at: at)
			case .createCategoryGroup(let name):
				created += 1
				groups.insert(Group(id: "group-\(created)", name: name, isIncome: false, envelopes: []), at: groups.count - 1)
			case .renameCategoryGroup(let id, let name):
				if let g = groups.firstIndex(where: { $0.id == id }) { groups[g].name = name }
			case .setCategoryGroupHidden(let id, let hidden):
				if let g = groups.firstIndex(where: { $0.id == id }) { groups[g].hidden = hidden }
			case .moveCategoryGroup(let id, let before):
				guard let g = groups.firstIndex(where: { $0.id == id }) else { return }
				let moving = groups.remove(at: g)
				let at = before.flatMap { b in groups.firstIndex { $0.id == b } } ?? groups.count - 1
				groups.insert(moving, at: at)
			case .createGoal(let name, let target, let date, let icon, _):
				let icon = try StubBudget.checkedIcon(icon)
				created += 1
				goalList.insert(StubBudget.goal("goal-\(created)", name, target: target, available: 0, date: date, state: .active, monthly: date == nil ? nil : target / 6, icon: icon), at: 0)
			case .setGoalIcon(let id, let icon):
				let icon = try StubBudget.checkedIcon(icon)
				try updateGoal(id) { $0.icon = icon }
			case .closeGoal(let id, _, let rows, _):
				let short = goalList.first { $0.id == id }.map { $0.available < 0 } ?? false
				try move(rows, short: short)
				try updateGoal(id) { $0.state = .closed; $0.closedMonth = StubBudget.month }
			case .closeEnvelope("oldgym", _, _, _):
				oldGym = 0
			case .closeEnvelope(let id, _, let rows, _):
				let balance = groups.flatMap(\.envelopes).first { $0.id == id }.map(available) ?? 0
				guard rows.reduce(0, { $0 + $1.amount }) == abs(balance) else { throw FfiError.Invalid(message: "The balance changed.") }
				try move(rows, short: balance < 0)
				try update(id) { $0.budgeted -= balance; $0.hidden = true }
			case .coverFromSeveral(_, let id, let rows):
				try move(rows, short: true)
				try update(id) { $0.budgeted += rows.reduce(0) { $0 + $1.amount } }
			case .reopenGoal(let id):
				try updateGoal(id) { $0.state = $0.available >= $0.target ? .reached : .active; $0.closedMonth = nil }
			case .retargetGoal(let id, let target, let date):
				try updateGoal(id) {
					guard $0.state != .closed else { return }
					$0.target = target
					$0.targetDate = date
					$0.state = $0.available >= target ? .reached : .active
				}
			default:
				break
			}
		}
	}

	var goals: [GoalSummary] {
		lock.withLock { goalList }
	}

	func history(_ id: String) -> CategoryHistory {
		let bucket = taxBuckets[id]
		return withHistory.contains(id) ? CategoryHistory(transactions: 14, budgetedMonths: 6, taxBucket: bucket) : CategoryHistory(transactions: 0, budgetedMonths: 0, taxBucket: bucket)
	}

	/// Gifts and the Japan trip have budget in a later month. Hobbies has a rule and a
	/// bill that file into it.
	func closePreview(_ categoryID: String, rows: [SplitDraft], moveLaterTo: BudgetPlace?) throws -> ClosePreview {
		let split = try splitPreview(categoryID, month: Self.month, rows: rows)
		let later = ["japan", "gifts"].contains(categoryID) ? [MonthAmount(month: Month(year: 2026, month: 12), amount: categoryID == "gifts" ? 4_000 : 33_546)] : []
		let files = categoryID == "hobbies"
		return ClosePreview(
			split: split, laterBudget: later, laterTotal: later.reduce(0) { $0 + $1.amount },
			laterDefault: rows.count == 1 ? rows[0].place ?? BudgetPlace(categoryId: nil) : BudgetPlace(categoryId: nil), belowZero: nil,
			schedules: files ? [FilingItem(id: "lessons", name: "Guitar lessons")] : [], rules: files ? [FilingItem(id: "strings", name: nil)] : [],
			holdsNothing: split.balance == 0 && later.isEmpty
		)
	}

	func splitPreview(_ categoryID: String, month: Month, rows: [SplitDraft]) throws -> SplitPreview {
		let sheet = self.month(month)
		let figures = Dictionary(sheet.groups.flatMap(\.envelopes).map { ($0.id, $0.available) }, uniquingKeysWith: { first, _ in first })
		let balance = figures[categoryID] ?? archivedBalances.first { $0.categoryId == categoryID }?.available ?? goals.first { $0.categoryId == categoryID }?.available ?? 0
		let rest = max(abs(balance) - rows.reduce(0) { $0 + ($1.amount ?? 0) }, 0)
		let amounts = rows.map { $0.amount ?? rest }
		let left = abs(balance) - amounts.reduce(0, +)
		return SplitPreview(
			balance: balance, unassigned: left,
			rows: zip(rows, amounts).map { row, amount in
				let before = row.place.map { place in place.categoryId.map { figures[$0] ?? 0 } ?? sheet.toBudget }
				return SplitRowPreview(amount: amount, change: before.map { before in
					let after = before + (balance < 0 ? -amount : amount)
					return PlaceChange(before: before, after: after, warns: after < 0)
				})
			},
			ready: left == 0 && rows.allSatisfy { $0.place != nil }
		)
	}

	/// Late transactions reached Old gym after it was archived.
	var archivedBalances: [ArchivedBalance] {
		lock.withLock { oldGym == 0 ? [] : [ArchivedBalance(categoryId: "oldgym", name: "Old gym", available: oldGym)] }
	}

	static func goal(_ id: String, _ name: String, target: Int64, available: Int64, date: String?, state: GoalState, monthly: Int64? = nil, monthsLeft: UInt32 = 5, spent: Int64 = 0, closed: Month? = nil, pace: GoalPace? = nil, icon: String? = nil) -> GoalSummary {
		withCoreFields(GoalSummary(
			id: id, categoryId: id, name: name, target: target, targetDate: date, icon: icon, color: nil, state: state,
			available: available, spent: spent, tone: .neutral, progressPercent: 0, progressAmount: 0,
			suggestedMonthly: monthly, monthsLeft: monthly == nil ? nil : monthsLeft,
			pace: pace, reachedMonth: nil, closedMonth: closed, laterBudget: [], newActivity: false
		))
	}

	/// The core's rules for the fields it derives (veritas-ffi goals.rs and
	/// budget.rs), so the stub answers as a real budget would.
	static func withCoreFields(_ goal: GoalSummary) -> GoalSummary {
		var goal = goal
		let reached = goal.state == .reached || goal.state == .reachedSpent
		goal.progressPercent = reached ? 100 : goal.available <= 0 || goal.target <= 0 ? 0 : UInt8(min(goal.available * 100 / goal.target, 99))
		goal.progressAmount = goal.state == .reachedSpent ? goal.target : goal.available
		goal.tone = switch goal.state {
		case .active where goal.available < 0, .reachedSpent where goal.available < 0: .overspent
		case .active:
			switch goal.pace {
			case nil, .onTrack: .available
			case .behind, .notAdding, .tooSlow: .low
			case .noHistory: .neutral
			}
		case .reached, .reachedSpent: .available
		case .closed: .neutral
		}
		return goal
	}

	/// The core's icon rule (v18): an SF Symbol name or one emoji; blank is none.
	static func checkedIcon(_ icon: String?) throws -> String? {
		guard let icon, !icon.isEmpty else { return nil }
		let symbol = icon.utf8.count <= 64 && !icon.hasPrefix(".") && !icon.hasSuffix(".")
			&& icon.unicodeScalars.allSatisfy { ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "." }
		let emoji = icon.count == 1 && icon.utf8.count <= 35 && icon.unicodeScalars.contains { $0.properties.isEmojiPresentation || $0.properties.isEmoji && !$0.isASCII }
		guard symbol || emoji else { throw FfiError.Invalid(message: "Choose a symbol or one emoji.") }
		return icon
	}

	static func toBudgetTone(_ toBudget: Int64) -> VeritasCore.MoneyTone {
		toBudget < 0 ? .overspent : toBudget == 0 ? .neutral : .income
	}

	private func updateGoal(_ id: String, _ change: (inout GoalSummary) -> Void) throws {
		guard let index = goalList.firstIndex(where: { $0.id == id }) else { throw FfiError.NotFound(entity: "goal", id: id) }
		change(&goalList[index])
		goalList[index] = Self.withCoreFields(goalList[index])
	}

	private func remove(_ id: String) throws -> Envelope {
		for g in groups.indices {
			if let e = groups[g].envelopes.firstIndex(where: { $0.id == id }) {
				return groups[g].envelopes.remove(at: e)
			}
		}
		throw FfiError.NotFound(entity: "category", id: id)
	}

	private func envelope(_ id: String) -> Envelope? {
		groups.lazy.flatMap(\.envelopes).first { $0.id == id }
	}

	private func move(_ rows: [SplitRow], short: Bool) throws {
		for row in rows {
			guard let id = row.place.categoryId else { continue }
			try update(id) { $0.budgeted += short ? -row.amount : row.amount }
		}
	}

	private func update(_ id: String, _ change: (inout Envelope) -> Void) throws {
		for g in groups.indices {
			if let e = groups[g].envelopes.firstIndex(where: { $0.id == id }) {
				change(&groups[g].envelopes[e])
				return
			}
		}
		throw FfiError.NotFound(entity: "category", id: id)
	}

	private func available(_ envelope: Envelope) -> Int64 {
		envelope.carriedIn + envelope.budgeted + envelope.spent
	}

	private func row(_ envelope: Envelope, isIncome: Bool) -> EnvelopeRow {
		let left = available(envelope)
		let start = left - envelope.spent
		let fill = left <= 0 ? 0 : start <= 0 ? 1 : min(Double(left) / Double(start), 1)
		let tone: VeritasCore.MoneyTone = isIncome ? .income : left < 0 ? .overspent : left == 0 ? .neutral : fill <= 0.2 ? .low : .available
		return EnvelopeRow(
			id: envelope.id, name: envelope.name, hidden: envelope.hidden, budgeted: envelope.budgeted, spent: envelope.spent,
			available: isIncome ? 0 : left, carryover: envelope.carryover, tone: tone, fill: fill, note: envelope.note
		)
	}
}
#endif
