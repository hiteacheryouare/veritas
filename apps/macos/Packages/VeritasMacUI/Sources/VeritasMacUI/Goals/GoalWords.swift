import Foundation
import VeritasCore
import VeritasDesign
import VeritasKit

/// What a goal card says about where a goal stands (design/mockups/goals.html).
struct GoalWords {
	let note: String
	let tone: VeritasDesign.MoneyTone
	let detail: String?
	/// Drawn after the note, never spoken with it.
	let flourish: String?

	init(_ goal: GoalSummary, format: MoneyFormat, thisMonth: Month = GoalWords.currentMonth()) {
		tone = goal.tone.design
		flourish = goal.state == .reached ? "🎯" : nil
		switch goal.state {
		case .active:
			let suggestion = goal.suggestedMonthly.map { "Budget \(format.currency($0)) a month" }
			switch goal.pace {
			case .onTrack(let eta):
				note = "On track for \(GoalWords.etaName(eta, from: thisMonth))"
				detail = suggestion
			case .behind(let needed):
				note = "Not on track, needs \(format.currency(needed)) a month"
				detail = nil
			case .noHistory(let needed):
				note = "Budget \(format.currency(needed)) a month"
				detail = "Too soon to say when"
			case .notAdding(let needed):
				note = "Nothing is being added"
				detail = "Budget \(format.currency(needed)) a month"
			case .tooSlow(let needed):
				note = "More than 100 years away at this pace"
				detail = "Budget \(format.currency(needed)) a month"
			case nil:
				if let suggestion, let month = goal.targetMonth {
					note = suggestion
					detail = "Target \(GoalWords.monthYear(month))"
				} else {
					note = "No target date"
					detail = nil
				}
			}
		case .reached:
			note = "Reached"
			detail = nil
		case .reachedSpent:
			let available = format.currency(goal.available)
			let position = if goal.tone == .overspent {
				"\(available) over"
			} else {
				"\(available) left"
			}
			note = goal.tone == .overspent ? "Reached, then overspent" : "Reached and spent"
			detail = "\(format.currency(goal.spent)) spent, \(position)"
		case .closed:
			note = goal.closedMonth.map { "Closed \(GoalWords.monthYear($0))" } ?? "Closed"
			detail = "\(format.amount(goal.spent)) spent"
		}
	}

	/// The mockups name a near month alone ("On track for March") and a
	/// farther one with its year ("On track for August 2027").
	static func etaName(_ month: Month, from now: Month) -> String {
		let ahead = (Int(month.year) - Int(now.year)) * 12 + Int(month.month) - Int(now.month)
		guard (0...6).contains(ahead) else { return monthYear(month) }
		return date(month)?.formatted(.dateTime.month(.wide)) ?? ""
	}

	static func currentMonth(_ date: Date = AppClock.shared.now, calendar: Calendar = .current) -> Month {
		CivilDate.month(date, calendar: calendar)
	}

	static func monthYear(_ month: Month) -> String {
		date(month)?.formatted(.dateTime.month(.wide).year()) ?? ""
	}

	static func date(_ month: Month) -> Date? {
		month.date()
	}
}
