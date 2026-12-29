import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// Interest is counted once, and saving says what it adds before it does.
@MainActor
struct RealCoreInterestOnceTests {
	private typealias Interest = RealCoreInterestTests

	private static func track(_ workspace: WorkspaceModel) async throws {
		let details = try await Interest.loanDetails(workspace)
		#expect(details.showsRate, "the first rate is asked here")
		details.rateText = "6.5"
		try #require(await details.save(), "\(details.problem ?? "")")
	}

	private static func stopPaying(_ workspace: WorkspaceModel) async throws {
		let stopping = try await Interest.loanDetails(workspace, .notPaying)
		try #require(await stopping.save(), "\(stopping.problem ?? "")")
	}

	@Test func anInterestRowTypedIntoAPaidLoanIsWarnedAndStillSaves() async throws {
		try await RealBudget.with { budget in
			let workspace = budget.workspace
			try await Interest.on(Interest.start) {
				try await Self.track(workspace)
				let row = TransactionEditorModel(workspace: workspace, accountID: Interest.loan)
				await row.load()
				row.typePayee("Interest charge")
				row.typeAmount("42.00")
				await row.refreshCounted()
				#expect(row.countedElsewhere == .inPayments)
				row.typePayee("Late fee")
				await row.refreshCounted()
				#expect(row.countedElsewhere == nil, "the warning leaves with the reason for it")
				row.typePayee("Interest charge")
				await row.refreshCounted()
				#expect(await row.save(), "nothing is blocked: \(row.problem ?? "")")
			}
		}
	}

	@Test func aPaymentsInterestIsWarnedWhileWeAddIt() async throws {
		try await RealBudget.with { budget in
			let workspace = budget.workspace
			try await Interest.on(Interest.start) {
				try await Self.track(workspace)
				try await Self.stopPaying(workspace)

				let split = TransactionEditorModel(workspace: workspace, accountID: AllFeatures.checking)
				await split.load()
				let payee = try #require(split.payees.first { $0.transferAccountId == Interest.loan })
				split.typeAmount("100.00")
				split.addSplitLine()
				split.splits[0].amount.type("70.00")
				await split.choose(.account(payeeID: payee.id), for: split.splits[0])
				split.splits[1].amount.type("30.00")
				let unnamed = split.draftKey
				split.splits[1].notes = "Interest"
				#expect(split.draftKey != unnamed, "the note is read as it's typed")
				await split.refreshCounted()
				#expect(split.countedElsewhere == .added)

				let pay = MoveMoneyModel(workspace: workspace, fromID: AllFeatures.checking)
				await pay.load()
				pay.toID = Interest.loan
				pay.date = try #require(CivilDate.date(Interest.start))
				pay.typeAmount("100.00")
				await pay.refreshPreview()
				#expect(pay.loan?.due?.blank == .added && !pay.countsAddedInterest, "an empty field counts nothing")
				pay.interest.type("30.00")
				await pay.refreshPreview()
				#expect(pay.countsAddedInterest)
			}
		}
	}

	/// The lender shows the first payment as all interest, and every bit of it is in the balance already (INT-4.1e).
	@Test func theFirstPaymentAfterADefermentCanAllGoToPrincipal() async throws {
		try await RealBudget.with { budget in
			let workspace = budget.workspace
			try await Interest.on(Interest.start) {
				try await Self.track(workspace)
				try await Self.stopPaying(workspace)
			}
			try await Interest.on("2027-03-01") {
				_ = try await workspace.quietly { try await $0.maintainAddingInterest() }
				let details = try await Interest.loanDetails(workspace, .payingAgain(date: "2027-03-01"))
				try #require(await details.save(), "\(details.problem ?? "")")
				let owed = try await Interest.balance(workspace, Interest.loan)

				let pay = MoveMoneyModel(workspace: workspace, fromID: AllFeatures.checking)
				await pay.load()
				pay.toID = Interest.loan
				pay.date = try #require(CivilDate.date("2027-03-01"))
				pay.typeAmount("100.00")
				await pay.refreshPreview()
				#expect(pay.loan?.due?.interest == nil && pay.interestToUse == nil, "nothing is due, and nothing was typed")
				pay.interest.type("100.00")
				await pay.refreshPreview()
				#expect(pay.countedTwice?.amount == 10_000)
				#expect(pay.interestToUse == 0)
				let principal = try #require(await workspace.report { try await $0.createKindCategory(kind: .debtPrincipal, name: "Car principal", unhideGroup: false) })
				pay.principalCategoryID = principal
				#expect(pay.interestCategoryID == nil && !pay.canSave, "keeping it needs an envelope for the interest")
				#expect(pay.canUseOurInterest, "none is recorded, so none is asked for")

				try #require(await pay.saveUsingOurInterest(), "\(pay.problem ?? "")")
				#expect(pay.previewedInterest == 0 && pay.loan?.principal == 10_000)
				#expect(try await Interest.balance(workspace, Interest.loan) == owed + 10_000, "the whole payment came off the loan")
				let paid = try #require(try await RealCoreAccountsTests.allRows(workspace, .account(accountId: AllFeatures.checking)).first { $0.amount == -10_000 && $0.date == "2027-03-01" })
				#expect(paid.lines.isEmpty ? paid.categoryId == principal : paid.lines.allSatisfy { $0.categoryId == principal }, "no interest line")
			}
		}
	}

