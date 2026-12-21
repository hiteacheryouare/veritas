import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// A share card starts with no dollar amount and no payee, goal or budget
/// name on it, whatever the story on screen shows; each comes back only when
/// it is turned on for that card.
@MainActor
struct WrappedShareCardTests {
	private func model(_ budget: RealBudget) async throws -> WrappedModel {
		let model = WrappedModel(workspace: budget.workspace, year: 2026, today: RealCoreWrappedTests.december)
		await model.load()
		try #require(model.report != nil)
		return model
	}

	@Test func aCardStartsWithoutAmountsOrNames() async throws {
		try await RealBudget.with { budget in
			let model = try await model(budget)
			let report = try #require(model.report)
			for index in model.moments.indices {
				model.show(index)
				let card = try #require(model.shareCard())
				#expect(!card.showsAmounts)
				#expect(!card.showsNames)
				let text = try #require(card.story).text
				for line in text {
					#expect(WrappedStoryTests.moneyFigures(in: line, format: model.format).isEmpty, "\(card.kind): \(line)")
				}
				for name in [report.budgetName] + report.topPayees.map(\.name) + report.reachedGoals.map(\.name) where !name.isEmpty {
					#expect(!text.contains { $0.contains(name) }, "\(card.kind): \(name)")
				}
			}
		}
	}

	@Test func theStoryOnScreenKeepsItsAmountsWhateverTheCardDoes() async throws {
		try await RealBudget.with { budget in
			let model = try await model(budget)
			let report = try #require(model.report)
			model.show(1)
			let card = try #require(model.shareCard())
			#expect(model.moment?.figure == model.format.currency(report.totalIn))
			#expect(card.moment?.figure != model.format.currency(report.totalIn))
			card.showsAmounts = true
			#expect(card.moment?.figure == model.format.currency(report.totalIn))
			#expect(card.fileName == "Wrapped 2026 in and out with amounts.png")
		}
	}

	@Test func namesComeBackOnlyWhenTurnedOn() async throws {
		try await RealBudget.with { budget in
			let model = try await model(budget)
			let report = try #require(model.report)
			let card = try #require(model.shareCard())
			#expect(card.kind == .opening)
			#expect(card.hasNames)
			#expect(card.moment?.line == nil)
			card.showsNames = true
			#expect(card.moment?.line == report.budgetName)
		}
	}

	@Test func aCardCarriesTheYearAndTheThroughDate() async throws {
		try await RealBudget.with { budget in
			let model = try await model(budget)
			let card = try #require(model.shareCard())
			#expect(card.credit == "2026 Wrapped, through December 5")
			#expect(card.fileName == "Wrapped 2026 opening.png")
		}
	}

	@Test func theAmountsSwitchOnlyMattersWhereAnAmountIsWritten() async throws {
		try await RealBudget.with { budget in
			let model = try await model(budget)
			model.show(model.moments.firstIndex { $0.kind == .quietDays } ?? 0)
			let quiet = try #require(model.shareCard())
			#expect(quiet.kind == .quietDays)
			#expect(!quiet.hasAmounts, "days and counts are the same either way")
			model.show(1)
			#expect(try #require(model.shareCard()).hasAmounts)
		}
	}

	@Test func theWallSharesAsOnePictureWithAmountsAndNamesOff() async throws {
		try await RealBudget.with { budget in
			let model = try await model(budget)
			let report = try #require(model.report)
			model.showWall()
			let card = try #require(model.shareCard())
			#expect(card.isWall)
			#expect(card.kind == nil)
			#expect(card.title == "Share the year")
			#expect(!card.showsAmounts && !card.showsNames)
			#expect(card.wallMoments.map(\.kind) == model.moments.map(\.kind).filter { $0 != .opening })
			let text = card.wallMoments.flatMap(\.text)
			for line in text {
				#expect(WrappedStoryTests.moneyFigures(in: line, format: model.format).isEmpty, "\(line)")
			}
			for name in report.topPayees.map(\.name) + report.reachedGoals.map(\.name) where !name.isEmpty {
				#expect(!text.contains { $0.contains(name) }, "\(name)")
			}
			#expect(card.hasAmounts && card.hasNames)
			#expect(card.fileName == "Wrapped 2026 the whole year.png")
			card.showsAmounts = true
			#expect(card.fileName == "Wrapped 2026 the whole year with amounts.png")
			#expect(card.wallMoments.flatMap(\.text).contains { !WrappedStoryTests.moneyFigures(in: $0, format: model.format).isEmpty })
		}
	}
}
