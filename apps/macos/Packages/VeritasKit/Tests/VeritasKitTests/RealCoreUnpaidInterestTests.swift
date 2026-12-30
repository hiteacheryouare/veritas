import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// Unpaid interest typed from a statement, against the real core. The figures of the stub's six unpaid scenes come from here.
@MainActor
struct RealCoreUnpaidInterestTests {
	private typealias Interest = RealCoreInterestTests

	/// 9,556.00 owed at 7.25% after October 12's payment, which began a stretch without payments.
	@MainActor
	private struct CarLoan {
		let workspace: WorkspaceModel
		let everyday, id, principal, interest: String

		static let bankCharge = "bank-charge"

		static func open(_ workspace: WorkspaceModel) async throws -> CarLoan {
			let loan = try await add(workspace, isSetUp: true)
			try await Interest.on("2026-10-12") {
				try await loan.pay(41_200, interest: 0, on: "2026-10-12")
				try await loan.stretch(until: "2026-10-31")
				try await loan.pay(41_200, interest: 5_905, on: "2026-10-12")
			}
			return loan
		}

		static func add(_ workspace: WorkspaceModel, isSetUp: Bool) async throws -> CarLoan {
			let (everyday, id) = try await Interest.on("2026-09-12") {
				await workspace.createBudget(NewBudget(name: "Household", currencyCode: "USD", numberStyle: .commaDot, accounts: [], hasRetirementPlan: false, hasHealthSavingsAccount: false))
				try #require(workspace.phase == .open, "\(String(describing: workspace.alert))")
				let accounts = AccountsModel(workspace: workspace)
				await accounts.load()
				try #require(await accounts.create(name: "Everyday", kind: .checking, startingBalance: 500_000))
				try #require(await accounts.create(name: "Car loan", kind: .autoLoan, startingBalance: 990_895))
				let all = try await RealCoreAccountsTests.accounts(workspace).values
				let id = try #require(all.first { $0.name == "Car loan" }).id
				if isSetUp {
					let details = LoanDetailsModel(workspace: workspace, accountID: id, accountName: "Car loan")
					await details.load()
					details.rateText = "7.25"
					details.lastPayment = CivilDate.date("2026-09-12")
					try #require(await details.save(), "\(details.problem ?? "")")
				}
				return (try #require(all.first { $0.name == "Everyday" }).id, id)
			}
			guard case .one(let principal) = try #require(await workspace.report { try await $0.kindTarget(.debtPrincipal) }) else { throw CancellationError() }
			let month = try #require(await workspace.budgetMonth(Month(year: 2026, month: 10)))
			let interest = try #require(month.groups.filter { !$0.isIncome && !$0.hidden }.flatMap(\.envelopes).first { $0.kind == .expense }).id
			return CarLoan(workspace: workspace, everyday: everyday, id: id, principal: principal, interest: interest)
		}

		func pay(_ total: Int64, interest part: Int64, on date: String) async throws {
			try await perform(.recordLoanPayment(payment: LoanPaymentDraft(
				id: "paid-\(date)", fromAccountId: everyday, loanAccountId: id, date: date, total: total, interest: part, escrow: 0, fees: 0,
				principalCategoryId: principal, interestCategoryId: interest, escrowCategoryId: nil, feesCategoryId: nil, notes: nil, cleared: false, sides: []
			)))
		}

		func stretch(until: String, replacing old: String? = nil) async throws {
			let stretch = LoanStretch(from: "2026-10-12", until: until, chargedFrom: nil, reason: .notPaying)
			try await answer(.setStretch(accountId: id, old: old, stretch: stretch, toPrincipal: nil))
		}

		func answer(_ command: InterestCommand) async throws { try await perform(.interest(command: command, today: WorkspaceModel.today())) }

		func perform(_ command: Command) async throws {
			var refusal: String?
			try #require(await workspace.perform(command, inline: { refusal = $0 }), "\(refusal ?? "")")
		}

		func openTheApp() async throws { _ = try await workspace.quietly { try await $0.maintainAddingInterest() } }

		/// A line that may be the entry makes it ask, and it still waits once the line is gone.
		func addBankCharge() async throws {
			try await Interest.on("2026-10-14") {
				try await perform(.addTransaction(transaction: TransactionDraft(
					id: Self.bankCharge, accountId: id, date: "2026-10-14", amount: -9_000, payeeId: nil, payeeName: "Harbor Credit Union", categoryId: nil, notes: nil, cleared: true, splits: []
				)))
			}
		}

		func details() async -> LoanDetailsModel {
			let details = LoanDetailsModel(workspace: workspace, accountID: id, accountName: "Car loan")
			await details.load()
			return details
		}

		func typeUnpaid(_ figure: String) async throws {
			let details = await details()
			details.unpaid.type(figure)
			await details.settleUnpaid()
			try #require(await details.save(), "\(details.problem ?? details.refusal ?? "")")
		}

		func rows() async throws -> [RegisterRow] { try await RealCoreAccountsTests.allRows(workspace, .account(accountId: id)) }
		func page() async -> AccountInterestModel { await Interest.page(workspace, id) }

		func added() async throws -> Int64 {
			let rates = InterestRatesModel(workspace: workspace, accountID: id, accountName: "Car loan", isLoan: true, canForgive: true)
			await rates.load()
			return try #require(rates.rates?.stretches.first).added
		}
	}

