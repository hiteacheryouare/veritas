import AppKit
import SwiftUI
import UniformTypeIdentifiers
import VeritasCore
import VeritasDesign
import VeritasKit

@MainActor
enum ExportPanel {
	static func saveJSON(for model: WorkspaceModel) async {
		guard let file = await model.prepareJsonExport() else { return }
		await review(file, suggesting: "\(model.overview?.name ?? "Budget").json", in: model)
	}

	static func saveCSV(for model: WorkspaceModel) async {
		guard let file = await model.prepareCsvExport() else { return }
		await review(file, suggesting: suggestedName(for: file, budget: model.overview?.name, label: "CSV"), in: model)
	}

	static func saveYNAB(for model: WorkspaceModel) async {
		guard let file = await model.prepareYnabExport() else { return }
		await review(file, suggesting: suggestedName(for: file, budget: model.overview?.name, label: "YNAB"), in: model)
	}

	static func saveOFX(for model: WorkspaceModel) async {
		guard let file = await model.prepareOfxExport() else { return }
		await review(file, suggesting: suggestedName(for: file, budget: model.overview?.name, label: "OFX"), in: model)
	}

	/// A zip is named for the budget, and a single `.ofx` keeps the account's name from the core.
	static func suggestedName(for file: ExportedFile, budget: String?, label: String) -> String {
		file.fileName.hasSuffix(".zip") ? "\(budget ?? "Budget") \(label).zip" : file.fileName
	}

	/// XPR-2: what the file leaves out is shown before the user picks where it goes.
	private static func review(_ file: ExportedFile, suggesting name: String, in model: WorkspaceModel) async {
		if let review = ExportReview(file, name: name) {
			model.exportReview = review
		} else {
			await save(file, as: name, in: model)
		}
	}

	static func save(_ file: ExportedFile, as name: String, in model: WorkspaceModel) async {
		let panel = NSSavePanel()
		let type = UTType(filenameExtension: URL(filePath: name).pathExtension) ?? .data
		panel.allowedContentTypes = [type]
		panel.canCreateDirectories = true
		panel.nameFieldStringValue = name
		panel.prompt = "Export"
		guard await panel.beginOnKeyWindow() == .OK, let url = panel.url else { return }
		model.write(file, to: url)
	}

	/// EXA-13: what the file has that Actual won't show, and what goes along with it, comes first.
	static func saveActual(for model: WorkspaceModel) async {
		guard let export = await model.prepareActualExport() else { return }
		let name = "\(model.overview?.name ?? "Budget").zip"
		if let review = ExportReview(export, name: name) {
			model.exportReview = review
		} else {
			await saveActual(as: name, from: export.session, addingNotes: true, in: model)
		}
	}

	static func save(_ review: ExportReview, in model: WorkspaceModel) async {
		switch review.export {
		case .file(let file): await save(file, as: review.name, in: model)
		case .actualZip(let session): await saveActual(as: review.name, from: session, addingNotes: review.notes?.addsNotes ?? true, in: model)
		}
	}

	private static func saveActual(as name: String, from session: any BudgetSession, addingNotes: Bool, in model: WorkspaceModel) async {
		let panel = NSSavePanel()
		panel.allowedContentTypes = [.zip]
		panel.canCreateDirectories = true
		panel.nameFieldStringValue = name
		panel.prompt = "Export"
		guard await panel.beginOnKeyWindow() == .OK, let url = panel.url else { return }
		await model.exportActualZip(to: url, from: session, addingNotes: addingNotes)
	}
}

extension View {
	/// XPR-2's review, as a takeover confirm over whatever the window shows.
	func reviewsExports(_ model: WorkspaceModel) -> some View {
		background { ExportReviewPrompt(model: model) }
	}
}

/// A view, not a modifier, so reading the review in its body is what brings the confirm up.
private struct ExportReviewPrompt: View {
	let model: WorkspaceModel

	var body: some View {
		let review = model.exportReview
		Color.clear.takeoverConfirm(
			item: Binding(get: { review }, set: { if $0 == nil { model.exportReview = nil } }),
			title: \.title,
			message: \.message,
			option: { $0.notes.map { [review = $0] notes in Self.notesOption(notes, in: review) } }
		) { review in
			ConfirmButton("Save…") {
				Task { await ExportPanel.save(review, in: model) }
			}
			.accessibilityIdentifier("exportReview.save")
		}
	}

	private static func notesOption(_ notes: ActualNotesChoice, in review: ExportReview) -> ConfirmOption {
		ConfirmOption(
			"Add notes for Actual",
			isOn: Binding(get: { notes.addsNotes }, set: { notes.addsNotes = $0 }),
			otherMessage: review.message(addingNotes: !notes.addsNotes),
			identifier: "exportReview.addsNotes"
		)
	}
}
