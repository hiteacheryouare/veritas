#if DEBUG
import Foundation
import VeritasCore
import VeritasKit

/// Interest on the stub's savings and car loan, one state at a time, with invented figures.
final class StubInterest: @unchecked Sendable {
	enum Scene: String, CaseIterable, Sendable {
		/// Savings without a rate, and a loan that is being paid.
		case plain
		case waiting, twoRates, several, many, mayBeThere, reconciledPast, manyReconciled, changed, manyChanged, off, zero, finding, balanceDue, failing
		/// `stopped` charges nothing from today on, with interest still unpaid from before.
		case notPaying, notCharged, stopped, stillPaying, payingAgain, whole, overpaid
		/// October's interest on the car loan waits, and a later payment may have paid some or all of it.
		case partlyPaid, allPaid
		/// Unpaid interest typed from the car loan's statement, about its October payment, which began a stretch without payments that ended on Oct 31, or on Nov 6 with a later payment.
		/// Their figures are the core's own, from `RealCoreUnpaidInterestTests`.
		/// `unpaidWaiting` has the stretch's own interest waiting after it.
		case unpaidWaiting, unpaidMayBeThere, unpaidReconciledPast, unpaidPartlyPaid, unpaidChanged, unpaidBooked

		/// What the register has for it.
		var bookedUnpaid: Int64? {
			switch self {
			case .unpaidChanged: 9_000
			// They typed 90.00 in Loan details, then changed the entry and cleared it.
			case .unpaidBooked: 7_800
			default: nil
			}
		}

		var isUnpaid: Bool {
			[.unpaidWaiting, .unpaidMayBeThere, .unpaidReconciledPast, .unpaidPartlyPaid, .unpaidChanged, .unpaidBooked].contains(self)
		}

		/// A payment after the typed entry, with more interest than had built since.
		var laterPayment: String? { self == .unpaidPartlyPaid ? "2026-11-05" : nil }

		/// The bank's own line, which may be the typed entry.
		var bankCharge: Int64? { self == .unpaidMayBeThere ? 9_000 : nil }

		/// October's interest, once the register has it.
		var octoberAdded: Int64? {
			switch self {
			case .unpaidMayBeThere: 3_828
			case .unpaidReconciledPast, .unpaidPartlyPaid, .unpaidChanged, .unpaidBooked: 3_796
			default: nil
			}
		}

		/// What has built since, that no entry has.
		fileprivate var builtSince: Int64 {
			switch self {
			case .unpaidMayBeThere: 1_724
			case .unpaidPartlyPaid: 554
			default: isUnpaid ? 1_708 : 4_812
			}
		}

		fileprivate var unpaidInBalance: Int64 { bookedUnpaid ?? (isUnpaid ? 0 : 5_649) }

		/// What Loan details opens with: what is in the balance, and an entry still waiting.
		fileprivate var unpaidFigure: Int64 {
			switch self {
			case .unpaidWaiting, .unpaidMayBeThere, .unpaidReconciledPast: 9_000
			case .unpaidPartlyPaid: 0
			// The 5.00 its payment no longer covers is unpaid too.
			case .unpaidChanged: 9_500
			default: unpaidInBalance
			}
		}
	}

	private let lock = NSLock()
	private var shown = Scene.plain
	private var answered: Set<String> = []
	/// The car loan's payment that `.whole` offers to split.
	var payment: String?
	/// Interest already in the car loan's balance, with none built since, as on the first payment after a deferment.
	var alreadyAdded: Int64 = 0
	var laterPayments: [LaterInterest] = []
	/// The loan and the envelope the car loan's bill also pays, whose interest was already added too.
	var secondLoan: (accountID: String, categoryID: String, name: String)?
	/// A new payment day takes out October's interest, or can't because that row is cleared.
	var isOctoberCleared = false
	/// What a found rate or a stretch adds, when it changes nothing already there.
	var onlyAdds: LoanInterestToAdd?
	/// What a found rate or a new stretch changes, or `nil` for nothing.
	var listed: InterestChanges? = StubInterest.everyKind
	var overlap: LoanStretchOverlap?
	/// Why nothing can be saved.
	var refusal: String?
	/// What Find the rate works out.
	var found = FoundInterestRate(rateE8: 4_380_000, basis: .apy, method: nil, isHigh: false)