	private func onNovember10(_ body: (CarLoan) async throws -> Void) async throws {
		try await RealBudget.with { budget in
			let loan = try await CarLoan.open(budget.workspace)
			try await Interest.on("2026-11-10") { try await body(loan) }
		}
	}

	@Test func aTypedFigureIsAnEntryOfItsOwnAndLoanDetailsHasItNextTime() async throws {
		try await onNovember10 { loan in
			try await loan.addBankCharge()
			try await loan.openTheApp()
			await loan.workspace.undo()
			try await loan.typeUnpaid("90.00")
			let asked = try #require(await loan.page().waiting.first)
			#expect(asked.amount == 9_000 && asked.candidate?.transactionId == CarLoan.bankCharge)
			try await loan.perform(.deleteTransaction(transactionId: CarLoan.bankCharge))

			let page = await loan.page()
			#expect(page.waiting.map(page.words.title) == ["Unpaid interest on Oct 12", "October's interest"] && page.waiting.map(\.amount) == [9_000, 3_796])
			#expect(page.interest?.canAdd == InterestAdded(entries: 2, months: 1, month: "2026-10-31", unpaidOn: ["2026-10-12"]))
			let typed = try #require(page.waiting.first)
			#expect(typed.unpaidId != nil && typed.start == "2026-10-12" && typed.end == "2026-10-12" && typed.rates.isEmpty && typed.noRate == nil)

			let before = try await Interest.balance(loan.workspace, loan.id)
			#expect(await page.answers.add(typed)?.message == "Added the unpaid interest on Oct 12")
			#expect(try await Interest.balance(loan.workspace, loan.id) == before - 9_000)
			let row = try #require(try await loan.rows().first(where: \.isInterest))
			#expect(row.date == "2026-10-12" && row.amount == -9_000 && row.payeeName == "Interest" && row.notes == "Unpaid interest to match Loan details")

			let again = await loan.details()
			#expect(again.unpaid.text == "90.00" && again.inBalance?.interest == 9_000 && again.inBalance?.about == "2026-10-12")
			#expect(again.unpaidWarning == nil && !again.hasChanges && again.note == nil, "\(again.note ?? "")")
			await again.settleUnpaid()
			#expect(again.unpaidWarning == nil, "it's what the loan has")
		}
	}

	@Test func oneThatMayBeInTheRegisterAsks() async throws {
		try await onNovember10 { loan in
			try await loan.addBankCharge()
			try await loan.openTheApp()
			try await loan.typeUnpaid("90.00")
			let page = await loan.page()
			#expect(page.waiting.map(page.words.title) == ["Is this the unpaid interest on Oct 12?"] && page.waiting.map(\.amount) == [9_000])
			#expect(page.interest?.canAdd.entries == 0)
			#expect(try await loan.added() == 3_828, "the bank's charge is owed from October 14")
			#expect(await loan.details().unpaid.text == "90.00")
		}
	}

	@Test func oneFromReconciledDaysWaits() async throws {
		try await onNovember10 { loan in
			try await loan.openTheApp()
			try await loan.perform(.setCleared(transactionIds: try await loan.rows().map(\.id), cleared: true))
			try await loan.perform(.finishReconcile(accountId: loan.id, statementBalance: try await Interest.balance(loan.workspace, loan.id)))
			try await loan.typeUnpaid("90.00")
			let page = await loan.page()
			#expect(page.waiting.map(\.amount) == [9_000] && page.waiting.first?.reconciledPast != nil && page.waiting.first?.candidate == nil)
			#expect(page.interest?.canAdd.entries == 0)
			#expect(try await loan.added() == 3_796)
			#expect(await loan.details().unpaid.text == "90.00")
		}
	}

