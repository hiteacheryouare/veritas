import Foundation
import VeritasCore

public enum ProposalWords {
	public static let emptyState = "Paste a proposal from an AI app, or open one from a file."

	public static func source(_ source: ProposalSource) -> String {
		switch source {
		case .paste: "Pasted"
		case .file: "From a file"
		case .otherApp: "From another AI app"
		}
	}

	public static func op(_ op: String) -> String {
		switch op {
		case "budget.set": "Set budget"
		case "budget.move": "Move money"
		case "goal.create": "Create goal"
		case "goal.update": "Update goal"
		case "transaction.categorize": "Categorize transaction"
		case "rule.create": "Create rule"
		default: op
		}
	}

	public static func state(_ state: ProposalChangeState) -> String? {
		switch state {
		case .pending: nil
		case .approved: "Approved"
		case .rejected: "Rejected"
		}
	}

	public static func pending(_ count: UInt32) -> String {
		count == 0 ? "All decided" : "\(count) waiting"
	}

	public static func month(_ month: Month) -> String {
		month.date().map { $0.formatted(.dateTime.month(.wide).year()) } ?? "\(month.year)-\(month.month)"
	}

	public static func value(_ value: ProposalValue, format: MoneyFormat) -> String {
		switch value {
		case .nothing: "None"
		case .amount(let minor): format.currency(minor)
		case .text(let text): text
		}
	}

	public static func noMatch(kind: ProposalRefKind, asked: String) -> String {
		"No \(noun(kind)) named \u{201C}\(asked)\u{201D}."
	}

	public static func noun(_ kind: ProposalRefKind) -> String {
		switch kind {
		case .category: "category"
		case .goal: "goal"
		case .payee: "payee"
		case .account: "account"
		}
	}

	public static func closest(_ names: [String]) -> String {
		"Closest: " + names.joined(separator: ", ")
	}

	public static func received(_ summary: ProposalSummary) -> String? {
		CoreTime.date(summary.receivedAt).map { $0.formatted(.relative(presentation: .named, unitsStyle: .wide)) }
	}
}