	var scene: Scene {
		get { lock.withLock { shown } }
		set { lock.withLock { (shown, answered) = (newValue, []) } }
	}

	func perform(_ command: Command) throws -> Bool {
		guard case .interest(let command, _, _, let previewed) = command else { return false }
		if case .adds(let said)? = previewed, try said != adds(command) { throw FfiError.Invalid(message: "This loan changed while this was open, so we saved nothing. Check the new figures before you go ahead.") }
		lock.withLock {
			switch command {
			case .add(_, let end, let unpaid), .addOwn(_, let end, _, _, let unpaid), .skip(_, let end, let unpaid), .confirm(_, let end, _, let unpaid), .keep(_, let end, let unpaid), .useNew(_, let end, let unpaid):
				_ = answered.insert(unpaid ?? end)
			case .addAll: answered.formUnion(Self.months.map(\.end) + [Self.unpaidID])
			case .stillPaying, .justThisOnce, .setStretch: answered.insert("question")
			default: break
			}
		}
		return true
	}

	/// A payment's interest is filled in where one waits to be split, as the core does for a loan that keeps track of it.
	func due(_ payment: LoanPaymentPreview, interest: Int64) -> LoanPaymentPreview {
		var payment = payment
		if alreadyAdded > 0 {
			payment.estimate = nil
			payment.due = LoanPaymentDue(interest: nil, blank: nil, countedTwice: twice(interest))
			return payment
		}
		if scene == .notPaying {
			payment.estimate = nil
			let twice = interest - Self.built
			payment.due = LoanPaymentDue(
				interest: nil, blank: .added,
				countedTwice: twice > 0 ? LoanInterestTwice(amount: twice, through: "2026-10-31", newInterest: Self.built, laterPayments: []) : nil
			)
			return payment
		}
		guard scene == .whole else { return payment }
		payment.estimate = nil
		payment.due = LoanPaymentDue(interest: Self.wholeInterest, blank: nil, countedTwice: nil)
		return payment
	}

	/// None of what is typed is new until all that was added is covered.
	func twice(_ interest: Int64) -> LoanInterestTwice? {
		guard alreadyAdded > 0, interest > 0 else { return nil }
		return LoanInterestTwice(amount: min(interest, alreadyAdded), through: "2026-10-31", newInterest: 0, laterPayments: laterPayments)
	}

	/// The same for a bill that pays the loan, once its interest is typed.
	func due(_ payment: BillPaymentPreview, isTyped: Bool) -> BillPaymentPreview {
		var payment = secondLoan.map { paying($0.accountID, $0.categoryID, $0.name, with: payment, isTyped: isTyped) } ?? payment
		guard isTyped else { return payment }
		var lines = payment.lines
		for index in lines.indices where lines[index].part == .interest {
			guard let loan = lines[index].loanAccountId, let twice = twice(-lines[index].amount),
				let principal = lines.firstIndex(where: { $0.loanAccountId == loan && $0.part == nil }) else { continue }
			payment.countedTwice.append(BillInterestTwice(loanAccountId: loan, loanName: secondLoan?.accountID == loan ? secondLoan?.name ?? "" : "Car loan", interest: -lines[index].amount, twice: twice))
			lines[principal].amount += lines[index].amount
			lines[index].amount = 0
		}
		if !payment.countedTwice.isEmpty { payment.linesWithout = lines }
		return payment
	}

