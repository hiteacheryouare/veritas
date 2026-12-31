import Foundation
import VeritasCore

/// Every word about interest (design/interest-words.md), and how its dates and rates read.
/// Every figure arrives from the core.
public struct InterestWords: Equatable, Sendable {
	public let format: MoneyFormat
	public let style: NumberStyle
	public let today: String

	public init(format: MoneyFormat, style: NumberStyle, today: String) {
		self.format = format
		self.style = style
		self.today = today
	}

	@MainActor
	public init(_ workspace: WorkspaceModel) {
		self.init(format: workspace.format, style: workspace.numberStyle, today: WorkspaceModel.today())
	}

	// MARK: Figures, rates and dates

	public func amount(_ amount: Int64) -> String { format.amount(amount) }
	public func about(_ amount: Int64) -> String { "\(Self.about) \(self.amount(amount))" }

	/// "4.40%".
	public func percent(_ rateE8: Int64) -> String { "\(interestRateText(rateE8: rateE8, style: style))%" }

	/// "4.40% APY", or "4.40%" for an interest rate.
	public func rate(_ rateE8: Int64, _ basis: InterestBasis) -> String {
		basis == .apy ? "\(percent(rateE8)) APY" : percent(rateE8)
	}

	public func spokenRate(_ rateE8: Int64, _ basis: InterestBasis) -> String {
		let number = interestRateText(rateE8: rateE8, style: style)
		return basis == .apy ? "\(number) percent APY" : "\(number) percent"
	}

	/// "Feb 1", with its year once the day alone could be mistaken for another year's.
	public func day(_ date: String) -> String { Self.day(date, today: today) }

	static func day(_ date: String, today: String) -> String {
		guard let day = CivilDate.date(date), let now = CivilDate.date(today) else { return date }
		let calendar = Calendar.current.civil
		let months = abs(calendar.dateComponents([.month], from: now, to: day).month ?? 0)
		let isAhead = calendar.component(.year, from: day) > calendar.component(.year, from: now)
		return DatePreferences.text(civil: date, withYear: months >= 11 || (isAhead && months >= 1))
	}

	public func full(_ date: String) -> String { DatePreferences.text(civil: date) }

	/// "Jan 1 to 31", which never breaks across lines, or "Dec 16 to Jan 15".
	public func days(_ start: String, _ end: String, withYear: Bool = false) -> String {
		func text(_ date: String, _ year: Bool) -> String { DatePreferences.text(civil: date, withYear: year) }
		if withYear {
			let sameYear = start.prefix(4) == end.prefix(4)
			return "\(text(start, !sameYear)) to \(text(end, true))"
		}
		let number = Int(end.suffix(2)).map { "\($0)" } ?? ""
		let opening = text(start, false)
		let first = Int(start.suffix(2)).map { "\($0)" } ?? ""
		let isShort = DatePreferences.format == .system && start.prefix(7) == end.prefix(7) && opening.hasSuffix(" \(first)")
		return isShort ? "\(opening) to \(number)".replacing(" ", with: "\u{a0}") : "\(opening) to \(text(end, false))"
	}

	/// "January 1 to 31", for VoiceOver.
	func spokenDays(_ start: String, _ end: String) -> String {
		func text(_ date: String) -> String { CivilDate.date(date)?.formatted(.dateTime.month(.wide).day()) ?? date }
		let isShort = start.prefix(7) == end.prefix(7) && text(start).hasSuffix(" \(Int(start.suffix(2)) ?? 0)")
		return "\(text(start)) to \(isShort ? "\(Int(end.suffix(2)) ?? 0)" : text(end))"
	}

	/// "January" for any day in it.
	public static func month(_ date: String) -> String { BillWords.monthName(String(date.prefix(7))) }

	/// "Jan 31", "Jan 31 and Feb 28", "Jan 31, Feb 28 and Mar 31".
	static func listed(_ items: [String]) -> String {
		guard let last = items.last, items.count > 1 else { return items.first ?? "" }
		return items.dropLast().joined(separator: ", ") + " and " + last
	}

	// MARK: An account's summary

	public static let about = "about"
	public static let interest = "Interest"
	/// The core's own words when a loan isn't as it was when its details opened.
	static let movedOn = "This loan changed while this was open, so we saved nothing. Check the new figures before you go ahead."
	public static let interestRate = "Interest rate"
	public static let addRate = "Add a Rate…"
	public static let findItNow = "Find It Now…"
	public static let isOff = "Interest is off"
	public static let balanceOwed = "Balance owed"
	public static let overpaid = "Overpaid"
	public static let includingInterest = "Including interest"
	public static let moveOffBudget = "Move Off Budget"
	public static let settings = "Interest Settings…"
	public static let loanDetailsMenu = "Loan Details…"

	public func askAgain(on date: String) -> String { "We'll ask again on \(day(date))" }
	public func nextRate(_ rate: InterestRate) -> String? {
		rate.from.map { "\(self.rate(rate.rateE8, rate.basis)) from \(day($0))" }
	}

	// MARK: Details

