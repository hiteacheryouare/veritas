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
