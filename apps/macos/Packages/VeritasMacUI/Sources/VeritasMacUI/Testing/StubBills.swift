#if DEBUG
import Foundation
import VeritasCore
import VeritasKit

/// The stub budget's bills and their payees, after design/mockups/bills.html. Accounts are the Accounts stub's.
final class StubBills: @unchecked Sendable {
	private let lock = NSLock()
	private var all: [BillSummary]
	private var created = 0
	private var pictures: [String: Data] = [:]
	/// Magnitudes paid toward each bill's next date, and the next date's own amount.
	private var paidToward: [String: Int64] = [:]
	private var ownAmounts: [String: Int64] = [:]

	static let payees = [
		PayeeDetail(id: "landlord", name: "Landlord", transferAccountId: nil, favorite: true, learnCategories: true, transactions: 11),
		PayeeDetail(id: "phone-co", name: "Phone company", transferAccountId: nil, favorite: false, learnCategories: true, transactions: 11),
		PayeeDetail(id: "isp", name: "Internet provider", transferAccountId: nil, favorite: false, learnCategories: true, transactions: 11),
		PayeeDetail(id: "to-carloan", name: "Car loan", transferAccountId: "carloan", favorite: false, learnCategories: false, transactions: 10),
		PayeeDetail(id: "power-co", name: "Power company", transferAccountId: nil, favorite: false, learnCategories: true, transactions: 11),
		PayeeDetail(id: "music", name: "Music streaming", transferAccountId: nil, favorite: false, learnCategories: true, transactions: 9),
		PayeeDetail(id: "employer", name: "Employer", transferAccountId: nil, favorite: true, learnCategories: true, transactions: 22),
		PayeeDetail(id: "gym", name: "Gym", transferAccountId: nil, favorite: false, learnCategories: true, transactions: 4),
		PayeeDetail(id: "tire-shop", name: "Tire shop", transferAccountId: nil, favorite: false, learnCategories: true, transactions: 1),
		PayeeDetail(id: "to-savings", name: "Savings", transferAccountId: "savings", favorite: false, learnCategories: false, transactions: 12),
		PayeeDetail(id: "amazon", name: "Greenleaf Market", transferAccountId: nil, favorite: false, learnCategories: true, transactions: 31)
	]

	static func accountName(_ id: String?) -> String? {
		id.flatMap { id in StubAccounts.seed.first { $0.id == id }?.name }
	}

