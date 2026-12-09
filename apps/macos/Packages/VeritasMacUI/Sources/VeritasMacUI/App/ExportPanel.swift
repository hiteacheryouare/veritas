import AppKit
import UniformTypeIdentifiers
import VeritasCore
import VeritasKit

@MainActor
enum ExportPanel {
	static func saveJSON(for model: WorkspaceModel) async {
		await save(model, name: "\(model.overview?.name ?? "Budget").json", type: .json) { try await $0.exportJson() }
	}

	static func saveCSV(for model: WorkspaceModel) async {
		await save(model, name: "\(model.overview?.name ?? "Budget") CSV.zip", type: .zip) { try await $0.exportCsv() }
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

	static func reviewMessage(for file: ExportedFile) -> String {
		file.losses.joined(separator: "\n\n")
	}

	/// XPR-2: what the file leaves out is shown before the user picks where it goes.
	private static func review(_ file: ExportedFile, suggesting name: String, in model: WorkspaceModel) async {
		if !file.losses.isEmpty {
			let alert = NSAlert()
			alert.messageText = "Before you save \(name)"
			alert.informativeText = reviewMessage(for: file)
			alert.addButton(withTitle: "Save…")
			alert.addButton(withTitle: "Cancel")
			guard alert.runModal() == .alertFirstButtonReturn else { return }
		}
		let panel = NSSavePanel()
		let type = UTType(filenameExtension: URL(filePath: name).pathExtension) ?? .data
		panel.allowedContentTypes = [type]
		panel.canCreateDirectories = true
		panel.nameFieldStringValue = name
		panel.prompt = "Export"
		guard await panel.beginOnKeyWindow() == .OK, let url = panel.url else { return }
		model.write(file, to: url)
	}

	private static func save(_ model: WorkspaceModel, name: String, type: UTType, _ write: @Sendable (any BudgetSession) async throws -> ExportedFile) async {
		let panel = NSSavePanel()
		panel.allowedContentTypes = [type]
		panel.canCreateDirectories = true
		panel.nameFieldStringValue = name
		panel.prompt = "Export"
		guard await panel.beginOnKeyWindow() == .OK, let url = panel.url else { return }
		await model.export(write, to: url)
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
