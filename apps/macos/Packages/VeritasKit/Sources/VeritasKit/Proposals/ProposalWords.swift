import Foundation
import VeritasCore

public enum ProposalWords {
	public static func source(_ source: ProposalSource) -> String {
		switch source {
		case .paste: "Pasted"
		case .file: "From a file"
		case .otherApp: "From your AI app"
		}
	}

	/// The undo toast after one change is approved.
	public static func approved(_ op: String) -> String {
		switch op {
		case "budget.set": "Changed the budgeted amount"
		case "budget.move": "Moved budget"
		case "goal.create": "Added the goal"
		case "goal.update": "Changed the goal"
		case "transaction.categorize": "Changed the envelope"
		case "rule.create": "Added the rule"
		default: "Approved the suggestion"
		}
	}

	public static func approvedAll(_ count: Int) -> String { "Approved \(count) suggestions" }
	public static let dismissed = "Dismissed the suggestion"
	public static func dismissedAll(_ count: Int) -> String { "Dismissed \(count) suggestions" }
	public static let removed = "Removed the suggestions"

	public static func state(_ state: ProposalChangeState) -> String? {
		switch state {
		case .pending: nil
		case .approved: "Approved"
		case .rejected: "Dismissed"
		}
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

	/// Several items share the name; the picker under this settles which.
	public static func asked(_ name: String) -> String {
		"The AI app asked for \u{201C}\(name)\u{201D}, and this budget has more than one."
	}

	public static func choose(_ kind: ProposalRefKind) -> String { "Choose \(article(noun(kind)))" }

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
		names.count == 1 ? "The closest name is \(endWithPeriod(names[0]))" : "The closest names are \(endWithPeriod(names.formatted(.list(type: .and))))"
	}

	public static func received(_ summary: ProposalSummary) -> String? {
		CoreTime.date(summary.receivedAt).map { $0.formatted(.relative(presentation: .named, unitsStyle: .wide)) }
	}
}
