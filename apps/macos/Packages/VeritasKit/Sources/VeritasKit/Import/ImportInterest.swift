import VeritasCore

/// How a file's row stands to an account's interest (docs/finance/interest.md INT-7).
extension ImportPreviewRow {
	public var interest: ImportInterest? {
		if case .interest(let interest) = status { interest } else { nil }
	}

	/// A sure match for the same amount leaves nothing to choose.
	public var asksAboutInterest: Bool {
		guard let interest else { return false }
		if interest.asks { return true }
		guard let existing = interest.existing, interest.figure != .banks else { return false }
		return existing.amount != amount
	}

	/// A line that is the interest of a month nothing is recorded for, or more of it than the bank already sent.
	public var addsInterest: Bool {
		guard let interest, !interest.asks else { return false }
		return interest.figure == .missing || interest.figure == .banks
	}

	/// What "Is this the interest?" offers, with the figure it starts on first.
	public var interestChoices: [ImportRowAction] {
		guard let interest else { return [] }
		let choices: [ImportRowAction] = switch interest.figure {
		case .missing: [.asInterest, .add]
		case .estimate: interest.existing?.amount == amount ? [.asInterest, .add] : [.asInterest, .attach, .add]
		case .own: interest.asks ? [.attach, .asInterest, .add] : [.attach, .asInterest]
		case .locked: [.attach, .add]
		case .banks: [.add]
		}
		return choices.filter(allowedActions.contains)
	}

	/// The action that brings the row in, for a row with only a checkbox.
	var including: ImportRowAction { interest?.figure == .missing ? .asInterest : .add }

	/// Whether the action makes a new row rather than filling one in.
	func adds(_ action: ImportRowAction) -> Bool {
		action == .add || action == .asInterest && interest?.figure == .missing
	}
}

extension WorkspaceModel {
	/// The entry a file's line is the interest of, while it waits. A month's and what someone typed can have one date.
	func waitingInterest(_ accountID: String, for line: ImportInterest?) -> InterestEntry? {
		guard let line else { return nil }
		return interest?.accounts.first { $0.accountId == accountID }?.waiting.first { $0.end == line.end && $0.unpaidId == line.unpaidId }
	}
}
