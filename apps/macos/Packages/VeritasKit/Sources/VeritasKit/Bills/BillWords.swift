import Foundation
import VeritasCore

/// How a bill's schedule reads: "Monthly on the 1st", "Every 2 weeks".
public enum BillWords {
	/// docs/finance/bills.md BL-5 rule 13: a typed deposit links only when it matches the schedule's
	/// payee, account, date and amount, and the ones we add always carry the link.
	public static func countedTwice(_ bill: BillSummary) -> String {
		let paycheck = bill.filing == .paycheck
		let noun = paycheck ? "paycheck" : "deposit"
		switch bill.accountProblem {
		case .notChosen:
			return "This \(noun) has no account to go into. Until you choose one for Into, the forecast leaves it out, and we can't add it or record it as received."
		case let problem? where problem == .otherClosed || problem == .otherDeleted:
			return "This \(noun) comes from an account that\(problem == .otherClosed ? "'s closed" : " was deleted"), so we won't add it or record it as received until you choose an open one for From. The forecast still expects the \(noun), so end it if it's stopped coming."
		case let problem?:
			return "This \(noun)'s account \(problem == .closed ? "is closed" : "was deleted"), so we can't add it or record it as received until you choose an open one for Into. The forecast still expects the \(noun), so one you type into another account is counted twice until you choose that account here."
		case nil:
			break
		}
		if bill.autoPost {
			return "\(paycheck ? "This paycheck" : "This deposit") is auto-added on its date at the scheduled amount. If a different amount arrives, change the one already added."
		}
		let (money, it) = paycheck ? ("this paycheck", "this paycheck") : ("this money", "this one")
		return "Use Mark Received when \(money) arrives. A deposit you type in yourself counts twice in the forecast unless we can match it to \(it)."
	}

	/// Under the Mark Received notice: what BL-5 rule 13 matches a typed deposit on.
	public static func howWeMatch(_ bill: BillSummary) -> String? {
		guard bill.accountProblem == nil, !bill.autoPost else { return nil }
		let it = bill.filing == .paycheck ? "this paycheck" : "this one"
		return "We match a deposit you type in when its payer and account are the same as \(it)'s, its date is within 2 days, and its amount is the same, within 7.5% of an about amount, or inside a range."
	}
	public static let how = "How?"

	/// docs/finance/bills.md BL-6 rule 11: what saving `editing` does to the dates that passed while a
	/// closed or deleted account stopped the bill. Nil when it doesn't replace that account.
	public static func replacesShutAccount(_ bill: BillSummary, with editing: BillEditing) -> String? {
		let date = editing.draft.date
		guard bill.state == .active, bill.status == .missed, date == bill.draft?.date else { return nil }
		let repeats = if case .repeat = date { true } else { false }
		let receives = BillsModel.receives(bill.scheduledAmount)
		let isFrom: Bool
		switch bill.accountProblem {
		case .otherClosed, .otherDeleted: isFrom = receives
		case .closed, .deleted: isFrom = !receives
		case .notChosen, nil: return nil
		}
		let shut: KeyPath<BillParties, BillParty?> = isFrom ? \.from : \.to
		guard editing.parties[keyPath: shut] != editing.opened[keyPath: shut] else { return nil }
		guard repeats else {
			let choice = "\u{201C}\(youMark(bill.isIncome ? .getPaid : .paySomeone))\u{201D}"
			return "Its date has already passed, so we won't add it ourselves. When you save, it switches to \(choice) and waits\(bill.isIncome ? "" : ", unpaid,") until you do."
		}
		let next = "When you save, the next date moves to the first one from today, and we won't add the dates before it"
		let last = bill.isIncome
			? "If no dates are left, it moves to the last one, and if that money hasn't come in, it waits until you mark it received."
			: "If no dates are left, it moves to the last one, and if that's unpaid, it waits until you mark it paid."
		switch bill.flow {
		case .in: return "\(next). If any of that money did arrive, type it into the register. \(last)"
		case .out: return "\(next), so they come off Left to pay. If you paid any of them, type them into the register. \(last)"
		case .move: return "\(next). If you made any of those moves, type them into the register. \(last)"
		}
	}

	public static func schedule(_ date: BillDate) -> String {
		switch date {
		case .once(let date): return "Once, \(day(date))"
		case .repeat(let rule): return repeating(rule)
		}
	}

	/// A bill's whole schedule in one phrase, for a rule's date condition:
	/// "monthly on the 31st, from Jan 31, 2026, 24 times, a weekend date moves to the Friday before".
	public static func sentence(_ date: BillDate) -> String {
		switch date {
		case .once(let date):
			return "once, \(long(date))"
		case .repeat(let rule):
			let schedule = repeating(rule)
			var parts = ["\(schedule.prefix(1).lowercased())\(schedule.dropFirst())", "from \(long(rule.start))"]
			switch rule.end {
			case .never: break
			case .afterOccurrences(let count): parts.append(count == 1 ? "once" : "\(count) times")
			case .onDate(let date): parts.append("until \(long(date))")
			}
			switch rule.weekend {
			case .fridayBefore: parts.append("a weekend date moves to the Friday before")
			case .mondayAfter: parts.append("a weekend date moves to the Monday after")
			case nil: break
			}
			return parts.joined(separator: ", ")
		}
	}

