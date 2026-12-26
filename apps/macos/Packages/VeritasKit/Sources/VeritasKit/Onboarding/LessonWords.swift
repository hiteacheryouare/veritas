import Foundation

/// What the budgeting lesson says (design/layouts.md §20). Every line about
/// money follows docs/finance/zero-sum-lesson.md, and every amount in one
/// comes from the board, so a sentence can't disagree with the figures beside it.
public enum LessonWords {
	public static let boardLabel = "The budget in this lesson"
	public static let skip = "Skip the Lesson"
	public static let next = "Next"
	public static let unavailable = "We couldn't open the sample budget this lesson runs on. You can try it again from Help › Replay the Budgeting Lesson."
	/// Under the choices while the first paycheck can still be dragged.
	public static let dragHint = "You can also drag the amount beside To Budget onto an envelope, and it takes a share."
	/// The Budget screen's own column titles.
	public static let budgeted = "Budgeted"
	public static let available = "Available"
	public static let lookBackTitle = "What you chose in May"

	public static func caption(date: String, checking: String) -> String { "\(date), \(checking) in Checking" }

	public static func name(_ envelope: LessonEnvelope) -> String {
		switch envelope {
		case .rent: "Rent"
		case .groceries: "Groceries"
		case .utilities: "Utilities"
		case .car: "Car Repairs"
		case .fun: "Fun Money"
		case .savings: "Savings"
		}
	}

	/// The last step's link to the article. The Help menu has the long title.
	public static let readMore = "Read More"

	/// What just happened: at most two lines at 28 points in a 424-point column.
	public static func headline(_ step: BudgetLesson.Step) -> String {
		switch step {
		case .payday: "Say it's May 1 and you just got paid"
		case .bill: "The electric bill is here"
		case .groceries: "The grocery run went over"
		case .secondPayday: "It's the 15th, and you got paid again"
		case .repair: "The car needs a repair"
		case .monthEnd: "May is over, and you didn't spend it all"
		}
	}

	/// Two or three short sentences about where the household stands. `start` is the board as the step began.
	public static func situation(_ step: BudgetLesson.Step, start: LessonBoard, money: MoneyFormat) -> String {
		func text(_ amount: Int64) -> String { figure(amount, money) }
		switch step {
		case .payday:
			return "Checking has \(text(start.checking)), but \(text(start.available(.rent))) of it is rent due on the 3rd, so that part is in an envelope: an amount you keep for one thing. The other \(text(start.toBudget)) is in To Budget, which is money you haven't decided on yet. Your next paycheck is two weeks away."
		case .bill:
			let kept = start.available(.utilities)
			let utilities = kept > 0
				? "Utilities has \(text(kept)), so you need \(text(BudgetLesson.electricBill - kept)) more, and the rest of the \(text(start.checking)) in Checking is already kept for other things."
				: "Utilities has nothing in it, and the \(text(start.checking)) in Checking is already kept for other things."
			return "Rent went out on the 3rd. Now \(text(BudgetLesson.electricBill)) for electricity is due on the 12th, and you don't get paid again until the 15th. \(utilities)"
		case .groceries:
			return "It cost \(text(short(.groceries, on: start))) more than Groceries had left, so that envelope is below zero. Checking still has \(text(start.checking)), but you're keeping that for other things. The \(text(short(.groceries, on: start))) has to come from somewhere."
		case .secondPayday:
			let behind = [LessonEnvelope.utilities, .groceries].filter { short($0, on: start) > 0 }
			let arrived = "Another \(text(start.toBudget)) is in To Budget."
			let rent = text(BudgetLesson.rent)
			guard !behind.isEmpty else {
				return "\(arrived) It can go to the rest of May, start on June's \(rent) rent, or wait until you decide."
			}
			let covered = text(behind.reduce(0) { $0 + short($1, on: start) })
			return "\(arrived) \(behind.map(name).joined(separator: " and ")) \(behind.count == 1 ? "is" : "are") below zero, so each choice below puts \(covered) \(behind.count == 1 ? "there" : "into them") first. The rest can go to May, start on June's \(rent) rent, or wait until you decide."
		case .repair:
			let kept = start.available(.car)
			let missing = BudgetLesson.carRepair - kept
			let sources = start.toBudget >= missing
				? "can come from another envelope or from the \(text(start.toBudget)) waiting in To Budget."
				: "has to come from somewhere."
			let gap = kept > 0
				? "Car Repairs has \(text(kept)), so the other \(text(missing)) \(sources)"
				: "Car Repairs has nothing in it, so all of it \(sources)"
			return "Fixing it costs \(text(BudgetLesson.carRepair)). \(gap) A cost like this doesn't come every month, so it's easy to leave out of a plan."
		case .monthEnd:
			let rent: String? = switch start.available(.rent) {
			case BudgetLesson.rent: "June's rent is already set aside."
			case let part where part > 0: "\(text(part)) of June's rent is already set aside."
			default: nil
			}
			let toBudget: String? = if start.toBudget < 0 {
				"To Budget starts June \(text(-start.toBudget)) below zero because the car repair was never covered, so your next paycheck has that much less to assign."
			} else if start.toBudget > 0 {
				"To Budget has \(text(start.toBudget)) you haven't decided on, and June's rent isn't set aside yet."
			} else {
				nil
			}
			let groceries = "Groceries has \(text(start.available(.groceries))) left"
			let leftovers = start.available(.fun) > 0
				? "\(groceries) and Fun Money has \(text(start.available(.fun))), and both stay there for June unless you move them."
				: "\(groceries), and it stays there for June unless you move it."
			return [rent, toBudget, leftovers].compactMap(\.self).joined(separator: " ")
		}
	}

