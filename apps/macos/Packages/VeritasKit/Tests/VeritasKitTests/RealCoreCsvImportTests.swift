import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// The CSV import's model doing what its sheet does, against the real core on
/// fixtures/synthetic/all-features: a bank file into the account on screen,
/// the account and category steps with the D4 group, a created off-budget
/// account that leaves categories off, transfer pairs, and the saved mapping.
@MainActor
struct RealCoreCsvImportTests {
	typealias F = AllFeatures

	private func data(_ lines: [String]) -> Data { Data(lines.joined(separator: "\n").utf8) }

	private func bankModel(_ budget: RealBudget, _ lines: [String]) -> CsvImportModel {
		CsvImportModel(
			workspace: budget.workspace, file: data(["Date,Description,Amount"] + lines), fileName: "bank.csv",
			source: .bank(accountID: F.checking, accountName: "Checking"), today: "2026-12-01"
		)
	}

	private func appModel(_ budget: RealBudget, _ lines: [String]) -> CsvImportModel {
		CsvImportModel(
			workspace: budget.workspace, file: data(["Date,Description,Amount,Category,Account"] + lines), fileName: "everything.csv",
			source: .app(expected: nil), today: "2026-12-01"
		)
	}

	private func map(_ model: CsvImportModel, roles: [CsvRole]) async {
		await model.load()
		for (column, role) in roles.enumerated() { await model.setRole(role, forColumn: column) }
		await model.edit { $0.dateFormat = .yearMonthDay }
	}

	private func amounts(_ budget: RealBudget, account: String, from date: Int = 20_261_126) async throws -> [Int] {
		try await budget.sqlite("SELECT amount FROM transactions WHERE acct = '\(account)' AND date >= \(date) AND tombstone = 0 ORDER BY date, amount")
			.compactMap { Int($0[0]) }
	}