	/// The banner a budget opens with when bills are due within `days`.
	/// BL-1: distinct unpaid bills, earliest first, with no amounts.
	/// BL-7 rule 17: with a scheduled transaction among them, they are payments.
	public static func reminder(_ occurrences: [UpcomingBill], today: String, days: Int) -> String? {
		let bills = reminderBills(occurrences)
		guard let first = bills.first else { return nil }
		let when = first.status == .missed ? "was due \(day(first.date, today: today))" : "is due \(day(first.date, today: today))"
		let clause = "\(reminderName(first)) \(when)"
		guard bills.count > 1 else { return clause + "." }
		let others = bills.count - 1
		let end = CivilDate.date(today).flatMap { Calendar.current.civil.date(byAdding: .day, value: days, to: $0) }
			.map { day(CivilDate.text($0), today: today) } ?? today
		let noun = bills.dropFirst().contains { $0.filing == .scheduled } ? "payment" : "bill"
		return "\(clause), and \(others) other \(others == 1 ? "\(noun) is" : "\(noun)s are") due by \(end)."
	}

	/// Only money going out stays (BL-1 step 3.1); each bill keeps its earliest occurrence.
	static func reminderBills(_ occurrences: [UpcomingBill]) -> [UpcomingBill] {
		let unpaid = occurrences
			.filter { $0.flow == .out && $0.status != .paid && $0.status != .completed }
			.sorted { ($0.date, reminderName($0), $0.billId) < ($1.date, reminderName($1), $1.billId) }
		var seen = Set<String>()
		return unpaid.filter { seen.insert($0.billId).inserted }
	}

	static func reminderName(_ bill: UpcomingBill) -> String {
		bill.name ?? bill.payeeName ?? (bill.filing == .scheduled ? "A payment" : "A bill")
	}

	/// "Jan 31, 2026".
	static func long(_ date: String) -> String {
		DatePreferences.text(civil: date)
	}

	/// "Nov 12" for `2026-11-12`, and "Feb 29, 2028" for a date in a later
	/// year or more than twelve months away, so a far date never reads as a near one.
	public static func day(_ date: String) -> String {
		day(date, today: WorkspaceModel.today())
	}

	public static func day(_ date: String, today: String) -> String {
		guard let value = CivilDate.date(date), let now = CivilDate.date(today) else { return ReportPeriod.interval(date) }
		let calendar = Calendar.current.civil
		let yearAway = calendar.date(byAdding: .month, value: 12, to: now) ?? now
		if calendar.component(.year, from: value) > calendar.component(.year, from: now) || value > yearAway {
			return DatePreferences.text(civil: date)
		}
		return DatePreferences.format == .system ? ReportPeriod.interval(date) : DatePreferences.text(civil: date, withYear: false)
	}

	static func repeating(_ rule: BillRepeat) -> String {
		let every = rule.interval
		switch rule.frequency {
		case .daily: return every == 1 ? "Daily" : "Every \(every) days"
		case .weekly: return every == 1 ? "Weekly" : "Every \(every) weeks"
		case .yearly: return every == 1 ? "Yearly" : "Every \(every) years"
		case .monthly:
			let days = rule.patterns.isEmpty ? [ordinal(Int(rule.start.suffix(2)) ?? 1)] : rule.patterns.map { pattern($0).lowercasedLast }
			let list = ListFormatter.localizedString(byJoining: days)
			return every == 1 ? "Monthly on the \(list)" : "Every \(every) months on the \(list)"
		}
	}

	public static func pattern(_ pattern: BillRepeatPattern) -> String {
		switch pattern {
		case .day(let day): day == -1 ? "Last day" : ordinal(Int(day))
		case .weekday(let weekday, let nth): "\(nth == -1 ? "Last" : ordinal(Int(nth))) \(Self.weekday(weekday))"
		}
	}

	public static func weekday(_ weekday: BillWeekday) -> String {
		switch weekday {
		case .sunday: "Sunday"
		case .monday: "Monday"
		case .tuesday: "Tuesday"
		case .wednesday: "Wednesday"
		case .thursday: "Thursday"
		case .friday: "Friday"
		case .saturday: "Saturday"
		}
	}

	public static func ordinal(_ number: Int) -> String {
		let formatter = NumberFormatter()
		formatter.numberStyle = .ordinal
		return formatter.string(from: NSNumber(value: number)) ?? "\(number)"
	}

	public static func month(_ month: Month) -> String {
		Self.month(String(format: "%04d-%02d-01", month.year, month.month))
	}

	/// "November 2026" for any date in it.
	public static func month(_ date: String) -> String {
		Month(date: date)?.date().map { $0.formatted(.dateTime.month(.wide).year()) } ?? date
	}

	/// "about 90.00", "2,400.00 to 2,600.00": the magnitudes.
	public static func amount(_ amount: BillAmount, format: MoneyFormat) -> (qualifier: String?, figures: String) {
		switch amount.magnitudes {
		case .exact(let amount): (nil, format.amount(amount))
		case .about(let amount): ("about", format.amount(amount))
		case .between(let low, let high): (nil, "\(format.amount(low)) to \(format.amount(high))")
		}
	}

