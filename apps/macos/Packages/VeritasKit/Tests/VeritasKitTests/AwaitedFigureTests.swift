import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// An amount typed and saved before its principal, or what the other rows leave, was on screen. Save waits for that figure and nothing else.
@MainActor
struct AwaitedFigureTests {
	private let session = TransferFakeSession()

	private func workspace() async -> WorkspaceModel {
		let workspace = WorkspaceModel(library: TransferFakeLibrary(session: session), format: MoneyFormat())
		await workspace.reopen(document: URL(filePath: "/tmp/budget"))
		return workspace
	}

	private var written: Int { session.commands.count + session.payments.count }

	/// $20.00 of interest typed on a $412.00 payment, and the figures drawn.
	private func payment() async -> MoveMoneyModel {
		session.toLoan = true
		session.newInterest = 3_000
		session.defaults = .filled(total: 41_200, interest: 2_000, principalCategoryId: "carloan-cat", interestCategoryId: "interest")
		let pay = MoveMoneyModel(workspace: await workspace(), fromID: "checking", reader: FakeAmounts.reader)
		await pay.load()
		pay.toID = "carloan"
		await pay.refreshPreview()
		pay.typeAmount("412.00")
		pay.interest.type("20.00")
		await pay.refreshPreview()
		return pay
	}

	/// Types $500.00 and presses Save at once, does `meanwhile` while the check runs, and lets it finish.
	private func saves(_ pay: MoveMoneyModel, meanwhile: (MoveMoneyModel, SaveBeingChecked) async throws -> Void = { _, _ in }) async throws -> (isSaved: Bool, press: SaveBeingChecked) {
		let drawn = pay.linesToRead
		pay.typeAmount("500.00")
		let read = drawn.pressed(pay.linesToRead), press = try #require(read.press)
		session.held.isHolding = true
		let saving = Task { await pay.save(having: read) }
		try await session.held.wait(for: 1)
		#expect(press.state == .checking)
		try await meanwhile(pay, press)
		session.held.isHolding = false
		while await session.held.releaseFirst() {}
		return (await saving.value, press)
	}

	@Test func aLoanPaymentWaitsForItsPrincipalAndSavesOnce() async throws {
		let pay = await payment(), (isSaved, press) = try await saves(pay)
		#expect(isSaved && written == 1, "\(pay.problem ?? "")")
		#expect(session.payments.map(\.total) == [50_000] && session.payments.map(\.interest) == [2_000])
		#expect(press.state == .writing && press.awaited?.contains("480.00") == true, "\(press.awaited ?? "nothing")")
	}

	@Test func anythingChangedDuringTheWaitSavesNothing() async throws {
		let changes: KeyValuePairs<String, @MainActor (MoveMoneyModel) throws -> Void> = [
			"amount": { $0.typeAmount("510.00") }, "notes": { $0.notes = "Extra" }, "date": { $0.date = try day("2026-10-02") }, "from": { $0.fromID = "savings" },
			"interest envelope": { $0.interestCategoryID = "savings-a" }, "principal envelope": { $0.principalCategoryID = "savings-b" },
			"the loan's side": { $0.loanSides[LoanSideQuestion(loanAccountId: "carloan", loanName: "Car loan", choices: [])] = .addNew }
		]
		for (name, change) in changes {
			let (isSaved, press) = try await saves(await payment()) { pay, _ in try change(pay) }
			#expect(!isSaved && written == 0 && press.state == .stopped(.edited), "\(name): \(press.state)")
		}
	}

	@Test func anythingElseThatIsNewStopsIt() async throws {
		let news: KeyValuePairs<String, @MainActor @Sendable (TransferFakeSession) -> Void> = [
			"a warning": { $0.newInterest = 1_000 }, "a note about the credit it leaves": { $0.paysOff = 4_000 }
		]
		for (name, arrives) in news {
			let pay = await payment(), (isSaved, press) = try await saves(pay) { _, _ in arrives(session) }
			#expect(!isSaved && written == 0 && press.state == .stopped(.unread) && press.awaited == nil, "\(name): \(press.state)")
			session.paysOff = nil
		}
	}

	/// The figures on screen came from the budget as it was, so what's left of it now can't be the only thing that's new.
	@Test func aBudgetThatChangedSinceTheFiguresWereDrawnStopsIt() async throws {
		let pay = await payment()
		await pay.workspace.perform(.renameCategory(categoryId: "savings-a", name: "Trips"))
		let before = written, (isSaved, press) = try await saves(pay)
		#expect(!isSaved && written == before && press.state == .stopped(.unread), "\(press.state)")
	}

