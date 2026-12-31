import Foundation
import SwiftUI
import Testing
import VeritasCore
import VeritasKit
@testable import VeritasMacUI

@MainActor
@Suite(.serialized, .processGlobals)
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

	@Test func theActualReviewHasItsOwnLinesAndNoFileYet() throws {
		let session = StubSession(readOnly: nil)
		let review = try #require(ExportReview(ActualExport(session: session, review: lines("One.", "Two.")), name: "Household.zip"))
		#expect(review.title == "Before you save Household.zip")
		#expect(review.message == "One.\n\nTwo.")
		#expect(review.notes == nil, "no switch when no note would get a line")
		guard case .actualZip(let from) = review.export, from === session else {
			Issue.record("Save… writes the zip straight to where the person picks")
			return
		}
		#expect(ExportReview(ActualExport(session: session, review: lines()), name: "Household.zip") == nil, "with nothing to say the save panel opens at once")
	}

	private func lines(_ lines: String...) -> ActualExportReview {
		ActualExportReview(withNoteLines: lines, withoutNoteLines: lines, hasNoteLines: false)
	}

	/// The confirm holds the review it opened with, so the message has to follow the switch while it's up.
	@Test func theNotesSwitchChangesTheReviewWhileItsOpenAndSaveGetsTheChoice() async throws {
		let review = ActualExportReview(withNoteLines: ["We add a line."], withoutNoteLines: ["Actual won't show goal targets."], hasNoteLines: true)
		let model = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat(), preferences: InMemoryDefaults())
		let window = TakeoverWindow { Color.clear.reviewsExports(model) }
		defer { window.close() }
		let first = try #require(ExportReview(ActualExport(session: StubSession(readOnly: nil), review: review), name: "Household.zip"))
		model.exportReview = first
		#expect(await window.until { window.center.entries.count == 1 })
		await window.settle(0.3)
		#expect(first.notes?.addsNotes == true && first.message == "We add a line.")

		window.click(try await window.middle(of: "exportReview.addsNotes"))
		#expect(await window.until(10) { first.notes?.addsNotes == false }, "the switch is on screen and takes a click")
		let confirm = try await ConfirmButtonPressTests.find("takeover.confirm", in: window)
		var shown: [String] = []
		_ = await window.until {
			shown = ConfirmButtonPressTests.spoken(in: confirm)
			return shown.contains("Actual won't show goal targets.") && !shown.contains("We add a line.")
		}
		#expect(shown.contains("Actual won't show goal targets."), "\(shown)")
		#expect(!shown.contains("We add a line."), "\(shown)")

		let next = try #require(ExportReview(ActualExport(session: StubSession(readOnly: nil), review: review), name: "Household.zip"))
		#expect(next.notes?.addsNotes == true, "each export starts with the notes on")
	}

	@Test func exportingToActualShowsTheReviewBeforeTheSavePanel() async throws {
		let library = StubLibrary(readOnly: nil, importError: nil)
		let model = WorkspaceModel(library: library, localSettings: InMemoryBudgetSettings(), format: MoneyFormat(), preferences: InMemoryDefaults())
		await model.importActualZip(URL(filePath: "/tmp/household.zip"))
		try #require(model.phase == .open && model.canExport)

		await ExportPanel.saveActual(for: model)

		let review = try #require(model.exportReview)
		#expect(!review.lines.isEmpty && review.name.hasSuffix(".zip"))
		await model.closeBudget()
		#expect(model.exportReview == nil)
	}

	/// A review waiting when the budget closes would save the old budget's file over the next one.
	@Test func closingTheBudgetDropsAWaitingReview() async {
		let model = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat(), preferences: InMemoryDefaults())
		model.exportReview = ExportReview(file("Household CSV.zip", losses: ["Rules aren't in a CSV export."]), name: "Household CSV.zip")
		await model.closeBudget()
		#expect(model.exportReview == nil)
	}
}
