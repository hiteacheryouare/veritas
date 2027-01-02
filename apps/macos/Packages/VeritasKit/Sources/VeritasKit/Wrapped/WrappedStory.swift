import Foundation
import VeritasCore

/// Wrapped as a story (design/wrapped-story.md): one moment per screen, each
/// holding only finished text and the core's own figures. Every number, date
/// and name is a field of the core's `WrappedReport`, formatted here (FC-8's
/// copy rule). With `redacted` (R-WRAP-2) no amount appears, only the core's
/// shares, counts, names and dates. With `hidesNames` a share card also drops
/// the budget's name, payee names and goal names.
public struct WrappedStory: Sendable {
	public let report: WrappedReport
	public let redacted: Bool
	public let hidesNames: Bool
	public let moments: [WrappedMoment]

	public init(report: WrappedReport, format: MoneyFormat, redacted: Bool, hidesNames: Bool = false) {
		self.report = report
		self.redacted = redacted
		self.hidesNames = hidesNames
		moments = WrappedStoryWriter(report: report, format: format, redacted: redacted, hidesNames: hidesNames).moments()
	}

	/// Every piece of text in the story, in reading order.
	public var text: [String] { moments.flatMap(\.text) }

	/// The year to date rather than a whole year.
	public var isYearToDate: Bool { report.last != "\(report.year)-12-31" }

	/// "2026 Wrapped", or "2026 Wrapped, through December 5" while the year is under way.
	public var credit: String {
		isYearToDate ? "\(report.year) Wrapped, through \(WrappedWords.day(report.last))" : "\(report.year) Wrapped"
	}

	public func moment(_ kind: WrappedMoment.Kind) -> WrappedMoment? {
		moments.first { $0.kind == kind }
	}
}

public struct WrappedMoment: Identifiable, Hashable, Sendable {
	public enum Kind: String, CaseIterable, Hashable, Sendable {
		case opening, ledger, category, payee, paidDown, shape, quietDays, goals, netWorth
	}

	/// A ranked or summary line: a label, its figure and an optional note.
	/// `share` is the core's tenths for the row's bar, the same in both modes.
	public struct Row: Identifiable, Hashable, Sendable {
		public let id: String
		public let label: String
		public let value: String
		public let note: String?
		public let share: Int64?
	}

	/// One part of a single proportion bar, by the core's tenths.
	public struct Segment: Hashable, Sendable {
		public let label: String
		public let share: Int64
	}

	/// One month of the monthly spending chart, drawn by the core's share of
	/// total out. A month without a share reads "n/a" in its slot.
	public struct Column: Identifiable, Hashable, Sendable {
		public let id: String
		/// 0 for January to 11 for December. Months after the period aren't in
		/// the series, so their slots stay empty.
		public let slot: Int
		public let name: String
		public let letter: String
		public let share: Int64?
		public let isBiggest: Bool
		public let isRefund: Bool
		public let spoken: String
	}

	/// The typical-month line across the chart, at the core's share of total out.
	public struct Reference: Hashable, Sendable {
		public let share: Int64
		public let label: String
	}

	/// One month end on the net worth line: an amount, or with amounts hidden
	/// the core's change over opening net worth in tenths.
	public struct Point: Identifiable, Hashable, Sendable {
		public let id: String
		public let slot: Int
		public let name: String
		public let value: Int64
		public let spoken: String
	}

	/// The quiet-days calendar: a date is no-spend (listed), spent (in the
	/// evaluated range, not listed) or not evaluated (outside it), FC-8 N3.
	public struct Calendar: Hashable, Sendable {
		public let year: Int32
		public let first: String?
		public let last: String?
		public let dates: Set<String>
		/// One line per month that has no-spend dates, for VoiceOver.
		public let months: [String]
	}

	/// A goal reached in a month of the year (FC-8 N4).
	public struct Milestone: Identifiable, Hashable, Sendable {
		public let id: String
		public let label: String
		public let monthName: String
		public let slot: Int
	}

