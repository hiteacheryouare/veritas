import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// What the bill editor leaves alone and what it clears (docs/finance/bills.md BL-9), against the real core.
@MainActor
struct BillEditorSavesTests {
	typealias F = AllFeatures

	private struct Places {
		let person: String
		let savings: String
		let brokerage: String
		let loan: String
	}

	private func open(_ budget: RealBudget) async throws -> (model: BillsModel, places: Places) {
		let workspace = budget.workspace
		let session = try #require(workspace.session)
		let savings = try await session.createAccount(NewAccount(name: "Rainy day", kind: .savings, startingBalance: 100_000), loan: nil)
		let brokerage = try await session.createAccount(NewAccount(name: "Index funds", kind: .investment, startingBalance: 100_000), loan: nil)
		let loan = try await session.createAccount(NewAccount(name: "Boat loan", kind: .loan, startingBalance: 500_000), loan: LoanTerms(rateE8: 6_000_000, payment: 30_000, paymentDay: nil, lender: nil))
		let model = BillsModel(workspace: workspace)
		await model.load()
		let person = try #require(model.names.payees.first { $0.transferAccountId == nil }).id
		return (model, Places(person: person, savings: savings, brokerage: brokerage, loan: loan))
	}

	private func income(_ model: BillsModel) throws -> String {
		try #require(model.names.categoryGroups.lazy.filter(\.isIncome).flatMap(\.envelopes).first).id
	}

	/// A schedule as another app may have left it, or nil when the core won't make it.
	private func stored(_ model: BillsModel, own: String, other: BillParty, amount: Int64, envelope: String?, filedAs filing: BillFiling) async -> BillSummary? {
		let payee: String? = switch other {
		case .payee(let id): id
		case .account(let id): model.names.payees.first { $0.transferAccountId == id }?.id
		}
		let name = UUID().uuidString
		let draft = BillDraft(
			name: name, payeeId: payee, accountId: own, amount: .exact(amount: amount),
			date: .repeat(repeat: BillRepeat(start: model.today, interval: 1, frequency: .monthly, patterns: [], weekend: nil, end: .never)),
			categoryId: envelope, autoPost: false, filedAs: filing
		)
		guard await model.workspace.perform(.createBill(billId: nil, bill: draft), inline: { _ in }) else { return nil }
		await model.load()
		return model.bills.first { $0.name == name }
	}

	private func opened(_ model: BillsModel, _ bill: BillSummary) async throws -> BillEditing {
		await model.edit(bill)
		return try #require(model.editing)
	}

	@Test func savingWithNothingChangedKeepsEverythingStored() async throws {
		try await RealBudget.with { budget in
			let (model, places) = try await open(budget)
			let envelopes = [nil, F.household, try income(model)]
			var tried: Set<[AnyHashable?]> = []
			for own in [F.checking, places.brokerage, places.loan] {
				let others = [BillParty.payee(payeeId: places.person)] + [F.checking, places.savings, places.brokerage, places.loan].filter { $0 != own }.map { .account(accountId: $0) }
				for other in others {
					for amount in [Int64(-30_000), 30_000] {
						for (envelope, filing) in envelopes.flatMap({ envelope in [BillFiling.scheduled, .bill, .paycheck].map { (envelope, $0) } }) {
							guard let bill = await stored(model, own: own, other: other, amount: amount, envelope: envelope, filedAs: filing) else { continue }
							var editing = try await opened(model, bill)
							#expect(await model.read(&editing))
							#expect(await model.readForSaving(&editing))
							#expect(await model.save(editing), "\(bill)")
							#expect(model.bills.first { $0.id == bill.id } == bill)
							tried.insert([filing, envelope])
						}
					}
				}
			}
			#expect(tried.count == 9, "every filing with every kind of envelope: \(tried)")
		}
	}

	@Test func anEnvelopeComesBackWithTheWayTheMoneyWent() async throws {
		try await RealBudget.with { budget in
			let (model, places) = try await open(budget)
			let bill = try #require(await stored(model, own: F.checking, other: .payee(payeeId: places.person), amount: -30_000, envelope: F.household, filedAs: .scheduled))
			var editing = try await opened(model, bill)
			editing.turn(to: .getPaid)
			#expect(await model.read(&editing))
			#expect(editing.draft.categoryId == nil)
			editing.draft.categoryId = try income(model)
			#expect(await model.read(&editing))
			editing.turn(to: .paySomeone)
			#expect(await model.read(&editing))
			#expect(editing.draft.categoryId == F.household)
		}
	}

	@Test func changingOnlyTheTypeKeepsAnIncomeEnvelope() async throws {
		try await RealBudget.with { budget in
			let (model, places) = try await open(budget)
			let salary = try income(model)
			let bill = try #require(await stored(model, own: F.checking, other: .account(accountId: places.brokerage), amount: -30_000, envelope: salary, filedAs: .bill))
			var editing = try await opened(model, bill)
			editing.pickedFiling = .scheduled
			#expect(await model.read(&editing))
			#expect(editing.parties.happens == .moveMoney && editing.form?.envelopes == .noIncome)
			#expect(editing.draft.categoryId == salary)
			#expect(await model.readForSaving(&editing))
			#expect(await model.save(editing))
			let saved = try #require(model.bills.first { $0.id == bill.id })
			#expect(saved.filing == .scheduled && saved.categoryId == salary)
		}
	}

