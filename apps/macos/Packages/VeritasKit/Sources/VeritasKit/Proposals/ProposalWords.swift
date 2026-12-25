import Foundation
import VeritasCore

public enum ProposalWords {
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
		case "budget.move": "Move budget"
		case "goal.create": "Create goal"
		case "goal.update": "Update goal"
		case "transaction.categorize": "Change envelope"
		case "rule.create": "Create rule"
		default: op
		}
	}

	/// The undo toast after one change is approved.
	public static func approved(_ op: String) -> String {
		switch op {
		case "budget.set": "Changed the budgeted amount"
		case "budget.move": "Moved budget between envelopes"
		case "goal.create": "Created the goal"
		case "goal.update": "Updated the goal"
		case "transaction.categorize": "Changed the envelope"
		case "rule.create": "Created the rule"
		default: "Approved the change"
		}
	}

	public static func state(_ state: ProposalChangeState) -> String? {
		switch state {
		case .pending: nil
		case .approved: "Approved"
		case .rejected: "Dismissed"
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
		"We couldn't find \(article(noun(kind))) named \u{201C}\(asked)\u{201D}."
	}

	/// "an envelope", "a goal".
	public static func article(_ noun: String) -> String {
		"\(noun.first.map { "aeiou".contains($0) } == true ? "an" : "a") \(noun)"
	}

	public static func noun(_ kind: ProposalRefKind) -> String {
		switch kind {
		case .category: "envelope"
		case .goal: "goal"
		case .payee: "payee"
		case .account: "account"
		}
	}

	public static func closest(_ names: [String]) -> String {
		"Closest matches: " + names.joined(separator: ", ")
	}

	public static func received(_ summary: ProposalSummary) -> String? {
		CoreTime.date(summary.receivedAt).map { $0.formatted(.relative(presentation: .named, unitsStyle: .wide)) }
	}
}