	/// 40.00 of interest and 150.00 of principal come out of the car loan's part, until they're typed.
	private func paying(_ loan: String, _ category: String, _ name: String, with payment: BillPaymentPreview, isTyped: Bool) -> BillPaymentPreview {
		var payment = payment
		if !isTyped, let rest = payment.restLine {
			payment.lines[Int(rest)].amount += 19_000
			payment.funding = payment.funding.map { PrincipalFunding(categoryId: $0.categoryId, categoryName: $0.categoryName, asked: $0.asked - 19_000, budgeted: $0.budgeted - 19_000) }
			payment.lines += [
				BillPaymentLine(amount: -4_000, payeeId: "to-\(loan)", categoryId: "interest", notes: nil, loanAccountId: loan, part: .interest),
				BillPaymentLine(amount: -15_000, payeeId: "to-\(loan)", categoryId: category, notes: nil, loanAccountId: loan, part: nil)
			]
		}
		payment.funding += payment.lines.filter { $0.loanAccountId == loan && $0.part == nil && $0.amount < 0 }.map {
			PrincipalFunding(categoryId: category, categoryName: name, asked: -$0.amount, budgeted: -$0.amount)
		}
		return payment
	}

	private static let wholeInterest: Int64 = 8_020
	/// What has built on the car loan since October, while nobody pays it.
	private static let built: Int64 = 4_248

	// MARK: Reads

	func account(_ id: String, owed: Int64, isLoan: Bool) throws -> AccountInterest {
		let (scene, answered) = lock.withLock { (shown, answered) }
		if isLoan { return loan(scene, owed: owed, answered: answered) }
		guard id == "savings" else { return Self.interest(home: .none) }
		if scene == .failing { throw FfiError.Invalid(message: "The rate history overlaps.") }
		return savings(scene, answered: answered)
	}

	func overview(owed: Int64) throws -> InterestOverview {
		let scene = scene
		if scene == .failing { throw FfiError.Invalid(message: "The rate history overlaps.") }
		let savings = try account("savings", owed: 0, isLoan: false), loan = try account("carloan", owed: owed, isLoan: true)
		let due = scene == .balanceDue ? savings.finding?.last : nil
		let accounts = [
			AccountInterestWaiting(accountId: "savings", waiting: savings.waiting, question: nil, balanceDue: due, rateCheck: nil),
			AccountInterestWaiting(accountId: "carloan", waiting: loan.waiting, question: loan.loan?.question, balanceDue: nil, rateCheck: scene == .plain ? nil : LoanRateCheck(lastChecked: "2025-10-12", rateE8: 7_250_000))
		].filter { !$0.waiting.isEmpty || $0.question != nil || $0.balanceDue != nil || $0.rateCheck != nil }
		let count = UInt32(savings.waiting.count + loan.waiting.count)
		return InterestOverview(
			accounts: accounts, waiting: count,
			canAdd: loan.waiting.isEmpty ? savings.canAdd : loan.canAdd, savings: savings.savings.map { [SavingsPosting(accountId: "savings", posting: $0.interest.posting)] } ?? []
		)
	}

	func waitingInTax() -> [WaitingInterest] {
		let waiting = (try? account("savings", owed: 0, isLoan: false).waiting) ?? []
		return waiting.map { WaitingInterest(accountId: "savings", accountName: "Savings", date: $0.end) }
	}

	func rates(isLoan: Bool) -> InterestRates {
		let scene = scene
		let stretch = scene.isUnpaid
			? LoanStretch(from: Self.unpaidDate, until: scene.laterPayment == nil ? "2026-10-31" : "2026-11-06", chargedFrom: nil, reason: .notPaying, added: scene.octoberAdded ?? 0)
			: LoanStretch(from: "2026-02-01", until: "2026-05-31", chargedFrom: nil, reason: .notPaying, added: 24_618)
		return InterestRates(
			rates: [Self.rate(isLoan ? 7_250_000 : 4_400_000, isLoan ? .interestRate : .apy, from: "2026-07-01"), Self.rate(isLoan ? 6_500_000 : 4_000_000, isLoan ? .interestRate : .apy, from: nil, until: "2026-06-30")],
			lastChecked: isLoan ? "2025-10-12" : nil, deletingTurnsOff: false,
			stretches: isLoan ? [stretch] : []
		)
	}

