import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// Runs the real core against fixtures/synthetic/small.zip.
struct CoreBudgetLibraryTests {
	let budgets: URL
	let library: CoreBudgetLibrary

	init() {
		budgets = URL.temporaryDirectory.appending(path: "veritas-kit-\(UUID().uuidString)", directoryHint: .isDirectory)
		library = CoreBudgetLibrary(budgetsDirectory: budgets)
	}

	private var smallZip: URL {
		URL(filePath: #filePath)
			.deletingLastPathComponent()
			.appending(path: "../../../../../../fixtures/synthetic/small.zip")
			.standardizedFileURL
	}

	@Test func importingAnActualZipOpensAWritableBudgetInTheBudgetsFolder() async throws {
		defer { try? FileManager.default.removeItem(at: budgets) }
		let session = try await library.importActualZip(smallZip, into: library.newBudgetDirectory())
		let overview = try await session.overview()
		#expect(overview.readOnly == nil)
		#expect(!overview.canUndo && !overview.canRedo)
		#expect(overview.directory.path(percentEncoded: false).hasPrefix(budgets.path(percentEncoded: false)))
		await session.close()
	}

	@MainActor
	@Test func anImportedBudgetIsThereTheNextTimeTheAppOpens() async throws {
		defer { try? FileManager.default.removeItem(at: budgets) }
		let suite = "veritas-relaunch-tests"
		let defaults = try #require(UserDefaults(suiteName: suite))
		defer { defaults.removePersistentDomain(forName: suite) }
		defaults.removePersistentDomain(forName: suite)
		let before = WorkspaceModel(library: library, recents: RecentBudgets(defaults: defaults), format: MoneyFormat())
		await before.importActualZip(smallZip)
		let imported = try #require(before.overview)
		await before.closeBudget()

		let afterRelaunch = WorkspaceModel(library: library, recents: RecentBudgets(defaults: defaults), format: MoneyFormat())
		await afterRelaunch.reopenMostRecent()
		let reopened = try #require(afterRelaunch.overview, "the budget opens again, without a second import")
		#expect(reopened.directory == imported.directory)
		#expect(reopened.accounts.map(\.name) == imported.accounts.map(\.name))
		#expect(reopened.readOnly == nil, "the closed window let the budget go")
		await afterRelaunch.closeBudget()
	}

	@Test func aSecondWindowOnTheSameBudgetIsReadOnly() async throws {
		// R-REL-6
		defer { try? FileManager.default.removeItem(at: budgets) }
		let first = try await library.importActualZip(smallZip, into: library.newBudgetDirectory())
		let directory = try await first.overview().directory
		let second = try await library.open(directory: directory)
		#expect(try await second.overview().readOnly == .openElsewhere)
		await second.close()
		await first.close()
		let reopened = try await library.open(directory: directory)
		#expect(try await reopened.overview().readOnly == nil)
		await reopened.close()
	}

	@Test func aZipThatIsntABudgetFailsWithTheCoresError() async throws {
		defer { try? FileManager.default.removeItem(at: budgets) }
		try FileManager.default.createDirectory(at: budgets, withIntermediateDirectories: true)
		let notABudget = budgets.appending(path: "notes.zip")
		try Data("not a zip".utf8).write(to: notABudget)
		await #expect {
			_ = try await library.importActualZip(notABudget, into: library.newBudgetDirectory())
		} throws: { error in
			guard let error = error as? FfiError else { return false }
			switch error {
			case .NotAnActualBudget, .Io: return true
			default: return false
			}
		}
	}

	@Test func theSidebarShowsTheCoresAccountGroups() async throws {
		defer { try? FileManager.default.removeItem(at: budgets) }
		let session = try await library.importActualZip(smallZip, into: library.newBudgetDirectory())
		let overview = try await session.overview()
		#expect(!overview.accounts.isEmpty)
		#expect(overview.accountGroups.allSatisfy { !$0.accounts.isEmpty })
		#expect(Set(overview.accountGroups.map(\.name)).isSubset(of: ["Cash", "Credit", "Investments & Other assets", "Loans"]))
		for group in overview.accountGroups {
			#expect(group.isLiability == ["Credit", "Loans"].contains(group.name), "\(group.name): ST-9.1 places Credit and Loans as liabilities")
		}
		await session.close()
	}

