import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// Interest's models against the real core (docs/finance/interest.md).
@MainActor
struct RealCoreInterestTests {
	static let loan = RealCoreAccountsTests.carLoan
	static let start = "2026-11-18"
	static let interestDay = "2026-12-05"

	static func on<T>(_ day: String, _ body: () async throws -> T) async rethrows -> T {
		try await AppClock.$override.withValue(AppClock(day: day), operation: body)
	}

	static func page(_ workspace: WorkspaceModel, _ account: String) async -> AccountInterestModel {
		let page = AccountInterestModel(workspace: workspace, accountID: account)
		await page.load()
		return page
	}

	static func balance(_ workspace: WorkspaceModel, _ account: String) async throws -> Int64 {
		try #require(await RealCoreAccountsTests.accounts(workspace)[account]).total
	}

	/// A savings account nobody has reconciled, opened with 10,000.00 before any of these days.
	static func openSavings(_ workspace: WorkspaceModel) async throws -> String {
		try await on("2026-09-15") {
			let accounts = AccountsModel(workspace: workspace)
			await accounts.load()
			try #require(await accounts.create(name: "Rainy day", kind: .savings, startingBalance: 1_000_000))
			return try #require(accounts.list?.accounts.first { $0.name == "Rainy day" }).id
		}
	}

	static func savingsForm(_ workspace: WorkspaceModel, _ savings: String) async throws -> SavingsInterestModel {
		let page = await page(workspace, savings)
		let form = try #require(page.interest?.savings)
		let account = try #require(await RealCoreAccountsTests.accounts(workspace)[savings])
		let model = SavingsInterestModel(workspace: workspace, accountID: savings, accountName: account.name, form: form, isOnBudget: !account.offBudget)
		await model.load()
		return model
	}

	static func turnOn(_ workspace: WorkspaceModel, _ savings: String, lastArrived: String) async throws {
		let form = try await savingsForm(workspace, savings)
		form.rateText = "4.40"
		form.lastArrived = try #require(CivilDate.date(lastArrived))
		if form.needsEnvelope { form.categoryID = form.envelopes.flatMap(\.envelopes).first?.id }
		try #require(await form.save(), "interest turned on: \(form.problem ?? "no reason given")")
	}

	static func loanDetails(_ workspace: WorkspaceModel, _ opening: LoanDetailsModel.Opening = .asIs) async throws -> LoanDetailsModel {
		let model = LoanDetailsModel(workspace: workspace, accountID: loan, accountName: "Loan", opening: opening)
		await model.load()
		try #require(model.form != nil)
		return model
	}

	@Test func savingsWithoutARateOffersOneAndWaitsOnInterestDay() async throws {
		try await RealBudget.with { budget in
			let workspace = budget.workspace
			let savings = try await Self.openSavings(workspace)
			try await Self.on(Self.start) {
				let page = await Self.page(workspace, savings)
				#expect(page.offersRateInPlace && page.offersRateInMenu && !page.hasSavingsSettings)
				#expect(!page.needsAnswer)
				try await Self.turnOn(workspace, savings, lastArrived: "2026-10-31")
				await page.load()
				#expect(!page.offersRateInPlace && page.hasSavingsSettings)
				#expect(page.interest?.rate.map { page.words.rate($0.rateE8, $0.basis) } == "4.40% APY")
				#expect(page.waiting.isEmpty, "November isn't over")
				let accounts = AccountsModel(workspace: workspace)
				await accounts.load()
				#expect(accounts.savingsInterest == [savings: .askMe], "only the account with a rate, and a loan is never one")
			}
			try await Self.on(Self.interestDay) {
				let page = await Self.page(workspace, savings)
				let entry = try #require(page.waiting.first)
				#expect(entry.end == "2026-11-30" && page.waiting.count == 1 && entry.amount > 0)
				#expect(page.needsAnswer && page.canAddAll == nil)
				let before = try await Self.balance(workspace, savings)
				let added = try #require(await page.answers.add(entry))
				#expect(added.message == "Added November's interest")
				let after = try await Self.balance(workspace, savings)
				#expect(after == before + entry.amount)
				#expect(added.spoken == "Added November's interest, balance \(workspace.format.amount(after))")
				await page.load()
				#expect(!page.needsAnswer)
				let rows = try await RealCoreAccountsTests.allRows(workspace, .account(accountId: savings))
				#expect(rows.first { $0.amount == entry.amount }?.isUnconfirmedEstimate == true)
				#expect(rows.filter(\.isInterest).map(\.amount) == [entry.amount], "only the interest is ours")
				#expect(rows.contains { $0.canBeMarkedAsInterest } && !rows.contains { $0.isInterest && $0.canBeMarkedAsInterest }, "a deposit can be marked, once")
				await workspace.undo()
				await page.load()
				#expect(page.waiting == [entry], "one Undo brings the row back")
				#expect(try await Self.balance(workspace, savings) == before)
			}
		}
	}

