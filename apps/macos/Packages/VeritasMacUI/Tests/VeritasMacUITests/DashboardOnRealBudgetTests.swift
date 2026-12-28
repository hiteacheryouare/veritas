import AppKit
import SwiftUI
import Testing
import VeritasCore
import VeritasKit
@testable import VeritasMacUI

/// The dashboard as drawn, on fixtures/synthetic/all-features through the
/// real core, read back with `DrawnText`.
@MainActor
struct DashboardOnRealBudgetTests {
	static let mainPage = "48f79e8a-0a29-4f3c-a7a3-9c04110766ad"

	@Test func aPercentageCardWithAZeroDivisorShowsNoDataRatherThanInfinity() async throws {
		// Fred on #60: a percentage card with a zero divisor shows a plain
		// "no data", never "NaN%" or "∞%". The Architect's call: the figure is blank.
		// The card is stored as Actual stores it: a divisor filter that matches nothing.
		// Two cards stored as Actual stores them: a divisor filter that matches
		// nothing gives ∞, and a dividend filter that matches nothing too gives NaN.
		let content = #"{\"type\":\"percentage\",\"divisorConditions\":[{\"field\":\"notes\",\"op\":\"contains\",\"value\":\"zzz-no-such-note\"}],\"divisorConditionsOp\":\"and\",\"divisorAllTimeDateRange\":false}"#
		let infinite = #"{"name":"Share of nothing","content":""# + content + #"","timeFrame":{"start":"2026-01-01","end":"2026-11-30","mode":"yearToDate"}}"#
		let undefined = #"{"name":"Nothing of nothing","content":""# + content + #"","conditions":[{"field":"notes","op":"contains","value":"zzz-also-nothing"}],"timeFrame":{"start":"2026-01-01","end":"2026-11-30","mode":"yearToDate"}}"#
		let sql = "UPDATE dashboard SET tombstone = 1; "
			+ "INSERT INTO dashboard (id, type, width, height, x, y, meta, tombstone, dashboard_page_id) VALUES ('pct-inf', 'summary-card', 3, 2, 0, 0, '\(infinite)', 0, '\(Self.mainPage)'); "
			+ "INSERT INTO dashboard (id, type, width, height, x, y, meta, tombstone, dashboard_page_id) VALUES ('pct-nan', 'summary-card', 3, 2, 3, 0, '\(undefined)', 0, '\(Self.mainPage)')"
		try await withBudget(inserting: sql) { workspace in
			let model = DashboardModel(workspace: workspace)
			await model.load()
			#expect(Set(model.sheet?.cards.filter { $0.kind?.isOwn != true }.map(\.id) ?? []) == ["pct-inf", "pct-nan"], "the two cards are alone on their page")
			for id in ["pct-inf", "pct-nan"] {
				let card = try #require(model.sheet?.cards.first { $0.id == id })
				#expect(card.summaryFigure == .undefined, "\(id): the core's non-finite result arrives as an undefined figure")
			}
			let texts = try DrawnText.texts(in: Self.grid(model, in: workspace), size: CGSize(width: 1200, height: 1100))
			#expect(texts.contains("Share of nothing") && texts.contains("Nothing of nothing"), "both cards are drawn: \(texts)")
			let figure = texts.filter { $0.contains("%") || $0.contains("∞") || $0.contains("NaN") }
			#expect(figure.isEmpty, "\(figure)")
		}
	}

	@Test func aNewReportPreviewsBeforeItIsSaved() async throws {
		// v14: previewCustomReport evaluates an unsaved report, so the editor draws a preview, not an error.
		try await withBudget(inserting: "SELECT 1") { workspace in
			let model = CustomReportsModel(workspace: workspace, thisMonth: Month(year: 2026, month: 10))
			await model.load()
			await model.startNew()
			#expect(model.preview != nil, "\(model.previewProblem ?? "")")
			let shown = try #require(model.shown, "the editor shows the preview, not \"Couldn't preview\"")
			let texts = try DrawnText.texts(in: CustomReportCard(view: shown, format: model.format), size: CGSize(width: 900, height: 600))
			#expect(!texts.contains { $0.contains("couldn't preview") }, "\(texts)")
		}
	}

	@Test func theNewCardsDrawTheirOwnWordsOnTheFixture() async throws {
		// ST-10.10 as drawn: the balance forecast, formula and Monte Carlo
		// cards, each alone on the page, through the real core.
		let page = Self.mainPage
		let sql = "UPDATE dashboard SET tombstone = 1; "
			+ "INSERT INTO dashboard (id, type, width, height, x, y, meta, tombstone, dashboard_page_id) VALUES ('fc', 'balance-forecast-card', 6, 3, 0, 0, NULL, 0, '\(page)'); "
			+ "INSERT INTO dashboard (id, type, width, height, x, y, meta, tombstone, dashboard_page_id) VALUES ('fx', 'formula-card', 6, 3, 6, 0, '{\"formula\":\"=1/0\"}', 0, '\(page)'); "
			+ "INSERT INTO dashboard (id, type, width, height, x, y, meta, tombstone, dashboard_page_id) VALUES ('mc', 'monte-carlo-card', 6, 3, 0, 3, NULL, 0, '\(page)')"
		try await withBudget(inserting: sql) { workspace in
			let model = DashboardModel(workspace: workspace)
			await model.load()
			#expect(Set(model.sheet?.cards.filter { $0.kind?.isOwn != true }.map(\.id) ?? []) == ["fc", "fx", "mc"])
			let texts = try DrawnText.texts(in: Self.grid(model, in: workspace), size: CGSize(width: 1200, height: 1500))
			let all = texts.joined(separator: " | ")
			#expect(all.contains("Balance with bills"), "\(all)")
			#expect(all.contains("Formula error: DIV_BY_ZERO"), "\(all)")
			#expect(all.contains("Monte Carlo analysis"), "\(all)")
			#expect(all.contains("Success rate to age"), "\(all)")
			#expect(!all.contains("Forecast"), "the card never says Forecast: \(all)")
		}
	}

	/// The page's cards as the dashboard lays them out, without the screen's scroll view, which renders only in a window.
	private static func grid(_ model: DashboardModel, in workspace: WorkspaceModel) throws -> some View {
		let sheet = try #require(model.sheet)
		return DashboardGrid(sheet: sheet, model: model, desk: CardDesk(workspace: workspace), actions: CardActions(open: { _ in }, edit: { _ in }, remove: { _ in })).background(.white)
	}

	/// Opens all-features with `sql` applied to its file first.
	private func withBudget(inserting sql: String, _ body: (WorkspaceModel) async throws -> Void) async throws {
		let budgets = URL.temporaryDirectory.appending(path: "veritas-real-\(UUID().uuidString)", directoryHint: .isDirectory)
		defer { try? FileManager.default.removeItem(at: budgets) }
		let (library, panels) = RealBudgets.library(in: budgets)
		let workspace = WorkspaceModel(library: library, format: MoneyFormat(), panels: panels)
		let edited = try RealBudgets.actualZip(RealBudgets.fixture("all-features"), editedWith: sql, in: budgets)
		await workspace.importActualZip(edited)
		try #require(workspace.phase == .open)
		do {
			try await body(workspace)
		} catch {
			await workspace.closeBudget()
			throw error
		}
		await workspace.closeBudget()
	}
}
