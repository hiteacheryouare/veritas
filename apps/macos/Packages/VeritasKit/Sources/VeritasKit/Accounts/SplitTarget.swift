import VeritasCore

/// Where a split line's money goes: an envelope, or another account by its payee.
public enum SplitTarget: Hashable, Sendable {
	case envelope(String?)
	case account(payeeID: String)

	/// Every other open account, for the line's pop-up.
	public static func accounts(payees: [PayeeDetail], accounts: [AccountDetail], besides own: String?) -> [PayeeDetail] {
		let open = Set(accounts.lazy.filter { !$0.closed && $0.id != own }.map(\.id))
		return payees.filter { $0.transferAccountId.map(open.contains) ?? false }
	}
}

/// The two accounts a split line moves money between.
struct LineEnds: Hashable, Sendable {
	let from: String
	let to: String

	init(own: String, other: String, receives: Bool) {
		(from, to) = receives ? (other, own) : (own, other)
	}
}

/// What the core opens a line on, which can be no envelope at all.
struct SuggestedEnvelope: Hashable, Sendable {
	var id: String?
}

extension WorkspaceModel {
	/// The envelope money to or from an account outside the budget opens on (LN-17), or the only one a loan's principal can take.
	/// `nil` when it couldn't be read.
	func suggestedEnvelope(_ ends: LineEnds) async -> SuggestedEnvelope? {
		let (from, to) = (ends.from, ends.to)
		guard let asked = await report({ try await $0.transferQuestion(from: from, to: to, categoryID: nil, isTransfer: false) }) else { return nil }
		guard let question = asked else { return SuggestedEnvelope() }
		if question.categoryId != nil || question.incoming { return SuggestedEnvelope(id: question.categoryId) }
		guard let preview = await report({ try await $0.transferPreview(from: from, to: to, amount: 1) }) else { return nil }
		guard preview.toLoan else { return SuggestedEnvelope() }
		guard let target = await report({ try await $0.kindTarget(.debtPrincipal) }) else { return nil }
		return if case .one(let debt) = target { SuggestedEnvelope(id: debt) } else { SuggestedEnvelope() }
	}
}