	@Test func anExportedZipImportsAgainWithTheSameAccounts() async throws {
		// R-IO-2
		defer { try? FileManager.default.removeItem(at: budgets) }
		let session = try await library.importActualZip(smallZip, into: library.newBudgetDirectory())
		#expect(session.canExport)
		let before = try await session.overview().accounts
		let zip = budgets.appending(path: "export.zip")
		_ = try await session.exportActualZip(to: zip)
		await session.close()
		#expect(FileManager.default.fileExists(atPath: zip.path(percentEncoded: false)))
		let again = try await library.importActualZip(zip, into: library.newBudgetDirectory())
		#expect(try await again.overview().accounts == before)
		await again.close()
	}

	@Test func aNewBudgetOpensWithItsAccountsInTheirGroups() async throws {
		// R-IO-0, D56, ST-9.2
		defer { try? FileManager.default.removeItem(at: budgets) }
		let budget = NewBudget(
			name: "Household", currencyCode: "USD", numberStyle: .commaDot,
			accounts: [
				StartingAccount(name: "Checking", type: .checking, balance: 214_018),
				StartingAccount(name: "Visa", type: .creditCard, balance: 61_233),
				StartingAccount(name: "Car loan", type: .loan, balance: 980_000)
			],
			hasRetirementPlan: true, hasHealthSavingsAccount: false
		)
		let session = try await library.createBudget(budget, into: library.newBudgetDirectory())
		let overview = try await session.overview()
		#expect(overview.name == "Household")
		let groups = Dictionary(uniqueKeysWithValues: overview.accountGroups.map { group in (group.name, group.accounts.map(\.name)) })
		#expect(groups["Cash"] == ["Checking"])
		#expect(groups["Credit"] == ["Visa"])
		#expect(groups["Loans"] == ["Car loan"])
		#expect(groups["Investments & Other assets"]?.count == 1, "the 401(k)")
		// ST-9.1: the core places Credit and Loans as liabilities; the balance graph reads this.
		let liability = Dictionary(uniqueKeysWithValues: overview.accountGroups.map { ($0.name, $0.isLiability) })
		#expect(liability["Loans"] == true, "a loan is a liability")
		#expect(liability["Credit"] == true, "a card is a liability")
		#expect(liability["Cash"] == false)
		#expect(liability["Investments & Other assets"] == false)
		let balances = Dictionary(uniqueKeysWithValues: overview.accounts.map { ($0.name, $0.balance) })
		#expect(balances["Checking"] == 214_018)
		#expect(balances["Visa"] == -61_233)
		#expect(balances["Car loan"] == -980_000)
		await session.close()
		#expect(try await library.listBudgets().first?.name == "Household")
	}

	@Test func aCancelledImportStopsAndLeavesNothingBehind() async throws {
		defer { try? FileManager.default.removeItem(at: budgets) }
		let library = library
		let smallZip = smallZip
		let directory = library.newBudgetDirectory()
		let task = Task {
			while !Task.isCancelled { await Task.yield() }
			return try await library.importActualZip(smallZip, into: directory)
		}
		task.cancel()
		await #expect {
			_ = try await task.value
		} throws: { error in
			guard case FfiError.Cancelled = error else { return false }
			return true
		}
		#expect(!FileManager.default.fileExists(atPath: directory.path(percentEncoded: false)))
	}

	@Test func currenciesComeFromActualsTable() async throws {
		let currencies = try await library.currencies()
		#expect(currencies.first?.code == "")
		#expect(currencies.contains { $0.code == "USD" && $0.numberStyle == .commaDot })
		#expect(currencies.contains { $0.code == "EUR" })
	}

	@Test func amountsAreReadTheWayActualReadsThem() async throws {
		#expect(try await library.evaluateAmount("12.50+3", style: .commaDot) == 1_550)
		#expect(try await library.evaluateAmount("1.234,56", style: .dotComma) == 123_456)
		await #expect {
			_ = try await library.evaluateAmount("12+", style: .commaDot)
		} throws: { error in
			guard case FfiError.Invalid = error else { return false }
			return true
		}
	}
}