	public static let arrives = "Interest arrives"
	public static let onInterestDay = "On interest day"
	public static let onAddedInterest = "Interest on added interest"
	public static let cleared = "Cleared"
	public static let uncleared = "Uncleared"

	public static func arrives(day: UInt8, _ every: InterestArrives) -> String {
		switch every {
		case .everyThreeMonths: "Every 3 months on the \(day >= 31 ? "last day" : BillWords.ordinal(Int(day)))"
		case .everyMonth: day >= 31 ? "On the last day of each month" : "On the \(BillWords.ordinal(Int(day))) of each month"
		}
	}

	public static func posting(_ posting: InterestPosting) -> String { posting == .askMe ? "Ask me" : "Add it" }
	public static func estimate(_ comparison: InterestComparison) -> String { "\(month(comparison.end))'s estimate" }
	/// Nothing for 0, which is also what our own estimate says once it's cleared by hand.
	public func compared(_ comparison: InterestComparison) -> String? {
		if comparison.belowBanks == 0 { return nil }
		return "\(format.amount(abs(comparison.belowBanks))) \(comparison.belowBanks > 0 ? "lower" : "higher") than your bank's"
	}

	public func addedSince(_ date: String) -> String { "Interest added since \(day(date))" }
	public func charged(_ charged: LoanChargedOnAdded) -> String {
		switch charged {
		case .notYet: "Not yet"
		case .from(let date): "From \(day(date))"
		case .asAdded: "As it's added"
		}
	}

	// MARK: Rates

	public static let rate = "Rate"
	public static let from = "From"
	public static let notTheApr = "Not the APR, which includes fees"
	public static let forgives = "Interest a payment doesn't cover is forgiven"
	public static let allRates = "All Rates…"
	public static let ratesTitle = "Interest rates"
	public static let editRate = "Edit Rate…"
	public static let deleteRateMenu = "Delete Rate…"
	public static let deleteRate = "Delete Rate"
	public static let deleteLastTitle = "Delete the last rate?"
	public static let stretchesHeading = "When we add interest"
	public static let notBeingPaid = "Not being paid"
	public static let keptWhole = "Payments kept whole"
	public static let editStretch = "Edit Stretch…"
	public static let deleteStretch = "Delete Stretch…"
	public static let to = "To"
	public static let stillGoing = "Still going"

	public var todayChoice: String { "Today, \(DatePreferences.text(civil: today, withYear: false))" }
	public static func deleteLastBody(_ account: String) -> String { "This turns off interest for \(endWithPeriod(account))" }

	public func covers(_ rate: InterestRate) -> String {
		switch (rate.from, rate.until) {
		case (let from?, let until?): days(from, until, withYear: true)
		case (let from?, nil): "From \(full(from))"
		case (nil, let until?): "Before \(full(Self.next(until)))"
		case (nil, nil): Self.interestRate
		}
	}

	private static func next(_ date: String) -> String {
		let after = CivilDate.date(date).flatMap { Calendar.current.civil.date(byAdding: .day, value: 1, to: $0) }
		return after.map { CivilDate.text($0) } ?? date
	}

	public func lastChecked(_ date: String) -> String { "Last checked \(full(date))" }
	public func covers(_ stretch: LoanStretch) -> String {
		stretch.until.map { days(stretch.from, $0, withYear: true) } ?? "Since \(full(stretch.from))"
	}

	public static func caption(_ stretch: LoanStretch) -> String {
		switch (stretch.reason, stretch.until) {
		case (.notPaying, nil): "Not being paid, interest added so far"
		case (.notPaying, _?): "Not being paid, interest added"
		case (.wholePayments, nil): "Payments kept whole, interest added so far"
		case (.wholePayments, _?): "Payments kept whole, interest added"
		}
	}

	public static func title(_ reason: LoanStretchReason) -> String { reason == .notPaying ? notBeingPaid : keptWhole }

	public func unsplit(_ payments: [InterestPayment], withYear: Bool, saving: Bool = false) -> String? {
		let days = payments.map { withYear ? full($0.date) : day($0.date) }
		let once = saving ? "once you save," : "after this"
		return switch days.count {
		case 0: nil
		case 1: "The payment on \(days[0]) has no interest recorded, so \(once) the balance will be too low by the interest in it."
		default: "The payments on \(Self.listed(days)) have no interest recorded, so \(once) the balance will be too low by the interest in them."
		}
	}

	public func overlaps(_ overlap: LoanStretchOverlap) -> String {
		"The payment on \(day(overlap.date)) has \(amount(overlap.interest)) of interest, but only \(amount(overlap.built)) built up after this stretch, so \(amount(overlap.countedTwice)) of it would be counted twice."
	}

	public static func problem(_ read: InterestRateText, typed: String, isLoan: Bool) -> String? {
		let typed = typed.trimmingCharacters(in: .whitespaces)
		return switch read {
		case .rate: nil
		case .notANumber: (typed.isEmpty ? "" : "We can't read \(typed) as a rate. ") + "Enter a percent, such as 6.25."
		case .outOfRange: "Enter a rate from 0% to \(isLoan ? "1,000" : "100")%."
		case .tooManyDecimals: "Round the rate to 5 decimal places."
		}
	}