	@Test func theOldestMonthIsAnsweredFirst() async throws {
		try await RealBudget.with { budget in
			let workspace = budget.workspace
			let savings = try await Self.openSavings(workspace)
			try await Self.on(Self.interestDay) {
				try await Self.turnOn(workspace, savings, lastArrived: "2026-09-30")
				let page = await Self.page(workspace, savings)
				#expect(page.waiting.map(\.end) == ["2026-10-31", "2026-11-30"])
				let newest = try #require(page.waiting.last)
				#expect(await page.answers.add(newest) == nil, "the core refuses a month before the one waiting ahead of it")
				#expect(await page.answers.skip(page.waiting[0]))
				await page.load()
				#expect(page.waiting.map(\.end) == ["2026-11-30"])
				let own = try #require(await page.answers.add(page.waiting[0], amount: 1_234, on: "2026-12-01"))
				#expect(own.message == "Added November's interest")
				let rows = try await RealCoreAccountsTests.allRows(workspace, .account(accountId: savings))
				let row = try #require(rows.first { $0.amount == 1_234 && $0.date == "2026-12-01" })
				#expect(!row.isUnconfirmedEstimate, "a figure the person entered is theirs")
				#expect(row.isInterest, "and it's still that month's interest")
			}
		}
	}

	@Test func addAllIsOneToastAndOneUndo() async throws {
		try await RealBudget.with { budget in
			let workspace = budget.workspace
			let savings = try await Self.openSavings(workspace)
			try await Self.on(Self.interestDay) {
				try await Self.turnOn(workspace, savings, lastArrived: "2026-09-30")
				let overview = try #require(workspace.interest)
				#expect(overview.waiting == 2 && overview.canAdd.months == 2)
				let answers = InterestAnswers(workspace: workspace)
				let added = try #require(await answers.addAll(in: nil, count: overview.canAdd))
				#expect(added.message == "Added interest for 2 months")
				#expect(workspace.interest?.waiting == 0)
				await workspace.undo()
				#expect(workspace.interest?.waiting == 2)
			}
		}
	}

	@Test func aRateChangesFromADayAndTheLastOneTurnsInterestOff() async throws {
		try await RealBudget.with { budget in
			let workspace = budget.workspace
			let savings = try await Self.openSavings(workspace)
			try await Self.on(Self.start) {
				try await Self.turnOn(workspace, savings, lastArrived: "2026-10-31")
				let rates = InterestRatesModel(workspace: workspace, accountID: savings, accountName: "Savings", isLoan: false, canForgive: false)
				await rates.load()
				#expect(rates.rates?.rates.count == 1 && rates.rates?.deletingTurnsOff == true)
				let editor = rates.editor()
				#expect(editor.rateText == "4.40" && editor.startsToday && editor.basis == .apy)
				editor.rateText = "lots"
				#expect(await !editor.save())
				#expect(editor.problem == "We can't read lots as a rate. Enter a percent, such as 6.25.")
				editor.rateText = "101"
				#expect(await !editor.save())
				#expect(editor.problem == "Enter a rate from 0% to 100%.")
				editor.rateText = "4.10%"
				#expect(await editor.save())
				await rates.load()
				let newest = try #require(rates.rates?.rates.first)
				#expect(newest.from == Self.start && rates.words.percent(newest.rateE8) == "4.10%")
				#expect(await rates.delete(newest) == InterestWords.deletedRate(turnsOff: nil), "an earlier rate still counts")
				let last = try #require(rates.rates?.rates.first)
				#expect(rates.rates?.deletingTurnsOff == true)
				#expect(await rates.delete(last) == InterestWords.deletedRate(turnsOff: "Savings"))
				#expect(rates.rates?.rates.isEmpty == true)
				let page = await Self.page(workspace, savings)
				#expect(page.interest?.isOn == false && page.offersRateInPlace)
			}
		}
	}