	@Test func anEstimateIsComparedOnlyWhenItWasOff() {
		let words = InterestWords(format: MoneyFormat(), style: .commaDot, today: "2027-01-10")
		#expect(words.compared(InterestComparison(end: "2026-12-31", belowBanks: 7)) == "0.07 lower than your bank's")
		#expect(words.compared(InterestComparison(end: "2026-12-31", belowBanks: -7)) == "0.07 higher than your bank's")
		#expect(words.compared(InterestComparison(end: "2026-12-31", belowBanks: 0)) == nil, "our estimate cleared by hand looks the same")
	}

	@Test func loanDetailsAsksForTheRateOnlyWhenTheAnswerNeedsOne() async throws {
		try await RealBudget.with { budget in
			let workspace = budget.workspace
			try await Interest.on(Interest.start) {
				try await Self.track(workspace)
				let details = try await Interest.loanDetails(workspace)
				#expect(!details.showsRate)
				details.rateText = "9"
				details.lender = "Harbor Credit Union"
				#expect(await details.save(), "\(details.problem ?? "")")
				let page = await Interest.page(workspace, Interest.loan)
				#expect(page.interest?.rate.map { page.words.percent($0.rateE8) } == "6.50%", "a rate that isn't shown goes back as it was")

				let stopping = try await Interest.loanDetails(workspace, .notPaying)
				#expect(!stopping.showsRate, "interest still builds at the same rate")
				stopping.isBuilding = false
				#expect(stopping.showsRate, "the rate it goes back to")
				#expect(await stopping.save(), "\(stopping.problem ?? "")")

				let again = try await Interest.loanDetails(workspace)
				again.isPaying = true
				#expect(again.showsRate, "interest starts again")
			}
		}
	}

	@Test func savingALoanSaysWhatItAddsAndLessWhenTheBalanceHasSome() async throws {
		try await RealBudget.with { budget in
			let workspace = budget.workspace
			let boat = try await Interest.on("2026-06-15") {
				let accounts = AccountsModel(workspace: workspace)
				await accounts.load()
				try #require(await accounts.create(name: "Boat loan", kind: .personalLoan, startingBalance: 1_200_000))
				return try #require(accounts.list?.accounts.first { $0.name == "Boat loan" }).id
			}
			try await Interest.on(Interest.start) {
				let details = LoanDetailsModel(workspace: workspace, accountID: boat, accountName: "Boat loan", opening: .notPaying)
				await details.load()
				details.rateText = "6"
				details.notPayingSince = try #require(CivilDate.date("2026-06-15"))
				await details.refreshPreview()
				let adds = try #require(details.preview?.adds, "months went by before it was set up")
				#expect(adds.first < adds.last && adds.total > 0)
				#expect(details.note?.contains(details.words.savingAdds(adds)) == true, "\(details.note ?? "")")

				details.includesInterest = true
				await details.refreshPreview()
				#expect((details.preview?.adds?.total ?? 0) < adds.total)
				let expected = details.preview?.adds?.total ?? 0
				let before = try await Interest.balance(workspace, boat)
				#expect(await details.save(), "\(details.problem ?? "")")
				_ = try await workspace.quietly { try await $0.maintainAddingInterest() }
				#expect(try await Interest.balance(workspace, boat) == before - expected, "it adds what it said")

				let again = LoanDetailsModel(workspace: workspace, accountID: boat, accountName: "Boat loan")
				await again.load()
				#expect(again.includesInterest)
			}
		}
	}

	@Test func aNewSavingsAccountCanStartWithItsRate() async throws {
		try await RealBudget.with { budget in
			let workspace = budget.workspace
			try await Interest.on(Interest.start) {
				let accounts = AccountsModel(workspace: workspace)
				await accounts.load()
				let rate = NewSavingsRateModel(workspace: workspace)
				#expect(rate.isEmpty)
				rate.rateText = "lots"
				#expect(rate.draft() == nil && rate.problem == "We can't read lots as a rate. Enter a percent, such as 6.25.")
				rate.rateText = "4.25"
				let draft = try #require(rate.draft())
				#expect(rate.problem == nil)
				#expect(await accounts.create(name: "Nest egg", kind: .savings, startingBalance: 500_000, savingsRate: draft))
				let made = try #require(accounts.list?.accounts.first { $0.name == "Nest egg" })
				let page = await Interest.page(workspace, made.id)
				#expect(page.interest?.isOn == true)
				#expect(page.interest?.rate.map { page.words.rate($0.rateE8, $0.basis) } == "4.25% APY")
			}
		}
	}