	func loanDetails() -> LoanDetailsForm {
		let scene = scene, lastPayment = scene.laterPayment ?? Self.unpaidDate
		let isPaying = ![.notPaying, .notCharged, .stopped, .payingAgain].contains(scene)
		let paying: LoanPaying = isPaying ? .yes(firstPayment: nil) : .no(since: "2026-06-01", isBuilding: ![.notCharged, .stopped].contains(scene), startsAgain: scene == .notCharged ? "2027-01-01" : nil, chargedOnAdded: .notYet)
		return LoanDetailsForm(
			details: LoanDetails(
				rateE8: 7_250_000, paying: paying, payment: 41_200, paymentDay: 12, lender: "Harbor Credit Union", method: .daily, checkMonths: 12,
				lastPayment: lastPayment, firstDue: nil, unpaid: scene.unpaidFigure == 0 ? nil : scene.unpaidFigure, bill: .leave
			),
			isOn: true, hasPayment: true, bill: LoanDetailsBill(billId: "car-loan", isPaused: !isPaying, amount: 41_200, date: "2026-11-12"), since: lastPayment,
			inBalance: inBalance(scene.unpaidFigure)
		)
	}

	/// Interest typed into the loan that is being paid.
	func countedElsewhere(_ draft: TransactionDraft) -> InterestCountedElsewhere? {
		draft.accountId == "carloan" && draft.payeeName?.localizedCaseInsensitiveContains("interest") == true ? .inPayments : nil
	}

	func preview(of details: LoanDetails) throws -> LoanDetailsPreview {
		if let typed = details.lastPayment, typed < scene.laterPayment ?? Self.unpaidDate {
			let paid = scene.laterPayment == nil ? "Oct 12, 2026" : "Nov 5, 2026"
			throw FfiError.Invalid(message: "The register has a payment on \(paid), so choose that date or a later one, or change or delete that payment first.")
		}
		if scene == .unpaidBooked, ![Self.typedUnpaid, scene.unpaidFigure].contains(details.unpaid) {
			throw FfiError.Invalid(message: "The unpaid interest entry on Oct 12, 2026 is cleared, so this figure can't change it. Mark it uncleared in the register first.")
		}
		if details.paymentDay != loanDetails().details.paymentDay {
			if isOctoberCleared { throw FfiError.Invalid(message: "The interest added on Oct 31 is cleared, so this change can't leave it out.") }
			return preview(changes: Self.withoutOctober, unpaid: details.unpaid)
		}
		if case .no(_, true, _, _) = details.paying, scene == .plain, !details.balanceIncludesInterest {
			return preview(adds: LoanInterestToAdd(first: "2026-08-31", last: "2026-10-31", total: 9_840), unpaid: details.unpaid)
		}
		guard case .yes(let first?) = details.paying else { return preview(unpaid: details.unpaid) }
		return preview(addsThrough: first, changes: Self.withoutOctober, unpaid: details.unpaid)
	}

	private func preview(addsThrough: String? = nil, adds: LoanInterestToAdd? = nil, changes: InterestChanges? = nil, unpaid: Int64?) -> LoanDetailsPreview {
		LoanDetailsPreview(addsThrough: addsThrough, adds: adds, payments: [], changes: changes, inBalance: inBalance(unpaid))
	}

	/// A figure is compared once it differs from what the form opened with. A typed entry follows the figure, unless it is cleared.
	private func inBalance(_ unpaid: Int64?) -> LoanUnpaidInBalance {
		let scene = scene, held = scene.unpaidInBalance
		let difference = unpaid.map { $0 == scene.unpaidFigure ? 0 : $0 - held } ?? 0
		return LoanUnpaidInBalance(
			interest: held, more: !scene.isUnpaid && difference < 0 ? -difference : nil, neverPaid: nil, about: scene.laterPayment ?? Self.unpaidDate,
			short: scene == .unpaidBooked && difference > 0 ? LoanUnpaidShort(amount: difference, entryDate: Self.unpaidDate) : nil
		)
	}