	public enum Chart: Hashable, Sendable {
		case proportion([Segment])
		case ranking([Row])
		case months([Column], reference: Reference?)
		case line([Point], title: String)
		case calendar(Calendar, spoken: String)
		case timeline([Milestone])
	}

	public let kind: Kind
	public var figure: String
	public var line: String?
	public var detail: String?
	public var chart: Chart?
	/// A chart's summary for VoiceOver.
	public var spoken: String?

	public init(kind: Kind, figure: String) {
		self.kind = kind
		self.figure = figure
	}

	public var id: String { kind.rawValue }

	/// What the progress bar and the spoken position call this moment.
	public var title: String {
		switch kind {
		case .opening: "Opening"
		case .ledger: "In and out"
		case .category: "Where it went"
		case .payee: "Who you paid"
		case .paidDown: "Paid down and saved"
		case .shape: "Biggest month"
		case .quietDays: "Quiet days"
		case .goals: "Goals reached"
		case .netWorth: "Net worth"
		}
	}

	public var text: [String] {
		[figure, line, detail, spoken].compactMap(\.self) + chartText
	}

	private var chartText: [String] {
		switch chart {
		case .proportion(let segments): segments.map(\.label)
		case .ranking(let rows): rows.flatMap { [$0.label, $0.value, $0.note].compactMap(\.self) }
		case .months(let columns, let reference): columns.map(\.spoken) + [reference?.label].compactMap(\.self)
		case .line(let points, _): points.map(\.spoken)
		case .calendar(let calendar, let spoken): [spoken] + calendar.months
		case .timeline(let milestones): milestones.flatMap { [$0.label, $0.monthName] }
		case nil: []
		}
	}
}

/// The words and the moment order for one report.
private struct WrappedStoryWriter {
	let report: WrappedReport
	let format: MoneyFormat
	let redacted: Bool
	let hidesNames: Bool

	var isYearToDate: Bool { report.last != "\(report.year)-12-31" }
	var previousYear: Int32 { report.year - 1 }

	/// Presence is decided from the report alone, so a moment is in both modes or in neither.
	func moments() -> [WrappedMoment] {
		guard report.hasData else {
			var opening = WrappedMoment(kind: .opening, figure: String(report.year))
			opening.detail = "Nothing was recorded in \(report.year)."
			return [opening]
		}
		return [opening(), ledger(), category(), payee(), paidDown(), shape(), quietDays(), goals(), netWorth()].compactMap(\.self)
	}

	// MARK: Moments

	private func opening() -> WrappedMoment {
		var moment = WrappedMoment(kind: .opening, figure: String(report.year))
		moment.line = hidesNames || report.budgetName.isEmpty ? nil : report.budgetName
		moment.detail = "\(WrappedWords.day(report.first)) to \(WrappedWords.day(report.last))."
		return moment
	}

	private func ledger() -> WrappedMoment {
		let net = netLine(otherwise: redacted ? (report.shares.net.map(netShareSentence) ?? netWordsSentence) : netSentence)
		var moment: WrappedMoment
		if redacted {
			let share = report.shares.outVsIn
			if let share, share >= 0 {
				moment = WrappedMoment(kind: .ledger, figure: percent(share))
				moment.line = "of what came in was spent."
			} else {
				// A refund-heavy year has a negative share, and "spent" can't be negative in words.
				moment = WrappedMoment(kind: .ledger, figure: share.map(percent) ?? WrappedWords.notApplicable)
				moment.line = "Spent, as a share of what came in."
			}
			moment.detail = joined([net, partialPriorYear])
		} else {
			moment = WrappedMoment(kind: .ledger, figure: money(report.totalIn))
			moment.line = "came in."
			moment.detail = joined(["You spent \(money(report.totalOut)).", net, partialPriorYear])
		}
		if let out = report.shares.outVsIn, let netShare = report.shares.net, out >= 0, netShare >= 0 {
			moment.chart = .proportion([
				WrappedMoment.Segment(label: "spent \(percent(out))", share: out),
				WrappedMoment.Segment(label: "net profit \(percent(netShare))", share: netShare)
			])
		}
		return moment
	}