	init() {
		func monthly(_ start: String, weekend: BillWeekend? = nil) -> BillDate {
			.repeat(repeat: BillRepeat(start: start, interval: 1, frequency: .monthly, patterns: [], weekend: weekend, end: .never))
		}
		func bill(
			_ id: String, _ name: String, payee: String, account: String?, category: String?, amount: BillAmount, scheduled: Int64,
			date: BillDate, autoPost: Bool, next: String?, state: BillState = .active, status: BillStatus = .scheduled, isEnded: Bool = false, readOnly: Bool = false, customRule: Bool = false,
			extras: BillExtras? = nil, icon: String? = nil, filing: BillFiling? = nil
		) -> BillSummary {
			BillSummary(
				id: id, name: name, payeeId: payee, payeeName: StubBills.payees.first { $0.id == payee }?.name,
				accountId: account, accountName: StubBills.accountName(account), categoryId: category,
				scheduledAmount: scheduled, isIncome: scheduled > 0, flow: scheduled > 0 ? .in : .out, autoPost: autoPost, nextDate: next, state: state, status: status, isEnded: isEnded,
				draft: readOnly ? nil : BillDraft(name: name, payeeId: payee, accountId: account, amount: amount, date: date, categoryId: category, autoPost: autoPost),
				customRule: customRule, extras: extras, extrasEditable: extras != nil, icon: icon,
				filing: filing ?? Self.defaultFiling(date, amount: scheduled), allowedFilings: Self.allowed(scheduled),
				finish: isEnded ? .done : nil, lastAmount: isEnded ? scheduled : nil, lastDate: isEnded ? Self.first(date) : nil
			)
		}
		all = [
			bill("car", "Car loan", payee: "to-carloan", account: "checking", category: nil, amount: .exact(amount: -41_200), scheduled: -41_200, date: monthly("2026-01-12"), autoPost: false, next: "2026-11-12", status: .missed, icon: "car"),
			bill("electric", "Electric", payee: "power-co", account: "checking", category: "electric", amount: .about(amount: -9_000), scheduled: -9_000, date: monthly("2026-01-15"), autoPost: false, next: "2026-11-15", status: .due, icon: "bolt"),
			bill("music", "Music streaming", payee: "music", account: "visa", category: "hobbies", amount: .exact(amount: -1_099), scheduled: -1_099, date: monthly("2026-01-18"), autoPost: true, next: "2026-11-18", status: .upcoming, icon: "🎧"),
			bill("paycheck", "Paycheck", payee: "employer", account: "checking", category: "paycheck", amount: .between(low: 240_000, high: 260_000), scheduled: 250_000,
				date: .repeat(repeat: BillRepeat(start: "2026-01-02", interval: 2, frequency: .weekly, patterns: [], weekend: .fridayBefore, end: .never)), autoPost: true, next: "2026-11-20", status: .upcoming),
			bill("rent", "Rent", payee: "landlord", account: "checking", category: "rent", amount: .exact(amount: -165_000), scheduled: -165_000, date: monthly("2026-01-01", weekend: .fridayBefore), autoPost: true, next: "2026-12-01", customRule: true, icon: "house"),
			bill("phone", "Phone", payee: "phone-co", account: "visa", category: "landline", amount: .exact(amount: -4_500), scheduled: -4_500, date: monthly("2026-01-02"), autoPost: true, next: "2026-12-02",
				extras: BillExtras(
					conditions: [RuleCondition(field: .importedPayee, op: .contains, value: .text(text: "PHONE CO"))],
					actions: [RuleAction(op: .appendNotes, field: nil, value: .text(text: " (phone)"), splitIndex: 0)],
					conditionsOp: .and
				)),
			bill("internet", "Internet", payee: "isp", account: "checking", category: "internet", amount: .exact(amount: -7_000), scheduled: -7_000,
				date: .repeat(repeat: BillRepeat(start: "2026-01-03", interval: 1, frequency: .monthly, patterns: [.day(day: 3), .day(day: -1)], weekend: nil, end: .afterOccurrences(count: 24))), autoPost: true, next: "2026-12-03"),
			bill("insurance", "Car insurance", payee: "to-carloan", account: "checking", category: nil, amount: .exact(amount: -61_000), scheduled: -61_000, date: monthly("2026-03-08"), autoPost: false, next: "2027-03-08", readOnly: true),
			bill("gym", "Gym", payee: "gym", account: "visa", category: "hobbies", amount: .exact(amount: -3_500), scheduled: -3_500, date: monthly("2026-01-05"), autoPost: true, next: nil, state: .paused, status: .completed),
			bill("tires", "New tires", payee: "tire-shop", account: "checking", category: "hobbies", amount: .exact(amount: -48_000), scheduled: -48_000,
				date: .once(date: "2026-11-27"), autoPost: false, next: "2026-11-27", status: .upcoming),
			bill("savings-move", "Move to savings", payee: "to-savings", account: "checking", category: nil, amount: .exact(amount: -20_000), scheduled: -20_000,
				date: monthly("2026-01-13"), autoPost: false, next: "2026-11-13", status: .missed, filing: .scheduled),
			bill("gym-fee", "Gym joining fee", payee: "gym", account: "visa", category: "hobbies", amount: .exact(amount: -4_000), scheduled: -4_000,
				date: .once(date: "2026-02-10"), autoPost: true, next: nil, state: .ended, status: .completed, isEnded: true),
			bill("amazon-order", "Online order", payee: "amazon", account: "visa", category: "hobbies", amount: .exact(amount: -2_500), scheduled: -2_500,
				date: .once(date: "2026-10-03"), autoPost: true, next: nil, state: .ended, status: .completed, isEnded: true)
		]
	}

	private static func defaultFiling(_ date: BillDate, amount: Int64) -> BillFiling {
		if case .once = date { return .scheduled }
		return amount > 0 ? .paycheck : .bill
	}

	private static func allowed(_ amount: Int64) -> [BillFiling] {
		amount > 0 ? [.paycheck, .scheduled] : [.bill, .scheduled]
	}

