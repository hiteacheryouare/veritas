import Foundation
import VeritasCore

/// How a bill's schedule reads in the list: "1st of month", "Every 2 weeks".
public enum BillWords {
	/// Fred's wording, docs/finance/bills.md BL-5 rule 13.
	public static let countedTwice = "Mark the bill Received when the money arrives. A deposit you type in yourself isn't linked to the bill, so the forecast would count it twice."

	public static func schedule(_ date: BillDate) -> String {
		switch date {
		case .once(let date): return "Once, \(day(date))"
		case .repeat(let rule): return repeating(rule)
		}
	}

	/// A bill's whole schedule in one phrase, for a rule's date condition:
	/// "31st of month, from Jan 31, 2026, 24 times, a weekend date moves to the Friday before".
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
	public static func reminder(_ occurrences: [UpcomingBill], today: String, days: Int) -> String? {
		let bills = reminderBills(occurrences)
		guard let first = bills.first else { return nil }
		let when = first.status == .missed ? "was due \(day(first.date, today: today))" : "is due \(day(first.date, today: today))"
		let clause = "\(reminderName(first)) \(when)"
		guard bills.count > 1 else { return clause + "." }
		let others = bills.count - 1
		let end = CivilDate.date(today).flatMap { Calendar.current.civil.date(byAdding: .day, value: days, to: $0) }
			.map { day(CivilDate.text($0), today: today) } ?? today
		return "\(clause), and \(others) other \(others == 1 ? "bill is" : "bills are") due by \(end)."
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
		bill.name ?? bill.payeeName ?? "Bill"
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
			return every == 1 ? "\(list.prefix(1).uppercased())\(list.dropFirst()) of month" : "Every \(every) months, \(list)"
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

	/// Asked before Post today on an occurrence it won't pay, one after the
	/// bill's next (`UpcomingBill.paidTodayCounts`, contract v30).
	public static func postTodayConfirm(_ date: String, isIncome: Bool) -> String {
		isIncome
			? "This won't count as the \(day(date)) income. Post today anyway?"
			: "This won't pay the \(day(date)) bill. Post today anyway?"
	}

	/// Beside the editor's title when the bill matches or sets more than the
	/// editor shows (`BillSummary.customRule`). Saving keeps those parts.
	public static let customParts = "Some of this bill's settings can't be edited here."

	/// The editor's line under Auto-post for an estimated amount. Nil for an exact one.
	public static func estimate(_ kind: BillAmountKind) -> String? {
		switch kind {
		case .exact: nil
		case .about: "Auto-post adds a transaction for this amount."
		case .between: "Auto-post adds a transaction for the middle of the range."
		}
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
	/// and the bills with no amount. A figure of only those has no figures.
	public static func figure(_ figure: BillFigure, format: MoneyFormat) -> (qualifier: String?, figures: String?, note: String?) {
		let count = Int(figure.noAmountCount)
		let empty = count > 0 && figure.low == 0 && figure.high == 0
		let figures = empty ? nil : figure.low == figure.high ? format.amount(figure.low) : "\(format.amount(figure.low)) to \(format.amount(figure.high))"
		let bills = count == 1 ? "1 bill with no amount" : "\(count) bills with no amount"
		let note: String? = switch (count, empty) {
		case (0, _): nil
		case (_, true): bills
		default: "plus \(bills)"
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

	/// In the pay popover when one payment clears more than one date: several
	/// missed, or one missed and today's. Only a payment dated today is sure
	/// to clear them all (BL-6 rule 8), so it says so.
	public static func clearsMissed(_ count: UInt32, dueToday: Bool, isIncome: Bool) -> String? {
		let dates: String
		switch count {
		case 0: return nil
		case 1:
			guard dueToday else { return nil }
			dates = "both dates"
		case 2: dates = "both missed dates"
		default: dates = "all \(count) missed dates"
		}
		return isIncome ? "Money received today clears \(dates)." : "A payment dated today clears \(dates)."
	}

	/// The word beside an active card's amount (BL-6 rule 7). A card holding
	/// missed dates and today's says "due", which is true of all of it. An
	/// auto-post bill says "due" too: its foot says it auto-posts.
	public static func cardWord(_ card: BillCard) -> String {
		switch card.status {
		case .missed: card.dueToday ? "due" : "missed"
		case .due: card.receives ? "expected today" : "due today"
		default: card.receives ? "expected" : "due"
		}
	}

	/// A card's date line: "Wed, Dec 30", "Dec 25" for today's date (the word
	/// already says today), "Dec 22" for one missed date, "3 missed since Dec 3",
	/// and ", plus today's" when today's date is on the card too.
	public static func cardDate(_ card: BillCard, today: String) -> String {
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

	/// A paid card's foot: "Next Jan 1", or what became of the bill.
	public static func paidFoot(_ card: PaidBillCard, today: String) -> String? {
		switch card.state {
		case nil: "Bill deleted"
		case .paused: "Paused"
		case .ended: "Ended"
		case .active: card.nextDate.map { "Next \(day($0, today: today))" }
		}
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

	/// An upcoming auto-post card's foot, in place of Mark Paid…, and lowercased
	/// as the word beside the amount on a timeline row, which has no foot.
	public static let addsItself = "Auto-posts"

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
