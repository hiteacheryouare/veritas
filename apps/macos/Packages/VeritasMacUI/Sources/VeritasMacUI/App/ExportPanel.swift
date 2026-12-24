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

	static func run(for model: WorkspaceModel) async {
		let panel = NSSavePanel()
		panel.allowedContentTypes = [.zip]
		panel.canCreateDirectories = true
		panel.nameFieldStringValue = "\(model.overview?.name ?? "Budget").zip"
		panel.prompt = "Export"
		guard await panel.beginOnKeyWindow() == .OK, let url = panel.url else { return }
		await model.exportActualZip(to: url)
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
			message: \.message
		) { review in
			ConfirmButton("Save…") {
				Task { await ExportPanel.save(review.file, as: review.name, in: model) }
			}
			.accessibilityIdentifier("exportReview.save")
		}
	}
}