	/// The core works these out (BL-9). The stub's bills are each in one of its own accounts.
	func form(_ id: String?, _ draft: BillDraft) -> BillForm {
		let stored = bills().first { $0.id == id }
		let filing = draft.filedAs ?? stored?.filing ?? .bill
		var parties = draft.parties ?? Self.parties(draft, filing)
		if case .account = parties.from, case .account = parties.to, filing == .scheduled { parties.happens = .moveMoney }
		let receives = parties.happens == .getPaid
		var loan: BillLoan?, isInside = false
		if case .account(let account) = receives ? parties.from : parties.to {
			loan = Self.payees.first { $0.transferAccountId == account }.flatMap { self.loan(payeeID: $0.id) }
			isInside = loan == nil
		}
		return BillForm(
			filing: filing, filings: Self.allowed(receives ? 1 : -1), parties: parties, envelopes: isInside ? .hidden : .all, dropsEnvelope: false,
			receives: receives, loan: loan, adds: abs(Self.scheduled(draft.amount)), split: nil
		)
	}

	private static func parties(_ draft: BillDraft, _ filing: BillFiling) -> BillParties {
		let own = draft.accountId.map { BillParty.account(accountId: $0) }
		let other = draft.payeeId.map { id in payees.first { $0.id == id }?.transferAccountId.map { .account(accountId: $0) } ?? BillParty.payee(payeeId: id) }
		let receives = scheduled(draft.amount) > 0
		return BillParties(happens: receives ? .getPaid : .paySomeone, from: receives ? other : own, to: receives ? own : other)
	}

	/// A draft with the account, payee and sign its parties are stored as.
	private static func placed(_ draft: BillDraft) -> BillDraft {
		guard let parties = draft.parties else { return draft }
		var placed = draft
		let receives = parties.happens == .getPaid
		placed.accountId = if case .account(let id)? = receives ? parties.to : parties.from { id } else { nil }
		placed.payeeId = switch receives ? parties.from : parties.to {
		case .payee(let id): id
		case .account(let id): payees.first { $0.transferAccountId == id }?.id
		case nil: nil
		}
		placed.amount = draft.amount.signed(isIncome: receives)
		placed.parties = nil
		return placed
	}

	func billPictures() -> [BillPicture] { lock.withLock { pictures.map { BillPicture(billId: $0.key, png: $0.value) } } }

	func bills() -> [BillSummary] { lock.withLock { all } }

	func detail(_ id: String) throws -> BillDetail {
		guard let bill = bills().first(where: { $0.id == id }) else { throw FfiError.NotFound(entity: "schedule", id: id) }
		return BillDetail(bill: bill, nextDates: try Self.nextDates(bill), paidTodayCounts: true)
	}

	/// The core's own next five dates, from today or from the next one still to pay.
	private static func nextDates(_ bill: BillSummary) throws -> [String] {
		guard bill.state == .active, let next = bill.nextDate else { return [] }
		guard let draft = bill.draft else { return [next] }
		return try previewBillDates(bill: draft, today: max(next, today), count: 5)
	}

	func upcoming(days: UInt32) -> [UpcomingBill] {
		let last = days <= 7 ? "2026-11-22" : "2027-01-14"
		return bills()
			.filter { $0.state == .active && ($0.nextDate ?? "9999") <= last }
			.sorted { ($0.nextDate ?? "") < ($1.nextDate ?? "") }
			.map { UpcomingBill(billId: $0.id, name: $0.name, payeeName: $0.payeeName, accountId: $0.accountId, date: $0.nextDate ?? "", scheduledAmount: $0.scheduledAmount, amount: $0.draft?.amount, isIncome: $0.isIncome, flow: $0.flow, filing: $0.filing, autoPost: $0.autoPost, status: $0.status == .scheduled ? .upcoming : $0.status) }
	}

	static let today = "2026-11-15"
	static let through = "2026-11-30"

