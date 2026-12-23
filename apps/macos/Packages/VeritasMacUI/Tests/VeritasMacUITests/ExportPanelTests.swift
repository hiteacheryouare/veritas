import Foundation
import SwiftUI
import Testing
import VeritasCore
import VeritasKit
@testable import VeritasMacUI

@MainActor
struct ExportPanelTests {
	private func file(_ name: String, losses: [String] = []) -> ExportedFile {
		ExportedFile(fileName: name, bytes: Data(), losses: losses)
	}

	@Test func aZipIsNamedForTheBudgetAndTheFormat() {
		#expect(ExportPanel.suggestedName(for: file("veritas-ynab.zip"), budget: "Household", label: "YNAB") == "Household YNAB.zip")
		#expect(ExportPanel.suggestedName(for: file("veritas-ofx.zip"), budget: nil, label: "OFX") == "Budget OFX.zip")
	}

	@Test func theCSVZipIsNamedForTheBudget() {
		#expect(ExportPanel.suggestedName(for: file("veritas-csv.zip"), budget: "Household", label: "CSV") == "Household CSV.zip")
		#expect(ExportPanel.suggestedName(for: file("veritas-csv.zip"), budget: nil, label: "CSV") == "Budget CSV.zip")
	}

	@Test func aSingleOFXKeepsTheNameTheCoreGaveIt() {
		#expect(ExportPanel.suggestedName(for: file("Checking.ofx"), budget: "Household", label: "OFX") == "Checking.ofx")
	}

	@Test func theReviewListsEveryLossLineSeparately() throws {
		let lines = ["2 transfer rows are written as ordinary rows.", "1 split transaction is written as one row with its total."]
		let review = try #require(ExportReview(file("a.zip", losses: lines), name: "Household CSV.zip"))
		#expect(review.title == "Before you save Household CSV.zip")
		#expect(review.message == lines.joined(separator: "\n\n"))
		#expect(ExportReview(file("a.zip"), name: "Household CSV.zip") == nil, "a file that loses nothing goes straight to the save panel")
	}

	/// Grievance: one takeover style for every dialog. The review stacks over Settings, where the export rows are.
	@Test func theReviewIsATakeoverConfirmOverSettingsAndEscClosesIt() async throws {
		let model = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat(), preferences: InMemoryDefaults())
		let window = TakeoverWindow {
			PresentedOnce(size: .large) { Text("Settings") }
				.reviewsExports(model)
		}
		defer { window.close() }
		#expect(await window.until { window.center.entries.count == 1 })

		model.exportReview = ExportReview(file("Household CSV.zip", losses: ["Rules aren't in a CSV export."]), name: "Household CSV.zip")
		#expect(await window.until { window.center.entries.count == 2 }, "the review opens over Settings")
		await window.settle()
		await window.press(.escape)

		#expect(await window.until { model.exportReview == nil }, "Esc cancels the review")
		#expect(await window.until { window.center.entries.count == 1 }, "and Settings stays open")
	}

	/// A review waiting when the budget closes would save the old budget's file over the next one.
	@Test func closingTheBudgetDropsAWaitingReview() async {
		let model = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat(), preferences: InMemoryDefaults())
		model.exportReview = ExportReview(file("Household CSV.zip", losses: ["Rules aren't in a CSV export."]), name: "Household CSV.zip")
		await model.closeBudget()
		#expect(model.exportReview == nil)
	}
}