	public func aboveAHundred(_ rateE8: Int64) -> String { "\(percent(rateE8)) is more than 100% a year. If that's the loan's rate, go ahead." }
	/// The same for a rate worked out from two balances.
	public func foundAboveAHundred(_ rateE8: Int64) -> String {
		"\(percent(rateE8)) is more than 100% a year. Check both balances, and if they're right, go ahead."
	}

	// MARK: Interest on a savings account

	public static func savingsTitle(_ account: String) -> String { "Interest on \(account)" }
	public static let dontKnowTheRate = "Don't Know the Rate?"
	public static let compounds = "Interest compounds"
	public static let lastArrived = "Last arrived on"
	public static let goesTo = "Goes to"
	public static let turnOn = "Turn On Interest"
	public static let keepTrack = "Keep track of interest"

	public static func basis(_ basis: InterestBasis) -> String { basis == .apy ? "APY" : interestRate }
	public static func compounds(_ compounds: InterestCompounds) -> String { compounds == .everyDay ? "Every day" : "When it's paid" }
	public static func every(_ arrives: InterestArrives) -> String { arrives == .everyMonth ? "Every month" : "Every 3 months" }
	public func aboutApy(_ rateE8: Int64) -> String { "About \(percent(rateE8)) APY" }

	// MARK: Loan details

	public static let loanDetails = "Loan details"
	public static let payingNow = "Paying it now?"
	public static let yes = "Yes"
	public static let no = "No"
	public static let notRightNow = "Not right now"
	public static let payment = "Payment"
	public static let paymentCaption = "Principal and interest, plus any escrow"
	public static let firstPayment = "First payment"
	public static let stillBuilding = "Is interest still building?"
	public static let stillBuildingCaption = "Yes if your statement shows accrued or unpaid interest, even with nothing due."
	public static let startsAgain = "Interest starts again"
	public static let notSureYet = "Not sure yet"
	public static let pauseBill = "Pause its bill"
	public static let resumeBill = "Resume its bill"
	public static let checkTheRate = "Check the rate"
	public static func addsInterest(_ method: LoanInterestMethod) -> String {
		"We'll add this loan's interest to the balance \(method == .monthly ? "each month" : "on the last day of each month")."
	}
	public static let builds = "Interest builds"
	public static let lastPayment = "Last payment"
	public static let noneYet = "None yet"
	public static let firstDue = "First payment due"
	public static let unpaidInterest = "Unpaid interest"

	public func unpaidCaption(_ balance: LoanUnpaidInBalance) -> String {
		let when = balance.neverPaid.map { "on \(day($0))" } ?? balance.about.map { "after the payment on \(day($0))" } ?? "after the last payment"
		let already = balance.interest > 0 ? " \(amount(balance.interest)) is already in the balance." : ""
		return "From your statement, \(when).\(already)"
	}

	public func unpaidLower(_ more: Int64) -> String {
		"The balance has \(amount(more)) more unpaid interest than this, and saving won't lower it. If your statement is right, correct an interest entry."
	}

	public func unpaidShort(_ short: LoanUnpaidShort) -> String {
		"Your figure is \(amount(short.amount)) more than this loan holds. To add the difference, change the unpaid interest entry on \(day(short.entryDate)) in the register."
	}

	public static let paymentDay = "Payment day"
	public static let notPayingSince = "Not paying since"
	public static let lender = "Lender"
	public static let fromADate = "From a date"
	public static let aDate = "A date"

	public static func checks(_ months: UInt8?) -> String {
		switch months {
		case 1: "Every month"
		case 3: "Every 3 months"
		case 6: "Every 6 months"
		case nil: "Never, it's fixed"
		default: "Once a year"
		}
	}

	public static func builds(_ method: LoanInterestMethod) -> String { method == .monthly ? "By the month" : "Every day" }
	public func bill(_ bill: LoanDetailsBill) -> String? {
		guard let amount = bill.amount, let day = bill.date.flatMap({ Int($0.suffix(2)) }) else { return nil }
		return "\(self.amount(abs(amount))) on the \(BillWords.ordinal(day))"
	}

	public static let includesUnpaid = "Balance includes unpaid interest"
	public func savingAdds(_ adds: LoanInterestToAdd) -> String { entries(adds, by: "Saving") }
	public func usingRateAdds(_ adds: LoanInterestToAdd) -> String { entries(adds, by: "Using this rate") }

	private func entries(_ adds: LoanInterestToAdd, by step: String) -> String {
		adds.first == adds.last
			? "\(step) adds an interest entry of \(amount(adds.total)) on \(day(adds.last))."
			: "\(step) adds interest entries from \(day(adds.first)) to \(day(adds.last)), \(amount(adds.total)) in all."
	}
	public func addsThrough(_ date: String) -> String { "We'll add interest one last time, through \(day(date))." }

	// MARK: Interest changes

	public static let reviewChanges = "Review Changes…"
	public static let changedEntries = "Changed"
	public static let addedEntries = "Added"
	public static let removedEntries = "Removed"
	public static let keptEntries = "Kept as they are"