	/// What was paid in November before the stub opens: Rent, Phone, Internet and a paycheck received.
	private var paidBefore: [PaidBillCard] = [
		PaidBillCard(billId: "rent", name: "Rent", payeeName: "Landlord", icon: "house", flow: .out, filing: .bill, amount: 165_000, count: 1, lastDate: "2026-11-01", state: .active, nextDate: "2026-12-01"),
		PaidBillCard(billId: "phone", name: "Phone", payeeName: "Phone company", icon: nil, flow: .out, filing: .bill, amount: 4_500, count: 1, lastDate: "2026-11-02", state: .active, nextDate: "2026-12-02"),
		PaidBillCard(billId: "internet", name: "Internet", payeeName: "Internet provider", icon: nil, flow: .out, filing: .bill, amount: 7_000, count: 1, lastDate: "2026-11-03", state: .active, nextDate: "2026-12-03"),
		PaidBillCard(billId: "paycheck", name: "Paycheck", payeeName: "Employer", icon: nil, flow: .in, filing: .paycheck, amount: 251_240, count: 1, lastDate: "2026-11-06", state: .active, nextDate: "2026-11-20")
	]
	private var paidHere: [PaidBillCard] = []

	/// BL-6 and BL-7 over the stub's bills, as the core would count them on Nov 15 (stub data only).
	private func cards() -> (needs: [BillCard], coming: [BillCard]) {
		var needs: [BillCard] = []
		var coming: [BillCard] = []
		for bill in bills() where bill.state == .active && !bill.isEnded {
			guard let next = bill.nextDate else { continue }
			let status: BillStatus = next < Self.today ? .missed : next == Self.today ? .due : .upcoming
			let left = lock.withLock { left(on: bill) }
			let card = BillCard(
				billId: bill.id, name: bill.name, payeeName: bill.payeeName, icon: bill.icon, accountName: bill.accountName, categoryName: nil,
				flow: bill.flow, filing: bill.filing, allowedFilings: bill.allowedFilings, inLeftToPay: bill.flow == .out && next <= Self.through,
				amount: left.figure, date: next, status: status,
				missedCount: status == .missed ? 1 : 0, dueToday: status == .due,
				laterDates: [], autoPost: bill.autoPost, postsAmount: left.posts, canSkip: bill.draft != nil,
				dateLeft: left.figure, partPaid: left.partPaid, usual: left.usual, divides: bill.id == Self.divided
			)
			if status == .upcoming { coming.append(card) } else { needs.append(card) }
		}
		let order: (BillCard, BillCard) -> Bool = { ($0.date, $0.billId) < ($1.date, $1.billId) }
		return (needs.sorted(by: order), coming.sorted(by: order))
	}

	/// The car loan's payment goes to principal and interest.
	private static let divided = "car"
	private static let interest: Int64 = 8_020

	/// Called with the lock held.
	private func left(on bill: BillSummary) -> (figure: BillFigure, posts: Int64?, partPaid: BillPartPaid?, usual: BillFigure?) {
		let usual = Self.figure(bill.draft?.amount ?? .exact(amount: bill.scheduledAmount ?? 0))
		let paid = paidToward[bill.id] ?? 0
		guard paid > 0 || ownAmounts[bill.id] != nil else { return (usual, bill.scheduledAmount, nil, nil) }
		let whole = ownAmounts[bill.id].map { BillFigure(low: $0, high: $0, about: false, noAmountCount: 0) } ?? usual
		let rest = BillFigure(low: max(0, whole.low - paid), high: max(0, whole.high - paid), about: whole.about, noAmountCount: 0)
		return (rest, (bill.scheduledAmount ?? 0) < 0 ? -rest.high : rest.high, paid > 0 ? BillPartPaid(paid: paid, amount: whole) : nil, ownAmounts[bill.id] == nil ? nil : usual)
	}

	/// LN-5.4 with invented figures: one date, and the car loan's interest.
	func paymentPreview(_ payment: BillPayment) throws -> BillPaymentPreview {
		guard let bill = bills().first(where: { $0.id == payment.billId }) else { throw FfiError.NotFound(entity: "schedule", id: payment.billId) }
		let short = lock.withLock { left(on: bill) }.figure.low - abs(payment.amount)
		let isDivided = bill.id == Self.divided
		let interest = max(payment.amount, -Self.interest)
		let ours = isDivided ? [
			BillPaymentLine(amount: interest, payeeId: "to-carloan", categoryId: "interest", notes: nil, loanAccountId: "carloan", part: .interest),
			BillPaymentLine(amount: payment.amount - interest, payeeId: "to-carloan", categoryId: "principal", notes: nil, loanAccountId: "carloan", part: nil)
		] : []
		let lines = payment.lines ?? ours
		let principal = lines.firstIndex { $0.loanAccountId != nil && $0.part == nil }
		let funding = principal.map { lines[$0] }.flatMap { line in
			line.categoryId.map { PrincipalFunding(categoryId: $0, categoryName: StubAccounts.categories[$0] ?? $0, asked: max(0, -line.amount), budgeted: max(0, -line.amount)) }
		}
		return BillPaymentPreview(
			pays: [BillPaidDate(date: payment.occurrence, amount: abs(payment.amount))], short: short > 0 ? short : nil, lines: lines, restLine: principal.map(UInt32.init),
			funding: [funding].compactMap(\.self), asks: [], problem: nil
		)
	}