	@Test func aBankCsvIsMappedReviewedAndImportedIntoTheAccountOnScreen() async throws {
		try await RealBudget.with { budget in
			let existing = try await amounts(budget, account: F.checking)
			let model = bankModel(budget, [
				"2026-11-26,Corner Cafe,-45.50", "2026-11-27,Fernwood Market,-12.00", "2026-11-28,Payroll,2500.00"
			])
			await map(model, roles: [.date, .payee, .amount])
			#expect(model.mapper?.ready == true, "\(String(describing: model.mapper?.problems))")
			#expect(model.steps == [.mapper, .review])
			await model.continueFromMapper()
			#expect(model.step == .review)
			#expect(model.preview?.summary.added == 3)
			let plan = try CsvWords.planLines(#require(model.preview).summary, format: model.format)
			#expect(plan.first == "This file has 3 rows, and we'll add all 3.")
			#expect(plan.last?.hasPrefix("Money in ") == true, "\(plan)")
			#expect(model.canApply)
			#expect(await model.apply(), "\(String(describing: model.problem))")
			#expect(model.isFinished)
			var stored = try await amounts(budget, account: F.checking)
			for amount in existing { if let at = stored.firstIndex(of: amount) { stored.remove(at: at) } }
			#expect(stored.sorted() == [-4_550, -1_200, 250_000].sorted())
		}
	}

	/// The core refuses every choice for one it no longer allows, so the list is read again without that one.
	@Test func aRowLinkedToATransactionThatWasDeletedIsShownAgainAndThenImports() async throws {
		try await RealBudget.with { budget in
			func add(_ payee: String, _ amount: Int64, on date: String) async throws -> String {
				let id = UUID().uuidString.lowercased()
				try #require(await budget.workspace.perform(.addTransaction(transaction: TransactionDraft(
					id: id, accountId: F.checking, date: date, amount: amount, payeeId: nil, payeeName: payee, categoryId: nil, notes: nil, cleared: false, splits: []
				))))
				return id
			}
			let deleted = try await add("Corner Cafe", -4_550, on: "2026-11-26")
			_ = try await add("Fernwood Market", -1_200, on: "2026-11-27")
			let before = try await amounts(budget, account: F.checking).count
			let model = bankModel(budget, ["2026-11-26,Corner Cafe,-45.50", "2026-11-27,Fernwood Market,-12.00", "2026-11-28,Payroll,2500.00"])
			await map(model, roles: [.date, .payee, .amount])
			await model.continueFromMapper()
			for row in model.needsChoice.map(\.row) { model.choose(.attach, for: row) }
			await model.settle()
			try #require(model.linked == 2 && model.canApply, "\(model.problem ?? "")")

			try #require(await budget.workspace.perform(.deleteTransactions(transactionIds: [deleted])))
			#expect(await !model.apply())
			#expect(model.problem == ImportWords.changedSinceReview && model.linked == 1 && model.added == 2)
			#expect(model.importChoices.map(\.action) == [.attach], "a choice that's still allowed stays")
			#expect(await model.apply(), "\(model.problem ?? "")")
			#expect(try await amounts(budget, account: F.checking).count == before + 1, "the deleted one is gone and two are added")
		}
	}

	@Test func theSameFileAgainAddsNothingAndTheRememberedMappingIsProposed() async throws {
		try await RealBudget.with { budget in
			let lines = ["2026-11-26,Corner Cafe,-45.50", "2026-11-27,Fernwood Market,-12.00"]
			let first = bankModel(budget, lines)
			await map(first, roles: [.date, .payee, .amount])
			first.mappingName = "Everyday"
			await first.continueFromMapper()
			#expect(await first.apply())

			let saved = try #require(try await budget.workspace.quietly { try await $0.csvSavedMappings() })
			#expect(saved.map(\.name) == ["Everyday"])

			let again = bankModel(budget, lines)
			await again.load()
			guard case .saved(_, let name)? = again.mapper?.proposal else {
				Issue.record("expected the saved mapping, got \(String(describing: again.mapper?.proposal))")
				return
			}
			#expect(name == "Everyday")
			#expect(again.mapper?.ready == true)
			await again.continueFromMapper()
			#expect(again.preview?.summary.added == 0)
			#expect(again.preview?.summary.importedBefore == 2)
			#expect(again.alreadyImportedLine == "This file is already imported. Every row in it is in the budget.")
			#expect(!again.canApply, "nothing is new")
			#expect(!again.offersRemember, "the saved mapping was used as it is")
		}
	}

	@Test func createAllRemainingLeavesALineWithAnExactMatchToItsMatch() async throws {
		try await RealBudget.with { budget in
			let model = appModel(budget, ["2026-11-26,Market,-4.00,Groceries,Checking", "2026-11-27,Bakery,-6.00,Cake,Checking"])
			await map(model, roles: [.date, .payee, .amount, .category, .account])
			await model.continueFromMapper()
			model.setAccount(0, pick: .existing(F.checking))
			await model.settle()
			model.next()
			#expect(model.step == .categories)
			let groceries = try #require(model.preview?.categories.first { $0.text == "Groceries" })
			#expect(groceries.proposed != nil)
			model.createRemainingInImportedGroup()
			#expect(model.categoryDrafts["Groceries"]?.pick == .uncategorized, "the match is the answer for a category that exists")
			#expect(model.categoryDrafts["Cake"]?.pick == .create)
		}
	}

	@Test func theAccountAndCategoryStepsNeedATypeAndAGroupAndLeaveCategoriesOffAnOffBudgetAccount() async throws {
		try await RealBudget.with { budget in
			let model = appModel(budget, [
				"2026-11-26,Tea shop,-4.00,Tea,Checking",
				"2026-11-26,Tea shop,-5.00,Tea,Joint Brokerage",
				"2026-11-27,Bakery,-6.00,Cake,Joint Brokerage",
				"2026-11-27,Old opening,10.00,Starting Balances,Checking"
			])
			await map(model, roles: [.date, .payee, .amount, .category, .account])
			await model.continueFromMapper()
			#expect(model.step == .accounts)
			#expect(model.preview?.accounts.map(\.name) == ["Checking", "Joint Brokerage"])
			#expect(!model.accountsReady, "every account starts as Not imported")

			model.setAccount(0, pick: .existing(F.checking))
			model.setAccount(1, pick: .create)
			#expect(!model.accountsReady, "a new account needs a type, and it has no default")
			#expect(model.accountDrafts[1].kind == nil)
			model.setAccountKind(1, .investment)
			await model.settle()
			#expect(model.accountsReady)
			let brokerage = try #require(model.preview?.accounts[1])
			#expect(brokerage.categorizedRows == 0, "no category is assigned yet")

			model.next()
			#expect(model.step == .categories)
			#expect(model.preview?.categories.map(\.text).sorted() == ["Cake", "Starting Balances", "Tea"])
			let tea = try #require(model.preview?.categories.first { $0.text == "Tea" })
			#expect((tea.onBudgetRows, tea.offBudgetRows) == (1, 1))
			let cake = try #require(model.preview?.categories.first { $0.text == "Cake" })
			#expect((cake.onBudgetRows, cake.offBudgetRows) == (0, 1))

			model.setCategory("Tea", pick: .create)
			#expect(!model.categoriesReady, "a new category needs a group the user chose")
			model.createRemainingInImportedGroup()
			#expect(model.categoryDrafts["Starting Balances"]?.pick == .uncategorized, "the core refuses that name")
			#expect(model.categoryDrafts["Cake"]?.group == .new)
			#expect(model.categoryDrafts["Tea"]?.group == CsvImportModel.GroupPick.none, "a line the user chose to create keeps its own group choice")
			model.setCategoryGroup("Tea", .new)
			model.setNewGroupName("Tea", CsvWords.importedGroup)
			#expect(model.categoriesReady)
			await model.settle()

			let preview = try #require(model.preview)
			let left = "2 rows go into Joint Brokerage, which is off budget and doesn't use categories. Their categories were left off."
			#expect(preview.losses.contains(left), "\(preview.losses)")
			#expect(preview.losses.contains("1 category will be created."), "Cake has no on-budget row: \(preview.losses)")
			let brokerageLine = try #require(preview.accounts.last)
			#expect(brokerageLine.categoriesLeftOff == 2)

			model.next()
			#expect(model.step == .review)
			#expect(await model.apply(), "\(String(describing: model.problem))")

			let groups = try await budget.sqlite("SELECT name FROM category_groups WHERE tombstone = 0").map { $0[0] }
			#expect(groups.filter { $0 == CsvWords.importedGroup }.count == 1)
			let names = try await budget.sqlite("SELECT name FROM categories WHERE tombstone = 0").map { $0[0] }
			#expect(names.contains("Tea"))
			#expect(!names.contains("Cake"), "no on-budget row would use it")
			let brokerageRows = try await budget.sqlite(
				"SELECT t.category, t.amount FROM transactions t JOIN accounts a ON a.id = t.acct WHERE a.name = 'Joint Brokerage' AND t.tombstone = 0"
			)
			#expect(brokerageRows.count == 2)
			#expect(brokerageRows.allSatisfy { $0[0] == "NULL" }, "an off-budget account holds no category")
		}
	}

	@Test func halvesOfATransferAreOfferedAfterTheImportAndLinkedOnlyWhenTicked() async throws {
		try await RealBudget.with { budget in
			let model = appModel(budget, [
				"2026-11-26,To savings,-300.00,,Checking",
				"2026-11-27,From checking,300.00,,Rainy Day"
			])
			await map(model, roles: [.date, .payee, .amount, .category, .account])
			await model.continueFromMapper()
			model.setAccount(0, pick: .existing(F.checking))
			model.setAccount(1, pick: .create)
			model.setAccountKind(1, .savings)
			await model.settle()
			model.next()
			if model.step == .categories { model.next() }
			#expect(model.step == .review)
			#expect(await model.apply(), "\(String(describing: model.problem))")
			#expect(model.step == .pairs)
			let pair = try #require(model.pairs.first)
			#expect(pair.amount == 30_000)
			#expect(model.selectedPairs.isEmpty, "nothing is ticked for the user")
			#expect(!model.canMakeTransfers)
			#expect(pair.message == nil, "neither row has a category, so linking changes none")

			model.togglePair(pair)
			await model.makeSelectedTransfers()
			#expect(model.isFinished)
			let linked = try await budget.sqlite("SELECT count(*) FROM transactions WHERE transferred_id IS NOT NULL AND date >= 20261126 AND tombstone = 0")
			#expect(linked.first?.first == "2")
		}
	}

	@Test func savedMappingsCanBeRenamedAndDeletedWithoutTouchingAnyRow() async throws {
		try await RealBudget.with { budget in
			let model = bankModel(budget, ["2026-11-26,Corner Cafe,-45.50"])
			await map(model, roles: [.date, .payee, .amount])
			model.mappingName = "Everyday"
			await model.continueFromMapper()
			#expect(await model.apply())
			let before = try await budget.transactionRows()

			let mappings = CsvMappingsModel(workspace: budget.workspace)
			await mappings.load()
			let saved = try #require(mappings.mappings.first)
			mappings.startEditing(saved)
			#expect(!mappings.canSave)
			mappings.draftName = "Weekday bank"
			mappings.draft?.reverseSigns = true
			#expect(mappings.canSave)
			await mappings.save()
			#expect(mappings.problem == nil, "\(String(describing: mappings.problem))")
			let renamed = try #require(mappings.mappings.first)
			#expect(renamed.name == "Weekday bank")
			#expect(renamed.mapping.reverseSigns)
			#expect(renamed.mapping.roles == saved.mapping.roles, "the roles stay as they were")

			mappings.deleting = renamed
			mappings.deleting = nil
			await mappings.confirmDelete(renamed)
			#expect(mappings.mappings.isEmpty)
			let after = try await budget.transactionRows()
			#expect(after == before)
		}
	}
}