	public static func changesTitle(_ account: String) -> String { "Interest changes for \(account)" }

	public static func net(_ net: Int64) -> String {
		net == 0 ? "Interest stays the same" : net > 0 ? "Interest goes up" : "Interest goes down"
	}

	public func spokenNet(_ net: Int64) -> String {
		net == 0 ? Self.net(net) : "\(Self.net(net)), \(amount(abs(net)))"
	}

	/// Only when there's more than one kind to count.
	public static func counts(_ changes: InterestChanges) -> String? {
		let counts = [(changes.changed.count, "changed"), (changes.added.count, "added"), (changes.removed.count, "removed"), (changes.kept.count, "kept as they are")]
		let shown = counts.filter { $0.0 > 0 }
		return shown.count > 1 ? listed(shown.map { "\($0.0) \($0.1)" }) : nil
	}

	public static func kept(_ reason: InterestKeptReason) -> String {
		switch reason {
		case .cleared: "Cleared"
		case .reconciled: "Reconciled"
		case .ownAmount: "Amount you entered"
		}
	}

	public func mainButton(_ way: InterestReview.Way) -> String {
		switch way {
		case .save: "Save"
		case .deleteStretch: "Delete Stretch"
		case .keepWhole: "Keep Payments Whole"
		case .useRate(let rateE8): useRate(rateE8)
		}
	}

	public static func backButton(_ way: InterestReview.Way) -> String {
		switch way {
		case .save, .useRate: "Back"
		case .deleteStretch, .keepWhole: "Cancel"
		}
	}

	/// "Cleared", or for what someone typed, "Unpaid interest, cleared".
	public static func kept(_ kept: InterestKept) -> String { kept.entry.isUnpaid ? "\(unpaidInterest), \(spokenKept(kept.reason))" : Self.kept(kept.reason) }

	public func spoken(_ change: InterestChange) -> String {
		let was = spoken(change.was), date = DatePreferences.long(civil: change.now.date), figure = amount(change.now.amount)
		if change.was.date == change.now.date { return "\(was), changes to \(figure)" }
		return change.was.amount == change.now.amount ? "\(was), moves to \(date)" : "\(was), changes to \(figure) on \(date)"
	}

	public func spoken(_ entry: InterestFigure) -> String {
		[DatePreferences.long(civil: entry.date), entry.isUnpaid ? Self.unpaidInterest.lowercased() : nil, amount(entry.amount)].compactMap(\.self).joined(separator: ", ")
	}
	public func spoken(_ kept: InterestKept) -> String { "\(spoken(kept.entry)), \(Self.spokenKept(kept.reason))" }

	private static func spokenKept(_ reason: InterestKeptReason) -> String {
		switch reason {
		case .cleared: "cleared"
		case .reconciled: "reconciled"
		case .ownAmount: "amount you entered"
		}
	}

	// MARK: Interest day

	public static let skip = "Skip"
	public static let edit = "Edit…"
	public static let add = "Add"
	public static let alwaysAdd = "Always Add It"
	public static let changeRate = "Change Rate…"
	public static let showAccount = "Show Account"
	public static let thatsIt = "Yes, That's It"
	public static let markAsInterest = "Mark as Interest"
	public static let receivedOn = "Received on"
	public static let chargedOn = "Charged on"
	public static let amountLabel = "Amount"
	public static let skipInstead = "If there was no interest, skip it instead."

	public static func interest(_ end: String) -> String { "\(month(end))'s interest" }
	private func unpaid(on date: String) -> String { Self.unpaid(on: date, today: today) }
	private static func unpaid(on date: String, today: String) -> String { "unpaid interest on \(day(date, today: today))" }

	/// "January's interest", or for what the person typed, "Unpaid interest on Jan 20".
	public func name(_ entry: InterestEntry) -> String { name(entry.end, unpaidId: entry.unpaidId) }
	public func name(_ line: ImportInterest) -> String { name(line.end, unpaidId: line.unpaidId) }
	private func name(_ end: String, unpaidId: String?) -> String { unpaidId == nil ? Self.interest(end) : "\(Self.unpaidInterest) on \(day(end))" }
	private func openingSentence(_ end: String, unpaidId: String?) -> String { unpaidId == nil ? Self.interest(end) : "The unpaid interest entry on \(day(end))" }
	private func inSentence(_ end: String, unpaidId: String?) -> String { unpaidId == nil ? Self.interest(end) : "the \(unpaid(on: end))" }
	public static func addAll(_ count: UInt32) -> String { "Add All \(count)" }

	public func title(_ entry: InterestEntry) -> String {
		if entry.candidate != nil { return "Is this \(inSentence(entry.end, unpaidId: entry.unpaidId))?" }
		guard let missing = entry.noRate, let first = entry.rates.first?.start ?? Optional(Self.next(missing.end)) else { return name(entry) }
		return "\(Self.interest(entry.end)), from \(day(first))"
	}