	@Test func aLoanNobodyPaysAddsItsInterestAndGivesItBackWhenThatChanges() async throws {
		try await RealBudget.with { budget in
			let workspace = budget.workspace
			var before: Int64 = 0
			try await Self.on(Self.start) {
				let details = try await Self.loanDetails(workspace)
				details.rateText = "6.5"
				#expect(details.note == nil)
				#expect(await details.save(), "\(details.problem ?? "")")
				before = try await Self.balance(workspace, Self.loan)
				let stopping = try await Self.loanDetails(workspace, .notPaying)
				#expect(!stopping.isPaying && stopping.isBuilding)
				let adds = try #require(stopping.preview?.adds, "the last payment was before the last interest day")
				#expect(stopping.note == "\(stopping.words.savingAdds(adds)) We'll add this loan's interest to the balance on the last day of each month.")
				stopping.method = .monthly
				#expect(stopping.note?.hasSuffix("We'll add this loan's interest to the balance each month.") == true, "\(stopping.note ?? "")")
				stopping.method = .daily
				#expect(await stopping.save(), "\(stopping.problem ?? "")")
				#expect(try await Self.balance(workspace, Self.loan) == before - adds.total, "saving adds what it said")
				let page = await Self.page(workspace, Self.loan)
				#expect(page.isLoan && page.loan?.notPaying != nil)
				#expect(page.context == InterestWords.addingInterest)
			}
			try await Self.on("2027-02-03") {
				_ = try await workspace.quietly { try await $0.maintainAddingInterest() }
				let owed = try await Self.balance(workspace, Self.loan)
				#expect(owed < before, "the debt grew by its interest")
				let later = try await Self.loanDetails(workspace)
				later.notPayingSince = try #require(CivilDate.date("2027-01-01"))
				await later.refreshPreview()
				let changes = try #require(later.preview?.changes, "a later start moves earlier interest")
				#expect(changes.removed.map(\.date) == ["2026-10-31", "2026-11-30", "2026-12-31"])
				let january = try #require(changes.changed.first)
				let moved = changes.removed.reduce(0) { $0 + $1.amount }
				#expect(january.now.amount == january.was.amount + moved && changes.net == 0, "no payment covered those days, so January has them: \(changes)")
				#expect(later.hasChanges && later.note == "We'll add this loan's interest to the balance on the last day of each month.", "\(later.note ?? "")")
				#expect(!(await later.save()), "the list comes first")
				let review = try #require(later.review)
				#expect(review.changes == changes && review.way == .save)
				#expect(try await Self.balance(workspace, Self.loan) == owed, "nothing changed yet")
				#expect(await review.save(), "\(review.problem ?? "")")
				#expect(try await Self.balance(workspace, Self.loan) == owed - changes.net, "it changes what it said")
				#expect(workspace.interestNews?.step == workspace.stepCount, "and says so, with Undo")
				try await workspace.quietly { try await $0.undo() }

				let rates = InterestRatesModel(workspace: workspace, accountID: Self.loan, accountName: "Loan", isLoan: true, canForgive: true)
				await rates.load()
				let stretch = try #require(rates.rates?.stretches.first)
				#expect(stretch.added == before - owed && stretch.until == nil)
				await rates.delete(stretch)
				let removal = try #require(rates.review, "taking interest out asks first: \(rates.problem ?? "")")
				#expect(removal.way == .deleteStretch && removal.changes?.net == -stretch.added)
				#expect(rates.takeReviewed() == nil, "a deleted stretch has nothing to go back to")
				#expect(try await Self.balance(workspace, Self.loan) == owed, "nothing changed yet")
				#expect(await removal.save(), "\(removal.problem ?? "")")
				await rates.load()
				#expect(rates.rates?.stretches.isEmpty == true)
				#expect(try await Self.balance(workspace, Self.loan) == before)
			}
		}
	}

