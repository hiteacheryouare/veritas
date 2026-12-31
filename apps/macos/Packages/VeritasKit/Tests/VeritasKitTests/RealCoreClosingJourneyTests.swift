import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// Closing and covering through the dialog's model and the real core
/// (docs/finance/to-budget.md TB-13 and TB-14).
@MainActor
struct RealCoreClosingJourneyTests {
	private typealias F = AllFeatures
	private var current: Month { BudgetScreenModel.currentMonth() }

	private func place(_ id: String?) -> BudgetPlace { BudgetPlace(categoryId: id) }

	/// Fun Money holding 100.00 this month.
	private func funded(_ budget: RealBudget) async throws -> BudgetScreenModel {
		let screen = await budget.screen(current)
		let available = try #require(screen.envelope(F.funMoney)).available
		#expect(await screen.moveBudget(amount: 10_000 - available, from: nil, to: F.funMoney))
		return screen
	}

	private func closer(_ screen: BudgetScreenModel) async -> BudgetSplitModel {
		let closer = screen.closer(for: F.funMoney, name: "Fun Money")
		await closer.open()
		return closer
	}

	@Test func aLeftoverSplitThreeWaysIsOneUndoStep() async throws {
		try await RealBudget.with { budget in
			let screen = try await funded(budget)
			let before = try #require(screen.sheet)
			let transactions = try await budget.transactionRows()
			let closer = await closer(screen)
			#expect(closer.canSave, "it opens ready to close")
			#expect(closer.split?.rows.first?.amount == 10_000)

			let groceries = try #require(closer.addRow())
			await closer.refresh()
			#expect(!closer.canSave, "a new row has no place and no amount")
			closer.setPlace(place(F.groceries), for: groceries)
			let dining = try #require(closer.addRow())
			closer.setPlace(place(F.diningOut), for: dining)
			closer.splitEvenly()
			await closer.refresh()
			#expect(closer.split?.rows.map(\.amount) == [3_334, 3_333, 3_333])
			#expect(closer.canSave)

			let typed = try #require(closer.rows.last)
			typed.field?.type("50+10")
			await closer.refresh()
			#expect(closer.split?.rows.map(\.amount) == [667, 3_333, 6_000], "the first row takes the rest again")
			#expect(!closer.choices(for: closer.rows[1]).contains { $0.id == F.diningOut }, "each place once")

			let count = budget.workspace.changeCount
			#expect(await closer.save())
			#expect(await budget.changeAnnounced(after: count))
			await screen.load()
			let after = try #require(screen.sheet)
			#expect(try after.row(F.funMoney).available == 0)
			#expect(try after.row(F.funMoney).hidden)
			#expect(try after.row(F.groceries).budgeted == before.row(F.groceries).budgeted + 3_333)
			#expect(try after.row(F.diningOut).budgeted == before.row(F.diningOut).budgeted + 6_000)
			#expect(after.toBudget == before.toBudget + 667)
			#expect(try await budget.transactionRows() == transactions)
			#expect(screen.archivedBalances.isEmpty)

			let undone = budget.workspace.changeCount
			await budget.workspace.undo()
			#expect(await budget.changeAnnounced(after: undone))
			await screen.load()
			#expect(screen.sheet == before, "one undo puts back the money and the envelope")
		}
	}

	/// Dining Out 10.00 over this month.
	private func overspent(_ budget: RealBudget) async throws -> BudgetScreenModel {
		let screen = await budget.screen(current)
		let dining = try #require(screen.envelope(F.diningOut))
		#expect(await budget.workspace.perform(.setBudget(month: current, categoryId: F.diningOut, amount: dining.budgeted - dining.available - 1_000)))
		await screen.load()
		return screen
	}

