import Foundation
import Observation
import VeritasCore

/// What onboarding collects to create a budget (R-IO-0, D53, D56): a name, a
/// currency, the accounts with their starting balances, and the paycheck
/// savings plans. The number format follows the currency and is never asked.
@MainActor
@Observable
public final class NewBudgetSetup: Identifiable {
	public struct AccountDraft: Hashable, Identifiable, Sendable {
		public let id = UUID()
		public var name: String
		public var balance = ""
		public var type: NewAccountKind
		/// An unticked suggestion is left out of the budget.
		public var isOn: Bool
		public var problem: String?

		public init(name: String = "", type: NewAccountKind = .checking, isOn: Bool = true) {
			self.name = name
			self.type = type
			self.isOn = isOn
		}

		var isBlank: Bool {
			name.trimmingCharacters(in: .whitespaces).isEmpty && balance.trimmingCharacters(in: .whitespaces).isEmpty
		}

		/// What the accounts screen offers before the user changes anything.
		public static var suggestions: [AccountDraft] {
			[
				AccountDraft(name: "Checking", type: .checking),
				AccountDraft(name: "Savings", type: .savings),
				AccountDraft(name: "Credit card", type: .creditCard, isOn: false),
				AccountDraft(name: "Cash", type: .cash, isOn: false)
			]
		}
	}

	public static let defaultName = "My Budget"

	public var name = NewBudgetSetup.defaultName
	public private(set) var currencies: [CurrencyOption] = []
	public private(set) var currencyCode = ""
	public var numberStyle = NumberStyle.commaDot
	public var accounts = AccountDraft.suggestions
	public var hasRetirementPlan = false
	public var hasHealthSavingsAccount = false
	public private(set) var isWorking = false
	public private(set) var problem: String?

	@ObservationIgnored private let library: any BudgetLibrary
	@ObservationIgnored private let preferredCurrencyCode: String

	public init(library: any BudgetLibrary, preferredCurrencyCode: String = Locale.current.currency?.identifier ?? "USD") {
		self.library = library
		self.preferredCurrencyCode = preferredCurrencyCode
	}

	public var hasValidName: Bool {
		!name.trimmingCharacters(in: .whitespaces).isEmpty
	}

	public var canCreate: Bool {
		!isWorking && hasValidName && currencies.contains { $0.code == currencyCode }
	}

	public func loadCurrencies() async {
		do {
			currencies = try await library.currencies()
			let preferred = currencies.first { $0.code == preferredCurrencyCode } ?? currencies.first
			if let preferred { choose(currency: preferred.code) }
		} catch {
			problem = Self.message(for: error)
		}
	}

	/// Picking a currency also picks the number style it usually uses.
	public func choose(currency code: String) {
		guard let currency = currencies.first(where: { $0.code == code }) else { return }
		currencyCode = currency.code
		numberStyle = currency.numberStyle
	}

	public func addAccount() {
		accounts.append(AccountDraft())
	}

	public func removeAccount(_ id: AccountDraft.ID) {
		accounts.removeAll { $0.id == id }
	}

	/// The budget to create, or `nil` with each unreadable account's problem set on its row.
	public func budget() async -> NewBudget? {
		guard canCreate else { return nil }
		problem = nil
		guard let accounts = await startingAccounts() else { return nil }
		return NewBudget(
			name: name.trimmingCharacters(in: .whitespaces),
			currencyCode: currencyCode,
			numberStyle: numberStyle,
			accounts: accounts,
			hasRetirementPlan: hasRetirementPlan,
			hasHealthSavingsAccount: hasHealthSavingsAccount
		)
	}

	/// Whether the accounts read cleanly, without making anything.
	public func checkAccounts() async -> Bool {
		await startingAccounts() != nil
	}

	/// The core reads each balance, arithmetic included. Unticked and blank rows are dropped.
	private func startingAccounts() async -> [StartingAccount]? {
		isWorking = true
		defer { isWorking = false }
		var result: [StartingAccount] = []
		var allGood = true
		for index in accounts.indices {
			accounts[index].problem = nil
			let draft = accounts[index]
			guard draft.isOn, !draft.isBlank else { continue }
			let name = draft.name.trimmingCharacters(in: .whitespaces)
			guard !name.isEmpty else {
				accounts[index].problem = "Enter a name for the account."
				allGood = false
				continue
			}
			let text = draft.balance.trimmingCharacters(in: .whitespaces)
			do {
				let balance = text.isEmpty ? 0 : try await library.evaluateAmount(text, style: numberStyle)
				result.append(StartingAccount(name: name, type: draft.type, balance: balance))
			} catch {
				accounts[index].problem = Self.message(for: error)
				allGood = false
			}
		}
		return allGood ? result : nil
	}

	private static func message(for error: any Error) -> String {
		let unread = "We couldn't read this balance. Try again, or leave it blank to start at 0."
		if case FfiError.Internal = error { return unread }
		return switch ErrorPresentation(error, during: .creating) {
		case .inline(let message): message
		case .alert(let alert): [alert.title + ".", alert.message].compactMap(\.self).joined(separator: " ")
		default: unread
		}
	}
}
