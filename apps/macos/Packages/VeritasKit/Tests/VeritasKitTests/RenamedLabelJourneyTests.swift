import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// Journeys whose labels the whole-app copy rewrite renamed, run against the
/// real core on fixtures/synthetic/all-features: what a person types or picks
/// by its new name still reaches the same command, and what gets stored is
/// still the value Actual reads.
@MainActor
struct RenamedLabelJourneyTests {
	typealias F = AllFeatures

	struct TypedQuery: CustomTestStringConvertible, Sendable {
		let query: String
		let target: PaletteItem.Target
		var testDescription: String { "\u{201C}\(query)\u{201D}" }
	}

	/// What the XCUITest journeys type into ⌘K before pressing Return.
	nonisolated static let journeyQueries: [TypedQuery] = [
		TypedQuery(query: "Manage tags", target: .perform(.manageTags)),
		TypedQuery(query: "bills", target: .go(.screen(.bills))),
		TypedQuery(query: "new bill", target: .perform(.newBill)),
		TypedQuery(query: "sank", target: .go(.screen(.sankey))),
		TypedQuery(query: "move", target: .perform(.moveMoney)),
		TypedQuery(query: "copy snapshot", target: .perform(.copySnapshot))
	]

	@Test(arguments: journeyQueries)
	func aQueryTheJourneysTypeIntoThePaletteStillRunsItsCommand(_ typed: TypedQuery) {
		let index = PaletteIndex(
			accounts: [
				SidebarAccount(id: F.checking, name: "Checking", balance: 214_018),
				SidebarAccount(id: "sav", name: "Savings", balance: 841_200)
			],
			format: MoneyFormat()
		)
		let first = index.results(for: typed.query).first
		#expect(first?.target == typed.target, "Return runs \(first?.title ?? "nothing")")
	}

	@Test(arguments: [("Before", "pre"), ("Default", "NULL"), ("After", "post")])
	func aRuleSavedAtTheStageItsPickerNamesIsStoredAsActualsStage(_ label: String, _ stored: String) async throws {
		let stage = try #require([RuleStage.pre, .default, .post].first { RuleWords.stage($0) == label })
		try await RealBudget.with { budget in
			let model = RulesModel(workspace: budget.workspace)
			await model.load()
			let before = Set(model.rules.map(\.id))
			model.startNew()
			model.editing?.draft = RuleDraft(
				stage: stage, conditionsOp: .and,
				conditions: [RuleCondition(field: .importedPayee, op: .contains, value: .text(text: "Hardware Store"))],
				actions: [RuleAction(op: .set, field: .category, value: .id(id: F.gifts), splitIndex: 0)]
			)
			#expect(await model.save(), "\(String(describing: model.editing?.problem))")
			let created = try #require(model.rules.first { !before.contains($0.id) })
			#expect(created.stage == stage)
			let rows = try await budget.sqlite("SELECT stage FROM rules WHERE id = '\(created.id)'")
			#expect(rows == [[stored]], "Actual reads the stage column")
		}
	}

	@Test func approvingAMoveBudgetSuggestionMovesBudgetAndTheToastSaysSo() async throws {
		try await RealBudget.with { budget in
			let groceriesWas = try await budgeted(budget, F.groceries)
			let diningWas = try await budgeted(budget, F.diningOut)
			let pasteboard = RecordingPasteboard()
			pasteboard.contents = try await suggestion(budget, changes: """
			{ "id": "c1", "op": "budget.move", "month": "2026-11", "from": { "categoryId": "\(F.groceries)", "name": "Groceries" }, "to": { "categoryId": "\(F.diningOut)", "name": "Dining Out" }, "amount": "10.00", "reason": "Eat out once more." },
			{ "id": "c2", "op": "budget.set", "month": "2026-11", "category": { "categoryId": "\(F.groceries)", "name": "Groceries" }, "amount": "500.00", "reason": "Groceries ran over." }
			""")
			let model = ProposalsModel(workspace: budget.workspace, pasteboard: pasteboard)
			await model.paste()
			#expect(model.problem == nil, "\(String(describing: model.problem))")

			let move = try #require(model.detail?.cards.first { $0.changeId == "c1" })
			#expect(ProposalWords.op(move.op) == "Move budget", "a Suggestion's move is a budget move, not a money move")
			#expect(model.canApprove(move), "\(move.status)")
			#expect(await model.approve(move))
			#expect(ProposalWords.approved(move.op) == "Moved budget between envelopes")
			#expect(try await budgeted(budget, F.groceries) == groceriesWas - 1_000)
			#expect(try await budgeted(budget, F.diningOut) == diningWas + 1_000)
			#expect(budget.workspace.overview?.undoName == "Approve Change")

			let set = try #require(model.detail?.cards.first { $0.changeId == "c2" })
			#expect(await model.approve(set))
			#expect(ProposalWords.approved(set.op) == "Changed the budgeted amount")
			#expect(try await budgeted(budget, F.groceries) == 50_000)
		}
	}

	@Test func aColumnSetToEnvelopeInTheColumnMenuFilesEachRowInItsEnvelope() async throws {
		try await RealBudget.with { budget in
			let file = Data(["Date,Payee,Amount,Category,Account", "2026-11-26,Fernwood Market,-4.25,Groceries,Checking"].joined(separator: "\n").utf8)
			let model = CsvImportModel(workspace: budget.workspace, file: file, fileName: "everything.csv", source: .app(expected: nil), today: "2026-12-01")
			await model.load()
			let roles = model.roles
			let menu = roles.map(CsvWords.title)
			#expect(Set(menu).count == menu.count, "every role in the column menu has its own name: \(menu)")
			func role(named title: String) throws -> CsvRole {
				try #require(roles.first { CsvWords.title($0) == title }, "\(title) is in the column menu: \(menu)")
			}
			#expect(try role(named: "Envelope") == .category)
			await model.setRole(try role(named: "Envelope"), forColumn: 3)
			await model.setRole(try role(named: "Account"), forColumn: 4)
			await model.edit { $0.dateFormat = .yearMonthDay }
			await model.continueFromMapper()
			model.acceptExactAccountMatches()
			await model.settle()
			model.next()
			#expect(model.step == .categories)
			model.acceptExactCategoryMatches()
			#expect(model.categoriesReady)
			await model.settle()
			model.next()
			#expect(model.step == .review)
			#expect(await model.apply(), "\(String(describing: model.problem))")
			let rows = try await budget.sqlite("SELECT category FROM transactions WHERE acct = '\(F.checking)' AND amount = -425 AND tombstone = 0")
			#expect(rows == [[F.groceries]])
		}
	}

	private func budgeted(_ budget: RealBudget, _ category: String) async throws -> Int64 {
		try #require(await budget.workspace.budgetMonth(F.november)).row(category).budgeted
	}

	private func suggestion(_ budget: RealBudget, changes: String) async throws -> String {
		let asOf = ShareWithAIModel.asOf(Date())
		let export = try #require(try await budget.workspace.quietly { try await $0.aiSnapshot(aiSnapshotDefaults(), today: WorkspaceModel.today(), asOf: asOf) })
		let snapshot = try #require(try JSONSerialization.jsonObject(with: Data(export.json.utf8)) as? [String: Any])
		let budgetId = try #require(snapshot["budgetId"] as? String)
		return """
		{
		  "format": "veritas.proposal", "version": 1,
		  "basedOn": { "budgetId": "\(budgetId)", "asOf": "\(asOf)" },
		  "title": "Tidy November",
		  "changes": [\(changes)]
		}
		"""
	}
}