	/// A stated amount read aloud: "income about 2,400.00".
	public static func amountSpoken(_ amount: BillAmount, isIncome: Bool, format: MoneyFormat) -> String {
		let words = Self.amount(amount, format: format)
		return [isIncome ? "income" : nil, words.qualifier, words.figures].compactMap(\.self).joined(separator: " ")
	}

	/// "month" or "months", for "Every 2 months".
	public static func unit(_ frequency: BillFrequency, count: UInt32) -> String {
		let one = count == 1
		switch frequency {
		case .daily: return one ? "day" : "days"
		case .weekly: return one ? "week" : "weeks"
		case .monthly: return one ? "month" : "months"
		case .yearly: return one ? "year" : "years"
		}
	}

	public static func enterInterval(_ frequency: BillFrequency) -> String {
		"Enter a whole number of \(unit(frequency, count: 2)), such as 1 or 3."
	}

	public static let enterTimes = "Enter a whole number of times, such as 12."

	public static func state(_ state: BillState) -> String {
		switch state {
		case .active: "Active"
		case .paused: "Paused"
		case .ended: "Ended"
		}
	}

	/// A paid occurrence's status: "Paid", or "Received" for income.
	public static func paid(isIncome: Bool) -> String {
		isIncome ? "Received" : "Paid"
	}

	/// The pay popover's button: "Mark Paid", or "Mark Received" for income.
	public static func markPaid(isIncome: Bool) -> String {
		isIncome ? "Mark Received" : "Mark Paid"
	}

	/// The pay popover's date label: "Paid on" or "Received on".
	public static func paidOn(isIncome: Bool) -> String {
		isIncome ? "Received on" : "Paid on"
	}

	/// "Post for Nov 15": posts the occurrence on its own date, not today's.
	public static func postFor(_ date: String) -> String {
		"Post for \(day(date))"
	}

	/// Beside the editor's title when the bill matches or sets more than the
	/// editor shows (`BillSummary.customRule`). Saving keeps those parts.
	public static let customParts = "Some settings can't be edited here."

	/// Under We add it, what an estimated amount adds. Nil for an exact one.
	public static func estimate(_ kind: BillAmountKind, adds: String, isBill: Bool) -> String? {
		let correct = isBill ? "when the bill comes" : "once you know the real amount"
		return switch kind {
		case .exact: nil
		case .about: "We add \(adds), and you correct it \(correct)."
		case .between: "We add \(adds), the middle of the range, and you correct it \(correct)."
		}
	}

	// MARK: The editor's rows (docs/finance/bills.md BL-9)

	public static let whatHappens = "What happens"
	public static let pay = "Pay"
	public static let from = "From"
	public static let into = "Into"
	public static let to = "To"
	public static let yourAccounts = "Your accounts"
	public static let everyoneElse = "Everyone else"

	public static func happens(_ happens: BillHappens) -> String {
		switch happens {
		case .paySomeone: "Pay someone"
		case .getPaid: "Get paid"
		case .moveMoney: "Move money"
		}
	}

	/// The row that says who adds the transaction.
	public static func whenDue(_ filing: BillFiling, _ happens: BillHappens) -> String {
		if filing == .paycheck { return "On payday" }
		return happens == .getPaid ? "When it arrives" : "When it's due"
	}

	/// An upcoming card's foot says it too, in place of Mark Paid….
	public static let addsItself = "We add it"

	public static func youMark(_ happens: BillHappens) -> String {
		happens == .getPaid ? "You mark it received" : "You mark it paid"
	}

	public static let splitInterest = "Split Off the Interest…"
	public static let keepWhole = "Keep It Whole"

	public static func comesOffTheLoan(_ whole: String) -> String {
		"All \(whole) comes off the loan's balance."
	}

	/// What the form says before the interest is split off, one line each (BL-9 rule 13).
	public static func splitLines(_ split: BillSplitOffer, format: MoneyFormat) -> [String] {
		let next = split.next.map { next in
			let interest = "\(format.amount(next.interest)) interest", principal = "\(format.amount(next.principal)) principal"
			let parts = next.escrow == 0 ? "\(interest) and \(principal)" : "\(interest), \(format.amount(next.escrow)) escrow and \(principal)"
			return "Next payment: \(parts)."
		}
		return [next, split.asks ? "Mark Paid will ask for the interest the first time." : nil, "Payments already recorded aren't split."].compactMap(\.self)
	}

	// MARK: The Bills page (BL-6)

	/// "Left to pay by Dec 31".
	public static func leftToPay(through: String) -> String {
		"Left to pay by \(day(through))"
	}

	/// "Paid in December".
	public static func paidIn(month: String) -> String {
		"Paid in \(monthName(month))"
	}

	/// The lane under it, which also holds money received (BL-6 rule 7).
	public static func paidLane(_ cards: [PaidBillCard], month: String) -> String {
		let received = cards.contains { $0.flow != .out }
		if received, cards.contains(where: { $0.flow == .out }) { return "Paid and received in \(monthName(month))" }
		return received ? "Received in \(monthName(month))" : paidIn(month: month)
	}

	/// "Still coming in by Dec 31".
	public static func comingIn(through: String) -> String {
		"Still coming in by \(day(through))"
	}

	public static let needsYou = "Needs you"
	public static let comingUp = "Coming up"
	public static let paused = "Paused"
	public static let ended = "Ended"

