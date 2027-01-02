import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// The YNAB import's model doing what its sheet does, against the real core:
/// the basics, the account types with no default, the income question, a name
/// clash, the date order and decimal mark blockers, then one new budget.
@MainActor
struct RealCoreYnabImportTests {
	private static let header = "\"Account\",\"Flag\",\"Date\",\"Payee\",\"Category Group/Category\",\"Category Group\",\"Category\",\"Memo\",\"Outflow\",\"Inflow\",\"Cleared\""

	@MainActor
	private struct Harness {
		let budgets = URL.temporaryDirectory.appending(path: "veritas-ynab-\(UUID().uuidString)", directoryHint: .isDirectory)
		let workspace: WorkspaceModel
		let library: CoreBudgetLibrary

		init() {
			let (library, panels) = RealBudget.library(in: budgets)
			self.library = library
			workspace = WorkspaceModel(library: library, format: MoneyFormat(), panels: panels)
		}

		func model(_ files: [YnabFile], currency: String? = "USD") async -> YnabImportModel {
			let model = YnabImportModel(workspace: workspace, library: library, files: files, today: "2026-12-01")
			await model.load()
			if let currency {
				model.choose(currency: currency)
				await model.settle()
			}
			return model
		}

		func finish() async {
			await workspace.closeBudget()
			try? FileManager.default.removeItem(at: budgets)
		}

		func sqlite(_ sql: String) async throws -> [[String]] {
			try await RealBudget.sqlite(of: workspace, scratch: budgets, sql)
		}
	}