	/// What a change shows before it is saved. Nothing, until that has been agreed to.
	func changes(_ command: InterestCommand) throws -> InterestChanges? {
		switch command {
		case .saveLoanDetails(_, let details): try preview(of: details).changes
		case .setStretch where onlyAdds != nil, .useFoundRate where onlyAdds != nil: nil
		case .setStretch(_, _?, _, _): Self.withoutOctober
		case .setStretch, .useFoundRate: listed
		default: nil
		}
	}

	func adds(_ command: InterestCommand) throws -> LoanInterestToAdd? {
		switch command {
		case .saveLoanDetails(_, let details): try preview(of: details).adds
		case .setStretch, .useFoundRate: onlyAdds
		default: nil
		}
	}

	static let withoutOctober = InterestChanges(changed: [], added: [], removed: [InterestFigure(date: "2026-10-31", amount: 5_020)], kept: [], net: -5_020, payments: [])

	static let everyKind = InterestChanges(
		changed: [
			InterestChange(was: InterestFigure(date: "2026-06-30", amount: 6_707), now: InterestFigure(date: "2026-06-30", amount: 4_471)),
			InterestChange(was: InterestFigure(date: "2026-07-31", amount: 3_801), now: InterestFigure(date: "2026-08-01", amount: 3_801))
		],
		added: [InterestFigure(date: "2026-09-09", amount: 2_012)],
		removed: [InterestFigure(date: "2026-08-31", amount: 1_000)],
		kept: [
			InterestKept(entry: InterestFigure(date: "2026-05-31", amount: 6_930), reason: .cleared),
			InterestKept(entry: InterestFigure(date: "2026-10-31", amount: 5_020), reason: .ownAmount)
		],
		net: -1_224, payments: [InterestPayment(date: "2026-08-16", amount: 41_200)]
	)

	/// What a second balance says, for Find the rate.
	func answer(_ reading: InterestReading) -> InterestAnswer {
		.rate(interest: reading.interest ?? 3_123, rate: found)
	}

	static let months: [(start: String, end: String, amount: Int64)] = [
		("2026-05-01", "2026-05-31", 3_088), ("2026-06-01", "2026-06-30", 2_994), ("2026-07-01", "2026-07-31", 3_097),
		("2026-08-01", "2026-08-31", 3_102), ("2026-09-01", "2026-09-30", 3_011), ("2026-10-01", "2026-10-31", 3_123)
	]

