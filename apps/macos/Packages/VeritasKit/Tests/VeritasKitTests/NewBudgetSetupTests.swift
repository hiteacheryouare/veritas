import Foundation
import Testing
import VeritasCore
import VeritasKit

/// R-IO-0, D53, D56.
@MainActor
struct NewBudgetSetupTests {
	let library = SetupLibrary()

	@Test func theCurrencyDefaultsToThePreferredOneAndSetsItsNumberFormat() async {
		let setup = NewBudgetSetup(library: library, preferredCurrencyCode: "EUR")
		await setup.loadCurrencies()
		#expect(setup.currencyCode == "EUR")
		#expect(setup.numberStyle == .dotComma)
		setup.choose(currency: "USD")
		#expect(setup.numberStyle == .commaDot)
		setup.numberStyle = .spaceComma
		#expect(setup.numberStyle == .spaceComma)
	}

	@Test func everyAccountTypeBelongsToOneSidebarGroup() {
		#expect(NewAccountKind.allCases.map(\.group) == [.cash, .cash, .cash, .credit, .credit, .investments, .investments, .investments, .investments, .investments, .loans, .loans, .loans, .loans, .loans])
		#expect(NewAccountKind.allCases.filter(\.isOwed) == [.creditCard, .lineOfCredit, .studentLoan, .mortgage, .autoLoan, .personalLoan, .loan])
		#expect(NewAccountKind.checking == NewBudgetSetup.AccountDraft().type)
	}

	@Test func anUnknownPreferredCurrencyFallsBackToTheFirst() async {
		let setup = NewBudgetSetup(library: library, preferredCurrencyCode: "XYZ")
		await setup.loadCurrencies()
		#expect(setup.currencyCode == "USD")
	}

	@Test func theDefaultsMakeABudgetWithoutAnyAnswer() async throws {
		let setup = NewBudgetSetup(library: library, preferredCurrencyCode: "USD")
		await setup.loadCurrencies()
		#expect(setup.name == "My Budget")
		#expect(setup.canCreate)
		let budget = try #require(await setup.budget())
		#expect(budget == NewBudget(
			name: "My Budget",
			currencyCode: "USD",
			numberStyle: .commaDot,
			accounts: [
				StartingAccount(name: "Checking", type: .checking, balance: 0),
				StartingAccount(name: "Savings", type: .savings, balance: 0)
			],
			hasRetirementPlan: false,
			hasHealthSavingsAccount: false
		))
	}

	@Test func aBlankNameStopsTheBudget() async {
		let setup = NewBudgetSetup(library: library, preferredCurrencyCode: "USD")
		await setup.loadCurrencies()
		setup.name = "   "
		#expect(!setup.hasValidName)
		#expect(!setup.canCreate)
		#expect(await setup.budget() == nil)
	}

	@Test func theAnswersProduceTheBudgetToCreate() async throws {
		let setup = NewBudgetSetup(library: library, preferredCurrencyCode: "USD")
		await setup.loadCurrencies()
		setup.name = " Household "
		setup.accounts[0].balance = "2,140.18"
		setup.addAccount()
		setup.accounts[4].name = "Brokerage"
		setup.accounts[4].balance = "24310.55"
		setup.accounts[4].type = .investment
		setup.addAccount()
		setup.hasRetirementPlan = true
		let budget = try #require(await setup.budget())
		#expect(budget == NewBudget(
			name: "Household",
			currencyCode: "USD",
			numberStyle: .commaDot,
			accounts: [
				StartingAccount(name: "Checking", type: .checking, balance: 214_018),
				StartingAccount(name: "Savings", type: .savings, balance: 0),
				StartingAccount(name: "Brokerage", type: .investment, balance: 2_431_055)
			],
			hasRetirementPlan: true,
			hasHealthSavingsAccount: false
		))
	}

	@Test func anUntickedSuggestionIsLeftOutEvenWithABalance() async throws {
		let setup = NewBudgetSetup(library: library, preferredCurrencyCode: "USD")
		await setup.loadCurrencies()
		setup.accounts[1].isOn = false
		setup.accounts[2].balance = "300"
		let budget = try #require(await setup.budget())
		#expect(budget.accounts.map(\.name) == ["Checking"])
	}

	@Test func anAccountWithABalanceButNoNameIsCaughtOnItsRow() async {
		let setup = NewBudgetSetup(library: library, preferredCurrencyCode: "USD")
		await setup.loadCurrencies()
		setup.addAccount()
		setup.accounts[4].balance = "100"
		#expect(await setup.budget() == nil)
		#expect(setup.accounts[4].problem == "Enter a name for the account.")
	}

	@Test func aBalanceTheCoreCantReadShowsTheCoresMessageOnItsRow() async {
		let setup = NewBudgetSetup(library: library, preferredCurrencyCode: "USD")
		await setup.loadCurrencies()
		setup.accounts[0].balance = "12..5"
		#expect(await setup.budget() == nil)
		#expect(setup.accounts[0].problem == "Can't read 12..5 as an amount.")
		setup.accounts[0].balance = "12.5"
		#expect(await setup.budget() != nil)
		#expect(setup.accounts[0].problem == nil)
	}

	@Test func noAccountsIsAllowed() async throws {
		let setup = NewBudgetSetup(library: library, preferredCurrencyCode: "USD")
		await setup.loadCurrencies()
		for account in setup.accounts { setup.removeAccount(account.id) }
		let budget = try #require(await setup.budget())
		#expect(budget.accounts.isEmpty)
	}

	@Test func aFailedCreateSaysNothingWasSavedAndRetriesIntoTheSameFolder() async throws {
		library.createErrors = [.Storage(message: "disk I/O error")]
		let model = WorkspaceModel(library: library, format: MoneyFormat())
		let budget = NewBudget(name: "Household", currencyCode: "USD", numberStyle: .commaDot, accounts: [], hasRetirementPlan: false, hasHealthSavingsAccount: false)
		await model.createBudget(budget)
		#expect(model.phase == .empty)
		#expect(model.alert?.title == "We couldn't create the budget")
		await model.retryFailedAction()
		#expect(model.phase == .open)
		#expect(Set(library.createDirectories).count == 1)
	}
}

