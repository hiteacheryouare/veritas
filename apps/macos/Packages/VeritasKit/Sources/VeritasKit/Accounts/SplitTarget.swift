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

extension WorkspaceModel {
	/// The envelope money to or from an account outside the budget opens on (LN-17), or the only one a loan's principal can take.
	func suggestedEnvelope(from: String, to: String) async -> String? {
		guard let question = await report({ try await $0.transferQuestion(from: from, to: to, categoryID: nil, isTransfer: false) }) ?? nil else { return nil }
		if let category = question.categoryId { return category }
		guard !question.incoming, await report({ try await $0.transferPreview(from: from, to: to, amount: 1) })?.toLoan == true,
			case .one(let debt)? = await report({ try await $0.kindTarget(.debtPrincipal) })
		else { return nil }
		return debt
	}
}
