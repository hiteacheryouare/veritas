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

	private static func save(_ model: WorkspaceModel, name: String, type: UTType, _ write: @Sendable (any BudgetSession) async throws -> ExportedFile) async {
		let panel = NSSavePanel()
		panel.allowedContentTypes = [type]
		panel.canCreateDirectories = true
		panel.nameFieldStringValue = name
		panel.prompt = "Export"
		guard await panel.begin() == .OK, let url = panel.url else { return }
		await model.export(write, to: url)
	}

	static func run(for model: WorkspaceModel) async {
		let panel = NSSavePanel()
		panel.allowedContentTypes = [.zip]
		panel.canCreateDirectories = true
		panel.nameFieldStringValue = "\(model.overview?.name ?? "Budget").zip"
		panel.prompt = "Export"
		guard await panel.begin() == .OK, let url = panel.url else { return }
		await model.exportActualZip(to: url)
	}
}
