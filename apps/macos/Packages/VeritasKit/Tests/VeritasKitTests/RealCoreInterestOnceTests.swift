import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// Interest is counted once, and saving says what it adds before it does.
@MainActor
struct RealCoreInterestOnceTests {
	private typealias Interest = RealCoreInterestTests

	static func track(_ workspace: WorkspaceModel) async throws {
		let details = try await Interest.loanDetails(workspace)
		#expect(details.showsRate, "the first rate is asked here")
		details.rateText = "6.5"
		try #require(await details.save(), "\(details.problem ?? "")")
	}

	static func stopPaying(_ workspace: WorkspaceModel) async throws {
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
			}
			try await Interest.on("2027-03-01") {
				_ = try await workspace.quietly { try await $0.maintainAddingInterest() }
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
				let twice = LoanInterestTwice(amount: 3_000, through: "2027-02-28", newInterest: 0, laterPayments: [])
				#expect(split.countedElsewhere == .added(interest: 3_000, twice: twice))
				let line = "We already added this loan's interest through Feb 28, so 30.00 of this 30.00 would be counted twice."
				#expect(split.countedElsewhere.map(InterestWords(workspace).counted) == line)

				let pay = MoveMoneyModel(workspace: workspace, fromID: AllFeatures.checking)
				await pay.load()
				pay.toID = Interest.loan
				pay.date = try #require(CivilDate.date("2027-03-01"))
				pay.typeAmount("100.00")
				await pay.refreshPreview()
				#expect(pay.loan?.due?.blank == .added && pay.countedTwice == nil, "an empty field counts nothing")
				pay.interest.type("30.00")
				await pay.refreshPreview()
				#expect(pay.countedTwice == twice)
			}
			try await Interest.on("2027-03-20") {
				let pay = MoveMoneyModel(workspace: workspace, fromID: AllFeatures.checking)
				await pay.load()
				pay.toID = Interest.loan
				pay.typeAmount("500.00")
				pay.interest.type("1.00")
				await pay.refreshPreview()
				#expect(pay.loan?.due?.blank == .added && pay.countedTwice == nil, "it comes off what built since")
				pay.interest.type("400.00")
				await pay.refreshPreview()
				let built = try #require(pay.countedTwice).newInterest
				#expect(built > 100)
				pay.interest.type(CoreAmountReader().editText(built + 1_000, style: workspace.numberStyle))
				await pay.refreshPreview()
				#expect(pay.countedTwice?.amount == 1_000, "only what is above that is counted twice")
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

	/// A loan whose interest was added through February and that is paid again from 1 March.
	static func paidAgain(_ workspace: WorkspaceModel) async throws -> (principal: String, interest: String) {
		try await Interest.on(Interest.start) {
			try await track(workspace)
			try await stopPaying(workspace)
		}
		return try await Interest.on("2027-03-01") {
			_ = try await workspace.quietly { try await $0.maintainAddingInterest() }
			let details = try await Interest.loanDetails(workspace, .payingAgain(date: "2027-03-01"))
			try #require(await details.save(), "\(details.problem ?? "")")
			return (
				try #require(await workspace.report { try await $0.createKindCategory(kind: .debtPrincipal, name: "Car principal", unhideGroup: false) }),
				AllFeatures.household
			)
		}
	}

	static func pay(_ workspace: WorkspaceModel, _ amount: String, interest: String, on date: String, _ envelopes: (principal: String, interest: String)) async throws -> MoveMoneyModel {
		let pay = MoveMoneyModel(workspace: workspace, fromID: AllFeatures.checking)
		await pay.load()
		pay.toID = Interest.loan
		pay.date = try #require(CivilDate.date(date))
		pay.typeAmount(amount)
		await pay.refreshPreview()
		pay.principalCategoryID = envelopes.principal
		pay.interestCategoryID = envelopes.interest
		pay.interest.type(interest)
		await pay.refreshPreview()
		return pay
	}

	/// The button names an amount, so a date changed since can't put another figure in its place.
	@Test func useNeverSavesAnotherAmount() async throws {
		try await RealBudget.with { budget in
			let workspace = budget.workspace
			let envelopes = try await Self.paidAgain(workspace)
			try await Interest.on("2027-04-10") {
				let owed = try await Interest.balance(workspace, Interest.loan)
				let pay = try await Self.pay(workspace, "100.00", interest: "90.00", on: "2027-03-29", envelopes)
				let offered = try #require(pay.interestToUse)
				#expect(offered > 0 && offered == pay.loan?.due?.interest, "what is new is our own figure")
				pay.date = try #require(CivilDate.date("2027-03-15"))
				#expect(!(await pay.saveUsingOurInterest()), "our figure for the new date isn't the one on the button")
				#expect(pay.countedTwice == nil && pay.previewedInterest < offered)
				#expect(try await Interest.balance(workspace, Interest.loan) == owed, "nothing was saved")
				try #require(await pay.save(), "\(pay.problem ?? "")")
			}
		}
	}

	/// What a payment before others offers is what is new, not what the field would have started with (INT-4.1e).
	@Test func aPaymentBeforeLaterOnesOffersOnlyTheInterestThatIsNew() async throws {
		try await RealBudget.with { budget in
			let workspace = budget.workspace
			let envelopes = try await Self.paidAgain(workspace)
			try await Interest.on("2027-04-10") {
				let later = try await Self.pay(workspace, "100.00", interest: "20.00", on: "2027-03-29", envelopes)
				#expect(later.countedTwice == nil, "all of it is new")
				try #require(await later.save(), "\(later.problem ?? "")")
				let owed = try await Interest.balance(workspace, Interest.loan)

				let pay = try await Self.pay(workspace, "100.00", interest: "90.00", on: "2027-03-15", envelopes)
				let twice = try #require(pay.countedTwice)
				#expect(pay.loan?.due?.interest == nil, "the field started empty, as one before a later payment does")
				#expect(twice.laterPayments == [LaterInterest(date: "2027-03-29", interest: 2_000)])
				#expect(twice.newInterest > 0 && twice.amount == 9_000 - twice.newInterest)
				#expect(pay.interestToUse == twice.newInterest)
				#expect(pay.words.countedTwice(twice, of: 9_000).hasSuffix("would be counted twice. The payment on Mar 29 already has 20.00 of interest."))

				pay.date = try #require(CivilDate.date("2027-03-01"))
				#expect(!(await pay.saveUsingOurInterest()), "less of it is new on that day, and nobody has read that yet")
				#expect(try await Interest.balance(workspace, Interest.loan) == owed)
				#expect(pay.countedTwice != nil && pay.countedTwice != twice)
				pay.date = try #require(CivilDate.date("2027-03-15"))
				pay.interest.type("90.00")
				await pay.refreshPreview()
				pay.interest.type("95.00")
				#expect(!(await pay.save()), "Keep 90.00 never saves 95.00")
				#expect(try await Interest.balance(workspace, Interest.loan) == owed)

				try #require(await pay.saveUsingOurInterest(), "\(pay.problem ?? "")")
				#expect(try await Interest.balance(workspace, Interest.loan) == owed + 10_000 - twice.newInterest, "the rest of it came off the loan")
			}
		}
	}

	@Test func everyLaterPaymentIsNamedByDateAndAmount() {
		let words = InterestWords(format: MoneyFormat(), style: .commaDot, today: "2027-05-10")
		func warning(_ later: [LaterInterest]) -> String {
			words.countedTwice(LoanInterestTwice(amount: 6_872, through: "2027-02-28", newInterest: 3_128, laterPayments: later), of: 10_000)
		}
		let own = "We already added this loan's interest through Feb 28, so 68.72 of this 100.00 would be counted twice."
		let march = LaterInterest(date: "2027-03-29", interest: 5_000), april = LaterInterest(date: "2027-04-12", interest: 4_820)
		#expect(warning([]) == own)
		#expect(warning([march]) == own + " The payment on Mar 29 already has 50.00 of interest.")
		#expect(warning([march, april]) == own + " Later payments already have interest: 50.00 on Mar 29 and 48.20 on Apr 12.")
		#expect(warning([march, april, LaterInterest(date: "2027-04-26", interest: 4_790)]) == own + " Later payments already have interest: 50.00 on Mar 29, 48.20 on Apr 12 and 47.90 on Apr 26.")
	}

	/// A new payment day starts interest over from its own day, so what was added before that changes, and is shown first (INT-6.15).
	@Test func aNewWayToBuildShowsWhatItChangesAndWontTakeAClearedRow() async throws {
		try await RealBudget.with { budget in
			let workspace = budget.workspace
			try await Interest.on(Interest.start) {
				try await Self.track(workspace)
				try await Self.stopPaying(workspace)
			}
			try await Interest.on("2027-03-01") {
				_ = try await workspace.quietly { try await $0.maintainAddingInterest() }
				@MainActor func changed(to day: UInt8 = 20) async throws -> LoanDetailsModel {
					let details = try await Interest.loanDetails(workspace)
					#expect(!details.hasChanges && details.refusal == nil, "opening it changes nothing")
					details.method = .monthly
					details.paymentDay = day
					await details.refreshPreview()
					return details
				}
				let details = try await changed()
				let changes = try #require(details.preview?.changes)
				let first = try #require((changes.changed.map(\.was) + changes.removed).map(\.date).min())

				#expect(!(await details.save()))
				let review = try #require(details.review)
				let editor = TransactionEditorModel(workspace: workspace, accountID: Interest.loan)
				await editor.load()
				editor.typeAmount("250.00")
				editor.isDeposit = true
				editor.date = try #require(CivilDate.date("2026-12-10"))
				try #require(await editor.save())
				let owed = try await Interest.balance(workspace, Interest.loan)
				#expect(!(await review.save()), "the loan moved on while the list was open")
				#expect(review.problem?.contains("we saved nothing") == true, "\(review.problem ?? "")")
				#expect(review.changes != changes)
				#expect(try await Interest.balance(workspace, Interest.loan) == owed)
				#expect(await review.save(), "the new list was read: \(review.problem ?? "")")

				let other = try await changed(to: 15)
				#expect(!(await other.save()))
				let left = try #require(other.review)
				let elsewhere = try await changed(to: 15)
				#expect(!(await elsewhere.save()))
				#expect(await elsewhere.review?.save() == true)
				#expect(!(await left.save()))
				#expect(left.changes == nil && left.problem == "This loan changed while the list was open, so we saved nothing. Saving now won't change any interest already on it.")
				let steps = workspace.stepCount
				#expect(await left.save())
				for _ in 0...(workspace.stepCount - steps) { try await workspace.quietly { try await $0.undo() } }
				try await workspace.quietly {
					try await $0.undo()
					try await $0.undo()
				}

				let row = try #require(try await RealCoreAccountsTests.allRows(workspace, .account(accountId: Interest.loan)).first { $0.date == first && $0.isInterest })
				try #require(await workspace.perform(.setCleared(transactionIds: [row.id], cleared: true)))
				let kept = try #require(try await changed().preview?.changes)
				#expect(kept.kept.map(\.reason) == [.cleared] && kept.kept.first?.entry.date == first, "it starts where the new way does, so it can stay")
				let refused = try await changed(to: 25)
				let reason = "The interest added on Oct 31, 2026 is cleared, so this change can't leave it out."
				#expect(refused.preview == nil && refused.refusal == reason, "it's said before they try to save: \(refused.refusal ?? "")")
				#expect(refused.lastPaymentProblem == nil, "they changed the payment day")
				#expect(!(await refused.save()))
				#expect(refused.problem == reason)
				let paying = try await Interest.loanDetails(workspace, .payingAgain(date: "2026-10-31"))
				#expect(paying.refusal?.contains("cleared") == true, "it opened with a change of its own: \(paying.refusal ?? "")")
				refused.method = .daily
				refused.paymentDay = refused.form?.details.paymentDay
				await refused.refreshPreview()
				#expect(refused.refusal == nil && refused.problem == nil, "the reason leaves with the change")
			}
		}
	}

	/// They share one heading in All Rates, so each says why we add it.
	@Test func everyStretchSaysWhyWeAddItsInterest() {
		func caption(_ reason: LoanStretchReason, until: String?) -> String {
			InterestWords.caption(LoanStretch(from: "2026-01-01", until: until, chargedFrom: nil, reason: reason))
		}
		#expect(caption(.notPaying, until: nil) == "Not being paid, interest added so far")
		#expect(caption(.notPaying, until: "2026-06-30") == "Not being paid, interest added")
		#expect(caption(.wholePayments, until: nil) == "Payments kept whole, interest added so far")
		#expect(caption(.wholePayments, until: "2026-06-30") == "Payments kept whole, interest added")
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
				await details.refreshPreview()
				details.lender = "Harbor Credit Union"
				#expect(await details.save(), "\(details.problem ?? "")")
				let page = await Interest.page(workspace, Interest.loan)
				#expect(page.interest?.rate.map { page.words.percent($0.rateE8) } == "6.50%", "a rate that isn't shown goes back as it was")

				let stopping = try await Interest.loanDetails(workspace, .notPaying)
				#expect(!stopping.showsRate, "interest still builds at the same rate")
				stopping.isBuilding = false
				#expect(stopping.showsRate, "the rate it goes back to")
				await stopping.refreshPreview()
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
				#expect(details.preview == nil && details.refusal == nil, "an empty rate is left to Save")
				#expect(!(await details.save()) && details.problem == "Enter a rate first.")
				details.rateText = "6"
				details.notPayingSince = try #require(CivilDate.date("2026-06-15"))
				await details.refreshPreview()
				let adds = try #require(details.preview?.adds, "months went by before it was set up")
				#expect(adds.first < adds.last && adds.total > 0)
				#expect(details.note?.contains(details.words.savingAdds(adds)) == true, "\(details.note ?? "")")

				details.includesInterest = true
				await details.refreshPreview()
				#expect((details.preview?.adds?.total ?? 0) < adds.total)
				details.includesInterest = false
				await details.refreshPreview()
				let said = details.preview?.adds
				let editor = TransactionEditorModel(workspace: workspace, accountID: boat)
				await editor.load()
				editor.typeAmount("1000.00")
				editor.isDeposit = true
				editor.date = try #require(CivilDate.date("2026-07-01"))
				try #require(await editor.save())
				let paid = try await Interest.balance(workspace, boat)
				#expect(!(await details.save()), "Save would add another total than the one beside it")
				#expect(details.problem == "This loan changed while this was open, so we saved nothing. Check the new figures before you go ahead.")
				#expect(try await Interest.balance(workspace, boat) == paid)
				#expect(details.preview?.adds != nil && details.preview?.adds != said, "it says the new one by now")
				try await workspace.quietly { try await $0.undo() }

				details.includesInterest = true
				await details.refreshPreview()
				let expected = details.preview?.adds?.total ?? 0
				let before = try await Interest.balance(workspace, boat)
				#expect(await details.save(), "\(details.problem ?? "")")
				#expect(try await Interest.balance(workspace, boat) == before - expected, "it adds what it said")
				#expect(workspace.interestNews?.step == workspace.stepCount && workspace.interestNews?.message.hasPrefix("Added interest for ") == true, "and says so, with Undo")
				try await workspace.quietly { try await $0.undo() }
				#expect(try await Interest.balance(workspace, boat) == before, "one undo takes back both")
				try await workspace.quietly { try await $0.redo() }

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

	@Test func aWaitingEntrySaysWhatLaterPaymentsMayHavePaid() {
		var entry = InterestEntry(
			accountId: "carloan", start: "2026-10-01", end: "2026-10-31", isLoan: true, amount: 6_707,
			rates: [InterestRateDays(rateE8: 6_800_000, basis: .interestRate, start: "2026-10-01", end: "2026-10-31")], noRate: nil, candidate: nil, reconciledPast: nil,
			mayBePaid: InterestMayBePaid(paid: 2_459, left: 4_248)
		)
		let part = "Later payments may already include 24.59 of this as interest, leaving 42.48 to record."
		#expect(words.line(entry) == part && words.spoken(entry, after: nil) == "October's interest, about 67.07, \(part)")
		entry.mayBePaid = InterestMayBePaid(paid: 6_707, left: 0)
		#expect(words.line(entry) == "Later payments may already include all of this as interest, leaving nothing to record.")
		entry.reconciledPast = "2026-11-04"
		#expect(words.line(entry).hasPrefix("You've reconciled past Nov 4"), "the first that applies")
		entry.reconciledPast = nil
		entry.noRate = InterestDays(start: "2026-10-01", end: "2026-10-09")
		#expect(words.line(entry).hasPrefix("There's no rate for"), "without every day's rate the amount isn't whole, so what was paid of it can't be said yet")
		(entry.noRate, entry.mayBePaid) = (nil, nil)
		#expect(!entry.hasNote && words.line(entry).contains("6.80%"))
	}

	@Test func savingNamesOneEntryOrTheFirstAndLast() {
		#expect(words.savingAdds(LoanInterestToAdd(first: "2026-10-31", last: "2026-10-31", total: 3_310)) == "Saving adds an interest entry of 33.10 on Oct 31.")
		#expect(words.savingAdds(LoanInterestToAdd(first: "2026-08-31", last: "2026-10-31", total: 9_840)) == "Saving adds interest entries from Aug 31 to Oct 31, 98.40 in all.")
	}

	@Test func aFoundRateNamesWhatUsingItAdds() {
		#expect(words.usingRateAdds(LoanInterestToAdd(first: "2026-10-31", last: "2026-10-31", total: 4_000)) == "Using this rate adds an interest entry of 40.00 on Oct 31.")
		#expect(words.usingRateAdds(LoanInterestToAdd(first: "2026-09-30", last: "2026-10-31", total: 8_040)) == "Using this rate adds interest entries from Sep 30 to Oct 31, 80.40 in all.")
	}

	@Test func keepingPaymentsWholeSaysWhatItStarts() {
		func asked(_ adds: LoanInterestToAdd?, _ method: LoanInterestMethod = .monthly, hasChanged: Bool = false) -> InterestAnswers.KeepingWhole {
			let payment = LoanWholePayment(transactionId: "p", date: "2026-10-16", amount: 41_200, interest: 6_150)
			return InterestAnswers.KeepingWhole(accountID: "carloan", payment: payment, method: method, adds: adds, hasChanged: hasChanged)
		}
		let always = "We'll add this loan's interest to the balance each month. This doesn't put back any escrow or fees, which only splitting a payment into principal, escrow and fees does."
		#expect(words.asksToKeepWhole(asked(nil)) == "Add interest to the balance from Oct 16?")
		#expect(words.keepingWhole(asked(nil)) == always)
		#expect(words.keepingWhole(asked(LoanInterestToAdd(first: "2026-10-16", last: "2026-10-16", total: 6_150))) == "This adds an interest entry of 61.50 on Oct 16. " + always)
		let two = LoanInterestToAdd(first: "2026-09-16", last: "2026-10-31", total: 124_100)
		#expect(words.keepingWhole(asked(two, .daily)).hasPrefix("This adds interest entries from Sep 16 to Oct 31, 1,241.00 in all. We'll add this loan's interest to the balance on the last day of each month. "))
		#expect(
			words.keepingWhole(asked(two, hasChanged: true)).hasPrefix("This loan changed before you pressed Add Interest, so we added nothing. These are the new figures.\n\nThis adds interest entries")
		)
	}

	private func figure(_ date: String, _ amount: Int64) -> InterestFigure { InterestFigure(date: date, amount: amount) }

	@Test func aListOfChangesReadsRowByRow() {
		let first = figure("2025-11-30", 6_707), december = figure("2025-12-31", 3_801)
		#expect(words.spoken(InterestChange(was: first, now: figure("2025-11-30", 4_471))) == "November 30, 2025, 67.07, changes to 44.71")
		#expect(words.spoken(InterestChange(was: december, now: figure("2026-01-01", 3_801))) == "December 31, 2025, 38.01, moves to January 1, 2026")
		#expect(words.spoken(InterestChange(was: december, now: figure("2026-01-01", 115_625))) == "December 31, 2025, 38.01, changes to 1,156.25 on January 1, 2026")
		#expect(words.spoken(figure("2026-01-09", 2_012)) == "January 9, 2026, 20.12")
		#expect(words.spoken(InterestKept(entry: figure("2025-12-31", 6_930), reason: .ownAmount)) == "December 31, 2025, 69.30, amount you entered")
		#expect(words.spokenNet(-1_224) == "Interest goes down, 12.24" && words.spokenNet(1_224) == "Interest goes up, 12.24")
		#expect(words.spokenNet(0) == "Interest stays the same")
	}

	@Test func onlyTheKindsOfChangeThatShowAreCounted() {
		let row = figure("2025-12-31", 3_801), kept = InterestKept(entry: row, reason: .cleared)
		func counts(_ changed: Int, _ added: Int, _ removed: Int, _ stay: Int) -> String? {
			InterestWords.counts(InterestChanges(
				changed: Array(repeating: InterestChange(was: row, now: row), count: changed), added: Array(repeating: row, count: added),
				removed: Array(repeating: row, count: removed), kept: Array(repeating: kept, count: stay), net: 0, payments: []
			))
		}
		#expect(counts(3, 1, 2, 1) == "3 changed, 1 added, 2 removed and 1 kept as they are")
		#expect(counts(1, 0, 0, 2) == "1 changed and 2 kept as they are")
		#expect(counts(4, 0, 0, 0) == nil)
	}

	@Test func aSetupChangeSaysWhichMonthsItChanged() {
		func says(_ effect: InterestEffect) -> String { InterestNews(step: 1, effect: effect).message }
		#expect(says(.changed(InterestAdded(entries: 1, months: 1, month: "2025-12-31"))) == "Changed December's interest")
		#expect(says(.changed(InterestAdded(entries: 3, months: 3, month: nil))) == "Changed interest for 3 months")
		#expect(says(.added(InterestAdded(entries: 2, months: 2, month: nil))) == "Added interest for 2 months")
	}

	@Test func theUnpaidFigureSaysWhatTheBalanceHas() {
		func caption(_ interest: Int64, _ neverPaid: String? = nil) -> String { words.unpaidCaption(LoanUnpaidInBalance(interest: interest, more: nil, neverPaid: neverPaid)) }
		#expect(caption(5_649) == "From your statement, after the last payment. 56.49 is already in the balance.")
		#expect(caption(0) == "From your statement, after the last payment.")
		#expect(caption(5_649, "2026-10-16") == "From your statement, on Oct 16. 56.49 is already in the balance.")
		#expect(words.unpaidLower(649) == "The balance has 6.49 more unpaid interest than this, and saving won't lower it. If your statement is right, correct an interest entry.")
	}

	@Test func aMonthTheBankSendsFirstNamesOurFigure() {
		let october = ImportInterest(start: "2026-10-01", end: "2026-10-31", figure: .missing, estimate: 3_123, existing: nil, asks: true)
		#expect(words.comesTo(october, 3_123) == "October's interest comes to about 31.23.")
		#expect(words.comesTo(october, -6_707) == "October's interest comes to about 67.07.", "a loan's line is below zero in the file")
		#expect(words.addAs(october) == "Add as October's interest")
	}
}
