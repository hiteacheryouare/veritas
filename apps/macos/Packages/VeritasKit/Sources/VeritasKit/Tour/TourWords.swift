/// The words on the tour's coach marks.
public enum TourWords {
	public static func text(_ step: TourStep) -> String {
		switch step {
		case .toBudget:
			"To Budget is money that came into your budget and isn't in an envelope yet. Assign it until this reads zero. If it goes below zero, the card says Overbudgeted: move budget from an envelope to cover it."
		case .month:
			"Switch months here. The dot marks this month."
		case .more:
			"Move budget shifts money between envelopes. Right-click an envelope for its notes, hiding and more."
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
