import Foundation
import VeritasCore

public struct ReadOnlyNotice: Hashable, Sendable {
	public enum Action: Hashable, Sendable {
		case showIntegrityReport

		public var title: String {
			switch self {
			case .showIntegrityReport: "Show Report"
			}
		}
	}

	public let message: String
	public let action: Action?
	public let learnMore: URL?

	public init(message: String, action: Action?, learnMore: URL? = nil) {
		self.message = message
		self.action = action
		self.learnMore = learnMore
	}
}

public extension ReadOnlyKind {
	var notice: ReadOnlyNotice {
		switch self {
		case .newerActualVersion:
			ReadOnlyNotice(message: "A newer version of Actual saved this budget, so it's read-only. Update Veritas to edit it.", action: nil)
		case .trackingBudget:
			ReadOnlyNotice(message: "This is a tracking budget, and Veritas edits envelope budgets only, so it's read-only here.", action: nil)
		case .openElsewhere:
			ReadOnlyNotice(message: "This budget is open in another window, so it's read-only here. Close it there to edit it.", action: nil)
		case .openOnAnotherMac:
			ReadOnlyNotice(message: "This budget is open on another Mac, so it's read-only here.", action: nil)
		case .auditFailed:
			ReadOnlyNotice(message: "We found problems in this budget. Edits cannot be made.", action: .showIntegrityReport, learnMore: GuideLink.integrityProblems)
		case .newerVeritasSchema:
			ReadOnlyNotice(message: "A newer version of Veritas changed this budget, so it's read-only. Update Veritas to edit it.", action: nil)
		}
	}
}