	func loan(payeeID: String) -> BillLoan? {
		guard payeeID == "to-carloan" else { return nil }
		return BillLoan(accountId: "carloan", name: Self.accountName("carloan") ?? "", hasPaymentsOutside: false)
	}

	func overview() -> BillsOverview {
		let (needs, coming) = cards()
		let (bills, paid) = lock.withLock { (all, paidBefore + paidHere) }
		let counted = (needs + coming).filter { $0.date <= Self.through }
		func sum(_ cards: [BillCard]) -> BillFigure {
			cards.reduce(BillFigure(low: 0, high: 0, about: false, noAmountCount: 0)) { Self.add($0, $1.amount) }
		}
		func part(_ flow: BillFlow) -> ScheduledPart {
			let cards = counted.filter { $0.flow == flow && $0.filing == .scheduled }
			return ScheduledPart(figure: sum(cards), count: UInt32(cards.count), missedCount: UInt32(cards.count { $0.status == .missed }), noAmountDates: sum(cards).noAmountCount)
		}
		let paidOut = paid.filter { $0.flow == .out }
		let paidScheduled = paidOut.filter { $0.filing == .scheduled }
		func ended(_ filing: BillFiling) -> [BillSummary] { bills.filter { $0.isEnded && $0.filing == filing } }
		return BillsOverview(
			month: "2026-11", through: Self.through, leftToPay: sum(counted.filter { $0.flow == .out }), comingIn: sum(counted.filter { $0.flow == .in }), missedIncomeCount: 0,
			paid: paidOut.reduce(0) { $0 + $1.amount }, leftScheduled: part(.out), comingInScheduled: part(.in),
			paidScheduled: ScheduledPaid(amount: paidScheduled.reduce(0) { $0 + $1.amount }, count: UInt32(paidScheduled.count)),
			needsYou: needs.filter { $0.filing != .scheduled }, comingUp: coming.filter { $0.filing == .bill }, paychecks: coming.filter { $0.filing == .paycheck },
			paidCards: paid.filter { $0.filing != .scheduled }.sorted { ($0.lastDate, $0.billId) < ($1.lastDate, $1.billId) },
			undated: [], paused: bills.filter { $0.state == .paused && $0.filing != .scheduled }, ended: ended(.bill), endedPaychecks: ended(.paycheck)
		)
	}

	func automations() -> AutomationsOverview {
		let (needs, coming) = cards()
		let bills = bills().filter { $0.filing == .scheduled }
		return AutomationsOverview(
			through: Self.through, needsYou: needs.filter { $0.filing == .scheduled }, comingUp: coming.filter { $0.filing == .scheduled },
			undated: [], paused: bills.filter { $0.state == .paused }, finished: bills.filter(\.isEnded)
		)
	}