final class SetupLibrary: BudgetLibrary, @unchecked Sendable {
	@Guarded var created: [NewBudget] = []
	@Guarded var createDirectories: [URL] = []
	@Guarded var createErrors: [FfiError] = []

	func newBudgetDirectory() -> URL {
		URL(filePath: "/tmp/budgets/\(UUID().uuidString)", directoryHint: .isDirectory)
	}

	func open(document: URL) async throws -> any BudgetSession {
		throw FfiError.NotFound(entity: "budget", id: document.lastPathComponent)
	}

	func importActualZip(_ zip: URL, saveAs document: URL) async throws -> any BudgetSession {
		throw FfiError.NotAnActualBudget(message: "Not used here.")
	}

	func createBudget(_ budget: NewBudget, saveAs document: URL) async throws -> any BudgetSession {
		createDirectories.append(document)
		if !createErrors.isEmpty { throw createErrors.removeFirst() }
		created.append(budget)
		return SetupSession(name: budget.name)
	}

	func currencies() async throws -> [CurrencyOption] {
		FakeAmounts.currencies
	}

	func evaluateAmount(_ text: String, style: NumberStyle) async throws -> Int64 {
		try FakeAmounts.evaluate(text)
	}
}

private final class SetupSession: BudgetSession {
	let name: String
	let canExport = false

	init(name: String) {
		self.name = name
	}

	func overview() async throws -> BudgetOverview {
		BudgetOverview(name: name, document: URL(filePath: "/tmp/budget"), readOnly: nil, accountGroups: [])
	}

	func undo() async throws {}
	func redo() async throws {}
	func maintain() async throws {}
	func exportActualZip(to destination: URL, options: ActualExportOptions) async throws -> [AuditFinding] { [] }
	func observeChanges(_ changed: @escaping @Sendable () -> Void) async throws {}
	func close() async {}
}

struct SidebarGroupTitleTests {
	@Test func groupTitlesAreRyansWording() {
		#expect(VeritasCore.AccountGroup.allCases.map(\.title) == ["Cash", "Credit", "Investments & other assets", "Loans"])
	}
}
