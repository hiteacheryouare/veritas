import Foundation
import VeritasCore

/// The words of Actual's Monte Carlo run detail (`MonteCarloRunDetailTable.tsx`,
/// `monteCarloYearStory.ts`), kept to Actual's sentences. The core sends the
/// run with every figure already derived (totals, growth, how each year was
/// funded); these only pick the sentence and format its numbers.
public struct MonteCarloRunWords: Sendable {
	public let run: MonteCarloRun
	public let format: MoneyFormat

	public init(run: MonteCarloRun, format: MoneyFormat) {
		self.run = run
		self.format = format
	}

	/// Actual's run picker (`getRunPercentileOptions`), worst first.
	public static let percentiles: [(value: Double, title: String)] = [
		(0, "Worst run"), (0.25, "25th percentile"), (0.5, "Median run"), (0.75, "75th percentile"), (1, "Best run")
	]

	// MARK: What the table shows

	/// The years the table lists: up to the failure, as Actual's does.
	public var years: [MonteCarloYear] { run.years.filter { !$0.afterDepletion } }
	public var hasIncome: Bool { !run.incomeStreamNames.isEmpty }
	public var hasLumpSums: Bool { !run.lumpSumNames.isEmpty }
	public var showsInflation: Bool { years.contains { $0.inflation != nil } }
	public var showsAllocation: Bool { years.contains { !$0.allocations.isEmpty } }
	public var survived: Bool { run.survived }

	public func age(_ year: MonteCarloYear) -> Double { run.startAge + Double(year.year) - 1 }

	public func isFailure(_ year: MonteCarloYear) -> Bool { year.isFailure }

	public var header: String {
		let number = Int(run.simulationIndex) + 1
		let total = Int(run.simulationCount)
		guard let last = years.last else { return "Run \(number) of \(total)" }
		if survived {
			return "Run \(number) of \(total) survived to age \(CardWords.number(run.startAge + Double(last.year)))"
		}
		return "Run \(number) of \(total) ran out at age \(CardWords.number(age(last)))"
	}

	public func money(_ value: Double) -> String {
		value.isFinite ? format.amount(Int64(value.rounded())) : ""
	}

	/// "4.25%", as Actual prints a rate with `toFixed(2)`.
	public static func percent(_ fraction: Double) -> String {
		fraction.isFinite ? String(format: "%.2f%%", fraction * 100) : ""
	}

	/// The core's growth rate; none on a failure year.
	public func growthPercent(_ year: MonteCarloYear) -> String? {
		year.growthRate.map(Self.percent)
	}

	/// On a failure year with money locked away, the true remaining balance.
	public func endingBalance(_ year: MonteCarloYear) -> Double { year.inaccessibleBalance ?? year.endBalance }
}

extension MonteCarloYear {
	/// The year couldn't spend what the plan called for, as the core judged it.
	public var isShortOfPlan: Bool {
		if case .short = spentVersusPlan { return true }
		return false
	}
}

extension MonteCarloRunWords {

	public func potLabel(_ index: Int) -> String { CardWords.potLabel(run.pots, index: index) }

	public var surplusPotName: String {
		run.pots.firstIndex { $0.isSurplus }.map(potLabel) ?? "Surplus cash"
	}

	public var hasSurplusPot: Bool { run.pots.contains { $0.isSurplus } }

	/// "72% stocks, 28% bonds", or "Custom, 6.0% return" for a pot without a mix.
	public static func allocation(_ allocation: MonteCarloAllocation) -> String {
		guard let weights = allocation.weights else {
			return "Custom, \(String(format: "%.1f", allocation.mean * 100))% return"
		}
		let share = { (value: Double) in Int((value * 100).rounded()) }
		return [("stocks", weights.stocks), ("bonds", weights.bonds), ("cash", weights.cash)]
			.filter { share($0.1) > 0 }
			.map { "\(share($0.1))% \($0.0)" }
			.joined(separator: ", ")
	}

	// MARK: Run totals