	/// "December" for `2026-12`.
	public static func monthName(_ month: String) -> String {
		Month(date: month + "-01")?.date().map { $0.formatted(.dateTime.month(.wide)) } ?? month
	}

	/// A figure's words: "about" before an estimate, one amount or a range,
	/// and how many have no amount: bills, paychecks and scheduled transactions
	/// alike (BL-6 rule 5). A figure of only those has no figures.
	public static func figure(_ figure: BillFigure, format: MoneyFormat) -> (qualifier: String?, figures: String?, note: String?) {
		let count = Int(figure.noAmountCount)
		let empty = count > 0 && figure.low == 0 && figure.high == 0
		let figures = empty ? nil : figure.low == figure.high ? format.amount(figure.low) : "\(format.amount(figure.low)) to \(format.amount(figure.high))"
		let unknown = "\(count) with no amount"
		let note: String? = switch (count, empty) {
		case (0, _): nil
		case (_, true): unknown
		default: "plus \(unknown)"
		}
		return (figures != nil && figure.about ? "about" : nil, figures, note)
	}

	/// A range's two ends, so a card can break "2,400.00 to" from "2,600.00"
	/// rather than cut either. `nil` for a single figure or no amount.
	public static func rangeEnds(_ figure: BillFigure, format: MoneyFormat) -> (low: String, high: String)? {
		guard figure.low != figure.high, self.figure(figure, format: format).figures != nil else { return nil }
		return ("\(format.amount(figure.low)) to", format.amount(figure.high))
	}

	/// The words that read a figure aloud.
	public static func spoken(_ figure: BillFigure, format: MoneyFormat) -> String {
		let words = Self.figure(figure, format: format)
		return [words.qualifier, words.figures, words.note].compactMap(\.self).joined(separator: " ")
	}

	/// A card's amount for a bill that has none, led by its state: "Missed, no amount".
	public static func noAmount(_ state: String?) -> String {
		guard let state else { return "No amount" }
		return "\(state.prefix(1).uppercased())\(state.dropFirst()), no amount"
	}

	/// A card's amount read aloud with its state: "about 90.00 missed", or "Missed, no amount".
	public static func cardSpoken(_ figure: BillFigure, state: String?, format: MoneyFormat) -> String {
		let words = Self.figure(figure, format: format)
		guard let figures = words.figures else { return noAmount(state) }
		return [words.qualifier, figures, state].compactMap(\.self).joined(separator: " ")
	}

	/// "Mark Car loan paid", or "received" for money coming in.
	public static func payTitle(_ name: String, isIncome: Bool) -> String {
		"Mark \(name) \(isIncome ? "received" : "paid")"
	}

	/// The card's button: "Mark Paid…" or "Mark Received…".
	public static func markPaidEllipsis(isIncome: Bool) -> String {
		markPaid(isIncome: isIncome) + "…"
	}

	// MARK: Paying part of a bill, and one odd amount (docs/finance/loans.md LN-5)

	/// Under Amount, when the payment doesn't cover the date.
	public static func theOther(_ amount: String) -> String { "The other \(amount)" }
	public static func rest(_ rest: BillRest, isIncome: Bool) -> String {
		switch rest {
		case .stillDue: isIncome ? "Still coming" : "Still due"
		case .thatsAll: "That's all"
		}
	}

	/// "Pays Jan 10 and Feb 10", under the amount.
	public static func pays(_ dates: [String], isIncome: Bool, today: String) -> String? {
		guard !dates.isEmpty else { return nil }
		let list = ListFormatter.localizedString(byJoining: dates.map { day($0, today: today) })
		return "\(isIncome ? "Covers" : "Pays") \(list)"
	}

	/// "900.00 of 1,500.00 paid".
	public static func partPaid(_ part: BillPartPaid, isIncome: Bool, format: MoneyFormat) -> String {
		"\(format.amount(part.paid)) of \(spoken(part.amount, format: format)) \(isIncome ? "received" : "paid")"
	}

	/// What a card says under its dates: how much is paid, the usual amount, or what it was last paid with.
	/// A payment goes to the oldest date first, so a card with more than one names it.
	public static func note(_ card: BillCard, today: String, format: MoneyFormat) -> String? {
		if let part = card.partPaid {
			let holdsMore = !card.laterDates.isEmpty || card.missedCount + (card.dueToday ? 1 : 0) > 1
			guard holdsMore else { return partPaid(part, isIncome: card.receives, format: format) }
			return "\(card.receives ? "Received" : "Paid") \(format.amount(part.paid)) toward \(day(card.date, today: today))"
		}
		if case .amount(let last)? = card.wait { return "Last paid \(format.amount(last))" }
		return card.usual.map { "Usually \(spoken($0, format: format))" }
	}

	public static let skipTheRest = "Skip the Rest"
	public static func skip(_ card: BillCard) -> String { card.partPaid == nil ? skipOnce : skipTheRest }
	public static func changeAmount(for date: String) -> String { "Change Amount for \(day(date))…" }
	public static func amountTitle(_ name: String, on date: String) -> String { "\(name) on \(day(date))" }