	public func line(_ entry: InterestEntry) -> String {
		if let candidate = entry.candidate {
			return "\([candidate.payee, amount(candidate.amount)].compactMap(\.self).joined(separator: ", ")) on \(day(candidate.date))"
		}
		if let past = entry.reconciledPast { return "You've reconciled past \(day(past)), so this may already be in your balance." }
		if let missing = entry.noRate { return "There's no rate for \(days(missing.start, missing.end))." }
		if let later = entry.mayBePaid {
			return later.left == 0
				? "Later payments may already include all of this as interest, leaving nothing to record."
				: "Later payments may already include \(amount(later.paid)) of this as interest, leaving \(amount(later.left)) to record."
		}
		return entry.unpaidId == nil ? rates(entry, spoken: false) : Self.bringsUp
	}

	private static let bringsUp = "Brings the loan's unpaid interest up to what you entered"

	func rates(_ entry: InterestEntry, spoken: Bool) -> String {
		func text(_ days: InterestRateDays) -> String { spoken ? spokenRate(days.rateE8, days.basis) : rate(days.rateE8, days.basis) }
		guard entry.rates.count > 1 else {
			return [entry.rates.first.map(text), spoken ? spokenDays(entry.start, entry.end) : days(entry.start, entry.end)].compactMap(\.self).joined(separator: ", ")
		}
		return entry.rates.enumerated().map { index, days in
			index == entry.rates.count - 1 ? text(days) : "\(text(days)) to \(day(days.end))"
		}.joined(separator: ", then ")
	}

	public func noAdd(_ entry: InterestEntry) -> String { "No, Add \(amount(entry.amount))" }
	public func revised(_ revision: InterestRevision) -> String {
		"\(openingSentence(revision.end, unpaidId: revision.unpaidId)) \(revision.unpaidId == nil ? "now comes to" : "is now") \(amount(revision.now))"
	}
	public func keep(_ amount: Int64) -> String { "Keep \(self.amount(amount))" }
	public func use(_ amount: Int64) -> String { "Use \(self.amount(amount))" }
	/// A loan's interest is below zero in a file, and nobody chooses between two minus signs.
	public func choice(_ action: ImportRowAction, for row: ImportPreviewRow) -> String {
		guard let interest = row.interest else { return "" }
		return switch action {
		case .asInterest: interest.figure == .missing ? addAs(interest) : use(abs(row.amount))
		case .attach: keep(abs(interest.existing?.amount ?? row.amount))
		case .add: interest.figure == .missing ? ImportWords.addAsNew : Self.addBoth
		case .skip: ImportWords.leaveOut
		}
	}

	// MARK: Months left out

	public static func title(_ hidden: InterestHidden) -> String { hidden.count == 1 ? "1 more month of interest" : "\(hidden.count) more months of interest" }
	public static func title(_ hidden: InterestHiddenRevisions) -> String {
		hidden.count == 1 ? "1 more month of interest now comes to a different amount" : "\(hidden.count) more months of interest now come to different amounts"
	}

	public func line(_ hidden: InterestHidden) -> String { rates(hidden, spoken: false) ?? "" }
	public func line(_ hidden: InterestHiddenRevisions) -> String { "\(amount(hidden.recorded)) in your books, now about \(amount(hidden.now))" }
	public static func show(_ count: UInt32) -> String { count == 1 ? showIt : showThem }

	private func rates(_ hidden: InterestHidden, spoken: Bool) -> String? {
		func text(_ used: InterestRateUsed) -> String { spoken ? spokenRate(used.rateE8, used.basis) : rate(used.rateE8, used.basis) }
		let used = hidden.rates
		guard used.count > 2, let lowest = used.min(by: { $0.rateE8 < $1.rateE8 }), let highest = used.max(by: { $0.rateE8 < $1.rateE8 }) else {
			return used.isEmpty ? nil : "\(spoken ? "at" : "At") \(used.map(text).joined(separator: " and "))"
		}
		return "\(spoken ? "at" : "At") rates between \(text(lowest)) and \(text(highest))"
	}

	public func spoken(_ hidden: InterestHidden) -> String {
		[Self.title(hidden), about(hidden.total), rates(hidden, spoken: true)].compactMap(\.self).joined(separator: ", ")
	}

	/// `after` is the one before it that hasn't been answered.
	public func spoken(_ entry: InterestEntry, after earlier: InterestEntry?) -> String {
		let facts = entry.candidate == nil && !entry.hasNote && entry.isEstimate ? rates(entry, spoken: true) : line(entry)
		let after = earlier.map { $0.unpaidId == nil ? "after \(Self.month($0.end))'s" : "after the \(unpaid(on: $0.end))" }
		return [title(entry), entry.isEstimate ? about(entry.amount) : amount(entry.amount), facts, after].compactMap(\.self).joined(separator: ", ")
	}

	// MARK: Toasts

	public static let undo = "Undo"
	public static func added(_ end: String) -> String { "Added \(month(end))'s interest" }
	/// `date` is where it went, which they can choose.
	public func added(_ entry: InterestEntry, on date: String) -> String { entry.unpaidId == nil ? Self.added(entry.end) : "Added the \(unpaid(on: date))" }
	public static func added(_ added: InterestAdded, today: String) -> String { "Added \(entries(added, today: today))" }
	public static func changed(_ changed: InterestAdded, today: String) -> String { "Changed \(entries(changed, today: today))" }