	public var totals: String {
		let totals = run.totals
		var sentence = switch (totals.tax > 0, totals.fees > 0) {
		case (true, true): "Total withdrawn over this run: \(money(totals.withdrawn)), of which \(money(totals.tax)) tax, plus \(money(totals.fees)) paid in fees."
		case (true, false): "Total withdrawn over this run: \(money(totals.withdrawn)), of which \(money(totals.tax)) tax."
		case (false, true): "Total withdrawn over this run: \(money(totals.withdrawn)), plus \(money(totals.fees)) paid in fees."
		case (false, false): "Total withdrawn over this run: \(money(totals.withdrawn))."
		}
		if totals.lumpSums > 0 {
			sentence += " \(money(totals.lumpSums)) of that was one-off withdrawals."
		}
		if totals.income > 0 {
			sentence += totals.incomeTax > 0
				? " Income received over this run: \(money(totals.income)), of which \(money(totals.incomeTax)) tax."
				: " Income received over this run: \(money(totals.income))."
		}
		return sentence
	}

	public var lockedAtFailure: String? {
		guard let last = years.last, let locked = last.inaccessibleBalance else { return nil }
		return "The plan failed at age \(CardWords.number(age(last))) with \(money(locked)) still locked in pots that had not reached their access age."
	}

	// MARK: A year's story

	func lumpSumName(_ index: Int) -> String {
		let name = index < run.lumpSumNames.count ? run.lumpSumNames[index] : ""
		return name.isEmpty ? "One-off \(index + 1)" : name
	}

	func incomeName(_ index: Int) -> String {
		let name = index < run.incomeStreamNames.count ? run.incomeStreamNames[index] : ""
		return name.isEmpty ? "Income \(index + 1)" : name
	}

	/// `buildMonteCarloYearStory`: what the rule decided, whether the floor
	/// stepped in, how the year was paid for, its one-offs, and where unspent
	/// income went.
	public func story(_ year: MonteCarloYear) -> [String] {
		var sentences: [String] = []
		let ruleSentence = year.ruleExplanation.flatMap(decision)
		if let ruleSentence { sentences.append(ruleSentence) }
		if year.minimumApplied {
			let planned = money(year.plannedSpending)
			sentences.append(ruleSentence != nil
				? "The minimum spending floor then lifted it to \(planned)."
				: "The minimum spending floor set this year's spending at \(planned).")
		}
		sentences += funding(year)
		if let lumpSums = lumpSumStory(year) { sentences.append(lumpSums) }
		if hasSurplusPot, year.surplusSaved > 0 {
			sentences.append("\(money(year.surplusSaved)) of income beyond the plan was saved into \(endWithPeriod(surplusPotName))")
		} else if year.unspentIncome > 0 {
			sentences.append("\(money(year.unspentIncome)) of income beyond the plan went unspent and left the plan.")
		}
		return sentences
	}

	/// `formatRuleRate`: four places, trailing zeros trimmed (4%, 4.25%).
	public static func ruleRate(_ rate: Double) -> String {
		"\(CardWords.number(((rate * 100) * 10_000).rounded() / 10_000))%"
	}

	private var multiple: String {
		"\(CardWords.number((run.rule.balanceThresholdMultiple * 100).rounded() / 100))×"
	}

	private func ruleName(_ rule: MonteCarloFactorRule) -> String {
		switch rule {
		case .guardrails: "Guardrails"
		case .ratcheting: "Ratcheting"
		case .boundaries: "Boundaries"
		}
	}