	@Test func theFirstPaymentsDateIsTheOneShown() async throws {
		try await RealBudget.with { budget in
			let workspace = budget.workspace
			try await Self.on(Self.start) {
				let accounts = AccountsModel(workspace: workspace)
				await accounts.load()
				try #require(await accounts.create(name: "House", kind: .loan, startingBalance: 20_000_000))
				let house = try #require(accounts.list?.accounts.first { $0.name == "House" })
				let details = LoanDetailsModel(workspace: workspace, accountID: house.id, accountName: house.name)
				await details.load()
				details.rateText = "6"
				details.method = .daily
				#expect(!details.asksFirstDue)
				details.method = .monthly
				#expect(details.asksFirstDue)
				details.firstDue = CivilDate.date("2027-02-01")
				#expect(await details.save(), "\(details.problem ?? "")")
				let again = LoanDetailsModel(workspace: workspace, accountID: house.id, accountName: house.name)
				await again.load()
				#expect(again.asksFirstDue && CivilDate.text(again.firstDueShown) == "2027-02-01")
			}
		}
	}

	@Test func aLoanThatChargesNothingReadsZeroAndIsCheckedTwiceAYear() async throws {
		try await RealBudget.with { budget in
			let workspace = budget.workspace
			try await Self.on(Self.start) {
				let details = try await Self.loanDetails(workspace, .notPaying)
				details.rateText = "5"
				details.checkMonths = 12
				details.isBuilding = false
				#expect(details.checkMonths == 6 && details.startsAgain == nil)
				details.isBuilding = true
				#expect(details.checkMonths == 12, "what was there comes back")
				details.isBuilding = false
				details.startsAgain = CivilDate.date("2027-06-01")
				#expect(details.checkMonths == 12, "a stretch with an end needs no sooner check")
				details.startsAgain = nil
				#expect(details.checkMonths == 6)
				details.isPaying = true
				#expect(details.checkMonths == 12)
				details.isPaying = false
				details.checkMonths = 3
				details.isBuilding = true
				#expect(details.checkMonths == 3, "the person's own choice stays")
				details.checkMonths = 12
				details.isBuilding = false
				#expect(details.checkMonths == 6)
				#expect(details.note == nil)
				await details.refreshPreview()
				#expect(await details.save(), "\(details.problem ?? "") \(details.note ?? "")")
				let page = await Self.page(workspace, Self.loan)
				#expect(page.interest?.rate?.rateE8 == 0 && !page.isGrowing)
				#expect(page.context == InterestWords.notPayingNow)
				let again = try await Self.loanDetails(workspace)
				#expect(!again.isPaying && !again.isBuilding && again.startsAgain == nil && again.checkMonths == 6)
				again.startsAgain = CivilDate.date("2027-06-01")
				#expect(await again.save(), "\(again.problem ?? "")")
				await page.load()
				let next = try #require(page.interest?.nextRate)
				#expect(next.from == "2027-06-01" && page.words.percent(next.rateE8) == "5.00%")
			}
		}
	}