	private func savings(_ scene: Scene, answered: Set<String>) -> AccountInterest {
		var found = Self.interest(home: .savings(usual: true))
		if scene == .plain { return found }
		if scene == .finding || scene == .balanceDue {
			found.finding = InterestFinding(last: InterestBalance(balance: 842_000, on: "2026-10-01"), askOn: "2026-11-01", isDue: scene == .balanceDue)
			return found
		}
		found.isOn = scene != .off
		found.rate = switch scene {
		case .zero: Self.rate(0, .apy, from: nil)
		case .many: Self.rate(4_150_000, .apy, from: "2026-08-01")
		case .twoRates: Self.rate(4_150_000, .apy, from: "2026-10-15")
		default: Self.rate(4_400_000, .apy, from: nil)
		}
		found.savings = SavingsInterestForm(
			interest: SavingsInterest(isOn: scene != .off, posting: .askMe, arrives: .everyMonth, compounds: .everyDay, lastArrived: nil, categoryId: "paycheck", rate: nil),
			interestDay: 31, hasRate: true
		)
		found.comparison = scene == .waiting ? InterestComparison(end: "2026-09-30", belowBanks: 7) : nil
		var entries: [InterestEntry] = switch scene {
		case .waiting, .mayBeThere, .reconciledPast: Self.months.suffix(1).map(Self.entry)
		case .several: Self.months.suffix(3).map(Self.entry)
		case .many: Self.months.enumerated().map { index, month in
			var entry = Self.entry(month)
			if index > 2 { entry.rates[0].rateE8 = 4_150_000 }
			return entry
		}
		case .manyReconciled: Self.months.map { month in
			var entry = Self.entry(month)
			entry.reconciledPast = "2026-11-04"
			return entry
		}
		default: []
		}
		if scene == .twoRates {
			entries = Self.months.suffix(1).map(Self.entry)
			entries[0].rates = [
				InterestRateDays(rateE8: 4_400_000, basis: .apy, start: "2026-10-01", end: "2026-10-14"),
				InterestRateDays(rateE8: 4_150_000, basis: .apy, start: "2026-10-15", end: "2026-10-31")
			]
		}
		if scene == .mayBeThere { entries[0].candidate = InterestCandidate(transactionId: "savings-deposit", payee: "Harbor Credit Union", amount: 3_110, date: "2026-11-01") }
		if scene == .reconciledPast { entries[0].reconciledPast = "2026-11-04" }
		found.waiting = entries.filter { !answered.contains($0.end) }
		found.canAdd = [.mayBeThere, .reconciledPast, .manyReconciled].contains(scene) ? Self.none : InterestAdded(entries: UInt32(found.waiting.count), months: UInt32(found.waiting.count), month: found.waiting.count == 1 ? found.waiting.first?.end : nil)
		if scene == .many, found.waiting.count > 4 {
			let rest = found.waiting.dropFirst(3)
			found.hidden = InterestHidden(ends: rest.map(\.end), count: UInt32(rest.count), total: rest.map(\.amount).reduce(0, +), rates: [InterestRateUsed(rateE8: 4_150_000, basis: .apy)])
		}
		if scene == .manyChanged {
			found.revised = Self.months.filter { !answered.contains($0.end) }.map { InterestRevision(end: $0.end, recorded: $0.amount, now: $0.amount - 137) }
			if found.revised.count > 4 {
				let rest = found.revised.dropFirst(3)
				found.hiddenRevised = InterestHiddenRevisions(ends: rest.map(\.end), count: UInt32(rest.count), recorded: rest.map(\.recorded).reduce(0, +), now: rest.map(\.now).reduce(0, +))
			}
		}
		if scene == .changed, !answered.contains("2026-09-30") { found.revised = [InterestRevision(end: "2026-09-30", recorded: 3_011, now: 2_874)] }
		return found
	}

	private static let unpaidID = "unpaid"
	static let unpaidDate = "2026-10-12"
	private static let typedUnpaid: Int64 = 9_000

	private static var unpaidEntry: InterestEntry {
		InterestEntry(
			accountId: "carloan", start: unpaidDate, end: unpaidDate, isLoan: true, amount: typedUnpaid, rates: [], noRate: nil, candidate: nil, reconciledPast: nil, unpaidId: unpaidID
		)
	}

	private static var loansOctober: InterestEntry {
		var october = entry(months[5])
		(october.accountId, october.isLoan, october.amount) = ("carloan", true, 6_707)
		(october.rates[0].rateE8, october.rates[0].basis) = (7_250_000, .interestRate)
		return october
	}

	/// The days of October in the stretch the typed entry is in.
	private static var octoberInStretch: InterestEntry {
		var october = loansOctober
		(october.start, october.amount) = (unpaidDate, 3_796)
		october.rates[0].start = unpaidDate
		return october
	}

