import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// Wrapped against the real core on fixtures/synthetic/all-features
/// (R-WRAP-1, R-WRAP-2): every offered year renders, the moments carry the
/// core's figures, and the redacted moments carry no money amount.
@MainActor
struct RealCoreWrappedTests {
	static let today = "2026-11-16"
	static let december = "2026-12-05"

	@Test func theArchiveHoldsOnlyFinishedYearsOutsideDecember() async throws {
		try await RealBudget.with { budget in
			let archive = WrappedArchiveModel(workspace: budget.workspace, today: Self.today)
			await archive.load()
			let listed = try #require(await budget.workspace.report { try await $0.wrappedYears(today: Self.today) })
			#expect(listed.first == 2026, "the core still lists the current year: \(listed)")
			#expect(archive.years == [2025], "the fixture starts in August 2025")
			#expect(archive.currentYear == nil)
			#expect(archive.archived == [2025])
			#expect(archive.title(2025) == "2025")
		}
	}

	@Test func decemberAddsTheYearToDateAboveTheArchive() async throws {
		try await RealBudget.with { budget in
			let archive = WrappedArchiveModel(workspace: budget.workspace, today: Self.december)
			await archive.load()
			#expect(archive.years == [2026, 2025])
			#expect(archive.currentYear == 2026)
			#expect(archive.archived == [2025])
			#expect(archive.title(2026) == "2026 so far")
		}
	}

	@Test func theArchiveReadsTheClockAgainWhenItLoads() async throws {
		try await RealBudget.with { budget in
			let archive = WrappedArchiveModel(workspace: budget.workspace)
			await AppClock.$override.withValue(AppClock(day: "2026-11-30")) { await archive.load() }
			#expect(archive.currentYear == nil)
			await AppClock.$override.withValue(AppClock(day: "2026-12-01")) { await archive.load() }
			#expect(archive.currentYear == 2026)
		}
	}

	@Test func eachMomentIsAnnouncedWithItsPlaceAndHeadline() async throws {
		try await RealBudget.with { budget in
			let model = WrappedModel(workspace: budget.workspace, year: 2026, today: Self.december)
			await model.load()
			let count = model.moments.count
			#expect(model.announcement?.hasPrefix("Moment 1 of \(count). ") == true)
			model.advance()
			let second = try #require(model.moment)
			#expect(model.announcement == "Moment 2 of \(count). \([second.figure, second.line].compactMap(\.self).joined(separator: " "))")
		}
	}

	@Test func aStoryDoesNotOutliveItsBudget() async throws {
		try await RealBudget.with { budget in
			let workspace = budget.workspace
			workspace.openWrappedStory(year: 2025)
			#expect(workspace.wrappedStoryYear == 2025)
			await workspace.reopen(document: try budget.document)
			#expect(workspace.wrappedStoryYear == nil, "opening a budget starts on its own page")
			workspace.openWrappedStory(year: 2025)
			await workspace.closeBudget()
			#expect(workspace.wrappedStoryYear == nil, "closing a budget closes the story")
		}
	}

	@Test func theStoryCoversThePageSoNothingReachesIt() async throws {
		try await RealBudget.with { budget in
			let workspace = budget.workspace
			workspace.go(to: .screen(.goals))
			workspace.openWrappedStory(year: 2025)
			#expect(workspace.isPageCovered)
			workspace.go(to: .screen(.bills))
			#expect(workspace.destination == .screen(.goals), "a command can't change the hidden page")
			workspace.perform(.addTransaction)
			#expect(workspace.sheet == nil)
			workspace.closeWrappedStory()
			#expect(!workspace.isPageCovered)
			workspace.go(to: .screen(.bills))
			#expect(workspace.destination == .screen(.bills))
		}
	}

	@Test func januaryFirstArchivesTheYearJustEnded() async throws {
		try await RealBudget.with { budget in
			let archive = WrappedArchiveModel(workspace: budget.workspace, today: "2027-01-01")
			await archive.load()
			#expect(archive.years == [2026, 2025])
			#expect(archive.currentYear == nil, "2027 has no data and isn't December")
			#expect(archive.archived == [2026, 2025])
			let model = WrappedModel(workspace: budget.workspace, year: 2026, today: "2027-01-01")
			await model.load()
			#expect(model.story?.isYearToDate == false)
			#expect(model.title == "Wrapped 2026")
		}
	}

	@Test func eachOfferedYearRendersAndHidesItsAmounts() async throws {
		try await RealBudget.with { budget in
			for year in [Int32(2026), 2025] {
				let model = WrappedModel(workspace: budget.workspace, year: year, today: Self.december)
				await model.load()
				let report = try #require(model.report)
				let core = try #require(await budget.workspace.report { try await $0.wrapped(year: year, today: Self.december) })
				#expect(report == core)
				#expect(report.hasData, "\(year)")
				#expect(model.story?.isYearToDate == (year == 2026))
				#expect(!report.budgetName.isEmpty, "v24: the opening's name")

				let shown = try #require(model.story(redacted: false))
				#expect(shown.moments.count > 2, "\(year)")
				#expect(shown.moment(.ledger)?.figure == model.format.currency(report.totalIn))
				if let top = report.topCategories.first {
					#expect(shown.moment(.category)?.figure == top.name)
				}
				if case .line(let points, _)? = shown.moment(.netWorth)?.chart {
					#expect(points.count == report.monthEnds.count, "N1: a point per month end")
				}

				let hidden = try #require(model.story(redacted: true))
				#expect(hidden.moments.map(\.id) == shown.moments.map(\.id), "the same moments either way")
				for line in hidden.text {
					#expect(WrappedStoryTests.moneyFigures(in: line, format: model.format).isEmpty, "\(year): \(line)")
				}
			}
		}
	}

