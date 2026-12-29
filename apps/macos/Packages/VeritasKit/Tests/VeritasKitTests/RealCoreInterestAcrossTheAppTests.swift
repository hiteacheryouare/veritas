import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// Interest where it touches other work, against the real core: closing and moving an account, checking a loan's rate, and Tax.
@MainActor
struct RealCoreInterestAcrossTheAppTests {
	typealias Interest = RealCoreInterestTests

	private static func accounts(_ workspace: WorkspaceModel) async -> AccountsModel {
		let model = AccountsModel(workspace: workspace)
		await model.load()
		return model
	}

	/// A refresh still running from the last pinned day keeps that day, so the second one is this day's.
	private static func openOnANewDay(_ workspace: WorkspaceModel) async {
		await workspace.refresh()
		await workspace.refresh()
	}

	@Test func closingWaitsForItsInterestAndTakesTheBanksLastFigure() async throws {
		try await RealBudget.with { budget in
			let workspace = budget.workspace
			let savings = try await Interest.openSavings(workspace)
			try await Interest.on(Interest.interestDay) {
				try await Interest.turnOn(workspace, savings, lastArrived: "2026-10-31")
				let model = await Self.accounts(workspace)
				let entry = try #require(model.waitingInterest(savings))
				var problem: String?
				#expect(await !model.close(savings, transferTo: AllFeatures.checking, category: nil, inline: { problem = $0 }))
				#expect(model.account(savings)?.closed == false)

				#expect(await InterestAnswers(workspace: workspace).skip(entry))
				await model.load()
				#expect(model.waitingInterest(savings) == nil)
				let checking = try await Interest.balance(workspace, AllFeatures.checking)
				let left = try await Interest.balance(workspace, savings)
				#expect(await model.close(savings, transferTo: AllFeatures.checking, category: nil, finalInterest: 512, inline: { problem = $0 }), "\(problem ?? "")")
				#expect(model.account(savings)?.closed == true)
				#expect(try await Interest.balance(workspace, AllFeatures.checking) == checking + left + 512)
			}
		}
	}

	@Test func movingAnAccountWaitsForItsInterest() async throws {
		try await RealBudget.with { budget in
			let workspace = budget.workspace
			let savings = try await Interest.openSavings(workspace)
			try await Interest.on(Interest.interestDay) {
				try await Interest.turnOn(workspace, savings, lastArrived: "2026-10-31")
				let model = await Self.accounts(workspace)
				let entry = try #require(model.waitingInterest(savings))
				await model.requestFlip(savings)
				let shown = try #require(model.flipConfirm, "a move with interest waiting always asks")
				await model.confirmFlip()
				#expect(model.flipConfirm != nil, "the confirm stays up")
				#expect(await Self.accounts(workspace).account(savings)?.offBudget != shown.toOffBudget)

				#expect(await InterestAnswers(workspace: workspace).skip(entry))
				await model.refreshFlip()
				if model.flipNeedsEnvelope { model.flipCategoryID = await model.envelopes(income: true).flatMap(\.envelopes).first?.id }
				await model.confirmFlip()
				#expect(model.flipConfirm == nil, "\(model.flipProblem ?? "")")
				#expect(await Self.accounts(workspace).account(savings)?.offBudget == shown.toOffBudget)
			}
		}
	}

	@Test func aLoansRateIsCheckedInUpdateValues() async throws {
		try await RealBudget.with { budget in
			let workspace = budget.workspace
			try await Interest.on(Interest.start) {
				let details = try await Interest.loanDetails(workspace)
				details.rateText = "6.5"
				details.checkMonths = 3
				try #require(await details.save(), "\(details.problem ?? "")")
				#expect(workspace.ratesToCheck.isEmpty)
			}
			try await Interest.on("2027-03-01") {
				await Self.openOnANewDay(workspace)
				let model = UpdateAllValuesModel(workspace: workspace)
				await model.load()
				let row = try #require(model.rates.first { $0.id == Interest.loan }, "\(String(describing: workspace.interest))")
				#expect(row.check.rateE8.map(model.words.still) == "Still 6.50%")
				row.isSame = true
				row.text = "lots"
				#expect(!row.isSame, "a new rate takes Still's place")
				#expect(await !model.save())
				#expect(model.problem == "\(row.name): We can't read lots as a rate. Enter a percent, such as 6.25.")
				row.text = "7.1"
				#expect(await model.save(), "\(model.problem ?? "")")
				#expect(!workspace.ratesToCheck.contains { $0.accountID == Interest.loan })
				#expect(await Interest.page(workspace, Interest.loan).interest?.rate.map { model.words.percent($0.rateE8) } == "7.10%")
			}
			try await Interest.on("2027-07-01") {
				await Self.openOnANewDay(workspace)
				let model = UpdateAllValuesModel(workspace: workspace)
				await model.load()
				let row = try #require(model.rates.first { $0.id == Interest.loan })
				row.stopsAsking = true
				#expect(await model.save(), "\(model.problem ?? "")")
			}
			await Interest.on("2028-07-01") {
				await Self.openOnANewDay(workspace)
				#expect(!workspace.ratesToCheck.contains { $0.accountID == Interest.loan }, "Don't Ask Again holds")
			}
		}
	}

	@Test func taxSaysWhatWaits() async throws {
		try await RealBudget.with { budget in
			let workspace = budget.workspace
			let savings = try await Interest.openSavings(workspace)
			try await Interest.on(Interest.interestDay) {
				try await Interest.turnOn(workspace, savings, lastArrived: "2026-09-30")
				let tax = TaxSummaryModel(workspace: workspace, thisYear: 2026)
				await tax.load()
				let waiting = try #require(tax.waitingLine)
				#expect(waiting.text == "2 interest entries on Rainy day are waiting, so they aren't counted yet.")
				#expect(waiting.link == InterestWords.showThem && waiting.accountID == savings)
				let page = await Interest.page(workspace, savings)
				#expect(await page.answers.skip(page.waiting[0]))
				await tax.load()
				#expect(tax.waitingLine?.text == "November's interest on Rainy day is waiting, so it isn't counted yet.")
			}
		}
	}
}
