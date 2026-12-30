import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// A loan can charge up to 1,000% a year, and a rate above 100% is asked about once wherever it's typed.
@MainActor
struct LoanRateQuestionTests {
	typealias Interest = RealCoreInterestTests
	private static let line = "425.00% is more than 100% a year. If that's the loan's rate, go ahead."
	private static let limit = "Enter a rate from 0% to 1,000%."

	@Test func onlyAnotherRateIsAskedAboutAgain() {
		var question = LoanRateQuestion(known: 200_000_000)
		#expect(!question.asks(about: 100_000_000) && !question.asks(about: 200_000_000) && question.asked == nil, "one it has already, or one that isn't above 100%")
		#expect(question.asks(about: 100_001_000) && !question.asks(about: 100_001_000))
		#expect(question.asks(about: 425_000_000) && question.asked == 425_000_000)
		#expect(!question.asks(about: 100_001_000) && question.asked == 425_000_000, "one they went back to was asked about already")
		question.typedAnother()
		#expect(question.asked == nil && question.asks(about: 425_000_000))
	}

	@Test func theLimitDependsOnTheAccount() {
		#expect(InterestWords.problem(.outOfRange, typed: "1001", isLoan: true) == Self.limit)
		#expect(InterestWords.problem(.outOfRange, typed: "101", isLoan: false) == "Enter a rate from 0% to 100%.")
		#expect(InterestWords.overTheLimit(isLoan: true) == "That would be more than 1,000% a year. Check both balances.")
		#expect(InterestWords.overTheLimit(isLoan: false) == "That would be more than 100% a year. Check both balances.")
	}

	@Test func loanDetailsAndAllRatesAskOnce() async throws {
		try await RealBudget.with { budget in
			let workspace = budget.workspace
			try await Interest.on(Interest.start) {
				let details = try await Interest.loanDetails(workspace)
				details.rateText = "1000.5"
				#expect(!(await details.save()) && details.problem == Self.limit && details.rateWarning == nil)
				details.rateText = "425"
				#expect(!(await details.save()) && details.rateWarning == Self.line && details.problem == nil)
				details.rateText = "42.5"
				#expect(details.rateWarning == nil, "the line was about the rate typed before")
				details.rateText = "425"
				#expect(!(await details.save()) && details.rateWarning == Self.line)
				#expect(await details.save(), "\(details.problem ?? "")")

				let rates = InterestRatesModel(workspace: workspace, accountID: Interest.loan, accountName: "Loan", isLoan: true, canForgive: false)
				await rates.load()
				let saved = try #require(rates.rates?.rates.first)
				#expect(rates.words.percent(saved.rateE8) == "425.00%")
				#expect(await rates.editor(saved).save(), "it was asked about when it was saved")
				let editor = rates.editor(saved)
				editor.rateText = "430"
				#expect(!(await editor.save()) && editor.rateWarning?.hasPrefix("430.00% is more") == true)
				#expect(await editor.save(), "\(editor.problem ?? "")")
			}
		}
	}

	@Test func newAccountAsksOnce() async throws {
		try await RealBudget.with { budget in
			let accounts = AccountsModel(workspace: budget.workspace)
			await accounts.load()
			let terms = accounts.loanTermsEditor()
			terms.rateText = "1200"
			#expect(await terms.terms() == nil && terms.problem == Self.limit)
			terms.rateText = "425"
			#expect(await terms.terms() == nil && terms.rateWarning == Self.line && terms.problem == nil)
			let typed = try #require(await terms.terms())
			#expect(typed.rateE8 == 425_000_000)
			#expect(await accounts.createLoan(NewAccount(name: "Payday loan", kind: .personalLoan, startingBalance: 50_000), terms: typed) != nil)
		}
	}

	@Test func updateValuesAsksOnce() async throws {
		try await RealBudget.with { budget in
			let workspace = budget.workspace
			try await Interest.on(Interest.start) {
				let details = try await Interest.loanDetails(workspace)
				details.rateText = "6.5"
				details.checkMonths = 3
				try #require(await details.save(), "\(details.problem ?? "")")
			}
			try await Interest.on("2027-03-01") {
				await workspace.refresh()
				await workspace.refresh()
				let model = UpdateAllValuesModel(workspace: workspace)
				await model.load()
				let row = try #require(model.rates.first { $0.id == Interest.loan })
				row.text = "425"
				#expect(!(await model.save()) && model.rateWarnings == ["\(row.name): \(Self.line)"])
				row.isSame = true
				#expect(model.rateWarnings.isEmpty, "Still 6.50% takes its place")
				row.isSame = false
				#expect(await model.save(), "\(model.problem ?? "")")
				#expect(await Interest.page(workspace, Interest.loan).interest?.rate?.rateE8 == 425_000_000)
			}
		}
	}
}