	/// Unpaid interest someone typed is no month's, so with one of those among them they are counted as entries.
	private static func entries(_ entries: InterestAdded, today: String) -> String {
		if let typed = entries.unpaidOn.first { return entries.entries == 1 ? "the \(unpaid(on: typed, today: today))" : "\(entries.entries) interest entries" }
		return entries.month.map(interest) ?? "interest for \(entries.months) months"
	}

	/// It follows the payment it is about.
	public static func movedUnpaid(to date: String, today: String) -> String { "Moved the unpaid interest to \(day(date, today: today))" }

	public func spokenAdded(_ message: String, balance: Int64?) -> String {
		balance.map { "\(message), balance \(amount($0))" } ?? message
	}

	// MARK: Accounts

	public static let addAllInterest = "Add All Interest"
	public static let answer = "Answer…"

	public func first(_ entry: InterestEntry, of count: Int) -> String {
		count > 1 ? "\(name(entry)), the first of \(count)" : name(entry)
	}

	public func question(_ question: LoanQuestion) -> String {
		switch question {
		case .stillPaying(let last?): "Last paid on \(day(last)). Are you still paying it?"
		case .stillPaying(nil): "No payments recorded yet. Are you still paying it?"
		case .payingAgain(let date, let amount): "Paid \(self.amount(amount)) on \(day(date)). Are you paying it again?"
		}
	}

	public func rateCheck(_ check: LoanRateCheck) -> String? { check.lastChecked.map { "Rate last checked \(full($0))" } }

	// MARK: A loan's page

	public static let addingInterest = "You're not paying this loan right now, so we add its interest each month."
	public static let notPayingNow = "You're not paying this loan right now."
	public static let change = "Change…"
	public static let yesStillPaying = "Yes, Still Paying"
	public static let notRightNowMenu = "Not Right Now…"
	public static let justThisOnce = "Just This Once"
	public static let yesMenu = "Yes…"
	public static let splitPaymentMenu = "Split Payment…"
	public static let splitPayment = "Split Payment"
	public static let graphTitle = "Balance owed over time"

	/// A loan's balance on one day, which Actual keeps below zero while it is owed (ST-9.10).
	public static func owed(_ balance: Int64, format: MoneyFormat) -> String {
		"\(format.amount(abs(balance))) \(balance > 0 ? "overpaid" : "owed")"
	}

	public static func spokenOwed(
		from first: (date: String, balance: Int64), to last: (date: String, balance: Int64), change: String?, format: MoneyFormat
	) -> String {
		let start = format.amount(abs(first.balance)), end = format.amount(abs(last.balance))
		switch (first.balance > 0, last.balance > 0) {
		case (false, false): return ["Balance owed from \(first.date), \(start), to \(last.date), \(end)", change].compactMap(\.self).joined(separator: ", ")
		case (false, true): return "Balance owed from \(first.date), \(start), to \(last.date), overpaid by \(end)"
		case (true, false): return "Balance owed from \(first.date), overpaid by \(start), to \(last.date), \(end)"
		case (true, true): return "Overpaid from \(first.date), \(start), to \(last.date), \(end)"
		}
	}

	public static func title(_ question: LoanQuestion) -> String {
		switch question {
		case .stillPaying: "Are you still paying this loan?"
		case .payingAgain: "Are you paying this loan again?"
		}
	}

	public func line(_ question: LoanQuestion) -> String {
		switch question {
		case .stillPaying(let last?): "Last paid on \(day(last))"
		case .stillPaying(nil): "No payments recorded yet"
		case .payingAgain(let date, let amount): "Paid \(self.amount(amount)) on \(day(date))"
		}
	}

	public func title(_ whole: LoanWholePayment) -> String {
		whole.interest == whole.amount
			? "The payment on \(day(whole.date)) looks like all interest"
			: "Part of the payment on \(day(whole.date)) was interest"
	}

	public func line(_ whole: LoanWholePayment) -> String {
		whole.interest == whole.amount
			? "All \(amount(whole.amount)) came off the balance, but none of it should have, since it all looks to have been interest."
			: "All \(amount(whole.amount)) came off the balance, though about \(amount(whole.interest)) of it was interest and shouldn't have."
	}
	public func addFrom(_ whole: LoanWholePayment) -> String { "Add Interest to the Balance from \(day(whole.date))…" }
	public static let addInterest = "Add Interest"
	public static let onlySplittingPutsBack = "This doesn't put back any escrow or fees, which only splitting a payment into principal, escrow and fees does."
	public static let changedBeforeAdding = "This loan changed before you pressed Add Interest, so we added nothing. These are the new figures."

	public func asksToKeepWhole(_ asked: InterestAnswers.KeepingWhole) -> String { "Add interest to the balance from \(day(asked.payment.date))?" }
	public func keepingWhole(_ asked: InterestAnswers.KeepingWhole) -> String {
		let line = [asked.adds.map { entries($0, by: "This") }, Self.addsInterest(asked.method), Self.onlySplittingPutsBack].compactMap(\.self).joined(separator: " ")
		return asked.hasChanged ? "\(Self.changedBeforeAdding)\n\n\(line)" : line
	}
	public func splitTitle(_ date: String) -> String { "Split the payment on \(day(date))" }