	private func category() -> WrappedMoment? {
		guard let top = report.topCategories.first else { return nil }
		var moment = WrappedMoment(kind: .category, figure: ReportWords.category(top.name, labels: top.labels))
		moment.line = "took the largest share."
		if redacted {
			moment.detail = "\(percent(top.share)) of all spending in envelopes."
		} else {
			moment.detail = topCategoryShare.map { "\(money(top.total)), or \(percent($0)) of all spending in envelopes." } ?? "\(money(top.total))."
		}
		var rows = report.topCategories.map { category in
			WrappedMoment.Row(
				id: category.categoryId,
				label: ReportWords.category(category.name, labels: category.labels),
				value: redacted ? percent(category.share) : money(category.total),
				note: nil,
				share: category.share
			)
		}
		rows += everythingElse(report.otherCategories, share: report.shares.otherCategories)
		moment.chart = .ranking(rows)
		return moment
	}

	private func payee() -> WrappedMoment? {
		guard let top = report.topPayees.first else { return nil }
		let payments = WrappedWords.payments(top.count)
		var moment: WrappedMoment
		if hidesNames {
			moment = WrappedMoment(kind: .payee, figure: WrappedWords.count(top.count))
			moment.line = top.count == 1 ? "payment to the payee you paid the most." : "payments to the payee you paid the most."
			moment.detail = redacted ? "\(percent(top.share)) of what went to payees." : "\(money(top.total)) in all."
		} else {
			moment = WrappedMoment(kind: .payee, figure: top.name)
			moment.line = "is who you paid the most."
			moment.detail = redacted
				? "\(percent(top.share)) of what went to payees, across \(payments)."
				: "\(money(top.total)) across \(payments)."
		}
		var rows = report.topPayees.enumerated().map { index, payee in
			WrappedMoment.Row(
				id: payee.payeeId,
				label: hidesNames ? String(index + 1) : payee.name,
				value: redacted ? percent(payee.share) : money(payee.total),
				note: WrappedWords.payments(payee.count),
				share: payee.share
			)
		}
		rows += everythingElse(report.otherPayees, share: report.shares.otherPayees)
		moment.chart = .ranking(rows)
		return moment
	}

	private enum PaidHalf {
		case debt, savings

		func phrase(_ amount: Int64, redacted: Bool) -> String {
			switch (self, amount < 0, redacted) {
			case (.debt, false, false): "paid toward debt."
			case (.debt, false, true): "of what came in paid toward debt."
			case (.debt, true, false): "added to debt."
			case (.debt, true, true): "of what came in was added to debt."
			case (.savings, false, false): "moved to savings."
			case (.savings, false, true): "of what came in moved to savings."
			case (.savings, true, false): "moved out of savings."
			case (.savings, true, true): "of what came in moved out of savings."
			}
		}

		func label(_ amount: Int64) -> String {
			switch (self, amount < 0) {
			case (.debt, false): "Paid toward debt, as a share of what came in."
			case (.debt, true): "Added to debt, as a share of what came in."
			case (.savings, false): "Moved to savings, as a share of what came in."
			case (.savings, true): "Moved out of savings, as a share of what came in."
			}
		}
	}

	private func paidFigure(_ amount: Int64, share: Int64?) -> String {
		redacted ? shareFigure(share.map(abs)) : format.currencyMagnitude(amount)
	}

	private func paidLine(_ half: PaidHalf, _ amount: Int64, share: Int64?) -> String {
		redacted && share == nil ? half.label(amount) : half.phrase(amount, redacted: redacted)
	}

	private func paidSentence(_ half: PaidHalf, _ amount: Int64, share: Int64?) -> String {
		guard redacted else { return "\(paidFigure(amount, share: share)) \(half.phrase(amount, redacted: false))" }
		guard let share else { return half.label(amount) }
		return "\(percent(abs(share))) \(half.phrase(amount, redacted: true))"
	}

