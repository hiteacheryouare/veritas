import VeritasCore

extension DepositCadence: CaseIterable {
	public static let allCases: [DepositCadence] = [.weekly, .everyTwoWeeks, .twiceMonthly, .monthly, .varies]

	public var title: String {
		switch self {
		case .weekly: "Weekly"
		case .everyTwoWeeks: "Every two weeks"
		case .twiceMonthly: "Twice a month"
		case .monthly: "Monthly"
		case .varies: "It varies"
		}
	}
}