	/// Under a new row of a bank file that could pay a bill.
	public static func offer(_ offer: ImportBillOffer, isIncome: Bool) -> String {
		let name = offer.name ?? unnamedInSentence(isIncome ? .paycheck : .bill)
		return offer.short == nil ? "\(payTitle(name, isIncome: isIncome)) for \(day(offer.date))" : "Put toward \(name) for \(day(offer.date))"
	}

	// MARK: A bill with lines, or one that pays a loan (LN-3, LN-16)

	public static let split = "Split"
	public static let splitEllipsis = "Split…"
	public static let addSplitLine = "Add Split Line"
	public static let theRest = "the rest"
	public static let makeThisTheRest = "Make This the Rest"
	public static let removeLine = "Remove Line"
	public static let principal = "Principal"
	public static let chooseEnvelope = "Choose an envelope."
	public static let about = "about"
	public static let itsShare = "Its share"
	public static let howMuchIsInterest = "How much is principal, and how much is interest?"
	public static let endBill = "End Bill"

	public static func part(_ part: LoanPaymentPart?) -> String {
		switch part {
		case .interest?: "Interest"
		case .escrow?: "Escrow"
		case .fees?: "Fees"
		case nil: principal
		}
	}

	public static func staysSpending(_ loan: String) -> String { "Earlier payments stay as spending, so they don't lower \(loan)'s balance." }
	public static func becomesSpending(_ loan: String) -> String { "From now on, its payments count as spending and won't lower \(loan)'s balance." }
	public static func lastEscrow(whenPaid amount: String) -> String { "Last time's, when you paid \(amount)" }
	public static let firstEscrow = "Enter what your statement shows, or 0 if there isn't any."
	/// "Budget 353.83 in Loan principal", "Budget the principal in Loan principal", or "Budget each loan's principal in Car loan and Mortgage".
	public static func budget(_ principal: [PrincipalToBudget], format: MoneyFormat) -> String {
		if principal.count > 1, principal.allSatisfy({ $0.amount == nil }) {
			return "Budget each loan's principal in \(listed(principal.map(\.envelope)))"
		}
		return "Budget \(listed(principal.map { "\($0.amount.map(format.amount) ?? "the principal") in \($0.envelope)" }))"
	}
	/// "Car loan, Mortgage and Student loan", with no comma before "and".
	private static func listed(_ items: [String]) -> String {
		guard let last = items.last, items.count > 1 else { return items.first ?? "" }
		return "\(items.dropLast().joined(separator: ", ")) and \(last)"
	}
	public static func whichTransaction(in loan: String) -> String { "Which transaction in \(loan) is this payment?" }
	public static let chooseTransaction = "Choose a transaction"
	public static let noneOfThese = "None of these, add a new one"

	/// A payment that can't be saved until its other side is chosen.
	public static func chooseTransaction(in loan: String) -> String { "Choose a transaction in \(loan), or add a new one." }

	/// "Choose an envelope for the interest.", or "Choose envelopes for the interest, the escrow and the fees."
	static func chooseEnvelopes(for parts: [LoanPaymentPart?]) -> String {
		"Choose \(parts.count == 1 ? "an envelope" : "envelopes") for \(listed(parts.map { "the \(part($0).lowercased())" }))."
	}

	static func linesComeToMore(_ amount: String, isIncome: Bool) -> String {
		"The lines come to \(amount) more than the amount \(isIncome ? "received" : "paid"), so change the amount or the lines."
	}

	/// The toast when To Budget couldn't give the principal all of it.
	public static func markedPaid(_ name: String, short funding: [PrincipalFunding], format: MoneyFormat) -> String {
		guard funding.contains(where: { $0.budgeted != 0 }) else {
			return "Marked \(name) paid. To Budget had nothing left for \(ListFormatter.localizedString(byJoining: funding.map(\.categoryName)))."
		}
		if let only = funding.first, funding.count == 1 {
			return "Marked \(name) paid and budgeted \(format.amount(only.budgeted)) of \(format.amount(only.asked)), all To Budget had"
		}
		let each = funding.map { "\($0.budgeted == 0 ? "none" : format.amount($0.budgeted)) of \(format.amount($0.asked)) in \($0.categoryName)" }
		return "Marked \(name) paid and budgeted all To Budget had: \(ListFormatter.localizedString(byJoining: each))"
	}

	/// A split line read aloud: "Phone, the rest, 80.00".
	public static func splitLine(_ parts: [String?]) -> String { parts.compactMap(\.self).joined(separator: ", ") }

	/// The word beside an active card's amount (BL-6 rule 7). A card holding
	/// missed dates and today's says "due", which is true of all of it. A
	/// bill we add says "due" too: its foot says we add it.
	public static func cardWord(_ card: BillCard) -> String {
		if card.wait == .paidOff { return "owed" }
		if card.partPaid != nil, card.status != .missed { return card.receives ? "still coming" : "still due" }
		return switch card.status {
		case .missed: card.dueToday ? "due" : "missed"
		case .due: card.receives ? "expected today" : "due today"
		default: card.receives ? "expected" : "due"
		}
	}

