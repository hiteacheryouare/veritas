/// The words on the tour's coach marks.
public enum TourWords {
	public static func text(_ step: TourStep) -> String {
		switch step {
		case .toBudget:
			"To Budget is money that's come into your budget but isn't in an envelope yet. Once you've assigned all of it, the card reads All assigned. If it goes below zero, the card says Overbudgeted until you move budget from an envelope to cover it."
		case .month:
			"The arrows step from one month to the next, and the dot marks this month."
		case .more:
			"Move budget shifts money from one envelope to another. Everything else you can do with an envelope, like adding a note or hiding it, is in its right-click menu."
		}
	}

	/// "2 of 3".
	public static func position(_ number: Int, of count: Int) -> String {
		"\(number) of \(count)"
	}

	/// What VoiceOver reads when a step appears.
	public static func spoken(_ step: TourStep, number: Int, of count: Int) -> String {
		"Tour, step \(number) of \(count). \(text(step))"
	}

	public static func next(isLastStep: Bool) -> String {
		isLastStep ? "Done" : "Next"
	}

	public static let back = "Back"
	public static let skip = "Skip"
}