	@Test func theRestStandsWhereTheFirstMonthLeftOutWouldBe() async throws {
		try await RealBudget.with { budget in
			let workspace = budget.workspace
			let savings = try await Interest.openSavings(workspace)
			try await Interest.on("2027-04-05") {
				try await Interest.turnOn(workspace, savings, lastArrived: "2026-09-30")
				let page = await Interest.page(workspace, savings)
				let interest = try #require(page.interest), hidden = try #require(interest.hidden)
				#expect(interest.waiting.count == 6 && hidden.count == 3 && hidden.rates.isEmpty)
				#expect(interest.waitingRows(all: false) == interest.waiting.prefix(3).map { .entry($0) } + [.rest(hidden)])
				#expect(interest.waitingRows(all: true) == interest.waiting.map { .entry($0) })
				#expect(page.canAddAll?.entries == 6, "Add All covers the months left out")
				#expect(await page.answers.skip(interest.waiting[0]))
				#expect(await page.answers.skip(interest.waiting[1]))
				await page.load()
				#expect(page.interest?.hidden == nil && page.waiting.count == 4)
			}
		}
	}

	@Test func aWaitingRowsRateIsChangedFromTheRow() async throws {
		try await RealBudget.with { budget in
			let workspace = budget.workspace
			let savings = try await Interest.openSavings(workspace)
			#expect(await InterestAnswers(workspace: workspace).rateEditor(for: savings) == nil, "no rate to change")
			try await Interest.on(Interest.interestDay) {
				try await Interest.turnOn(workspace, savings, lastArrived: "2026-10-31")
				let page = await Interest.page(workspace, savings)
				let before = try #require(page.waiting.first)
				let editor = try #require(await page.answers.rateEditor(for: savings))
				#expect(editor.rateText == page.rateEditor().rateText)
				editor.rateText = "8.80"
				editor.from = try #require(CivilDate.date("2026-11-16"))
				#expect(await editor.save(), "\(editor.problem ?? "")")
				await page.load()
				let after = try #require(page.waiting.first)
				#expect(after.amount > before.amount && after.rates.count == 2, "the row names both rates")
			}
		}
	}
}

struct InterestSentenceTests {
	private let words = InterestWords(format: MoneyFormat(), style: .commaDot, today: "2026-11-10")

	private func hidden(_ rates: [Int64], count: UInt32 = 2) -> InterestHidden {
		InterestHidden(ends: [], count: count, total: 6_410, rates: rates.map { InterestRateUsed(rateE8: $0, basis: .apy) })
	}

	@Test func monthsLeftOutSayHowManyAndTheirRates() {
		#expect(InterestWords.title(hidden([], count: 1)) == "1 more month of interest" && InterestWords.show(1) == "Show It")
		#expect(InterestWords.title(hidden([])) == "2 more months of interest" && InterestWords.show(2) == "Show Them")
		#expect(words.line(hidden([])).isEmpty)
		#expect(words.line(hidden([4_150_000])) == "At 4.15% APY")
		#expect(words.line(hidden([4_400_000, 4_150_000])) == "At 4.40% APY and 4.15% APY", "oldest first, as the core gives them")
		#expect(words.line(hidden([4_400_000, 4_150_000, 4_600_000])) == "At rates between 4.15% APY and 4.60% APY")
		#expect(words.spoken(hidden([4_150_000])) == "2 more months of interest, about 64.10, at 4.15 percent APY")
		let changed = InterestHiddenRevisions(ends: [], count: 3, recorded: 9_236, now: 8_825)
		#expect(InterestWords.title(changed) == "3 more months of interest now come to different amounts")
		#expect(words.line(changed) == "92.36 in your books, now about 88.25")
	}

	@Test func savingNamesOneEntryOrTheFirstAndLast() {
		#expect(words.savingAdds(LoanInterestToAdd(first: "2026-10-31", last: "2026-10-31", total: 3_310)) == "Saving adds an interest entry of 33.10 on Oct 31.")
		#expect(words.savingAdds(LoanInterestToAdd(first: "2026-08-31", last: "2026-10-31", total: 9_840)) == "Saving adds interest entries from Aug 31 to Oct 31, 98.40 in all.")
	}

	@Test func aMonthTheBankSendsFirstNamesOurFigure() {
		#expect(words.comesTo("2026-10-31", about: 3_123) == "October's interest comes to about 31.23.")
	}
}
