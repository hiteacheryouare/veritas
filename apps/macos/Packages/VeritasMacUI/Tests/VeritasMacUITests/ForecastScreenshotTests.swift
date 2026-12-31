import AppKit
import SwiftUI
import Testing
import VeritasCore
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// Forecast and What-ifs on the stub budget, light and dark, into
/// target/screenshots/forecast.
@MainActor
@Suite(.processGlobals)
struct ForecastScreenshotTests {
	nonisolated static let today = "2026-11-19"
	static let output = URL(filePath: #filePath)
		.deletingLastPathComponent()
		.appending(path: "../../../../../../target/screenshots/forecast")
		.standardizedFileURL

	private func workspace() async -> WorkspaceModel {
		let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat())
		await workspace.reopen(document: StubLaunch.budgetDocument)
		return workspace
	}

	/// A what-if with a trip next March and one with a raise, both compared.
	private func withWhatIfs(_ workspace: WorkspaceModel) async throws -> WhatIfsModel {
		let whatIfs = WhatIfsModel(workspace: workspace, today: { Self.today })
		await whatIfs.load()
		let trip = NewWhatIf(model: whatIfs)
		trip.name = "Japan in March"
		let tripID = await trip.save(.oneTime(date: "2027-03-10", accountId: "checking", categoryId: "hobbies", amount: -400_000))
		#expect(tripID != nil)
		let raise = NewWhatIf(model: whatIfs)
		raise.name = "Raise from February"
		let raiseID = try #require(await raise.save(.incomeChange(accountId: "checking", categoryId: nil, change: .percent(percentBp: 500), startMonth: Month(year: 2027, month: 2), endMonth: nil)))
		#expect(await whatIfs.add(.goalContribution(goalId: "laptop", amount: 20_000, startMonth: Month(year: 2026, month: 12), endMonth: Month(year: 2027, month: 2)), to: raiseID, inline: { Issue.record("\($0)") }))
		return whatIfs
	}

	@Test func theBaseline() async throws {
		let workspace = await workspace()
		let model = ForecastModel(workspace: workspace, today: { Self.today })
		await model.load()
		#expect(model.forecast?.baseline.horizons.map(\.months) == [3, 6, 10, 12])
		try render(ForecastScreen(workspace: workspace, model: model), named: "forecast", size: CGSize(width: 1000, height: 1300))
		try render(ForecastScreen(workspace: workspace, model: model), named: "forecast-1440", size: CGSize(width: 1440, height: 1300))
	}

	@Test func comparingTwoWhatIfsAtSixMonths() async throws {
		let workspace = await workspace()
		_ = try await withWhatIfs(workspace)
		let model = ForecastModel(workspace: workspace, today: { Self.today })
		model.horizon = 6
		await model.load()
		#expect(model.projections.count == 3)
		try render(ForecastScreen(workspace: workspace, model: model), named: "forecast-compare", size: CGSize(width: 1000, height: 1300))
	}

	@Test func whatMayBeCountedTwice() throws {
		let envelopes = [ForecastCategory(categoryId: "internet", name: "Internet")]
		let lists: [(String, String, String, BillFiling, Bool)] = [
			("counted-twice", "Car Loan", "Westfield Auto", .bill, false),
			("counted-twice-scheduled", "Car Loan", "Westfield Auto", .scheduled, false),
			("counted-twice-split", "Car Loan", "Westfield Auto", .bill, true),
			("counted-twice-long-names", "Harborview Community Credit Union Home Improvement Loan", "Harborview Community Credit Union Online Loan Payment", .bill, false)
		]
		for (name, loan, bill, filing, isSplit) in lists {
			let twice = LoanCountedTwice(loanAccountId: "loan", loanName: loan, billId: "bill", billName: bill, filing: filing, isSplit: isSplit)
			let list = DoubleCountsSection(envelopes: envelopes, loans: [twice]) { _ in }
			try render(list.padding(Spacing.s5).frame(width: 680), named: name, size: CGSize(width: 680, height: 260))
		}
	}

	@Test func theWhatIfsPage() async throws {
		let workspace = await workspace()
		let whatIfs = try await withWhatIfs(workspace)
		try render(WhatIfsScreen(workspace: workspace, model: whatIfs), named: "what-ifs", size: CGSize(width: 1000, height: 520))
		try render(WhatIfsScreen(workspace: workspace, model: whatIfs), named: "what-ifs-1440", size: CGSize(width: 1440, height: 520))
	}

	@Test func theNewWhatIfSheet() async throws {
		let workspace = await workspace()
		let whatIfs = WhatIfsModel(workspace: workspace, today: { Self.today })
		await whatIfs.load()
		try render(NewWhatIfSheet(model: whatIfs), named: "new-what-if", size: CGSize(width: 520, height: 520))
	}

	func render(_ view: some View, named name: String, size: CGSize, settle: TimeInterval = 0.6) throws {
		try FileManager.default.createDirectory(at: Self.output, withIntermediateDirectories: true)
		for (appearance, suffix) in [(NSAppearance.Name.aqua, "light"), (.darkAqua, "dark")] {
			let host = NSHostingView(rootView: view.tint(Color.accentFill).background(.surfaceWindow))
			host.frame.size = size
			let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
			window.appearance = NSAppearance(named: appearance)
			window.contentView = host
			host.layoutSubtreeIfNeeded()
			RunLoop.main.run(until: .now.addingTimeInterval(settle))
			host.layoutSubtreeIfNeeded()
			let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
			host.cacheDisplay(in: host.bounds, to: bitmap)
			let png = try #require(bitmap.representation(using: .png, properties: [:]))
			try png.write(to: Self.output.appending(path: "\(name)-\(suffix).png"))
		}
	}
}