	@Test func twoBalancesFindTheRate() async throws {
		try await RealBudget.with { budget in
			let workspace = budget.workspace
			let savings = try await Self.openSavings(workspace)
			let opening = try await Self.on(Self.start) {
				let balance = try await Self.balance(workspace, savings)
				let first = FindRateModel(workspace: workspace, accountID: savings, accountName: "Savings", isLoan: false, balance: balance, finding: nil)
				await first.loadAskDate()
				#expect(first.step == .first && CivilDate.text(first.askOn) > Self.start)
				first.on = try #require(CivilDate.date("2026-10-20"))
				await first.loadAskDate()
				let picked = try #require(CivilDate.date("2027-01-10"))
				first.askOn = picked
				first.on = try #require(CivilDate.date(Self.start))
				await first.loadAskDate()
				#expect(first.askOn == picked, "a date the person picked stays when the balance's own date changes")
				#expect(await first.start(), "\(first.problem ?? "")")
				let page = await Self.page(workspace, savings)
				#expect(page.interest?.finding?.isDue == false && !page.needsAnswer)
				#expect(!page.offersRateInPlace)
				return balance
			}
			try await Self.on("2027-01-18") {
				let page = await Self.page(workspace, savings)
				let finding = try #require(page.interest?.finding)
				#expect(finding.isDue && page.needsAnswer)
				let now = try await Self.balance(workspace, savings)
				let second = FindRateModel(workspace: workspace, accountID: savings, accountName: "Savings", isLoan: false, balance: now, finding: finding)
				#expect(second.step == .second && second.balance.text.isEmpty)
				second.balance.type(CoreAmountReader().editText(now + opening / 200, style: workspace.numberStyle))
				await second.fillInterest()
				#expect(!second.interest.text.isEmpty, "what the register doesn't explain is filled in")
				await second.workOut()
				let found = try #require(second.found, "\(second.step) \(second.problem ?? "")")
				#expect(found.rateE8 > 0)
				second.changeTheNumbers()
				#expect(second.step == .second && second.found == nil)
				let typed = CoreAmountReader().editText(opening / 400, style: workspace.numberStyle)
				second.interest.type(typed)
				await second.fillInterest()
				#expect(second.interest.text == typed, "a figure the person typed stays")
				await second.workOut()
				let theirs = try #require(second.found, "\(second.step) \(second.problem ?? "")")
				#expect(theirs.rateE8 < found.rateE8, "the rate comes from their figure")
			}
		}
	}

	/// The fixture's car loan, 6.5%, being paid.
	private static func trackLoan(_ workspace: WorkspaceModel) async throws {
		let details = try await loanDetails(workspace)
		details.rateText = "6.5"
		try #require(await details.save(), "\(details.problem ?? "")")
	}

	private static func payment(_ workspace: WorkspaceModel, amount: String, on day: String) async throws -> MoveMoneyModel {
		let pay = MoveMoneyModel(workspace: workspace, fromID: AllFeatures.checking)
		await pay.load()
		pay.toID = loan
		pay.date = try #require(CivilDate.date(day))
		pay.typeAmount(amount)
		await pay.refreshPreview()
		return pay
	}

	@Test func aPaymentFillsInTheInterestUntilThePersonTypesTheirOwn() async throws {
		try await RealBudget.with { budget in
			let workspace = budget.workspace
			try await Self.on(Self.start) {
				try await Self.trackLoan(workspace)
				let pay = try await Self.payment(workspace, amount: "450.00", on: "2026-12-10")
				let due = try #require(pay.loan?.due?.interest)
				#expect(pay.interestIsEstimate && pay.previewedInterest == due)
				#expect(pay.loan?.principal == 45_000 - due)
				pay.date = try #require(CivilDate.date("2026-12-24"))
				await pay.refreshPreview()
				let later = try #require(pay.loan?.due?.interest)
				#expect(later > due && pay.previewedInterest == later, "our figure follows the date")
				pay.interest.type("50.00")
				await pay.refreshPreview()
				#expect(!pay.interestIsEstimate && pay.previewedInterest == 5_000)
				pay.date = try #require(CivilDate.date("2026-12-10"))
				await pay.refreshPreview()
				#expect(pay.interest.text == "50.00", "a typed figure stays")
			}
		}
	}

