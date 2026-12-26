import Foundation

/// What the budgeting lesson says (design/layouts.md §20). Every line about
/// money follows docs/finance/zero-sum-lesson.md, and every amount in one
/// comes from the board, so a sentence can't disagree with the figures beside it.
public enum LessonWords {
	public static let boardLabel = "TODO(copy) The household's budget"
	public static let skip = "Skip the Lesson"
	public static let next = "Next"
	public static let unavailable = "TODO(copy) lesson can't run"
	/// Under the choices while the first paycheck can still be dragged.
	public static let dragHint = "TODO(copy) or drag"
	/// The Budget screen's own column titles.
	public static let budgeted = "Budgeted"
	public static let available = "Available"
	public static let lookBackTitle = "TODO(copy) your month"

	public static func caption(date: String, checking: String) -> String { "\(date), \(checking) in Checking" }

	public static func name(_ envelope: LessonEnvelope) -> String {
		switch envelope {
		case .rent: "Rent"
		case .groceries: "Groceries"
		case .utilities: "Utilities"
		case .car: "Car repairs"
		case .fun: "Fun money"
		case .savings: "Savings"
		}
	}

	/// What just happened: at most two lines at 28 points in a 424-point column.
	public static func headline(_ step: BudgetLesson.Step) -> String {
		"TODO(copy) \(step)"
	}

	/// Two or three short sentences about where the household stands. `start` is the board as the step began.
	public static func situation(_ step: BudgetLesson.Step, start: LessonBoard, money: MoneyFormat) -> String {
		"TODO(copy) \(step)"
	}

	public static func title(_ choice: BudgetLesson.Choice) -> String {
		"TODO \(choice)"
	}

	public static func line(_ choice: BudgetLesson.Choice) -> String? {
		nil
	}

	/// What the choice did, in one sentence, costs included. No choice is wrong.
	public static func consequence(_ choice: BudgetLesson.Choice, scene: BudgetLesson.Scene, money: MoneyFormat) -> String {
		"TODO(copy) \(choice)"
	}

	/// The idea to keep, in one line.
	public static func idea(_ step: BudgetLesson.Step) -> String {
		"TODO(copy) \(step)"
	}
}