	@Test func theShapeOfTheYearDrawsTheCoresMonths() async throws {
		try await RealBudget.with { budget in
			for year in [Int32(2026), 2025] {
				let model = WrappedModel(workspace: budget.workspace, year: year, today: Self.today)
				await model.load()
				let report = try #require(model.report)
				#expect(report.hasData, "a listed year never reads No data: \(year)")
				#expect(report.months.last?.month == (year == 2026 ? Month(year: 2026, month: 11) : Month(year: year, month: 12)))
				guard case .months(let columns, _)? = model.story(redacted: false)?.moment(.shape)?.chart else { continue }
				#expect(columns.map(\.share) == report.months.map(\.share))
				#expect(columns.filter(\.isBiggest).count == 1)
			}
		}
	}

	private func spend(_ amount: Int64, on date: String, _ budget: RealBudget) async {
		#expect(await budget.workspace.perform(.addTransaction(transaction: TransactionDraft(
			id: nil, accountId: AllFeatures.checking, date: date, amount: amount, payeeId: nil, payeeName: "Corner store",
			categoryId: AllFeatures.groceries, notes: nil, cleared: true, splits: []
		))))
	}

	@Test func w20AndW21ARefundMonthIsDrawnBelowTheLine() async throws {
		try await RealBudget.with { budget in
			await spend(-30_000, on: "2027-01-15", budget)
			await spend(-1_000, on: "2027-02-03", budget)
			await spend(6_000, on: "2027-02-10", budget)
			let model = WrappedModel(workspace: budget.workspace, year: 2027, today: "2027-03-31")
			await model.load()
			let report = try #require(model.report)
			#expect(report.months.map(\.total) == [30_000, -5_000, 0], "W-20: shown, not clamped")
			#expect(report.months.map(\.share) == [1_200, -200, 0], "W-21")
			#expect(report.biggestMonth?.month == Month(year: 2027, month: 1), "W-22")

			guard case .months(let columns, _)? = model.story(redacted: true)?.moment(.shape)?.chart else {
				Issue.record("the shape moment draws the months")
				return
			}
			#expect(columns.map(\.slot) == [0, 1, 2])
			#expect(columns.map(\.share) == [1_200, -200, 0])
			#expect(columns.map(\.spoken) == ["January, 120.0% of total out", "February, refund month", "March, 0.0% of total out"])
			#expect(columns.map(\.isRefund) == [false, true, false])
		}
	}

	@Test func aYearBeforeTheDataSaysSo() async throws {
		try await RealBudget.with { budget in
			let model = WrappedModel(workspace: budget.workspace, year: 2023, today: Self.today)
			await model.load()
			#expect(model.report?.hasData == false)
			#expect(model.story?.moments.map(\.kind) == [.opening])
			#expect(model.title == "Wrapped 2023")
		}
	}

	@Test func theStoryAdvancesAndEndsPastItsLastMoment() async throws {
		try await RealBudget.with { budget in
			let model = WrappedModel(workspace: budget.workspace, year: 2026, today: Self.december)
			await model.load()
			#expect(model.index == 0)
			#expect(!model.canGoBack)
			model.previous()
			#expect(model.index == 0)
			model.advance()
			#expect(model.index == 1)
			model.show(model.moments.count - 1)
			#expect(!model.canGoForward)
			#expect(!model.isFinished)
			model.advance()
			#expect(model.isOnWall, "past the last moment every moment comes back on the wall")
			#expect(!model.isFinished)
			#expect(model.canGoBack)
			model.previous()
			#expect(!model.isOnWall && model.index == model.moments.count - 1)
			model.advance()
			model.advance()
			#expect(model.isFinished, "past the wall the story is over")
			#expect(model.index == model.moments.count - 1)
			model.hidesAmounts = true
			#expect(model.moment?.id == model.story(redacted: true)?.moments.last?.id)
			#expect(model.title == "Wrapped 2026 so far")
			let choice = WrappedPDFChoice()
			#expect(model.pdfFileName(choice) == "Wrapped 2026.pdf", "names on and amounts off to start")
			choice.showsAmounts = true
			#expect(model.pdfFileName(choice) == "Wrapped 2026 with amounts.pdf")
			choice.showsNames = false
			#expect(model.pdfFileName(choice) == "Wrapped 2026 with amounts, without names.pdf")
			choice.showsAmounts = false
			#expect(model.pdfFileName(choice) == "Wrapped 2026 without names.pdf")
		}
	}
}
