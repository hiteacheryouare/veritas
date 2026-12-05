import Foundation
import VeritasCore

extension StubAccounts {
	/// The stub's own reading of an account's type: pinned, else the loan
	/// terms or the budget side.
	func typeInfo(_ id: String, pending: AccountType? = nil) throws -> AccountTypeInfo {
		try lock.withLock {
			guard let account = accounts.first(where: { $0.id == id }) else { throw FfiError.NotFound(entity: "account", id: id) }
			let pinned = pending ?? pinnedTypes[id]
			let isLoan = pinned.map { $0 == .loan || $0 == .credit } ?? (loans[id] != nil)
			let type: AccountType = switch (account.offBudget, isLoan) {
			case (false, false): .cash
			case (false, true): .credit
			case (true, false): .investmentOrOtherAsset
			case (true, true): .loan
			}
			return AccountTypeInfo(
				accountId: id,
				name: account.name,
				balance: account.total,
				offBudget: account.offBudget,
				accountType: type,
				title: type.title,
				groupTitle: type.groupTitle,
				sentence: Self.sentence(type),
				reason: pinned != nil ? "Set by you." : (loans[id] != nil ? "It has loan details." : "Nothing marks it as a debt."),
				onBudgetLoanLine: !account.offBudget && loans[id] != nil ? "Payments into it are moving money, not Debt paydown. Move it off budget to count them as Debt paydown." : nil,
				actualType: nil,
				choices: account.offBudget ? [.investmentOrOtherAsset, .loan] : [.cash, .credit],
				movedInto: []
			)
		}
	}

	func migrationAccounts(pending: [PendingAccountType]) throws -> [MigrationAccount] {
		let open = lock.withLock { accounts.filter { !$0.closed } }
		return try open.map { account in
			let detected = try typeInfo(account.id)
			let chosen = try typeInfo(account.id, pending: pending.first { $0.accountId == account.id }?.accountType)
			let changed = chosen.accountType != detected.accountType
			return MigrationAccount(
				detected: detected,
				chosen: chosen,
				changeLine: changed ? "\(account.name) changes from \(detected.title) to \(chosen.title) and is listed under \(chosen.groupTitle)." : nil
			)
		}
	}

	private static func sentence(_ type: AccountType) -> String {
		switch type {
		case .cash: "Counts as budget cash, and moving money to another budget account is never an expense."
		case .credit: "A debt inside your budget: charges are Expenses when you make them, and paying it from another budget account is moving money, not Debt paydown."
		case .investmentOrOtherAsset: "An asset outside your budget: money you move into it is Savings only under a savings category."
		case .loan: "A debt outside your budget: a payment into it is Debt paydown only under a debt principal category."
		}
	}
}
