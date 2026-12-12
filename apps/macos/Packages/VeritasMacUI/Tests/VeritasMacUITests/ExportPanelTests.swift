import Foundation
import Testing
import VeritasCore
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

	@Test func theReviewListsEveryLossLineSeparately() {
		let lines = ["2 transfer rows are written as ordinary rows.", "1 split transaction is written as one row with its total."]
		#expect(ExportPanel.reviewMessage(for: file("a.zip", losses: lines)) == lines.joined(separator: "\n\n"))
		#expect(ExportPanel.reviewMessage(for: file("a.zip")).isEmpty)
	}
}