	/// A card's date line: "Wed, Dec 30", "Dec 25" for today's date (the word
	/// already says today), "Dec 22" for one missed date, "3 missed since Dec 3",
	/// and ", plus today's" when today's date is on the card too.
	public static func cardDate(_ card: BillCard, today: String) -> String {
		if let paidOff = card.paidOffOn { return "Paid off \(day(paidOff, today: today))" }
		let first = day(card.date, today: today)
		let missed: String? = switch card.missedCount {
		case 0: nil
		case 1: first
		default: "\(card.missedCount) missed since \(first)"
		}
		guard let missed else { return card.status == .due ? first : weekdayDay(card.date, today: today) }
		return card.dueToday ? "\(missed), plus today's" : missed
	}

	/// The card's unpaid dates after its own, through the horizon, which Left
	/// to pay counts too: "Also due Dec 31" ("Also expected" for money in) on a
	/// card that needs you, else "Then Dec 24 and Dec 31".
	public static func laterDates(_ card: BillCard, today: String) -> String? {
		guard !card.laterDates.isEmpty else { return nil }
		let days = card.laterDates.map { day($0, today: today) }
		let list = ListFormatter.localizedString(byJoining: days)
		guard card.missedCount > 0 || card.dueToday else { return "Then \(list)" }
		return card.receives ? "Also expected \(list)" : "Also due \(list)"
	}

	/// "Wed, Nov 18" within the next week, else the plain day.
	static func weekdayDay(_ date: String, today: String) -> String {
		guard let value = CivilDate.date(date), let now = CivilDate.date(today),
			let week = Calendar.current.civil.date(byAdding: .day, value: 7, to: now), value > now, value < week
		else { return day(date, today: today) }
		return "\(value.formatted(.dateTime.weekday(.abbreviated))), \(day(date, today: today))"
	}

	/// A paid card's line: "Dec 1", or "2 payments, last Dec 17" ("deposits" for money received).
	public static func paidDate(_ card: PaidBillCard, today: String) -> String {
		let last = day(card.lastDate, today: today)
		guard card.count > 1 else { return last }
		return "\(card.count) \(card.flow == .out ? "payments" : "deposits"), last \(last)"
	}

	/// A paid card's foot: what its date still needs, "Next Jan 1", or what became of the bill.
	public static func paidFoot(_ card: PaidBillCard, today: String, format: MoneyFormat) -> String? {
		if let left = card.stillDue { return "\(spoken(left, format: format)) \(card.flow == .out ? "still due" : "still coming")" }
		return switch card.state {
		case nil: deletedFoot
		case .paused: "Paused"
		case .ended: "Ended"
		case .active: card.nextDate.map { "Next \(day($0, today: today))" }
		}
	}

	// MARK: Filing (BL-7)

	public static let fileAs = "File As"

	public static func unnamed(_ filing: BillFiling) -> String {
		switch filing {
		case .bill: "Unnamed bill"
		case .paycheck: "Unnamed paycheck"
		case .scheduled: "Unnamed transaction"
		}
	}

	/// Stands in for the name inside a sentence: "Ended the bill", "Delete the paycheck?".
	public static func unnamedInSentence(_ filing: BillFiling) -> String {
		switch filing {
		case .bill: "the bill"
		case .paycheck: "the paycheck"
		case .scheduled: "the scheduled transaction"
		}
	}

	public static let deleteEllipsis = "Delete…"
	public static func confirmDelete(_ name: String) -> String { "Delete \(name)?" }
	public static let deleteMessage = "This removes its unpaid dates and keeps every transaction it already added."
	/// Under a paid card or a calendar day whose schedule was deleted, whatever it was filed as.
	public static let deletedFoot = "Deleted"
	public static func delete(_ filing: BillFiling) -> String {
		switch filing {
		case .bill: "Delete Bill"
		case .paycheck: "Delete Paycheck"
		case .scheduled: "Delete Scheduled Transaction"
		}
	}
	public static func deleted(_ name: String) -> String { "Deleted \(name)" }
	public static func ended(_ name: String) -> String { "Ended \(name)" }
	public static func posted(_ name: String) -> String { "Posted \(name)" }
	public static func markedPaid(_ name: String, isIncome: Bool) -> String { "Marked \(name) \(isIncome ? "received" : "paid")" }

	/// The date Mark Paid was opened for has since been paid, skipped or changed.
	public static func dateMovedOn(_ date: String) -> String { "\(day(date)) changed since you opened this, so we didn't add anything." }
	public static func payDateMovedOn(_ date: String, isIncome: Bool) -> String {
		"\(dateMovedOn(date)) Close this and open \(markPaid(isIncome: isIncome)) again for the next date."
	}

	public static func filing(_ filing: BillFiling) -> String {
		switch filing {
		case .bill: "Bill"
		case .paycheck: "Paycheck"
		case .scheduled: "Scheduled transaction"
		}
	}

	/// The button and the palette's command, title case.
	public static func new(_ filing: BillFiling) -> String {
		switch filing {
		case .bill: "New Bill"
		case .paycheck: "New Paycheck"
		case .scheduled: "New Scheduled Transaction"
		}
	}

	/// The editor's title for one that isn't saved yet.
	public static func newTitle(_ filing: BillFiling) -> String {
		switch filing {
		case .bill: "New bill"
		case .paycheck: "New paycheck"
		case .scheduled: "New scheduled transaction"
		}
	}

