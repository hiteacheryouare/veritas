import Foundation
import VeritasCore

/// The balances that tell two accounts with one name apart in a list of payees. Every other payee has none.
struct RepeatedTransfers: Hashable, Sendable {
	private let balances: [String: String]

	init(payees: [PayeeDetail] = [], accounts: [AccountDetail] = [], format: MoneyFormat = MoneyFormat()) {
		let totals = Dictionary(accounts.map { ($0.id, $0.total) }, uniquingKeysWith: { first, _ in first })
		let repeated = Dictionary(grouping: payees.filter { $0.transferAccountId != nil }, by: \.name).values.filter { $0.count > 1 }
		balances = Dictionary(uniqueKeysWithValues: repeated.joined().compactMap { payee in
			payee.transferAccountId.flatMap { totals[$0] }.map { (payee.id, format.currency($0)) }
		})
	}

	func balance(of payee: PayeeDetail) -> String? { balances[payee.id] }
}

/// Names for the ids bills and rules carry, and the choices their pickers offer.
public struct BudgetNames: Hashable, Sendable {
	public let payees: [PayeeDetail]
	public let accounts: [AccountDetail]
	public let categoryGroups: [EnvelopeGroup]
	private let repeatedTransfers: RepeatedTransfers

	public static let empty = BudgetNames(payees: [], accounts: [], categoryGroups: [])

	public init(payees: [PayeeDetail], accounts: [AccountDetail], categoryGroups: [EnvelopeGroup], format: MoneyFormat = MoneyFormat()) {
		self.payees = payees
		self.accounts = accounts
		self.categoryGroups = categoryGroups
		repeatedTransfers = RepeatedTransfers(payees: payees, accounts: accounts, format: format)
	}

	public var openAccounts: [AccountDetail] { accounts.filter { !$0.closed } }

	/// How the bill and rule payee pickers list a payee. `receives` is nil where the direction isn't known.
	public func payeeLabel(_ payee: PayeeDetail, receives: Bool?) -> String {
		[PayeeText(payee, receives: receives).label, repeatedTransfers.balance(of: payee)].compactMap(\.self).joined(separator: "  ")
	}

	public func payee(_ id: String?) -> String? { id.flatMap { id in payees.first { $0.id == id }?.name } }
	public func account(_ id: String?) -> String? { id.flatMap { id in accounts.first { $0.id == id }?.name } }
	public func categoryGroup(_ id: String?) -> String? { id.flatMap { id in categoryGroups.first { $0.id == id }?.name } }

	public func isIncome(_ category: String?) -> Bool {
		categoryGroups.contains { group in group.isIncome && group.envelopes.contains { $0.id == category } }
	}

	/// A payee as the bill editor's rows hold it: an account for another account's payee.
	public func party(_ payeeID: String?) -> BillParty? {
		payeeID.flatMap { id in payees.first { $0.id == id } }.map { payee in
			payee.transferAccountId.map { .account(accountId: $0) } ?? .payee(payeeId: payee.id)
		}
	}

	/// A payee in the bill editor. An account is its plain name, because the row says which way the money goes.
	public func plainLabel(_ payee: PayeeDetail) -> String {
		[payee.name, repeatedTransfers.balance(of: payee)].compactMap(\.self).joined(separator: "  ")
	}

	public func category(_ id: String?) -> String? {
		guard let id else { return nil }
		for group in categoryGroups {
			if let envelope = group.envelopes.first(where: { $0.id == id }) { return envelope.name }
		}
		return nil
	}
}

public extension WorkspaceModel {
	/// Payees, accounts and this month's category groups, for pickers and sentences.
	func budgetNames() async -> BudgetNames {
		let today = Self.today()
		guard let month = Month(date: today) else { return .empty }
		let format = format
		return await report { session in
			async let payees = session.payees()
			async let accounts = session.accounts()
			async let budget = session.budgetMonth(month, today: today)
			return try await BudgetNames(payees: payees, accounts: accounts.accounts, categoryGroups: budget.groups, format: format)
		} ?? .empty
	}
}
