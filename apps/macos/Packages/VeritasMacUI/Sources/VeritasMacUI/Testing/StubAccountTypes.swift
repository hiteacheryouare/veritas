#if DEBUG
import Foundation
import VeritasCore

extension StubAccounts {
	/// ST-11.10.1, as the core's picker offers it.
	static let labelTable: [(code: String, title: String, type: AccountType, sentence: String)] = [
		("checking", "Checking", .cash, "A bank account for everyday deposits and payments."),
		("savings", "Savings", .cash, "A bank account inside your budget for money you keep apart from checking. Moving money into it from another budget account is moving money, not the Savings line of reports."),
		("cash", "Cash", .cash, "Cash you hold, such as a wallet or a cash box."),
		("credit_card", "Credit card", .credit, "A card whose balance you owe and pay down from another budget account."),
		("line_of_credit", "Line of credit", .credit, "A credit line you borrow from and pay back, kept inside your budget."),
		("brokerage", "Brokerage", .investmentOrOtherAsset, "An account that holds investments such as stocks and funds."),
		("retirement", "Retirement", .investmentOrOtherAsset, "An account set aside for retirement, such as a 401(k) or an IRA."),
		("house", "House", .investmentOrOtherAsset, "A home you own."),
		("vehicle", "Vehicle", .investmentOrOtherAsset, "A car or other vehicle you own."),
		("other_asset", "Other asset", .investmentOrOtherAsset, "Any other asset you keep outside your budget."),
		("student_loan", "Student loan", .loan, "Money you borrowed to pay for school."),
		("mortgage", "Mortgage", .loan, "A loan you took to buy a home."),
		("auto_loan", "Auto loan", .loan, "A loan you took to buy a vehicle."),
		("personal_loan", "Personal loan", .loan, "A loan from a bank or lender that was not for one specific purchase."),
		("other_loan", "Other loan", .loan, "Any other debt you keep outside your budget.")
	]

	private static func isOffBudget(_ type: AccountType) -> Bool {
		type == .investmentOrOtherAsset || type == .loan
	}

	/// The stub's own reading of an account's type: a pinned label, else the
	/// loan terms or the budget side.
	func typeInfo(_ id: String, pending: String? = nil) throws -> AccountTypeInfo {
		try lock.withLock {
			guard let account = accounts.first(where: { $0.id == id }) else { throw FfiError.NotFound(entity: "account", id: id) }
			let pinned = (pending ?? pinnedLabels[id]).flatMap { code in Self.labelTable.first { $0.code == code } }
			let isLoan = pinned.map { $0.type == .loan || $0.type == .credit } ?? (loans[id] != nil)
			let type: AccountType = switch (account.offBudget, isLoan) {
			case (false, false): .cash
			case (false, true): .credit
			case (true, false): .investmentOrOtherAsset
			case (true, true): .loan
			}
			let label = pinned.flatMap { $0.type == type ? $0 : nil }
			return AccountTypeInfo(
				accountId: id,
				name: account.name,
				balance: account.total,
				offBudget: account.offBudget,
				accountType: type,
				headline: label?.title ?? type.title,
				label: label?.code,
				title: type.title,
				groupTitle: type.groupTitle,
				sentence: Self.sentence(type),
				reason: pinned != nil ? "Set by you." : (loans[id] != nil ? "It has loan details." : "Nothing marks it as a debt."),
				onBudgetLoanLine: !account.offBudget && loans[id] != nil ? "Payments into it are moving money, not Debt paydown. Move it off budget to count them as Debt paydown." : nil,
				actualType: nil,
				choices: Self.labelTable
					.filter { Self.isOffBudget($0.type) == account.offBudget }
					.map { AccountLabelChoice(code: $0.code, title: $0.title, sentence: $0.sentence, accountType: $0.type, typeTitle: $0.type.title) },
				movedInto: []
			)
		}
	}

	func migrationAccounts(pending: [PendingAccountType]) throws -> [MigrationAccount] {
		let open = lock.withLock { accounts.filter { !$0.closed } }
		return try open.map { account in
			let detected = try typeInfo(account.id)
			let chosen = try typeInfo(account.id, pending: pending.first { $0.accountId == account.id }?.label)
			let line: String? = if chosen.accountType != detected.accountType {
				"\(account.name) changes from \(detected.title) to \(chosen.title) and is listed under \(chosen.groupTitle)."
			} else if chosen.label != detected.label, !pending.filter({ $0.accountId == account.id }).isEmpty {
				"\(account.name) is labeled \(chosen.headline) and stays under \(chosen.groupTitle)."
			} else {
				nil
			}
			return MigrationAccount(detected: detected, chosen: chosen, changeLine: line)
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
#endif