	private func fixture(_ name: String) throws -> YnabFile {
		let url = URL(filePath: #filePath)
			.deletingLastPathComponent()
			.appending(path: "../../../../../../fixtures/synthetic/providers/ynab/\(name)")
			.standardizedFileURL
		return YnabFile(name: name, bytes: try Data(contentsOf: url))
	}

	private func register(_ lines: [String], plan: [String]? = nil) -> [YnabFile] {
		var files = [YnabFile(name: "Budget - Register.csv", bytes: Data(([Self.header] + lines).joined(separator: "\n").utf8))]
		if let plan { files.append(YnabFile(name: "Budget - Plan.csv", bytes: Data(plan.joined(separator: "\n").utf8))) }
		return files
	}

	@Test func aBudgetIsNamedTypedReviewedAndCreated() async throws {
		let harness = Harness()
		let model = await harness.model([try fixture("checking-Register.csv"), try fixture("checking-Plan.csv")])
		#expect(model.step == .basics)
		#expect(model.canContinue, "\(model.blockers)")
		model.name = "From YNAB"
		model.next()
		#expect(model.step == .accounts)
		#expect(!model.canContinue, "no account has a type yet")
		#expect(model.preview?.accounts.map(\.name) == ["Checking", "Savings"])
		model.setKind(.checking, for: "Checking")
		await model.settle()
		#expect(!model.canContinue, "Savings still has none")
		model.setKind(.savings, for: "Savings")
		await model.settle()
		#expect(model.canContinue)
		model.next()
		#expect(model.step == .categories)
		#expect(model.canContinue, "the file has Ready to Assign, so there is no income question")
		model.next()
		#expect(model.step == .review)
		let plan = try YnabWords.planLines(#require(model.preview).summary, format: model.format)
		#expect(plan.first?.hasPrefix("The register file has 6 rows, and we'll import all 6") == true, "\(plan)")
		#expect(model.canCreate)

		await model.create()
		await harness.workspace.saveImport()
		#expect(harness.workspace.phase == .open, "\(String(describing: harness.workspace.alert))")
		#expect(harness.workspace.overview?.name == "From YNAB")
		#expect(harness.workspace.ynabImport == nil)
		let count = try await harness.sqlite("SELECT COUNT(*) FROM transactions WHERE tombstone = 0")
		#expect(count.first?.first == "6")
		let accounts = try await harness.sqlite("SELECT name FROM accounts WHERE tombstone = 0 ORDER BY sort_order")
		#expect(accounts.map(\.first) == ["Checking", "Savings"])
		await harness.finish()
	}

	@Test func noCurrencyIsChosenForTheUserAndNothingIsReadUntilTheyPick() async throws {
		let harness = Harness()
		let model = await harness.model([try fixture("checking-Register.csv"), try fixture("checking-Plan.csv")], currency: nil)
		#expect(model.currencyCode.isEmpty)
		#expect(model.preview == nil)
		#expect(!model.canContinue)
		model.choose(currency: "USD")
		await model.settle()
		#expect(model.preview != nil)
		#expect(model.canContinue)
		await harness.finish()
	}

	@Test func aDifferentCurrencyShowsTheSentenceTheUserConfirms() async throws {
		let harness = Harness()
		let euros = register(["\"Checking\",\"\",\"01/20/2026\",\"Cafe\",\"\",\"\",\"\",\"\",\"\u{20ac}5.00\",\"\",\"Cleared\""])
		let model = await harness.model(euros)
		let message = model.blockers.compactMap { blocker -> String? in
			if case .currency(_, _, let message) = blocker { message } else { nil }
		}.first
		#expect(message == "This file's amounts use \u{20ac} and this budget is in USD. Amounts are imported as written, without conversion.")
		#expect(model.blockers.compactMap(YnabWords.blocker).contains(message ?? ""))
		await harness.finish()
	}

	@Test func anOffBudgetTypeBringsTheImportWarningIntoTheReview() async throws {
		let harness = Harness()
		let model = await harness.model([try fixture("checking-Register.csv"), try fixture("checking-Plan.csv")])
		model.setKind(.checking, for: "Checking")
		model.setKind(.investment, for: "Savings")
		await model.settle()
		#expect(model.accountWarnings == ["Savings: Transactions imported into an off-budget account change its value and don't count as income or spending."])
		await harness.finish()
	}

	@Test func refusedRowsAreNamedByRowAndReason() async throws {
		let harness = Harness()
		let bad = register([
			"\"Checking\",\"\",\"01/20/2026\",\"A\",\"\",\"\",\"\",\"\",\"abc\",\"\",\"Cleared\"",
			"\"Checking\",\"\",\"01/21/2026\",\"B\",\"\",\"\",\"\",\"\",\"\",\"xyz\",\"Cleared\""
		])
		let model = await harness.model(bad)
		#expect(model.blockers.contains(.nothingReadable))
		#expect(model.refusedRows.map { YnabWords.refusalLine($0) } == ["Row 2: its amount isn't a number", "Row 3: its amount isn't a number"])
		await harness.finish()
	}

	@Test func acceptSuggestedSetsOnlyCreditCardsFromEvidence() async throws {
		let harness = Harness()
		let model = await harness.model(register([
			"\"Checking\",\"\",\"01/01/2026\",\"Starting Balance\",\"Inflow: Ready to Assign\",\"Inflow\",\"Ready to Assign\",\"\",\"$0.00\",\"$2,500.00\",\"Cleared\"",
			"\"VISA\",\"\",\"01/17/2026\",\"Cafe\",\"Everyday: Dining\",\"Everyday\",\"Dining\",\"\",\"$20.00\",\"$0.00\",\"Cleared\"",
			"\"Checking\",\"\",\"01/20/2026\",\"Transfer : VISA\",\"Credit Card Payments: VISA\",\"Credit Card Payments\",\"VISA\",\"\",\"$20.00\",\"$0.00\",\"Cleared\"",
			"\"VISA\",\"\",\"01/20/2026\",\"Transfer : Checking\",\"\",\"\",\"\",\"\",\"$0.00\",\"$20.00\",\"Cleared\""
		]))
		model.next()
		#expect(model.hasSuggestions)
		model.acceptSuggested()
		await model.settle()
		#expect(model.accountKinds == ["VISA": .creditCard], "Checking has no evidence, so it stays unchosen")
		#expect(!model.hasSuggestions)
		#expect(!model.canContinue)
		model.setKind(.checking, for: "Checking")
		await model.settle()
		#expect(model.canContinue)
		model.next()
		let payment = try #require(model.paymentLines.first)
		#expect(payment.source == YnabSource(group: "Credit Card Payments", category: "VISA"))
		#expect(model.leavesOut(payment), "structure holds, so it starts as not imported")
		model.setLeavesOut(payment, false)
		await model.settle()
		#expect(model.preview?.categories.first { $0.source == payment.source }?.placement == .expense)
		await harness.finish()
	}

	@Test func theIncomeQuestionBlocksUntilAnsweredAndIsAskedAgainWhenItsListChanges() async throws {
		let harness = Harness()
		let model = await harness.model(register([
			"\"Checking\",\"\",\"01/01/2026\",\"Starting Balance\",\"\",\"\",\"\",\"\",\"$0.00\",\"$500.00\",\"Cleared\"",
			"\"Checking\",\"\",\"01/15/2026\",\"Employer\",\"Everyday: Paycheck\",\"Everyday\",\"Paycheck\",\"\",\"$0.00\",\"$3,200.00\",\"Cleared\"",
			"\"Checking\",\"\",\"01/16/2026\",\"Grocer\",\"Everyday: Groceries\",\"Everyday\",\"Groceries\",\"\",\"$84.12\",\"$0.00\",\"Cleared\""
		]))
		model.next()
		model.setKind(.checking, for: "Checking")
		await model.settle()
		model.next()
		#expect(model.step == .categories)
		let question = try #require(model.preview?.incomeQuestion)
		#expect(question.candidates == [YnabSource(group: "Everyday", category: "Paycheck")])
		#expect(model.blockers.contains(.income))
		#expect(!model.canContinue)
		model.answerIncome(.pick(source: question.candidates[0]))
		await model.settle()
		#expect(model.canContinue)
		model.setKind(.savings, for: "Checking")
		await model.settle()
		#expect(model.income == .pick(source: question.candidates[0]), "the same category is still listed")
		model.setKind(.investment, for: "Checking")
		await model.settle()
		#expect(model.preview?.incomeQuestion == nil, "an off-budget account's rows are no longer income candidates")
		#expect(model.income == .unanswered, "the pick is for a category the question no longer lists")
		#expect(!model.blockers.contains(.income))
		model.setKind(.checking, for: "Checking")
		await model.settle()
		#expect(model.blockers.contains(.income), "the question comes back and is asked again")
		#expect(!model.canContinue)
		model.answerIncome(.noneOfThese)
		await model.settle()
		#expect(model.canContinue)
		await harness.finish()
	}

	@Test func aGroupNamedLikeTheIncomeGroupBlocksUntilOneIsRenamed() async throws {
		let harness = Harness()
		let model = await harness.model([try fixture("checking-Register.csv"), try fixture("checking-Plan.csv")])
		model.next()
		model.setKind(.checking, for: "Checking")
		model.setKind(.savings, for: "Savings")
		await model.settle()
		model.next()
		model.setIncomeGroupName("everyday")
		await model.settle()
		#expect(model.blockers.contains { if case .names = $0 { true } else { false } })
		#expect(!model.canContinue)
		model.setIncomeGroupName("Pay")
		await model.settle()
		#expect(model.canContinue)
		await harness.finish()
	}

	@Test func datesThatFitTwoOrdersAskWhichAndTheAnswerUnblocksTheBasics() async throws {
		let harness = Harness()
		let model = await harness.model([try fixture("dates-ambiguous-Register.csv")])
		#expect(model.blockers.contains(.dateOrder))
		#expect(!model.canContinue)
		model.choose(dateOrder: .dayMonthYear)
		await model.settle()
		#expect(model.canContinue, "\(model.blockers)")
		#expect(model.preview?.dateOrderUsed == .dayMonthYear)
		await harness.finish()
	}

	@Test func aCommaFileWithAPointBudgetIsRefusedUntilTheNumberFormatMatches() async throws {
		let harness = Harness()
		let model = await harness.model([try fixture("euro-Register.tsv"), try fixture("euro-Plan.tsv")])
		#expect(model.blockers.contains { if case .decimalMark = $0 { true } else { false } }, "\(model.blockers)")
		#expect(!model.canContinue)
		model.choose(currency: "EUR")
		await model.settle()
		#expect(model.numberStyle == .dotComma)
		#expect(!model.blockers.contains { if case .decimalMark = $0 { true } else { false } }, "\(model.blockers)")
		await harness.finish()
	}

	@Test func transferRowsTheImportCouldNotPairAreOfferedAfterwards() async throws {
		let harness = Harness()
		let model = await harness.model(register([
			"\"Checking\",\"\",\"01/01/2026\",\"Starting Balance\",\"Inflow: Ready to Assign\",\"Inflow\",\"Ready to Assign\",\"\",\"$0.00\",\"$2,500.00\",\"Cleared\"",
			"\"Savings\",\"\",\"01/01/2026\",\"Starting Balance\",\"Inflow: Ready to Assign\",\"Inflow\",\"Ready to Assign\",\"\",\"$0.00\",\"$100.00\",\"Cleared\"",
			"\"Checking\",\"\",\"01/20/2026\",\"Transfer : Savings\",\"\",\"\",\"\",\"\",\"$300.00\",\"$0.00\",\"Cleared\"",
			"\"Savings\",\"\",\"01/21/2026\",\"Transfer : Checking\",\"\",\"\",\"\",\"\",\"$0.00\",\"$300.00\",\"Cleared\""
		]))
		model.next()
		model.setKind(.checking, for: "Checking")
		model.setKind(.savings, for: "Savings")
		await model.settle()
		model.next()
		model.next()
		await model.create()
		await harness.workspace.saveImport()
		#expect(harness.workspace.phase == .open, "\(String(describing: harness.workspace.alert))")
		let pairs = try #require(harness.workspace.ynabPairs)
		#expect(pairs.pairs.count == 1)
		#expect(pairs.pairs.first?.amount == 30_000)
		#expect(!pairs.canMake, "nothing is ticked for the user")
		pairs.toggle(pairs.pairs[0])
		await pairs.makeSelected()
		#expect(pairs.isFinished, "\(String(describing: pairs.problem))")
		let linked = try await harness.sqlite("SELECT COUNT(*) FROM transactions WHERE transferred_id IS NOT NULL AND tombstone = 0")
		#expect(linked.first?.first == "2")
		await harness.finish()
	}
}