	private func decision(_ explanation: MonteCarloRuleExplanation) -> String? {
		switch explanation {
		case .anchor:
			return "This is the first spending year, so the plan's withdrawal rate was set here."
		case .floorCeiling(_, let unclamped, let floor, let ceiling, let applied):
			switch applied {
			case .floor: return "Floor & ceiling held spending at \(money(floor)) because the rate-based amount (\(money(unclamped))) fell below the floor."
			case .ceiling: return "Floor & ceiling held spending at \(money(ceiling)) because the rate-based amount (\(money(unclamped))) rose above the ceiling."
			case .rate: return nil
			}
		case .factor(let rule, let factor, _, let planned, let adjusted, let action, _, _, _, let fromLevel, let versusPlan):
			let name = ruleName(rule)
			let from = money(fromLevel)
			let earlier: String? = switch versusPlan {
			case .below: "With earlier changes included, that is below the \(money(planned)) planned."
			case .above: "With earlier changes included, that is above the \(money(planned)) planned."
			case nil: nil
			}
			func withEarlier(_ sentence: String) -> String { earlier.map { "\(sentence) \($0)" } ?? sentence }
			switch action {
			case .cut:
				if rule == .boundaries {
					return withEarlier("\(name) cut this year's spending from \(from) to \(money(adjusted)) because the withdrawal rate rose above \(Self.ruleRate(run.rule.upperRateThreshold)).")
				}
				return withEarlier("\(name) cut this year's spending from \(from) to \(money(adjusted)) because the withdrawal rate had climbed too far above the plan.")
			case .raise:
				switch rule {
				case .boundaries:
					return withEarlier("\(name) raised this year's spending from \(from) to \(money(adjusted)) because the withdrawal rate fell below \(Self.ruleRate(run.rule.lowerRateThreshold)).")
				case .ratcheting:
					return withEarlier("\(name) raised this year's spending from \(from) to \(money(adjusted)) because the balance had stayed above \(multiple) its starting level for \(CardWords.number(run.rule.consecutiveYears)) years.")
				case .guardrails:
					return withEarlier("\(name) raised this year's spending from \(from) to \(money(adjusted)) because the withdrawal rate had fallen well below the plan.")
				}
			case .none:
				guard factor != 1 else { return nil }
				return "Earlier \(name) changes still applied, so this year's spending was \(money(adjusted)) instead of the \(money(planned)) planned."
			}
		}
	}

	private func funding(_ year: MonteCarloYear) -> [String] {
		switch year.funding {
		case .short(let spent, let planned, let locked):
			var sentences = ["Only \(money(spent)) of the \(money(planned)) planned could be funded, because the plan ran out of accessible money here."]
			if let locked {
				sentences.append("\(money(locked)) was still locked in pots that had not reached their access age.")
			}
			return sentences
		case .fromPots(let spent):
			return ["Spent \(money(spent)) as planned, funded from the pots."]
		case .incomeCoveredAll(let spent):
			return ["Income covered all of the \(money(spent)) spent, so nothing had to come from the pots."]
		case .incomeToContributions(let netIncome, let spent):
			return ["The \(money(netIncome)) income all went into contributions, so the \(money(spent)) spent came from the pots."]
		case .split(let fromIncome, let toContributions, let spent):
			if let toContributions {
				return ["Income covered \(money(fromIncome)) of the \(money(spent)) spent, and another \(money(toContributions)) of it went into contributions, so withdrawals covered the rest."]
			}
			return ["Income covered \(money(fromIncome)) of the \(money(spent)) spent, and withdrawals covered the rest."]
		}
	}

	private func lumpSumStory(_ year: MonteCarloYear) -> String? {
		guard let outcome = year.lumpSumOutcome else { return nil }
		let requested = year.lumpSumAmounts.indices.filter { year.lumpSumAmounts[$0] > 0 }
		let names = requested.map { "\"\(lumpSumName($0))\"" }.joined(separator: ", ")
		let amount = money(outcome.requested)
		let singleName = requested.count == 1 && requested[0] < run.lumpSumNames.count ? run.lumpSumNames[requested[0]] : ""
		if outcome.short {
			if requested.count > 1 { return "The \(amount) of one-off withdrawals (\(names)) could not be fully funded." }
			return singleName.isEmpty
				? "The \(amount) one-off withdrawal could not be fully funded."
				: "The \(amount) one-off withdrawal \"\(singleName)\" could not be fully funded."
		}
		if requested.count > 1 { return "One-off withdrawals of \(amount) (\(names)) were taken from the pots." }
		return singleName.isEmpty
			? "A one-off withdrawal of \(amount) was taken from the pots."
			: "A one-off withdrawal of \(amount), \"\(singleName)\", was taken from the pots."
	}

	// MARK: A year's working