	// MARK: Paying a loan

	public static let typeWhatWentToInterest = "If your lender put part of this toward interest, type that here, and it comes off interest we haven't added yet."
	public static let comesFromPayments = "This loan's interest comes from its payments, so this would count it twice."
	public func counted(_ elsewhere: InterestCountedElsewhere) -> String {
		switch elsewhere {
		case .added(let interest, let twice): countedTwice(twice, of: interest)
		case .inPayments: Self.comesFromPayments
		}
	}
	public func countedTwice(_ twice: LoanInterestTwice, of interest: Int64) -> String {
		let warning = "We already added this loan's interest through \(day(twice.through)), so \(amount(twice.amount)) of this \(amount(interest)) would be counted twice."
		return [warning, laterInterest(twice.laterPayments)].compactMap(\.self).joined(separator: " ")
	}

	/// The later payments that already have some of it, each by date and amount.
	private func laterInterest(_ payments: [LaterInterest]) -> String? {
		guard let last = payments.last else { return nil }
		guard payments.count > 1 else { return "The payment on \(day(last.date)) already has \(amount(last.interest)) of interest." }
		let named = payments.map { "\(amount($0.interest)) on \(day($0.date))" }
		return "Later payments already have interest: \(named.dropLast().joined(separator: ", ")) and \(named.last ?? "")."
	}

	/// The footer when a payment is warned about on more than one loan, which both buttons answer for.
	public static func keepAsTyped(loans: Int) -> String { "Keep \(loans == 2 ? "Both" : "All") as Typed" }
	public static func useNewInterest(loans: Int) -> String { "Use New Interest for \(loans == 2 ? "Both" : "All")" }

	public func laterPayment(_ date: String) -> String { "The payment on \(day(date)) may already include this interest." }

	// MARK: Finding the rate

	public static let findTitle = "Find the rate"
	public static let findSavings = "We'll work out the rate from how much the balance grows between now and the next time we ask."
	public static let findLoan = "A loan statement may show the rate. If yours doesn't, we'll work it out from this balance and the next one."
	public static let balance = "Balance"
	public static let on = "On"
	public static let askAgainOn = "Ask again on"
	public static let whatsTheBalance = "What's the balance now?"
	public static let enterBalance = "Enter Balance…"
	public static let balanceNow = "Balance now"
	public static let bankPaid = "Interest your bank paid"
	public static let bankPaidCaption = "This includes anything the register is missing, like a deposit."
	public static let workItOut = "Work It Out"
	public static let changeNumbers = "Change the Numbers"
	public static let waitForNext = "Wait for the Next One"
	public static let oneMoreStatement = "One more statement will tell them apart."
	public static let unusuallyHigh = "That's unusually high. A deposit missing from the register would look like this."
	public static let notFound = "We couldn't find a rate"
	public static let grewLess = "The balance grew less than the money you recorded."
	public static let recordedSince = "Recorded since then"
	public static let missing = "Missing"
	public static let noInterest = "No interest showed up between these dates."
	public static func overTheLimit(isLoan: Bool) -> String { "That would be more than \(isLoan ? "1,000" : "100")% a year. Check both balances." }
	public static let newerPayment = "These two payments don't fit one rate, so it may have changed. This is the rate from the newer one."
	public static let showRegister = "Show the Register"

	public func askAgainButton(_ date: String) -> String { "Ask Again on \(day(date))" }
	public func was(_ balance: InterestBalance) -> String { "It was \(amount(balance.balance)) on \(day(balance.on))." }
	public static func about(_ account: String, isLoan: Bool) -> String { "\(account) \(isLoan ? "charges" : "earns") about" }
	public static func method(_ method: LoanInterestMethod) -> String {
		method == .monthly ? "If it's charged by the month, like most mortgages" : "If interest builds every day, like most car loans"
	}

	public func useRate(_ rateE8: Int64) -> String { "Use \(percent(rateE8))" }
	public func balance(on date: String) -> String { "Balance on \(day(date))" }
	public func notYet(since: String, after: String) -> String { "No interest has arrived since \(day(since)). Try again after \(day(after))." }

	// MARK: Update values

	public static let todaysValues = "Today's values"
	public static let loanRates = "Loan rates"
	public static let newRate = "New rate"
	public static let dontAskAgain = "Don't Ask Again"
	public static let wontAsk = "We won't ask again"
	public static let keepAsking = "Keep Asking"
	public func still(_ rateE8: Int64) -> String { "Still \(percent(rateE8))" }

	// MARK: Reconciling, closing and moving on budget

	public func firstInterest(_ entry: InterestEntry) -> String {
		entry.candidate == nil ? "First, \(inSentence(entry.end, unpaidId: entry.unpaidId))" : title(entry)
	}