	/// 450.00 to the car loan on December 18, all of it as a transfer.
	private static func payWhole(_ workspace: WorkspaceModel) async throws {
		let payees = try #require(await workspace.report { try await $0.payees() })
		let payee = try #require(payees.first { $0.transferAccountId == loan })
		let whole = TransactionDraft(id: nil, accountId: AllFeatures.checking, date: "2026-12-18", amount: -45_000, payeeId: payee.id, payeeName: nil, categoryId: nil, notes: nil, cleared: false, splits: [])
		try #require(await workspace.perform(.addTransaction(transaction: whole)))
	}

	/// It goes on adding interest, so it asks even when none is due yet (INT-4.1d).
	@Test func keepingPaymentsWholeAsksWithWhatItAddsAndAgainWhenThatChanged() async throws {
		try await RealBudget.with { budget in
			let workspace = budget.workspace
			try await Self.on(Self.start) { try await Self.trackLoan(workspace) }
			try await Self.on("2026-12-20") {
				try await Self.payWhole(workspace)
				let page = await Self.page(workspace, Self.loan)
				await page.answers.askToKeepWhole(try #require(page.loan?.wholePayment), in: Self.loan)
				let asked = try #require(page.answers.keeping)
				#expect(asked.adds == nil && asked.method == .daily && !asked.hasChanged && page.answers.review == nil, "no month has ended since")
				page.answers.keeping = nil
			}
			try await Self.on("2027-02-03") {
				let page = await Self.page(workspace, Self.loan)
				let steps = workspace.stepCount, before = try await Self.balance(workspace, Self.loan)
				await page.answers.askToKeepWhole(try #require(page.loan?.wholePayment), in: Self.loan)
				let asked = try #require(page.answers.keeping), adds = try #require(asked.adds)
				#expect(adds.first == "2026-12-31" && adds.last == "2027-01-31" && adds.total > 0)
				#expect(workspace.stepCount == steps, "asking saves nothing")

				page.answers.keeping = nil
				let editor = TransactionEditorModel(workspace: workspace, accountID: Self.loan)
				await editor.load()
				editor.typeAmount("900.00")
				editor.isDeposit = true
				editor.date = try #require(CivilDate.date("2027-01-04"))
				try #require(await editor.save())
				#expect(!(await page.answers.keepWhole(asked)), "it adds something else by now")
				let again = try #require(page.answers.keeping), now = try #require(again.adds)
				#expect(again.hasChanged && now != adds && again.payment == asked.payment)
				#expect(workspace.stepCount == steps + 1 && page.answers.problems.isEmpty, "only the payment was saved")

				page.answers.keeping = nil
				#expect(await page.answers.keepWhole(again), "\(page.answers.problems)")
				#expect(page.answers.keeping == nil && page.loan?.wholePayment == nil)
				#expect(try await Self.balance(workspace, Self.loan) == before + 90_000 - now.total, "it adds what it said")
			}
		}
	}

	@Test func keepingPaymentsWholeNamesTheScheduleItHasNowAndGoesWithItsRow() async throws {
		try await RealBudget.with { budget in
			let workspace = budget.workspace
			try await Self.on(Self.start) { try await Self.trackLoan(workspace) }
			try await Self.on("2027-02-03") {
				try await Self.payWhole(workspace)
				let page = await Self.page(workspace, Self.loan)
				await page.answers.askToKeepWhole(try #require(page.loan?.wholePayment), in: Self.loan)
				let asked = try #require(page.answers.keeping)
				#expect(asked.method == .daily)

				let details = try await Self.loanDetails(workspace)
				details.method = .monthly
				await details.refreshPreview()
				try #require(await details.save(), "\(details.problem ?? "")")
				page.answers.keeping = nil
				#expect(!(await page.answers.keepWhole(asked)))
				#expect(page.answers.keeping?.method == .monthly, "it opens again with the loan's new schedule")

				await page.load()
				#expect(page.answers.keeping != nil, "the row is still there")
				try await workspace.quietly { try await $0.undo() }
				try await workspace.quietly { try await $0.undo() }
				await page.load()
				#expect(page.loan?.wholePayment == nil && page.answers.keeping == nil, "the payment is gone")
			}
		}
	}

	/// A quick Return can come before the line under the card, or a stretch's, has been read.
	@Test func aSaveStopsOnceWhenItAddsSomethingNobodyWasTold() async throws {
		try await RealBudget.with { budget in
			let workspace = budget.workspace
			try await Self.on(Self.start) { try await Self.trackLoan(workspace) }
			try await Self.on("2027-02-03") {
				let steps = workspace.stepCount
				let details = try await Self.loanDetails(workspace)
				#expect(details.note == nil)
				details.isPaying = false
				#expect(!(await details.save()), "the line is new")
				let adds = try #require(details.preview?.adds)
				#expect(details.note?.contains(details.words.savingAdds(adds)) == true && details.problem == nil && workspace.stepCount == steps)
				#expect(await details.save(), "\(details.problem ?? "")")
				try await workspace.quietly { try await $0.undo() }

				let short = LoanStretch(from: "2026-12-01", until: "2026-12-31", chargedFrom: nil, reason: .notPaying)
				try #require(await workspace.perform(.interest(command: .setStretch(accountId: Self.loan, old: nil, stretch: short, toPrincipal: nil), today: "2027-02-03")))
				let rates = InterestRatesModel(workspace: workspace, accountID: Self.loan, accountName: "Loan", isLoan: true, canForgive: true)
				await rates.load()
				let stretch = try #require(rates.rates?.stretches.first)
				for isRead in [false, true] {
					let before = workspace.stepCount
					let editor = rates.edit(stretch)
					await rates.refreshAdds(editor)
					#expect(editor.adds == nil, "the same dates add nothing")
					editor.until = try #require(CivilDate.date("2027-01-31"))
					if isRead {
						await rates.refreshAdds(editor)
					} else {
						#expect(!(await rates.save(editor)), "the line is new")
						#expect(workspace.stepCount == before && rates.review == nil && editor.problem == nil)
					}
					#expect(editor.adds?.first == "2027-01-31" && editor.adds?.last == "2027-01-31")
					#expect(await rates.save(editor), "\(editor.problem ?? "")")
					#expect(workspace.stepCount == before + 1 && rates.review == nil)
					try await workspace.quietly { try await $0.undo() }
				}
			}
		}
	}

	@Test func aPaymentKeptWholeCanBeSplitWhereItIs() async throws {
		try await RealBudget.with { budget in
			let workspace = budget.workspace
			try await Self.on(Self.start) { try await Self.trackLoan(workspace) }
			try await Self.on("2026-12-20") {
				try await Self.payWhole(workspace)
				let page = await Self.page(workspace, Self.loan)
				let found = try #require(page.loan?.wholePayment, "a whole payment is pointed out")
				#expect(found.amount == 45_000 && found.interest > 0 && page.needsAnswer)
				let owed = try #require(page.loan?.owed)
				let id = found.transactionId
				let row = try #require(await workspace.report { try await $0.registerRow(id) })
				let split = MoveMoneyModel(workspace: workspace, fromID: Self.loan, editing: row, splitting: found)
				await split.load()
				await split.refreshPreview()
				#expect(split.dividesPayment && split.fromID == AllFeatures.checking && split.toID == Self.loan)
				#expect(split.previewedInterest == found.interest && split.interestIsEstimate)
				split.principalCategoryID = try #require(await workspace.report { try await $0.createKindCategory(kind: .debtPrincipal, name: "Car principal", unhideGroup: false) })
				split.interestCategoryID = RealCoreAccountsTests.carLoanInterest
				#expect(await split.save(), "\(split.problem ?? "") \(String(describing: workspace.alert))")
				await page.load()
				#expect(page.loan?.wholePayment == nil)
				#expect(page.loan?.owed == owed + found.interest, "the interest is owed again")
			}
		}
	}
}