	/// The detailed lines under "Show the working", in Actual's order.
	public func working(_ year: MonteCarloYear) -> [String] {
		var lines: [String] = []
		if let explanation = year.ruleExplanation { lines.append(ruleWorking(explanation)) }
		if year.minimumApplied { lines.append("Lifted by the minimum spending floor to \(money(year.plannedSpending)).") }
		if year.income > 0 {
			var line = year.incomeTax > 0
				? "Income: \(money(year.income)) gross − \(money(year.incomeTax)) tax = \(money(year.netIncome)) received."
				: "Income: \(money(year.income)), untaxed."
			if run.incomeStreamNames.count > 1 {
				let parts = year.incomeAmounts.enumerated().filter { $0.element > 0 }.map { "\(incomeName($0.offset)): \(money($0.element))" }
				line += " (\(parts.joined(separator: "; ")))"
			}
			lines.append(line)
		}
		lines.append(year.taxPaid > 0
			? "Withdrawal: \(money(year.withdrawal)) gross − \(money(year.taxPaid)) tax = \(money(year.netWithdrawal)) to spend."
			: "Withdrawal: \(money(year.withdrawal)), untaxed.")
		if let outcome = year.lumpSumOutcome {
			var line = lumpSumWorking(year, outcome: outcome)
			if run.lumpSumNames.count > 1 {
				let parts = year.lumpSumAmounts.enumerated().filter { $0.element > 0 }.map { "\(lumpSumName($0.offset)): \(money($0.element))" }
				line += " (\(parts.joined(separator: "; ")))"
			}
			lines.append(line)
		}
		lines.append(spentWorking(year))
		if year.surplusSaved > 0 {
			lines.append("Saved into \(surplusPotName): \(money(year.surplusSaved)), income beyond what the plan spends.")
		}
		if year.unspentIncome > 0, year.surplusSaved == 0 {
			lines.append("Unspent income: \(money(year.unspentIncome)). More came in than the plan spends, and the extra leaves the plan.")
		}
		if year.contributions > 0 { lines.append("Contributions: \(money(year.contributions)), added at the start of the year.") }
		if year.feesPaid > 0 { lines.append("Fees paid: \(money(year.feesPaid)), charged at the end of the year.") }
		if let locked = year.inaccessibleBalance {
			lines.append("\(money(locked)) remained locked in pots that had not reached their access age.")
		}
		return lines
	}

	public func spentWorking(_ year: MonteCarloYear) -> String {
		let spent = money(year.spent)
		let planned = money(year.plannedSpending)
		switch year.spentVersusPlan {
		case .short(let by): return "Spent: \(spent) of the \(planned) planned, \(money(by)) short."
		case .over(let by): return "Spent: \(spent), \(money(by)) more than the \(planned) planned."
		case .asPlanned: return "Spent: \(spent), as planned."
		}
	}

	private func lumpSumWorking(_ year: MonteCarloYear, outcome: MonteCarloLumpSumOutcome) -> String {
		let gross = money(year.lumpSumWithdrawal)
		let tax = money(year.lumpSumTax)
		let net = money(outcome.received)
		if !outcome.short {
			return year.lumpSumTax > 0
				? "One-off withdrawals: \(gross) gross − \(tax) tax = \(net) received."
				: "One-off withdrawals: \(gross), untaxed."
		}
		let asked = money(outcome.requested)
		if year.lumpSumWithdrawal <= 0 {
			return "One-off withdrawals: \(asked) requested, but nothing could be taken."
		}
		return year.lumpSumTax > 0
			? "One-off withdrawals: \(asked) requested, but only \(gross) gross − \(tax) tax = \(net) could be taken."
			: "One-off withdrawals: \(asked) requested, but only \(gross) could be taken."
	}