	public static func editTitle(_ filing: BillFiling) -> String {
		switch filing {
		case .bill: "Edit bill"
		case .paycheck: "Edit paycheck"
		case .scheduled: "Edit scheduled transaction"
		}
	}

	public static func open(_ filing: BillFiling) -> String {
		switch filing {
		case .bill: "Open Bill"
		case .paycheck: "Open Paycheck"
		case .scheduled: "Open Scheduled Transaction"
		}
	}

	/// The undo toast once one is filed somewhere else. Every re-filing changes its page (BL-7 rule 4), so it says which.
	public static func moved(_ name: String, to filing: BillFiling) -> String {
		"Moved \(name) to \(filing.page.title)"
	}

	/// The editor's "Next" row. Each date's own spaces don't break, so a line ends only between dates.
	public static func nextDates(_ dates: [String]) -> String {
		dates.map { day($0).replacingOccurrences(of: " ", with: "\u{00A0}") }.joined(separator: "\u{00A0}· ")
	}

	public static let extraSettings = "Extra Conditions and Actions"

	/// On the card of a move filed as a bill (BL-7 rule 4).
	public static let notInLeftToPay = "Not in Left to pay"

	/// The part of Left to pay on the Automations page, under the figure (BL-7 rules 10 and 13). Nil when there is none.
	public static func scheduledInLeft(_ part: ScheduledPart, format: MoneyFormat) -> String? {
		guard let text = scheduledPart(part, format: format) else { return nil }
		return part.missedCount > 0 ? "\(text), \(part.missedCount) missed" : text
	}

	/// The part of Still coming in on the Automations page.
	public static func scheduledInComing(_ part: ScheduledPart, format: MoneyFormat) -> String? {
		scheduledPart(part, format: format)
	}

	public static func scheduledInPaid(_ part: ScheduledPaid, format: MoneyFormat) -> String? {
		guard part.count > 0 else { return nil }
		return "\(format.amount(part.amount)) in \(scheduledCount(part.count))"
	}

	/// "about 48.00 in 2 scheduled transactions": small type under a figure in a column as narrow as 200 pt.
	private static func scheduledPart(_ part: ScheduledPart, format: MoneyFormat) -> String? {
		guard part.count > 0 else { return nil }
		let words = figure(part.figure, format: format)
		guard let figures = words.figures else { return "\(scheduledCount(part.count)) with no amount" }
		let total = "\([words.qualifier, figures].compactMap(\.self).joined(separator: " ")) in \(scheduledCount(part.count))"
		return part.noAmountDates > 0 ? "\(total), \(part.noAmountDates) with no amount" : total
	}

	private static func scheduledCount(_ count: UInt32) -> String {
		count == 1 ? "1 scheduled transaction" : "\(count) scheduled transactions"
	}

	/// What VoiceOver calls the three figures together.
	public static let summary = "Totals"
	public static let paychecks = "Paychecks"
	public static let endedPaychecks = "Ended paychecks"
	public static let finished = "Finished"
	public static let noDate = "No date set"

	/// An ended bill's or paycheck's line, and a finished scheduled transaction's (BL-7 rule 15).
	public static func finish(_ bill: BillSummary, format: MoneyFormat, today: String) -> String {
		let last = bill.lastDate.map { day($0, today: today) }
		let amount = bill.lastAmount.map { format.amount(abs($0)) }
		let ended = bill.finish == .ended
		guard let last, let amount else {
			if !ended { return "Completed" }
			return bill.filing == .scheduled && !bill.hasPosted ? "Ended, never posted" : "Ended"
		}
		switch bill.filing {
		case .scheduled: return ended ? "Ended, last posted \(amount) on \(last)" : "Posted \(amount) on \(last)"
		case .paycheck: return ended ? "Ended, last received \(amount) on \(last)" : "Received \(amount) on \(last)"
		case .bill: return ended ? "Ended, last paid \(amount) on \(last)" : "Paid \(amount) on \(last)"
		}
	}

	/// The Automations row's second line: where it goes, when, and whether the Bills page counts it.
	/// A missed row's money already says "missed", so its date line doesn't repeat it.
	public static func automationLine(_ card: BillCard, route: String?, repeats: String?, today: String, format: MoneyFormat) -> String {
		let when = cardDate(card, today: today)
		let repeats = repeats.map { "\($0.prefix(1).lowercased())\($0.dropFirst())" }
		return [route, card.missedCount > 0 ? when : [when, repeats].compactMap(\.self).joined(separator: ", "), note(card, today: today, format: format), card.inLeftToPay ? "counts in Left to pay" : nil]
			.compactMap(\.self).joined(separator: " · ")
	}

	/// Posts it dated today, on both pages.
	public static let postToday = "Post Today"
	/// Skips the next date, on both pages.
	public static let skipOnce = "Skip Once"

	/// A notice's button to the page it's about.
	public static func show(_ page: Screen) -> String { "Show \(page.title)" }

	public static let billsExplainer = "A bill is money that leaves your accounts on a repeat, like rent. Mark it paid and we add the transaction."
	public static let calendarExplainer = "Payments and deposits show on the day the money moved, not always the day it was due."
	public static let automationsExplainer = "A scheduled transaction is one you set up ahead of time, like a one-off payment or a weekly move to savings."

	// MARK: The month calendar (BL-8)