	/// BL-8 over the stub's bills: its November payments, each next date, and a paused bill's date. Later months repeat the monthly ones.
	func calendar(_ month: Month) -> BillsCalendar {
		let prefix = String(format: "%04d-%02d", month.year, month.month)
		var days: [String: [CalendarEntry]] = [:]
		let (bills, paid) = lock.withLock { (all, paidBefore + paidHere) }
		for card in paid where card.lastDate.hasPrefix(prefix) {
			days[card.lastDate, default: []].append(CalendarEntry(
				billId: card.billId, name: card.name, payeeName: card.payeeName, icon: card.icon, filing: card.filing, flow: card.flow, receives: card.flow != .out, state: card.flow == .out ? .paid : .received,
				amount: BillFigure(low: card.amount, high: card.amount, about: false, noAmountCount: 0), paymentCount: card.count, enteredAhead: false, deleted: false
			))
		}
		for bill in bills where !bill.isEnded {
			let isPaused = bill.state == .paused
			var date = isPaused ? "\(prefix)-29" : bill.nextDate ?? ""
			if let next = bill.nextDate, next < "\(prefix)-01", next >= Self.today, case .repeat(let rule) = bill.draft?.date { date = "\(prefix)-\(rule.start.suffix(2))" }
			guard date.hasPrefix(prefix), !isPaused || date >= Self.today else { continue }
			days[date, default: []].append(CalendarEntry(
				billId: bill.id, name: bill.name, payeeName: bill.payeeName, icon: bill.icon, filing: bill.filing, flow: bill.flow, receives: (bill.scheduledAmount ?? 0) > 0,
				state: isPaused ? .paused : date < Self.today ? .missed : date == Self.today ? .due : .upcoming,
				amount: Self.figure(bill.draft?.amount ?? .exact(amount: bill.scheduledAmount ?? 0)), paymentCount: 0, enteredAhead: false, deleted: false
			))
		}
		let none = BillFigure(low: 0, high: 0, about: false, noAmountCount: 0)
		return BillsCalendar(month: month, days: days.sorted { $0.key < $1.key }.map { date, entries in
			let unpaid = entries.filter { $0.paymentCount == 0 && $0.state != .paused }
			return CalendarDay(
				date: date, entries: entries,
				toPay: unpaid.filter { $0.flow == .out }.reduce(none) { Self.add($0, $1.amount) }, paid: entries.filter { $0.state == .paid }.reduce(0) { $0 + $1.amount.low },
				comingIn: unpaid.filter { $0.flow == .in }.reduce(none) { Self.add($0, $1.amount) }, received: entries.filter { $0.state == .received }.reduce(0) { $0 + $1.amount.low }
			)
		})
	}

	private static func figure(_ amount: BillAmount) -> BillFigure {
		switch amount.magnitudes {
		case .exact(let amount): BillFigure(low: amount, high: amount, about: false, noAmountCount: 0)
		case .about(let amount): BillFigure(low: amount, high: amount, about: true, noAmountCount: 0)
		case .between(let low, let high): BillFigure(low: min(low, high), high: max(low, high), about: false, noAmountCount: 0)
		}
	}

	private static func add(_ a: BillFigure, _ b: BillFigure) -> BillFigure {
		BillFigure(low: a.low + b.low, high: a.high + b.high, about: a.about || b.about, noAmountCount: a.noAmountCount + b.noAmountCount)
	}

	private func recordPaid(_ id: String, amount: Int64?, date: String) {
		guard let bill = all.first(where: { $0.id == id }) else { return }
		let earlier = (paidBefore + paidHere).first { $0.billId == id }
		let paid = PaidBillCard(
			billId: id, name: bill.name, payeeName: bill.payeeName, icon: bill.icon, flow: bill.flow, filing: bill.filing,
			amount: abs(amount ?? bill.scheduledAmount ?? 0) + (earlier?.amount ?? 0), count: 1 + (earlier?.count ?? 0),
			lastDate: max(date, earlier?.lastDate ?? date), state: .active, nextDate: "2026-12-15"
		)
		paidHere.removeAll { $0.billId == id }
		paidBefore.removeAll { $0.billId == id }
		paidHere.append(paid)
	}