	private func loan(_ scene: Scene, owed: Int64, answered: Set<String>) -> AccountInterest {
		let isAnswered = answered.contains("question")
		func open(_ entries: [InterestEntry]) -> [InterestEntry] { entries.filter { !answered.contains($0.unpaidId ?? $0.end) } }
		var found = Self.interest(home: .loan)
		found.isOn = true
		found.rate = Self.rate([.notCharged, .stopped].contains(scene) ? 0 : 7_250_000, .interestRate, from: nil)
		var loan = LoanInterest(owed: owed, overpaid: nil, withInterest: owed + scene.builtSince, notPaying: nil, question: nil, wholePayment: nil)
		switch scene {
		case .overpaid: loan = LoanInterest(owed: 0, overpaid: 5_000, withInterest: nil, notPaying: nil, question: nil, wholePayment: nil)
		case .notPaying: loan.notPaying = LoanNotPaying(since: "2026-06-01", added: 24_618, chargedOnAdded: .from(date: "2027-06-01"))
		case .notCharged:
			loan.withInterest = nil
			loan.notPaying = LoanNotPaying(since: "2026-06-01", added: 0, chargedOnAdded: .notYet)
			found.nextRate = Self.rate(7_250_000, .interestRate, from: "2027-01-01")
		case .stopped: loan.notPaying = LoanNotPaying(since: "2026-11-04", added: 0, chargedOnAdded: .notYet)
		case .stillPaying: loan.question = isAnswered ? nil : .stillPaying(lastPaid: "2026-07-28")
		case .payingAgain:
			loan.notPaying = LoanNotPaying(since: "2026-06-01", added: 24_618, chargedOnAdded: .notYet)
			loan.question = isAnswered ? nil : .payingAgain(date: "2026-11-05", amount: 41_200)
		case .whole: loan.wholePayment = isAnswered ? nil : payment.map { LoanWholePayment(transactionId: $0, date: "2026-10-12", amount: 41_200, interest: Self.wholeInterest) }
		case .partlyPaid, .allPaid:
			var october = Self.loansOctober
			let paid: Int64 = scene == .allPaid ? 6_707 : 2_459
			october.mayBePaid = InterestMayBePaid(paid: paid, left: 6_707 - paid)
			found.waiting = open([october])
			loan.notPaying = LoanNotPaying(since: "2026-06-01", added: 24_618, chargedOnAdded: .notYet)
		case .unpaidWaiting:
			found.waiting = open([Self.unpaidEntry, Self.octoberInStretch])
			if !found.waiting.isEmpty {
				found.canAdd = InterestAdded(entries: UInt32(found.waiting.count), months: 1, month: "2026-10-31", unpaidOn: found.waiting.filter { $0.unpaidId != nil }.map(\.end))
			}
		case .unpaidMayBeThere, .unpaidReconciledPast, .unpaidPartlyPaid:
			var typed = Self.unpaidEntry
			switch scene {
			case .unpaidMayBeThere: typed.candidate = InterestCandidate(transactionId: "carloan-charge", payee: "Harbor Credit Union", amount: 9_000, date: "2026-10-14")
			case .unpaidReconciledPast: typed.reconciledPast = "2026-11-04"
			default: typed.mayBePaid = InterestMayBePaid(paid: 2_106, left: 6_894)
			}
			found.waiting = open([typed])
		case .unpaidChanged:
			if !answered.contains(Self.unpaidID) { found.revised = [InterestRevision(end: Self.unpaidDate, recorded: 9_000, now: 8_500, unpaidId: Self.unpaidID)] }
		default: break
		}
		found.loan = loan
		return found
	}

	private static let none = InterestAdded(entries: 0, months: 0, month: nil)

	private static func interest(home: InterestHome) -> AccountInterest {
		AccountInterest(home: home, isOn: false, rate: nil, nextRate: nil, finding: nil, waiting: [], canAdd: none, revised: [], comparison: nil, savings: nil, loan: nil)
	}

	private static func rate(_ rateE8: Int64, _ basis: InterestBasis, from: String?, until: String? = nil) -> InterestRate {
		InterestRate(from: from, until: until, rateE8: rateE8, basis: basis, forgivesUnpaid: false)
	}

	private static func entry(_ month: (start: String, end: String, amount: Int64)) -> InterestEntry {
		InterestEntry(
			accountId: "savings", start: month.start, end: month.end, isLoan: false, amount: month.amount,
			rates: [InterestRateDays(rateE8: 4_400_000, basis: .apy, start: month.start, end: month.end)], noRate: nil, candidate: nil, reconciledPast: nil
		)
	}
}
#endif
