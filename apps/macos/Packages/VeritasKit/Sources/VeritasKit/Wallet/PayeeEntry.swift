import Foundation
import Observation
import VeritasCore

/// Who a card paid: someone already in the budget, or a new name.
@MainActor
@Observable
public final class PayeeEntry {
	public private(set) var text = ""
	public private(set) var chosen: PayeeDetail?
	/// Never another account, since what's paid here is spending.
	private var payees: [PayeeDetail] = []

	init() {}

	func load(from workspace: WorkspaceModel) async {
		payees = (await workspace.report { try await $0.payees() } ?? []).filter { $0.transferAccountId == nil }
	}

	public func type(_ typed: String) {
		text = typed
		if chosen?.name != typed { chosen = nil }
	}

	func choose(_ payee: PayeeDetail) {
		chosen = payee
		text = payee.name
	}

	/// Names that start with what's typed, favorites first.
	public var suggestions: [PayeeDetail] {
		let typed = text.trimmingCharacters(in: .whitespaces)
		guard !typed.isEmpty, chosen == nil else { return [] }
		return payees
			.filter { $0.name.localizedStandardRange(of: typed)?.lowerBound == $0.name.startIndex }
			.sorted { ($0.favorite ? 0 : 1, $0.name) < ($1.favorite ? 0 : 1, $1.name) }
			.prefix(8)
			.map(\.self)
	}

	var payee: CardPayee? {
		if let chosen { return .existing(payeeId: chosen.id) }
		let typed = text.trimmingCharacters(in: .whitespaces)
		return typed.isEmpty ? nil : .named(name: typed)
	}
}