	/// Applies a bill command. Returns false for a command that isn't a bill's.
	func perform(_ command: Command) throws -> Bool {
		switch command {
		case .createBill(_, let typed):
			let draft = Self.placed(typed)
			try Self.validate(draft)
			lock.withLock {
				created += 1
				all.append(BillSummary(
					id: "new-bill-\(created)", name: draft.name, payeeId: draft.payeeId, payeeName: Self.payees.first { $0.id == draft.payeeId }?.name,
					accountId: draft.accountId, accountName: Self.accountName(draft.accountId), categoryId: draft.categoryId,
					scheduledAmount: Self.scheduled(draft.amount), isIncome: Self.scheduled(draft.amount) > 0, flow: Self.scheduled(draft.amount) > 0 ? .in : .out, autoPost: draft.autoPost, nextDate: Self.first(draft.date),
					state: .active, status: .scheduled, draft: draft, customRule: false,
					filing: draft.filedAs ?? Self.defaultFiling(draft.date, amount: Self.scheduled(draft.amount)), allowedFilings: Self.allowed(Self.scheduled(draft.amount))
				))
				if let icon = draft.icon { setIcon(all.count - 1, icon) }
			}
		case .editBill(let id, let typed):
			let draft = Self.placed(typed)
			try Self.validate(draft)
			try update(id) { bill in
				bill.name = draft.name
				bill.draft = draft
				if bill.extrasEditable { bill.extras = draft.extras }
				bill.autoPost = draft.autoPost
				bill.scheduledAmount = Self.scheduled(draft.amount)
				bill.isIncome = Self.scheduled(draft.amount) > 0
				bill.flow = bill.isIncome ? .in : .out
				bill.allowedFilings = Self.allowed(bill.scheduledAmount ?? 0)
				if let filing = draft.filedAs { bill.filing = filing }
				if !bill.allowedFilings.contains(bill.filing) { bill.filing = Self.defaultFiling(draft.date, amount: bill.scheduledAmount ?? 0) }
			}
			if let icon = draft.icon { try pick(id, icon) }
		case .fileBill(let id, let filing): try update(id) { $0.filing = filing }
		case .setBillIcon(let id, let icon): try pick(id, icon)
		case .deleteBill(let id):
			lock.withLock { all.removeAll { $0.id == id } }
		case .pauseBill(let id): try update(id) { $0.state = .paused; $0.isEnded = false; $0.nextDate = nil }
		case .endBill(let id): try update(id) { $0.state = .ended; $0.isEnded = true; $0.nextDate = nil }
		case .resumeBill(let id): try update(id) { $0.state = .active; $0.isEnded = false; $0.nextDate = "2026-12-15"; $0.status = .scheduled }
		case .payBill(let payment):
			let short = try paymentPreview(payment).short
			lock.withLock { recordPaid(payment.billId, amount: payment.amount, date: payment.date) }
			if short != nil, payment.rest == .stillDue {
				lock.withLock { paidToward[payment.billId, default: 0] += abs(payment.amount) }
			} else {
				try moveOn(payment.billId, status: .paid)
			}
		case .postBillNow(let id, _, _, _):
			lock.withLock { recordPaid(id, amount: nil, date: Self.today) }
			try moveOn(id, status: .paid)
		case .skipBill(let id, _): try moveOn(id, status: .scheduled)
		case .setBillDateAmount(let id, _, let amount): lock.withLock { ownAmounts[id] = amount }
		default: return false
		}
		return true
	}

	private func moveOn(_ id: String, status: BillStatus) throws {
		lock.withLock {
			paidToward[id] = nil
			ownAmounts[id] = nil
		}
		try update(id) { $0.nextDate = "2026-12-15"; $0.status = status }
	}

	private func pick(_ id: String, _ pick: BillIconPick) throws {
		try lock.withLock {
			guard let index = all.firstIndex(where: { $0.id == id }) else { throw FfiError.NotFound(entity: "schedule", id: id) }
			setIcon(index, pick)
		}
	}

	/// Called with the lock held.
	private func setIcon(_ index: Int, _ pick: BillIconPick) {
		all[index].icon = nil
		pictures[all[index].id] = nil
		switch pick {
		case .letter: break
		case .icon(let icon): all[index].icon = icon
		case .image(let png): pictures[all[index].id] = png
		}
	}

	private func update(_ id: String, _ change: (inout BillSummary) -> Void) throws {
		try lock.withLock {
			guard let index = all.firstIndex(where: { $0.id == id }) else { throw FfiError.NotFound(entity: "schedule", id: id) }
			change(&all[index])
		}
	}

	private static func validate(_ draft: BillDraft) throws {
		if (draft.name ?? "").trimmingCharacters(in: .whitespaces).isEmpty { throw FfiError.Invalid(message: "Give the bill a name.") }
		if case .between(let low, let high) = draft.amount, low == high { throw FfiError.Invalid(message: "A range needs two different amounts.") }
	}

	private static func scheduled(_ amount: BillAmount) -> Int64 {
		switch amount {
		case .exact(let amount), .about(let amount): amount
		case .between(let low, let high): (low + high) / 2
		}
	}

	private static func first(_ date: BillDate) -> String {
		switch date {
		case .once(let date): date
		case .repeat(let rule): rule.start
		}
	}
}
#endif