	public static let today = "Today"
	public static let previousMonth = "Previous Month"
	public static let nextMonth = "Next Month"
	public static let nothingThisMonth = "Nothing this month."
	public static let nothingThisDay = "Nothing on this day."
	public static let newBillThisDay = "New Bill on This Day"

	/// "Tuesday, December 1", with the year when it isn't this one.
	public static func longDay(_ date: String, today: String) -> String {
		guard let value = CivilDate.date(date) else { return date }
		let style = Date.FormatStyle.dateTime.weekday(.wide).month(.wide).day()
		return value.formatted(date.prefix(4) == today.prefix(4) ? style : style.year())
	}

	/// The word for one entry's state. Missed means nothing is recorded for the date, never that the money didn't move (BL-8 rule 10).
	public static func calendarState(_ entry: CalendarEntry) -> String {
		if entry.partPaid != nil { return entry.receives ? "still coming" : "still due" }
		return switch entry.state {
		case .missed: "missed"
		case .due: entry.receives ? "expected today" : "due today"
		case .upcoming: entry.receives ? "expected" : "due"
		case .paid: "paid"
		case .received: "received"
		case .paused: "paused"
		}
	}

	/// The entry's card, under its amount.
	public static func calendarDetail(_ entry: CalendarEntry, format: MoneyFormat) -> String? {
		if let part = entry.partPaid { return partPaid(part, isIncome: entry.receives, format: format) }
		if entry.deleted { return deletedFoot }
		if entry.enteredAhead { return "Entered with a date after today" }
		if entry.paymentCount > 1 { return "\(entry.paymentCount) \(entry.state == .received ? "deposits" : "payments")" }
		return entry.filing == .bill ? nil : filing(entry.filing)
	}

	/// The tooltip and VoiceOver's words for one entry: "Rent, 1,450.00, due".
	public static func calendarEntry(_ entry: CalendarEntry, format: MoneyFormat) -> String {
		let name = entry.shownName
		let amount = cardSpoken(entry.amount, state: calendarState(entry), format: format)
		return [name, amount, entry.filing == .bill ? nil : filing(entry.filing).lowercased()].compactMap(\.self).joined(separator: ", ")
	}

	/// A whole day read aloud, naming every entry whatever the cell has room for.
	public static func calendarDay(_ date: String, entries: [CalendarEntry], today: String) -> String {
		let day = longDay(date, today: today) + (date == today ? ", today" : "")
		guard !entries.isEmpty else { return "\(day), nothing" }
		let names = entries.map { "\($0.shownName), \(calendarState($0))" }.joined(separator: "; ")
		return "\(day), \(entries.count == 1 ? "1 item" : "\(entries.count) items"): \(names)"
	}

	public static func more(_ count: Int) -> String { "\(count) more" }

	/// The selected day's totals, each only when it isn't zero (BL-8 rule 8).
	public static func dayTotals(_ day: CalendarDay, format: MoneyFormat) -> [(label: String, figure: String)] {
		func text(_ figure: BillFigure) -> String? {
			figure.low == 0 && figure.high == 0 && figure.noAmountCount == 0 ? nil : spoken(figure, format: format)
		}
		func exact(_ amount: Int64) -> String? { amount == 0 ? nil : format.amount(amount) }
		return [("To pay", text(day.toPay)), ("Paid", exact(day.paid)), ("Coming in", text(day.comingIn)), ("Received", exact(day.received))]
			.compactMap { label, figure in figure.map { (label, $0) } }
	}

	/// The short repeat for a card's details line: "Monthly", "Twice a month".
	public static func short(_ date: BillDate) -> String {
		switch date {
		case .once: return "Once"
		case .repeat(let rule):
			let every = rule.interval
			switch rule.frequency {
			case .daily: return every == 1 ? "Daily" : "Every \(every) days"
			case .weekly: return every == 1 ? "Weekly" : "Every \(every) weeks"
			case .yearly: return every == 1 ? "Yearly" : "Every \(every) years"
			case .monthly:
				if every == 1 { return rule.patterns.count == 2 ? "Twice a month" : "Monthly" }
				return "Every \(every) months"
			}
		}
	}


	public static func status(_ status: BillStatus, isIncome: Bool) -> String {
		switch status {
		case .paid: paid(isIncome: isIncome)
		case .due: "Due"
		case .upcoming: "Upcoming"
		case .missed: "Missed"
		case .scheduled: "Scheduled"
		case .completed: "Completed"
		}
	}
}

private extension String {
	/// "last day" inside a list such as "3rd and last day".
	var lowercasedLast: String {
		hasPrefix("Last") ? "l" + dropFirst() : self
	}
}

public extension CalendarEntry {
	var shownName: String { name ?? payeeName ?? BillWords.unnamed(filing) }
}

extension BillFigure {
	/// A bill's stated amount as a figure, for a card that isn't counting
	/// occurrences: a paused or ended bill.
	public init(stated amount: BillAmount) {
		switch amount.magnitudes {
		case .exact(let amount): self.init(low: amount, high: amount, about: false, noAmountCount: 0)
		case .about(let amount): self.init(low: amount, high: amount, about: true, noAmountCount: 0)
		case .between(let low, let high): self.init(low: min(low, high), high: max(low, high), about: false, noAmountCount: 0)
		}
	}
}