	/// The stretch lasts until November 6, so November 5's payment is inside it, and may be for the entry with what is above the 7.59 built since October.
	@Test func aLaterPaymentMayHavePaidPartOfIt() async throws {
		try await onNovember10 { loan in
			try await Interest.on("2026-11-03") {
				try await loan.openTheApp()
				try await loan.addBankCharge()
				try await loan.typeUnpaid("90.00")
				try await loan.perform(.deleteTransaction(transactionId: CarLoan.bankCharge))
				try await loan.stretch(until: "2026-11-06", replacing: "2026-10-12")
			}
			try await Interest.on("2026-11-05") { try await loan.pay(41_200, interest: 2_865, on: "2026-11-05") }
			try await loan.openTheApp()
			let page = await loan.page()
			#expect(page.waiting.map(\.amount) == [9_000] && page.waiting.first?.mayBePaid == InterestMayBePaid(paid: 2_106, left: 6_894))
			#expect(page.interest?.canAdd.entries == 0 && page.interest?.revised.isEmpty == true)
			#expect(try await loan.added() == 3_796, "November's six days come after the entry's answer")
			let details = await loan.details()
			#expect(details.unpaid.text == "0.00" && details.inBalance?.interest == 0 && details.inBalance?.about == "2026-11-05", "383.35 of principal covers all of it")
			#expect(details.unpaidWarning == nil)
		}
	}

	@Test func aCorrectedPaymentOffersAnotherAmount() async throws {
		try await onNovember10 { loan in
			try await loan.openTheApp()
			try await loan.typeUnpaid("90.00")
			try await loan.pay(40_700, interest: 5_405, on: "2026-10-12")
			#expect(await loan.page().interest?.revised.map(\.now) == [8_500, 4_296], "the 5.00 it didn't pay is October's")
			try await loan.answer(.keep(accountId: loan.id, end: "2026-10-31"))
			let revised = try #require(await loan.page().interest).revised
			#expect(revised.map(\.recorded) == [9_000] && revised.map(\.now) == [8_500] && revised.first?.unpaidId != nil)
			let details = await loan.details()
			#expect(details.unpaid.text == "95.00" && details.inBalance?.interest == 9_000 && details.unpaidWarning == nil)
		}
	}

	/// The reason belongs under Last payment, the first time Loan details opens and after it's saved.
	@Test func aLastPaymentBeforeTheRegistersIsRefusedUnderItsOwnRow() async throws {
		try await RealBudget.with { budget in
			let loan = try await CarLoan.add(budget.workspace, isSetUp: false)
			try await Interest.on("2026-11-10") {
				try await loan.pay(41_200, interest: 0, on: "2026-10-12")
				try await loan.pay(41_200, interest: 0, on: "2026-11-05")
				let reason = "The register has a payment on Nov 5, 2026, so choose that date or a later one, or change or delete that payment first."
				for isSetUp in [false, true] {
					let details = await loan.details()
					if !isSetUp { details.rateText = "7.25" }
					await details.refreshPreview()
					try #require(details.refusal == nil && details.form?.hasPayment == true, "\(details.refusal ?? "")")
					let opened = details.lastPayment
					#expect(opened == CivilDate.date("2026-11-05"))
					details.lastPayment = CivilDate.date("2026-10-20")
					await details.refreshPreview()
					#expect(details.refusal == reason && details.lastPaymentProblem == reason, "\(details.refusal ?? "")")
					#expect(!(await details.save()) && details.problem == reason)
					details.lastPayment = opened
					await details.refreshPreview()
					#expect(details.refusal == nil && details.lastPaymentProblem == nil && details.problem == nil)
					if !isSetUp { try #require(await details.save(), "\(details.problem ?? "")") }
				}
			}
		}
	}

	/// A figure typed again replaces an amount they gave the entry, but not once it is cleared.
	@Test func onlyAClearedEntryLeavesAFigureShort() async throws {
		try await onNovember10 { loan in
			try await loan.openTheApp()
			try await loan.typeUnpaid("90.00")
			let row = try #require(try await loan.rows().first { $0.isInterest && $0.date == "2026-10-12" })
			try await loan.perform(.editTransaction(transactionId: row.id, transaction: TransactionDraft(
				id: row.id, accountId: row.accountId, date: row.date, amount: -7_800, payeeId: row.payeeId, payeeName: row.payeeName, categoryId: row.categoryId, notes: row.notes, cleared: false, splits: []
			)))
			for isCleared in [false, true] {
				try await loan.perform(.setCleared(transactionIds: [row.id], cleared: isCleared))
				let details = await loan.details()
				#expect(details.unpaid.text == "78.00" && details.inBalance?.interest == 7_800 && details.unpaidWarning == nil)
				details.unpaid.type("90.00")
				await details.settleUnpaid()
				#expect(details.unpaidShort == (isCleared ? LoanUnpaidShort(amount: 1_200, entryDate: "2026-10-12") : nil) && details.unpaidLower == nil && details.refusal == nil)
				details.unpaid.type("50.00")
				await details.settleUnpaid()
				let refusal = "The unpaid interest entry on Oct 12, 2026 is cleared, so this figure can't change it. Mark it uncleared in the register first."
				#expect(details.refusal == (isCleared ? refusal : nil) && details.unpaidWarning == nil)
			}
		}
	}
}