	private func paidDown() -> WrappedMoment? {
		let debt = report.debtPaydown, savings = report.savings
		let debtShare = report.shares.debtPaydown, savingsShare = report.shares.savings
		let halves: [(half: PaidHalf, amount: Int64, share: Int64?)] = [(.debt, debt, debtShare), (.savings, savings, savingsShare)].filter { $0.1 != 0 }
		guard let first = halves.first else { return nil }
		var moment = WrappedMoment(kind: .paidDown, figure: paidFigure(first.amount, share: first.share))
		moment.line = paidLine(first.half, first.amount, share: first.share)
		if halves.count == 2 {
			moment.detail = paidSentence(.savings, savings, share: savingsShare)
		}
		if let debtShare, let savingsShare, debt > 0, savings > 0, debtShare > 0, savingsShare > 0 {
			moment.chart = .ranking([
				WrappedMoment.Row(id: "debt", label: "Paid toward debt", value: redacted ? percent(debtShare) : money(debt), note: nil, share: debtShare),
				WrappedMoment.Row(id: "savings", label: "Moved to savings", value: redacted ? percent(savingsShare) : money(savings), note: nil, share: savingsShare)
			])
		}
		return moment
	}

	/// A month is worth a moment when it stands out from the typical one, so a
	/// year with one month of spending, or all alike, has none.
	private func shape() -> WrappedMoment? {
		guard let biggest = report.biggestMonth, (report.biggestVsTypical ?? 0) > 0 else { return nil }
		let name = WrappedWords.monthName(biggest.month)
		var moment = WrappedMoment(kind: .shape, figure: name)
		moment.line = "was your biggest month for spending."
		let typical = report.biggestVsTypical.map { "\(WrappedWords.basisPoints($0, format: format)) more than your typical month" }
		if redacted {
			if let share = report.shares.biggestMonth {
				moment.detail = ["\(percent(share)) \(isYearToDate ? "of spending so far" : "of the year's spending")", typical].compactMap(\.self).joined(separator: ", ") + "."
			} else {
				moment.detail = typical.map { "It was \($0)." }
			}
		} else {
			moment.detail = [money(biggest.total), typical].compactMap(\.self).joined(separator: ", ") + "."
		}
		let columns = report.months.map { month -> WrappedMoment.Column in
			let monthName = WrappedWords.monthName(month.month)
			let isRefund = month.share.map { $0 < 0 } ?? (month.total < 0)
			let spoken: String = switch (redacted, month.share) {
			case (true, nil): "\(monthName), \(WrappedWords.notApplicable)"
			case (true, let share?) where share < 0: "\(monthName), refund month"
			case (true, let share?): "\(monthName), \(percent(share)) of total out"
			case (false, _): isRefund ? "\(monthName), refund month, \(money(month.total))" : "\(monthName), \(money(month.total))"
			}
			return WrappedMoment.Column(
				id: "\(month.month.year)-\(month.month.month)",
				slot: Int(month.month.month) - 1,
				name: monthName,
				letter: month.month.date()?.formatted(.dateTime.month(.narrow)) ?? "",
				share: month.share,
				isBiggest: month.month == biggest.month,
				isRefund: isRefund,
				spoken: spoken
			)
		}
		var reference: WrappedMoment.Reference?
		if let amount = report.typicalMonth, amount > 0, let share = report.shares.typicalMonth {
			reference = WrappedMoment.Reference(share: share, label: redacted ? "typical month" : "typical month \(money(amount))")
		}
		moment.chart = .months(columns, reference: reference)
		moment.spoken = "Spending by month. " + columns.map(\.spoken).joined(separator: "; ")
		return moment
	}

	private func quietDays() -> WrappedMoment? {
		let noSpend = report.noSpend
		guard noSpend.evaluatedDays > 0, let first = noSpend.first, let last = noSpend.last else { return nil }
		var moment = WrappedMoment(kind: .quietDays, figure: WrappedWords.count(noSpend.days))
		moment.line = noSpend.days == 1 ? "no-spend day." : "no-spend days."
		let span = noSpend.evaluatedDays == 1
			? "\(WrappedWords.count(noSpend.evaluatedDays)) day in your budget, \(WrappedWords.day(first))"
			: "\(WrappedWords.count(noSpend.evaluatedDays)) days from \(WrappedWords.day(first)) to \(WrappedWords.day(last))"
		var sentences = [noSpendShare.map { "\(percent($0)) of the \(span)." } ?? "That's out of the \(span)."]
		if let longest = noSpend.longest {
			sentences.append("The longest run was \(WrappedWords.days(longest.days)), from \(WrappedWords.day(longest.start)).")
		}
		moment.detail = sentences.joined(separator: " ")
		let byMonth = Dictionary(grouping: noSpend.dates) { String($0.prefix(7)) }
		let calendar = WrappedMoment.Calendar(
			year: report.year,
			first: first,
			last: last,
			dates: Set(noSpend.dates),
			months: byMonth.keys.sorted().compactMap { key in
				guard let dates = byMonth[key], let month = Month(date: "\(key)-01") else { return nil }
				let days = dates.sorted().compactMap { Int($0.suffix(2)) }.map(String.init).joined(separator: ", ")
				return "\(WrappedWords.monthName(month)): no-spend days \(days)"
			}
		)
		let spoken = "\(moment.figure) \(moment.line ?? "") \(moment.detail ?? "")"
		moment.chart = .calendar(calendar, spoken: spoken)
		return moment
	}

	private func goals() -> WrappedMoment? {
		let reached = report.reachedGoals
		guard !reached.isEmpty else { return nil }
		var moment = WrappedMoment(kind: .goals, figure: WrappedWords.count(reached.count))
		moment.line = reached.count == 1 ? "goal reached." : "goals reached."
		let list = { (items: [String]) in ListFormatter.localizedString(byJoining: items) }
		moment.detail = hidesNames
			? "Reached in \(list(reached.map { WrappedWords.monthName($0.month) }))."
			: list(reached.map { "\(Self.goalLabel($0)) in \(WrappedWords.monthName($0.month))" }) + "."
		moment.chart = .timeline(reached.map { goal in
			WrappedMoment.Milestone(
				id: goal.goalId,
				label: hidesNames ? WrappedWords.monthName(goal.month) : Self.goalLabel(goal),
				monthName: WrappedWords.monthName(goal.month),
				slot: Int(goal.month.month) - 1
			)
		})
		return moment
	}

	/// ST-10.3: a deleted category keeps its name after "(deleted)", and one
	/// the core has no name for at all says only that.
	static func goalLabel(_ goal: WrappedReachedGoal) -> String {
		guard goal.deleted else { return goal.name }
		return goal.name.isEmpty ? "(deleted envelope)" : "(deleted) \(goal.name)"
	}

	private func netWorth() -> WrappedMoment {
		let change = report.netWorthChange
		let ends = report.monthEnds
		var moment: WrappedMoment
		let title = redacted ? "Change in net worth since the start of \(report.year)" : "Net worth"
		if redacted {
			moment = WrappedMoment(kind: .netWorth, figure: report.shares.netWorthChange.map { WrappedWords.signedPercent($0, format: format) } ?? WrappedWords.notApplicable)
			moment.detail = "Since the start of \(report.year)."
		} else {
			moment = WrappedMoment(kind: .netWorth, figure: (change > 0 ? "+" : "") + money(change))
			moment.detail = "From \(money(report.netWorthStart)) at the start of \(report.year) to \(money(report.netWorthEnd)) on \(WrappedWords.day(report.last))."
			if report.changesInAssetValue != 0 {
				moment.detail? += " Changes in asset value came to \(report.changesInAssetValue > 0 ? "+" : "")\(money(report.changesInAssetValue))."
			}
		}
		if let pastUpdate = WrappedWords.pastUpdate(report.assetsPastUpdateAtEnd) {
			moment.detail = [moment.detail, pastUpdate].compactMap(\.self).joined(separator: " ")
		}
		moment.line = change > 0 ? "Net worth went up." : change < 0 ? "Net worth went down." : "Net worth held steady."
		let points: [WrappedMoment.Point]
		if redacted {
			let shares = ends.compactMap(\.share)
			points = shares.count == ends.count ? ends.enumerated().map { index, end in
				WrappedMoment.Point(id: end.date, slot: Int(end.month.month) - 1, name: WrappedWords.monthName(end.month), value: shares[index], spoken: "\(WrappedWords.monthName(end.month)), \(WrappedWords.signedPercent(shares[index], format: format))")
			} : []
		} else {
			points = ends.map { end in
				WrappedMoment.Point(id: end.date, slot: Int(end.month.month) - 1, name: WrappedWords.monthName(end.month), value: end.netWorth, spoken: "\(WrappedWords.monthName(end.month)), \(money(end.netWorth))")
			}
		}
		if !points.isEmpty {
			moment.chart = .line(points, title: title)
			moment.spoken = "Net worth at each month end. " + points.map(\.spoken).joined(separator: "; ")
		}
		return moment
	}

	// MARK: Sentences

	/// FC-8 rule 3, W-37: with net exactly 0 there was no profit or shortfall,
	/// so both modes write the fixed line, and a year of transfers only (W-23)
	/// writes none.
	private func netLine(otherwise sentence: @autoclosure () -> String) -> String? {
		guard report.net == 0 else { return sentence() }
		return report.totalIn != 0 || report.totalOut != 0 ? "What came in covered what was spent." : nil
	}

	private var netSentence: String {
		guard report.net >= 0 else {
			return "That's \(format.currencyMagnitude(report.net)) more than came in."
		}
		var sentence = "Net profit was \(money(report.net))"
		if report.priorYear.from == nil, report.priorYear.priorNet > 0, case .basisPoints(let value) = report.priorYear.net, value != 0 {
			let base = isYearToDate ? "at this point in \(previousYear)" : "in \(previousYear)"
			sentence += ", \(WrappedWords.basisPoints(abs(value), format: format)) \(value > 0 ? "more" : "less") than \(base)"
		}
		return sentence + "."
	}

	/// With amounts hidden and no share to give, the net in words alone.
	private var netWordsSentence: String {
		report.net < 0 ? "You spent more than came in." : "What came in covered what was spent."
	}

	private func netShareSentence(_ tenths: Int64) -> String {
		tenths < 0 ? "That's \(percent(abs(tenths))) more than came in." : "Net profit was \(percent(tenths)) of what came in."
	}

	/// FC-8: a partial prior year is never compared. The moment says so once.
	private var partialPriorYear: String? {
		report.priorYear.from.map { "Your budget starts \(WrappedWords.day($0, withYear: true)), so there's no full year before it to compare with." }
	}

	private func joined(_ sentences: [String?]) -> String? {
		let text = sentences.compactMap(\.self).joined(separator: " ")
		return text.isEmpty ? nil : text
	}

	// MARK: Parts

	private var topCategoryShare: Int64? {
		for fact in report.funFacts {
			if case .topCategoryShare(_, let tenths) = fact { return tenths }
		}
		return nil
	}

	private var noSpendShare: Int64? {
		for fact in report.funFacts {
			if case .noSpendShare(_, _, let tenths) = fact { return tenths }
		}
		return nil
	}

	/// The row is there in both modes exactly when the core has an Everything
	/// else amount, so Hide amounts never adds or drops it.
	private func everythingElse(_ amount: Int64, share: Int64?) -> [WrappedMoment.Row] {
		guard amount > 0 else { return [] }
		let value = redacted ? share.map(percent) ?? WrappedWords.notApplicable : money(amount)
		return [WrappedMoment.Row(id: "other", label: "Everything else", value: value, note: nil, share: share)]
	}

	private func shareFigure(_ tenths: Int64?) -> String {
		tenths.map(percent) ?? WrappedWords.notApplicable
	}

	private func money(_ amount: Int64) -> String { format.currency(amount) }

	private func percent(_ tenths: Int64) -> String { WrappedWords.percent(tenths, format: format) }
}