	public static let finalInterest = "Final interest from the bank"
	public static func closing(_ balance: String) -> String {
		"Before it closes, its balance of \(balance) and the final interest from your bank move to the account you choose."
	}
	public static let closingOnlyInterest = "Before it closes, the final interest from your bank moves to the account you choose."
	public static let interestGoesTo = "Interest goes to"
	public func becomeIncome(entries: UInt32, amount: Int64) -> String {
		entries == 1
			? "Its interest entry, \(self.amount(amount)), becomes income in the month it arrived."
			: "Its \(entries) interest entries, \(self.amount(amount)) in all, become income in the months they arrived."
	}

	// MARK: Import, register and lost records

	public static let isThisTheInterest = "Is this the interest?"
	public static let addBoth = "Add both"
	public func isWaiting(_ entry: InterestEntry) -> String {
		"\(openingSentence(entry.end, unpaidId: entry.unpaidId)), \(entry.isEstimate ? about(entry.amount) : amount(entry.amount)), is waiting."
	}
	/// `estimate` is signed as the file's line is, and a loan's interest takes its balance down.
	public func comesTo(_ line: ImportInterest, _ estimate: Int64) -> String {
		let figure = abs(estimate)
		return "\(openingSentence(line.end, unpaidId: line.unpaidId)) \(line.unpaidId == nil ? "comes to \(about(figure))" : "is \(amount(figure))")."
	}
	public func addAs(_ line: ImportInterest) -> String {
		line.unpaidId == nil ? "Add as \(Self.interest(line.end))" : "Add as the Unpaid Interest on \(day(line.end))"
	}
	public func alreadyFromBank(_ line: ImportInterest) -> String {
		line.unpaidId == nil ? "\(Self.month(line.end)) already has interest from your bank." : "\(openingSentence(line.end, unpaidId: line.unpaidId)) already has your bank's figure."
	}
	public static let inPayments = "This loan's interest comes from its payments."
	public static let estimate = "Estimate"
	public static let spokenEstimate = "estimate"
	public static let countInNetProfit = "Count in Net profit"
	public static func lost(_ rows: UInt32) -> String {
		rows == 1
			? "1 entry looks like interest we added to a loan, but Net profit isn't counting it."
			: "\(rows) entries look like interest we added to a loan, but Net profit isn't counting them."
	}

	// MARK: Tax

	public func estimated(_ amount: Int64, isPaid: Bool) -> String {
		"Includes \(self.amount(amount)) of estimated interest. Your \(isPaid ? "lender" : "bank")'s year-end statement has the exact figure."
	}

	public static func waitingInTax(_ end: String, account: String) -> String {
		"\(interest(end)) on \(account) is waiting, so it isn't counted yet."
	}

	public static func waitingInTax(_ count: Int, account: String) -> String {
		"\(count) interest entries on \(account) are waiting, so they aren't counted yet."
	}

	public static func waitingInTax(_ count: Int, accounts: Int) -> String {
		"\(count) interest entries across \(accounts) accounts are waiting, so they aren't counted yet."
	}

	public static let showIt = "Show It"
	public static let showThem = "Show Them"
	public static let offBudgetInterest = "Interest in accounts off budget, not counted above"
	public static let paidOnLoans = "Interest you paid on loans"
	public static let lendersStatement = "Use your lender's year-end statement"
	public static let lendersStatementPDF = "For interest paid on loans, use your lender's year-end statement."
	public static func waitingInPDF(_ count: Int) -> String {
		count == 1 ? "1 interest entry is waiting and isn't counted." : "\(count) interest entries are waiting and aren't counted."
	}

	/// One account's figure alone, or each account's after its name.
	public func offBudgetPDF(_ accounts: [OffBudgetInterest]) -> String? {
		guard let last = accounts.last else { return nil }
		guard accounts.count > 1 else { return "\(Self.offBudgetInterest): \(amount(last.total))." }
		let named = accounts.map { "\($0.accountName) \(amount($0.total))" }
		return "\(Self.offBudgetInterest): \(named.dropLast().joined(separator: ", ")) and \(named.last ?? "")."
	}

	public func estimatedOffBudget(_ amount: Int64) -> String? {
		amount == 0 ? nil : "\(self.amount(amount)) of the interest off budget is estimated."
	}

	// MARK: States

	public static func failed(_ problem: String?) -> String {
		["We couldn't work out this account's interest.", problem].compactMap(\.self).joined(separator: " ")
	}

	public static let tryAgain = "Try Again"
}

/// What a change did to an account's interest by itself.
public enum InterestEffect: Equatable, Sendable {
	case added(InterestAdded)
	/// It added none, only changed or took out what was there.
	case changed(InterestAdded)
	/// The payment that the typed unpaid interest is about moved, and its entry with it.
	case movedUnpaid(to: String)
}

/// What the daily run or a change did by itself, and the step that takes it back.
public struct InterestNews: Equatable, Sendable {
	public let step: Int
	public let effect: InterestEffect

	public var message: String {
		let today = WorkspaceModel.today()
		return switch effect {
		case .added(let entries): InterestWords.added(entries, today: today)
		case .changed(let entries): InterestWords.changed(entries, today: today)
		case .movedUnpaid(let date): InterestWords.movedUnpaid(to: date, today: today)
		}
	}
}