	@Test func anIncomeEnvelopeGoesOnlyWhenTheAccountsChange() async throws {
		try await RealBudget.with { budget in
			let (model, places) = try await open(budget)
			let salary = try income(model)
			let bill = try #require(await stored(model, own: F.checking, other: .account(accountId: places.brokerage), amount: -30_000, envelope: salary, filedAs: .scheduled))
			var editing = try await opened(model, bill)
			#expect(editing.form?.envelopes == .noIncome && editing.draft.categoryId == salary)
			let to = editing.parties.to
			editing.parties.to = .account(accountId: places.loan)
			#expect(await model.read(&editing))
			#expect(editing.draft.categoryId == nil)
			editing.parties.to = to
			#expect(await model.read(&editing))
			#expect(editing.draft.categoryId == salary)
		}
	}

	@Test func aMoveBetweenBudgetAccountsIsNamedByItsAccountWhateverEnvelopeIsStored() async throws {
		try await RealBudget.with { budget in
			let (model, places) = try await open(budget)
			let bill = try #require(await stored(model, own: F.checking, other: .payee(payeeId: places.person), amount: -30_000, envelope: F.household, filedAs: .bill))
			var editing = try await opened(model, bill)
			editing.parties.to = .account(accountId: places.savings)
			#expect(await model.read(&editing))
			#expect(await model.save(editing))
			let moved = try #require(model.bills.first { $0.id == bill.id })
			#expect(moved.categoryId == F.household && !moved.usesEnvelope)
			#expect(model.route(moved).hasSuffix("→ Rainy day"), "\(model.route(moved))")
		}
	}

	// MARK: Split Off the Interest

	/// A payment to the boat loan that the file keeps on the loan's side.
	private func kept(_ model: BillsModel, _ places: Places) async throws -> BillSummary {
		try #require(await stored(model, own: places.loan, other: .account(accountId: F.checking), amount: 30_000, envelope: nil, filedAs: .bill))
	}

	private func splitting(_ model: BillsModel, _ bill: BillSummary) async throws -> (BillEditing, BillLoanModel) {
		var editing = try await opened(model, bill)
		let loans = BillLoanModel(model: model, bill: editing)
		try #require(editing.form?.split?.whole == 30_000)
		editing.parties.splitsInterest = true
		#expect(await model.read(&editing) && editing.parties.splitsInterest)
		await loans.take(editing)
		if !loans.principal.isAnswered {
			if let match = loans.principal.choices.first { await loans.principal.choose(match.id) } else { await loans.principal.chooseNewEnvelope() }
		}
		try #require(loans.principal.isAnswered)
		return (editing, loans)
	}

	@Test func theInterestIsSplitOffInOneStep() async throws {
		try await RealBudget.with { budget in
			let (model, places) = try await open(budget)
			let bill = try await kept(model, places)
			var (editing, loans) = try await splitting(model, bill)
			#expect(await model.readForSaving(&editing))
			editing.draft.categoryId = loans.principal.categoryID
			#expect(await model.save(editing, principal: loans.principal), "\(String(describing: model.editing?.problem))")
			let split = try #require(model.bills.first { $0.id == bill.id })
			#expect(split.accountId == F.checking && split.scheduledAmount == -30_000 && split.categoryId != nil)
			#expect(split.nextDate == bill.nextDate)
			#expect(budget.workspace.overview?.undoName == "Split Off the Interest")
			await budget.workspace.undo()
			await model.load()
			#expect(model.bills.first { $0.id == bill.id } == bill)
		}
	}

	@Test func keptWholeItStaysAsItWas() async throws {
		try await RealBudget.with { budget in
			let (model, places) = try await open(budget)
			let bill = try await kept(model, places)
			let checking = try #require(model.names.account(F.checking))
			#expect(!bill.usesEnvelope && model.route(bill) == "\(checking) → Boat loan", "\(model.route(bill))")
			var (editing, _) = try await splitting(model, bill)
			editing.parties.splitsInterest = false
			#expect(await model.read(&editing))
			#expect(await model.readForSaving(&editing) && !editing.parties.splitsInterest)
			#expect(await model.save(editing))
			#expect(model.bills.first { $0.id == bill.id } == bill)
		}
	}

	@Test func aSplitThatIsntOfferedAnymoreSavesNothingAndSaysSo() async throws {
		try await RealBudget.with { budget in
			let (model, places) = try await open(budget)
			let bill = try await kept(model, places)
			var (editing, _) = try await splitting(model, bill)
			var elsewhere = try #require(bill.draft)
			elsewhere.accountId = F.checking
			elsewhere.payeeId = places.person
			elsewhere.amount = .exact(amount: -30_000)
			#expect(await budget.workspace.perform(.editBill(billId: bill.id, bill: elsewhere)))
			let now = try #require(model.bills.first { $0.id == bill.id })

			#expect(await !model.readForSaving(&editing))
			#expect(model.editing?.problem?.contains("can't be split off now") == true)
			await model.load()
			#expect(model.bills.first { $0.id == bill.id }?.accountId == F.checking, "\(now)")
			#expect(!editing.parties.splitsInterest, "Save again keeps the rest")
		}
	}

	@Test func nothingIsSaidAboutTheSplitUntilThereIsAnAmount() async throws {
		try await RealBudget.with { budget in
			let (model, places) = try await open(budget)
			var (editing, _) = try await splitting(model, try await kept(model, places))
			editing.draft.amount = .exact(amount: 0)
			#expect(await model.read(&editing))
			#expect(editing.form?.split == BillSplitOffer(whole: 0, next: nil, asks: false))
			#expect(editing.parties.splitsInterest, "typing a new amount doesn't undo it")
		}
	}
}
