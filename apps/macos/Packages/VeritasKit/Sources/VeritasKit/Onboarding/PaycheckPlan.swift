import Foundation

/// What onboarding was told about the paycheck. It is kept on this Mac beside
/// the budget, not in the budget file.
public struct PaycheckPlan: Codable, Hashable, Sendable {
	public enum Cadence: String, Codable, CaseIterable, Sendable {
		case weekly
		case everyTwoWeeks
		case twiceMonthly
		case monthly
		case varies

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

	public var amount: Int64
	public var cadence: Cadence

	public init(amount: Int64, cadence: Cadence) {
		self.amount = amount
		self.cadence = cadence
	}
}