	@Test func aCoverThatWorkedKeepsItsFiguresWhileTheDialogCloses() async throws {
		try await RealBudget.with { budget in
			let screen = try await overspent(budget)
			let cover = screen.coverSplitter(for: try #require(screen.envelope(F.diningOut)), from: nil)
			await cover.open()
			#expect(cover.balance == -1_000 && cover.canSave)
			#expect(await cover.save())
			await cover.refresh()
			#expect(cover.failure == nil && cover.problem == nil)
			#expect(cover.balance == -1_000 && cover.rows.count == 1)
		}
	}

	@Test func tryAgainFinishesACloseThatCouldNotBeSaved() async throws {
		try await RealBudget.with { budget in
			let screen = try await funded(budget)
			let closer = await closer(screen)
			let steps = budget.workspace.stepCount
			budget.workspace.sampleWriteFailure = .Storage(message: "disk I/O error")
			#expect(await !closer.save())
			#expect(budget.workspace.alert?.offersRetry == true && budget.workspace.stepCount == steps)
			budget.workspace.alert = nil
			await budget.workspace.retryFailedAction()
			#expect(closer.isSaved && budget.workspace.alert == nil)
			#expect(budget.workspace.stepCount == steps + 1)
		}
	}

	/// The dialog's save fails, Try Again fails, then the disk has room and Try Again makes the change once.
	private func failTwiceThenLandOnce(_ dialog: BudgetSplitModel, at table: String, months: [Month], in budget: RealBudget) async throws {
		let workspace = budget.workspace
		let steps = workspace.stepCount
		var before: [BudgetMonth] = []
		for month in months { before.append(try await budget.monthFromDisk(month)) }
		try #require(dialog.canSave)

		// `table` is written after the money has moved in the same save.
		try ActualDatabase.refuseWrites(to: table, in: budget.directory)
		#expect(await !dialog.save())
		for month in months.indices { #expect(try await budget.monthFromDisk(months[month]) == before[month]) }
		#expect(workspace.alert?.offersRetry == true)
		workspace.alert = nil
		await workspace.retryFailedAction()
		#expect(!dialog.isSaved && workspace.stepCount == steps)
		#expect(workspace.alert?.offersRetry == true, "it says so again, and still offers Try Again")
		for month in months.indices { #expect(try await budget.monthFromDisk(months[month]) == before[month]) }

		try ActualDatabase.acceptWrites(to: table, in: budget.directory)
		workspace.alert = nil
		await workspace.retryFailedAction()
		#expect(dialog.isSaved && workspace.alert == nil && workspace.stepCount == steps + 1)
		var after: [BudgetMonth] = []
		for month in months { after.append(try await budget.monthFromDisk(month)) }
		#expect(after != before)
		await workspace.retryFailedAction()
		#expect(await !dialog.save(), "a dialog that is done has nothing left to save")
		for month in months.indices { #expect(try await budget.monthFromDisk(months[month]) == after[month]) }

		await workspace.undo()
		for month in months.indices { #expect(try await budget.monthFromDisk(months[month]) == before[month], "one undo") }
	}

	@Test func aCloseTheDiskCutShortChangesNothingUntilTryAgainLandsIt() async throws {
		try await RealBudget.with { budget in
			let next = current.adding(months: 1)
			let screen = try await funded(budget)
			#expect(await budget.workspace.perform(.setBudget(month: next, categoryId: F.funMoney, amount: 4_000)))
			let closer = await closer(screen)
			let row = try #require(closer.addRow())
			closer.setPlace(place(F.groceries), for: row)
			closer.rows[1].field?.type("33.33")
			closer.movesLater = true
			await closer.refresh()
			try await failTwiceThenLandOnce(closer, at: "category_meta", months: [current, next], in: budget)
		}
	}

	@Test func aPastMonthsCoverTheDiskCutShortChangesNothingUntilTryAgainLandsIt() async throws {
		try await RealBudget.with { budget in
			let past = current.adding(months: -1)
			let screen = await budget.screen(past)
			let dining = try #require(screen.envelope(F.diningOut))
			#expect(await budget.workspace.perform(.setBudget(month: past, categoryId: F.diningOut, amount: dining.budgeted - dining.available - 1_001)))
			await screen.load()
			let cover = screen.coverSplitter(for: try #require(screen.envelope(F.diningOut)), from: F.groceries)
			await cover.open()
			let row = try #require(cover.addRow())
			cover.setPlace(place(nil), for: row)
			cover.splitEvenly()
			await cover.refresh()
			#expect(cover.split?.rows.map(\.amount) == [501, 500])
			try await failTwiceThenLandOnce(cover, at: "notes", months: [past, current], in: budget)
		}
	}

	@Test func aGoalsCloseTheDiskCutShortLeavesItOpenUntilTryAgainLandsIt() async throws {
		try await RealBudget.with { budget in
			let goals = await budget.goalsScreen()
			#expect(await goals.create(name: "Canoe", target: 90_000, date: nil, icon: nil, color: nil))
			await goals.load()
			let made = try #require(goals.open.first { $0.name == "Canoe" })
			#expect(await budget.workspace.perform(.setBudget(month: current, categoryId: made.categoryId, amount: 12_001)))
			await goals.load()
			let closer = goals.closer(for: try #require(goals.open.first { $0.id == made.id }))
			await closer.open()
			try await failTwiceThenLandOnce(closer, at: "goals", months: [current], in: budget)
			let canoe = try #require(try await budget.goalsFromDisk().first { $0.id == made.id })
			#expect(canoe.state == .active && canoe.available == 12_001, "the undo opened it again, with its money")
		}
	}

	@Test func tryAgainNeverSavesAmountsTheBalanceHasMovedOnFrom() async throws {
		try await RealBudget.with { budget in
			let closer = await closer(try await funded(budget))
			try ActualDatabase.refuseWrites(to: "category_meta", in: budget.directory)
			#expect(await !closer.save())
			try ActualDatabase.acceptWrites(to: "category_meta", in: budget.directory)
			#expect(await budget.workspace.moveMoreIntoFunMoney(2_500, in: current))
			let moved = try await budget.monthFromDisk(current)

			budget.workspace.alert = nil
			await budget.workspace.retryFailedAction()
			#expect(!closer.isSaved && closer.problem != nil)
			#expect(try await budget.monthFromDisk(current) == moved, "nothing was closed with the old amounts")
			#expect(closer.balance == 12_500 && closer.canSave)
			#expect(await closer.save())
			#expect(try await budget.monthFromDisk(current).row(F.funMoney).available == 0)
		}
	}

	@Test func pressingCloseTwiceAtOnceClosesOnce() async throws {
		try await RealBudget.with { budget in
			let screen = try await funded(budget)
			let groceries = try #require(screen.envelope(F.groceries)).budgeted
			let closer = await closer(screen)
			let row = try #require(closer.addRow())
			closer.setPlace(place(F.groceries), for: row)
			closer.rows[1].field?.type("40")
			await closer.refresh()
			let steps = budget.workspace.stepCount
			async let first = closer.save()
			async let second = closer.save()
			let saves = await [first, second]
			#expect(saves.filter { $0 }.count == 1)
			#expect(budget.workspace.stepCount == steps + 1)
			#expect(try await budget.monthFromDisk(current).row(F.groceries).budgeted == groceries + 4_000)
		}
	}

	@Test func pressingCoverTwiceAtOnceCoversOnce() async throws {
		try await RealBudget.with { budget in
			_ = try await funded(budget)
			let screen = try await overspent(budget)
			let before = try #require(screen.sheet)
			let cover = screen.coverSplitter(for: try #require(screen.envelope(F.diningOut)), from: F.funMoney)
			await cover.open()
			let row = try #require(cover.addRow())
			cover.setPlace(place(F.groceries), for: row)
			cover.rows[1].field?.type("4")
			await cover.refresh()
			let steps = budget.workspace.stepCount
			async let first = cover.save()
			async let second = cover.save()
			#expect(await [first, second].filter(\.self).count == 1)
			#expect(await !cover.save(), "and asked again once it's done, it does nothing")
			#expect(budget.workspace.stepCount == steps + 1)
			let after = try await budget.monthFromDisk(current)
			#expect(try after.row(F.diningOut).available == 0)
			#expect(try after.row(F.funMoney).budgeted == before.row(F.funMoney).budgeted - 600)
			#expect(try after.row(F.groceries).budgeted == before.row(F.groceries).budgeted - 400)
		}
	}

	/// From one place, in the popover. The core finds nothing left to cover the second time.
	@Test func coveringFromOnePlaceTwiceAtOnceTakesTheMoneyOnce() async throws {
		try await RealBudget.with { budget in
			_ = try await funded(budget)
			let screen = try await overspent(budget)
			let before = try #require(screen.sheet)
			async let first = screen.coverOverspending(F.diningOut, from: F.funMoney)
			async let second = screen.coverOverspending(F.diningOut, from: F.funMoney)
			_ = await [first, second]
			let after = try await budget.monthFromDisk(current)
			#expect(try after.row(F.diningOut).available == 0)
			#expect(try after.row(F.funMoney).budgeted == before.row(F.funMoney).budgeted - 1_000)
			#expect(after.toBudget == before.toBudget)
		}
	}

	@Test func anAlertWithNothingToRunOffersNoTryAgain() async throws {
		try await RealBudget.with { budget in
			budget.workspace.sampleWriteFailure = .Storage(message: "disk I/O error")
			#expect(await !budget.workspace.perform(.setCategoryHidden(categoryId: F.funMoney, hidden: true), inline: { _ in }))
			#expect(budget.workspace.alert?.offersRetry == false)
			#expect(await budget.workspace.report { _ -> Int in throw FfiError.Storage(message: "disk I/O error") } == nil)
			#expect(budget.workspace.alert?.offersRetry == true, "a failed read can always be read again")
		}
	}

	/// TB-14.6: covering last month from an envelope that has spent the money since.
	@Test func coveringAPastMonthNamesTheMonthItsSourceWouldEndBelowZero() async throws {
		try await RealBudget.with { budget in
			let past = current.adding(months: -1)
			func set(_ id: String, _ month: Month, availableTo target: Int64) async throws {
				let row = try #require(await budget.screen(month).envelope(id))
				#expect(await budget.workspace.perform(.setBudget(month: month, categoryId: id, amount: row.budgeted - row.available + target)))
			}
			try await set(F.diningOut, past, availableTo: -1_000)
			try await set(F.funMoney, past, availableTo: 5_000)
			try await set(F.funMoney, current, availableTo: 0)
			let screen = await budget.screen(past)
			let cover = screen.coverSplitter(for: try #require(screen.envelope(F.diningOut)), from: F.funMoney)
			await cover.open()
			#expect(cover.balance == -1_000)
			#expect(cover.laterShortfall == LaterShortfall(place: place(F.funMoney), month: current, amount: -1_000))
			#expect(cover.canSave, "it warns and doesn't block")
			let steps = budget.workspace.stepCount
			#expect(await !cover.save(having: LinesToRead()) && budget.workspace.stepCount == steps, "the warning isn't on screen yet")

			try await set(F.funMoney, current, availableTo: 1_000)
			await cover.refresh()
			#expect(cover.laterShortfall == nil, "there's enough left now")
		}
	}

	@Test func aSolvedProblemsNoticeShowsAgainWhenItComesBack() async throws {
		try await RealBudget.with { budget in
			let model = budget.workspace
			let ids = [NoticeDismissals.backup, NoticeDismissals.schedules, NoticeDismissals.snapshots]
			for id in ids { model.dismissals.dismiss(id, saying: "It failed.", lasts: .untilItChanges) }
			#expect(ids.allSatisfy { model.dismissals.hides($0, saying: "It failed.") })
			let backups = URL(filePath: "/tmp/backups", directoryHint: .isDirectory)
			model.settings?.onBackupRead?(BackupStatus(folder: backups, lastAt: nil, lastFile: nil, lastProblem: nil))
			#expect(model.dismissals.hides(NoticeDismissals.backup, saying: "It failed."), "no backup has run since the budget opened, so nothing says it's solved")
			model.settings?.onBackupRead?(BackupStatus(folder: backups, lastAt: Date(), lastFile: "Household.zip", lastProblem: nil))
			for _ in 0..<200 {
				await model.refresh()
				if model.overview?.isChecking == false { break }
				try await Task.sleep(for: .milliseconds(20))
			}
			#expect(ids.allSatisfy { !model.dismissals.hides($0, saying: "It failed.") }, "nothing is wrong now, so the same words later are news")
		}
	}

	@Test func anEnvelopeCoveredElsewhereSaysSoAndCannotBeCoveredAgain() async throws {
		try await RealBudget.with { budget in
			let screen = try await overspent(budget)
			let dining = try #require(screen.envelope(F.diningOut))
			let cover = screen.coverSplitter(for: dining, from: nil)
			await cover.open()
			#expect(await budget.workspace.perform(.setBudget(month: current, categoryId: F.diningOut, amount: dining.budgeted + 1_000)))
			await cover.refresh()
			#expect(cover.failure == nil && cover.problem != nil)
			#expect(!cover.canSave)
			#expect(await budget.workspace.perform(.setBudget(month: current, categoryId: F.diningOut, amount: dining.budgeted - 500)))
			await cover.refresh()
			#expect(cover.problem == nil && cover.balance == -1_500 && cover.canSave, "overspent again, it can be covered again")
		}
	}

	@Test func aBalanceThatArrivesWhileTheDialogIsOpenGetsARow() async throws {
		try await RealBudget.with { budget in
			let screen = await budget.screen(current)
			let fun = try #require(screen.envelope(F.funMoney))
			#expect(await budget.workspace.perform(.setBudget(month: current, categoryId: F.funMoney, amount: fun.budgeted - fun.available)))
			let closer = await closer(screen)
			#expect(closer.balance == 0 && closer.rows.isEmpty && closer.canSave)
			#expect(await budget.workspace.perform(.setBudget(month: current, categoryId: F.funMoney, amount: fun.budgeted - fun.available - 2_000)))
			await closer.refresh()
			#expect(closer.balance == -2_000 && closer.rows.count == 1 && closer.canSave)
		}
	}

	@Test func tooMuchOrUnreadableNeverCloses() async throws {
		try await RealBudget.with { budget in
			let closer = await closer(try await funded(budget))
			let row = try #require(closer.addRow())
			closer.setPlace(place(F.groceries), for: row)
			closer.rows[1].field?.type("120")
			await closer.refresh()
			#expect(closer.split?.unassigned == -2_000)
			#expect(!closer.canSave)
			closer.rows[1].field?.type("")
			await closer.refresh()
			#expect(!closer.canSave, "an empty amount isn't a zero to skip")
			closer.removeRow(closer.rows[0].id)
			await closer.refresh()
			#expect(closer.rows.count == 1 && closer.rows[0].field == nil, "the row that is left takes the rest")
			#expect(closer.split?.rows.first?.amount == 10_000)
			#expect(closer.canSave)
		}
	}

	@Test func aBalanceThatMovedWhileTheDialogWasOpenIsRefusedAndReadAgain() async throws {
		try await RealBudget.with { budget in
			let closer = await closer(try await funded(budget))
			#expect(await budget.workspace.perform(.setBudget(month: current, categoryId: F.funMoney, amount: 0)))
			let commands = budget.workspace.stepCount
			#expect(!(await closer.save()))
			#expect(budget.workspace.stepCount == commands, "nothing was written")
			#expect(closer.problem != nil)
			#expect(closer.balance != 10_000, "and the figures are the new ones")
		}
	}

	@Test func archivingClosesOnlyWhatHoldsMoney() async throws {
		try await RealBudget.with { budget in
			let screen = try await funded(budget)
			guard case .needsClosing(let closer) = await screen.archiveOrClose(F.funMoney, name: "Fun Money") else {
				Issue.record("an envelope with money in it opens the dialog")
				return
			}
			#expect(closer.job == .close)
			await closer.open()
			#expect(closer.isReady && closer.rows.count == 1 && !closer.envelopes.isEmpty)
			#expect(closer.canSave, "it opens ready to close, as Close Envelope… does")
			#expect(await screen.createEnvelope(in: F.everydayGroup, named: "Pet supplies"))
			let pets = try #require(screen.group(of: F.groceries)?.envelopes.first)
			guard case .done = await screen.archiveOrClose(pets.id, name: pets.name) else {
				Issue.record("an empty envelope archives at once")
				return
			}
			#expect(screen.envelope(pets.id) == nil)
		}
	}

	@Test func anArchivedEnvelopeThatHoldsMoneyIsListedAndCloses() async throws {
		try await RealBudget.with { budget in
			let screen = try await funded(budget)
			#expect(await screen.archive(F.funMoney))
			let held = try #require(screen.archivedBalances.first { $0.categoryId == F.funMoney })
			#expect(held.available == 10_000)
			let closer = await closer(screen)
			#expect(await closer.save())
			await screen.load()
			#expect(!screen.archivedBalances.contains { $0.categoryId == F.funMoney })
			#expect(try #require(screen.sheet).row(F.funMoney).hidden, "it was never restored")
		}
	}

	@Test func aShortfallIsCoveredFromTwoPlacesInTheMonthOnScreen() async throws {
		try await RealBudget.with { budget in
			let screen = await budget.screen(F.october)
			let available = try #require(screen.envelope(F.funMoney)).available
			#expect(await screen.moveBudget(amount: -5_000 - available, from: nil, to: F.funMoney))
			let before = try #require(screen.sheet)
			let envelope = try before.row(F.funMoney)
			#expect(envelope.available == -5_000)
			let split = screen.coverSplitter(for: envelope, from: F.groceries)
			await split.open()
			#expect(split.job == .cover(F.october))
			#expect(split.rows.first?.place == place(F.groceries), "from the envelope chosen in the popover")
			let row = try #require(split.addRow())
			split.setPlace(place(F.diningOut), for: row)
			split.rows[1].field?.type("20")
			await split.refresh()
			#expect(await split.save())
			await screen.load()
			let after = try #require(screen.sheet)
			#expect(try after.row(F.funMoney).available == 0)
			#expect(try !after.row(F.funMoney).hidden)
			#expect(try after.row(F.groceries).budgeted == before.row(F.groceries).budgeted - 3_000)
			#expect(try after.row(F.diningOut).budgeted == before.row(F.diningOut).budgeted - 2_000)
		}
	}
}

private extension WorkspaceModel {
	/// Another change to the envelope, as a bill that posts itself makes while a dialog is open.
	func moveMoreIntoFunMoney(_ amount: Int64, in month: Month) async -> Bool {
		await perform(.moveBudget(month: month, amount: amount, fromCategoryId: nil, toCategoryId: AllFeatures.funMoney))
	}
}