	public static func title(_ choice: BudgetLesson.Choice) -> String {
		switch choice {
		case .untilPayday: "Put groceries first"
		case .spread: "Give every envelope a share"
		case .savingsFirst: "Put savings first"
		case .billFromSavings: "Pay the bill with savings"
		case .billFromGroceries: "Pay the bill with grocery money"
		case .billLeft: "Pay the bill and leave Utilities short"
		case .groceriesFromFun: "Cover groceries with fun money"
		case .groceriesFromSavings: "Cover groceries with savings"
		case .groceriesLeft: "Leave Groceries short for now"
		case .nextRent: "Set aside all of June's rent"
		case .halfRent: "Set aside half of June's rent"
		case .onlyMay: "Take care of May and let the rest wait"
		case .repairFromSavings: "Fix the car with savings"
		case .repairFromEveryday: "Fix the car with fun money, then groceries if needed"
		case .repairFromToBudget: "Fix the car with money from To Budget"
		case .repairLeft: "Fix the car and leave its envelope short"
		case .keepLeftovers: "Leave it for June"
		case .sweepLeftovers: "Move it to savings"
		}
	}

	/// Only the first payday needs one: its titles don't say which envelopes get what.
	public static func line(_ choice: BudgetLesson.Choice) -> String? {
		switch choice {
		case .untilPayday: "Groceries get the most, then savings and fun"
		case .spread: "Some for the electric bill and car repairs, too"
		case .savingsFirst: "Savings get the most, then groceries and fun"
		default: nil
		}
	}