	/// `getRuleExplanationSentence`, quoting the numbers the user configured.
	public func ruleWorking(_ explanation: MonteCarloRuleExplanation) -> String {
		let rule = run.rule
		let rate = Self.ruleRate
		switch explanation {
		case .anchor(let anchor):
			return "Floor & ceiling: the first spending year takes the planned amount and sets the rule's rate at \(rate(anchor)) of the accessible balance; future years stay within \(rate(rule.floorPct)) below and \(rate(rule.ceilingPct)) above the planned amount."
		case .floorCeiling(let anchor, let unclamped, let floor, let ceiling, let applied):
			let lead = "Floor & ceiling: \(rate(anchor)) of the accessible balance = \(money(unclamped)),"
			switch applied {
			case .floor: return "\(lead) below the floor (\(rate(rule.floorPct)) under the planned amount: \(money(floor))), so the floor applied."
			case .ceiling: return "\(lead) above the ceiling (\(rate(rule.ceilingPct)) over the planned amount: \(money(ceiling))), so the ceiling applied."
			case .rate: return "\(lead) within \(rate(rule.floorPct)) below (\(money(floor))) and \(rate(rule.ceilingPct)) above (\(money(ceiling))) the planned amount."
			}
		case .factor(let kind, let factor, _, let plannedValue, let adjustedValue, let action, let currentRate, let referenceRate, let streak, _, _):
			let planned = money(plannedValue)
			let adjusted = money(adjustedValue)
			let earlier = factor != 1
			let current = rate(currentRate ?? 0)
			switch kind {
			case .guardrails:
				let reference = rate(referenceRate ?? 0)
				switch action {
				case .cut: return "Guardrails: the withdrawal rate (\(current)) rose more than \(rate(rule.preservationTriggerPct)) above the planned rate (\(reference)), so withdrawals were cut by \(rate(rule.preservationCutPct)): \(adjusted) instead of the planned \(planned)."
				case .raise: return "Guardrails: the withdrawal rate (\(current)) fell more than \(rate(rule.prosperityTriggerPct)) below the planned rate (\(reference)), so withdrawals were raised by \(rate(rule.prosperityIncreasePct)): \(adjusted) instead of the planned \(planned)."
				case .none:
					return earlier
						? "Guardrails: the withdrawal rate (\(current)) stayed close to the planned rate (\(reference)), so there's no new change, but earlier adjustments still apply: \(adjusted) instead of the planned \(planned)."
						: "Guardrails: the withdrawal rate (\(current)) stayed close to the planned rate (\(reference)), so withdrawals stayed at the planned \(planned)."
				}
			case .ratcheting:
				let years = CardWords.number(rule.consecutiveYears)
				if action == .raise {
					return "Ratcheting: the accessible balance stayed above \(multiple) its starting level for \(years) years in a row, so withdrawals were raised by \(rate(rule.ratchetIncreasePct)): \(adjusted) instead of the planned \(planned)."
				}
				if let streak, streak > 0 {
					return earlier
						? "Ratcheting: balance above \(multiple) its starting level for \(streak) of \(years) years, so there's no raise yet, but earlier raises still apply: \(adjusted) instead of the planned \(planned)."
						: "Ratcheting: balance above \(multiple) its starting level for \(streak) of \(years) years, so there's no raise yet and withdrawals stayed at the planned \(planned)."
				}
				return earlier
					? "Ratcheting: balance below \(multiple) its starting level, so the streak reset, but earlier raises still apply: \(adjusted) instead of the planned \(planned)."
					: "Ratcheting: balance below \(multiple) its starting level, so the streak reset and withdrawals stayed at the planned \(planned)."
			case .boundaries:
				let upper = rate(rule.upperRateThreshold)
				let lower = rate(rule.lowerRateThreshold)
				switch action {
				case .cut: return "Boundaries: the withdrawal rate (\(current)) rose above \(upper), so withdrawals were cut by \(rate(rule.upperCutPct)): \(adjusted) instead of the planned \(planned)."
				case .raise: return "Boundaries: the withdrawal rate (\(current)) fell below \(lower), so withdrawals were raised by \(rate(rule.lowerIncreasePct)): \(adjusted) instead of the planned \(planned)."
				case .none:
					return earlier
						? "Boundaries: the withdrawal rate (\(current)) stayed between \(lower) and \(upper), so there's no new change, but earlier adjustments still apply: \(adjusted) instead of the planned \(planned)."
						: "Boundaries: the withdrawal rate (\(current)) stayed between \(lower) and \(upper), so withdrawals stayed at the planned \(planned)."
				}
			}
		}
	}
}