	/// Our figure goes into the form when the button is pressed. Another date can make it count twice again, which is new and not an edit.
	@Test func usingOurInterestIsNeverCalledAnEdit() async throws {
		let pay = await payment()
		pay.interest.type("80.20")
		await pay.refreshPreview()
		let read = pay.linesToRead.pressed(pay.linesToRead), press = try #require(read.press)
		session.newInterest = 1_000
		#expect(await !pay.saveUsingOurInterest(having: read) && written == 0)
		#expect(pay.interest.text == "30.00" && press.state == .stopped(.unread), "\(press.state)")
		#expect(pay.linesToRead.stop(since: try #require(press.following)) == .unread)

		let next = pay.linesToRead.pressed(pay.linesToRead), again = try #require(next.press)
		session.held.isHolding = true
		let saving = Task { await pay.saveUsingOurInterest(having: next) }
		try await session.held.wait(for: 1)
		pay.notes = "Extra"
		session.held.isHolding = false
		while await session.held.releaseFirst() {}
		#expect(await !saving.value && written == 0 && again.state == .stopped(.edited), "\(again.state)")
	}

	@Test func leavingDuringTheWaitSavesNothing() async throws {
		let (isSaved, press) = try await saves(await payment()) { #expect($1.takeBack()) }
		#expect(!isSaved && written == 0 && press.state == .takenBack)
	}

	/// Leaving again once it's saved is allowed, and in between it has to wait.
	@Test func leavingWhileItWritesIsRefused() async throws {
		let read = LinesToRead().pressed(LinesToRead()), press = try #require(read.press)
		#expect(!LinesToRead().stops(read) && !press.takeBack() && press.state == .writing)
		press.finish()
		#expect(press.takeBack() && press.state == .done)
	}

	@Test func aReadThatIsOvertakenGivesUpItsPlace() async throws {
		let reads = NewestRead(await workspace())
		var first: ReadTurn?
		let slow = Task { await reads { _ in
			first = ReadTurn.current
			try? await Task.sleep(for: .milliseconds(50))
		} }
		while first == nil { await Task.yield() }
		#expect(first?.isOvertaken.value == false)
		var second: ReadTurn?
		await reads { _ in second = ReadTurn.current }
		await slow.value
		#expect(first?.isOvertaken.value == true && second?.isOvertaken.value == false)
	}

	// MARK: Marking a bill paid

	private func preview(rest: Int64, interest: Int64 = -2_000, envelope: String = "carloan-cat") -> BillPaymentPreview {
		let line = { (amount: Int64, envelope: String, part: LoanPaymentPart?) in
			BillPaymentLine(amount: amount, payeeId: "to-carloan", categoryId: envelope, notes: nil, loanAccountId: "carloan", part: part)
		}
		return BillPaymentPreview(
			pays: [BillPaidDate(date: "2026-12-24", amount: rest + interest)], short: nil, lines: [line(rest, envelope, nil), line(interest, "interest", .interest)], restLine: 0, funding: [], asks: [], problem: nil
		)
	}

	private func paying(
		_ arrives: BillPaymentPreview, from opening: BillPaymentPreview? = nil, typing: @MainActor (BillPayModel) throws -> Void = { $0.amount.type("950.00") }, meanwhile: @escaping @MainActor (BillPayModel) throws -> Void = { _ in }
	) async throws -> (isSaved: Bool, press: SaveBeingChecked) {
		session.billPreview = opening ?? preview(rest: -88_000)
		let bills = BillsModel(workspace: await workspace())
		await bills.load()
		let pay = BillPayModel(card: BillCard(
			billId: "rent", name: "Car", payeeName: nil, icon: nil, accountName: nil, categoryName: nil, flow: .out, filing: .bill, allowedFilings: [.bill], inLeftToPay: true,
			amount: BillFigure(low: 90_000, high: 90_000, about: false, noAmountCount: 0), date: "2026-12-24", status: .upcoming,
			missedCount: 0, dueToday: true, laterDates: [], autoPost: false, postsAmount: -90_000, canSkip: true, divides: true
		), model: bills)
		await pay.refresh()
		try #require(pay.canSave && pay.card.divides)
		let drawn = pay.linesToRead
		try typing(pay)
		let read = drawn.pressed(pay.linesToRead), press = try #require(read.press)
		session.held.isHolding = true
		let saving = Task { await pay.save(having: read) }
		try await session.held.wait(for: 1)
		session.billPreview = arrives
		try meanwhile(pay)
		session.held.isHolding = false
		while await session.held.releaseFirst() {}
		return (await saving.value, press)
	}

	@Test func markPaidWaitsForTheRestLine() async throws {
		let (isSaved, press) = try await paying(preview(rest: -93_000))
		#expect(isSaved && written == 1 && press.awaited?.contains("930.00") == true, "\(press.state)")
	}

	/// What goes to a second loan moves two lines, so there's more to read than the rest. Reading it isn't an edit.
	@Test func markPaidStopsForAShareWithoutCallingItAnEdit() async throws {
		var two = preview(rest: -68_000)
		two.lines.append(BillPaymentLine(amount: -20_000, payeeId: "to-savings", categoryId: "savings-a", notes: nil, loanAccountId: "boat", part: nil))
		let (isSaved, press) = try await paying(two, from: two, typing: { try #require($0.sections.compactMap(\.share).first).type("250.00") })
		#expect(!isSaved && written == 0 && press.state == .stopped(.unread), "\(press.state)")
	}

	@Test func markPaidStopsForAnEnvelopeAnInterestFigureOrAnEdit() async throws {
		let envelope = try await paying(preview(rest: -93_000, envelope: "savings-a"))
		#expect(!envelope.isSaved && envelope.press.state == .stopped(.unread))
		let interest = try await paying(preview(rest: -92_500, interest: -2_500))
		#expect(!interest.isSaved && interest.press.state == .stopped(.unread))
		let edits: KeyValuePairs<String, @MainActor (BillPayModel) throws -> Void> = [
			"date": { $0.date = try day("2026-12-20") }, "envelope": { $0.choose(envelope: "savings-a", for: $0.lines[1]) },
			"interest": { try #require($0.lines[1].field).type("25.00") }, "principal's budget": { $0.budgetsPrincipal = true }
		]
		for (name, edit) in edits {
			let (isSaved, press) = try await paying(preview(rest: -93_000), meanwhile: edit)
			#expect(!isSaved && press.state == .stopped(.edited), "\(name): \(press.state)")
		}
		#expect(written == 0)
	}
}

/// Closing an envelope into two places, where the first takes what the second leaves.
@MainActor
struct AwaitedRestTests {
	private let session = BudgetFakeSession()

	private func closing() async throws -> BudgetSplitModel {
		let workspace = WorkspaceModel(library: BudgetFakeLibrary(session: session), format: MoneyFormat(), preferences: InMemoryDefaults())
		await workspace.reopen(document: URL(filePath: "/tmp/budget"))
		let screen = BudgetScreenModel(workspace: workspace, month: BudgetFakeSession.month)
		await screen.load()
		let split = screen.closer(for: "groceries", name: "Groceries")
		await split.open()
		let row = try #require(split.addRow())
		split.setPlace(BudgetPlace(categoryId: "rent"), for: row)
		split.rows[1].field?.type("20.00")
		await split.refresh()
		try #require(split.canSave)
		return split
	}

	private func press(_ split: BudgetSplitModel) -> LinesToRead {
		let drawn = split.linesToRead
		split.rows[1].field?.type("30.00")
		return drawn.pressed(split.linesToRead)
	}

	@Test func closingWaitsForWhatTheOthersLeave() async throws {
		let split = try await closing(), read = press(split)
		#expect(await split.save(having: read) && session.commands.count == 1)
		#expect(read.press?.awaited == SplitWords.spokenRest(split.format.currency(6_338)))
	}

	@Test func laterMonthsThatAreNewStopIt() async throws {
		session.laterBudget = [MonthAmount(month: BudgetFakeSession.month, amount: 5_000)]
		let split = try await closing()
		split.movesLater = true
		await split.refresh()
		let read = press(split)
		session.laterBudget[0].amount = 6_000
		#expect(await !split.save(having: read) && session.commands.isEmpty && read.press?.state == .stopped(.unread))

		let below = press(split)
		split.rows[1].field?.type("40.00")
		#expect(await !split.save(having: below) && session.commands.isEmpty && below.press?.state == .stopped(.edited))
		session.belowZero = MonthAmount(month: BudgetFakeSession.month, amount: -1_500)
		let warned = press(split)
		#expect(await !split.save(having: warned) && session.commands.isEmpty && warned.press?.state == .stopped(.unread))
	}
}