	/// What the choice did, in one sentence, costs included. No choice is wrong.
	public static func consequence(_ choice: BudgetLesson.Choice, scene: BudgetLesson.Scene, money: MoneyFormat) -> String {
		func text(_ amount: Int64) -> String { figure(amount, money) }
		func left(in envelope: LessonEnvelope) -> String { text(scene.end.available(envelope)) }
		func taken(from envelope: LessonEnvelope) -> String { text(scene.taken(from: envelope)) }
		let decided = "All \(text(scene.end.checking)) is still in Checking, and To Budget is at zero because you've decided what it's for"
		switch choice {
		case .untilPayday:
			return "\(decided): \(left(in: .groceries)) for groceries, \(left(in: .savings)) for savings and \(left(in: .fun)) for fun, but nothing yet for utilities or car repairs."
		case .spread:
			return "\(decided): a bit of everything, with only \(left(in: .utilities)) for utilities and \(left(in: .car)) for car repairs."
		case .savingsFirst:
			return "\(decided): \(left(in: .savings)) for savings, \(left(in: .groceries)) for groceries and \(left(in: .fun)) for fun, but nothing yet for utilities or car repairs."
		case .billFromSavings:
			return "You moved \(taken(from: .savings)) from Savings to Utilities and the bill is paid, which leaves \(left(in: .savings)) saved."
		case .billFromGroceries:
			return "You moved \(taken(from: .groceries)) from Groceries to Utilities and the bill is paid, which leaves \(left(in: .groceries)) for food until the 15th."
		case .billLeft:
			let gap = text(short(.utilities, on: scene.end))
			let isWholeBill = short(.utilities, on: scene.end) == BudgetLesson.electricBill
			return "The bill is paid, but \(isWholeBill ? "all \(gap)" : "\(gap) of it") was money meant for other envelopes, so Utilities is that much below zero, and if you don't cover it by the end of May, June's To Budget starts \(gap) lower."
		case .groceriesFromFun:
			return "You moved \(taken(from: .fun)) from Fun Money to Groceries, which leaves \(left(in: .fun)) for fun, and Checking didn't change because you only changed the plan."
		case .groceriesFromSavings:
			return "You moved \(taken(from: .savings)) from Savings to Groceries, which leaves \(left(in: .savings)) saved, and Checking didn't change because you only changed the plan."
		case .groceriesLeft:
			let groceries = short(.groceries, on: scene.end)
			let utilities = short(.utilities, on: scene.end)
			return utilities > 0
				? "Groceries is \(text(groceries)) below zero and Utilities is \(text(utilities)) below, and if you don't cover them by the end of May, June's To Budget starts \(text(groceries + utilities)) lower."
				: "Groceries stays \(text(groceries)) below zero, and if you don't cover that by the end of May, June's To Budget starts \(text(groceries)) lower."
		case .nextRent:
			return "June's \(left(in: .rent)) rent is all set aside, which makes the rest of May tighter, with \(left(in: .groceries)) for groceries and \(left(in: .fun)) for fun."
		case .halfRent:
			return "\(left(in: .rent)) of June's rent is set aside and \(text(BudgetLesson.rent - scene.end.available(.rent))) isn't yet, while Savings got \(text(-scene.taken(from: .savings))) and the rest of May has \(left(in: .groceries)) for groceries and \(left(in: .fun)) for fun."
		case .onlyMay:
			return "The rest of May has \(left(in: .groceries)) for groceries and \(left(in: .fun)) for fun, Savings got \(text(-scene.taken(from: .savings))), and \(text(scene.end.toBudget)) waits in To Budget, so June's rent isn't set aside yet."
		case .repairFromSavings:
			return "You moved \(taken(from: .savings)) from Savings to Car Repairs and the car is fixed, which leaves \(left(in: .savings)) saved."
		case .repairFromEveryday:
			guard scene.taken(from: .groceries) > 0 else {
				let fun = scene.end.available(.fun)
				return "You moved \(taken(from: .fun)) from Fun Money to Car Repairs, so groceries didn't change and the last week of May has \(fun > 0 ? text(fun) : "nothing") for fun."
			}
			return "You moved \(taken(from: .fun)) from Fun Money and \(taken(from: .groceries)) from Groceries, so the last week of May has nothing for fun and \(left(in: .groceries)) for food."
		case .repairFromToBudget:
			let waiting = scene.end.toBudget
			return "You moved \(text(scene.start.toBudget - waiting)) from To Budget to Car Repairs and the car is fixed, which leaves \(text(waiting)) waiting, \(text(BudgetLesson.rent - waiting)) less than June's rent."
		case .repairLeft:
			let gap = text(short(.car, on: scene.end))
			return "The car is fixed, but Car Repairs is \(gap) below zero, and if you don't cover that by the end of May, June's To Budget starts \(gap) lower."
		case .keepLeftovers:
			let fun = scene.end.available(.fun)
			return "Groceries starts June with \(left(in: .groceries))\(fun > 0 ? " and Fun Money with \(text(fun))" : "") before you assign anything new, and Savings stays at \(left(in: .savings))."
		case .sweepLeftovers:
			return "You moved \(text(scene.taken(from: .groceries) + scene.taken(from: .fun))) to the Savings envelope, which now has \(left(in: .savings)), so groceries and fun start June at zero and Checking didn't change."
		}
	}

	/// The idea to keep, in one line.
	public static func idea(_ step: BudgetLesson.Step) -> String {
		switch step {
		case .payday: "Decide what money is for before you spend it."
		case .bill: "Your bank balance can't tell you what the money is already for."
		case .groceries: "Going over in one envelope means less for something else."
		case .secondPayday: "Plan with the money that's here, even if it's for next month."
		case .repair: "A little each month spreads out the costs that come rarely."
		case .monthEnd: "What you don't spend stays in its envelope until you move it."
		}
	}

	private static func short(_ envelope: LessonEnvelope, on board: LessonBoard) -> Int64 {
		max(0, -board.available(envelope))
	}

	/// Whole amounts read without their decimals in a sentence: $35, not $35.00.
	private static func figure(_ amount: Int64, _ money: MoneyFormat) -> String {
		amount.isMultiple(of: 100) ? money.wholeCurrency(amount) : money.currency(amount)
	}
}
