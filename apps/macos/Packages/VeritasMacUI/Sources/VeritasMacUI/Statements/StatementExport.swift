import AppKit
import UniformTypeIdentifiers
import VeritasKit

/// Saves a statement as a PDF where the user picks. The sandbox grants the
/// chosen file through the panel (user-selected read-write).
@MainActor
enum StatementExport {
	/// One statement, with the notes kept for its year.
	static func run(_ document: StatementDocument, period: String, year: Int, format: MoneyFormat, workspace: WorkspaceModel) async {
		let packet = StatementPacket(pages: [PacketPage(content: .statement(document.kind))], notes: workspace.statementPacket(year: year)?.notes ?? [:])
		await save(named: document.fileName(period: period), workspace: workspace) {
			StatementPDF.data([document], title: "\(document.entity) \(document.title)", format: format, packet: packet)
		}
	}

	/// The four statements for the chosen months, read when the user picks the file.
	static func runSet(_ model: StatementsModel, workspace: WorkspaceModel) async {
		guard let name = model.setFileName else { return }
		var packet = StatementPacket.standard()
		packet.notes = workspace.statementPacket(year: model.packetYear)?.notes ?? [:]
		await save(named: name, workspace: workspace) {
			guard let documents = await model.statementSet() else { return nil }
			return StatementPDF.data(documents, title: String(name.dropLast(4)), format: model.format, packet: packet)
		}
	}

	/// The packet as laid out in its sheet.
	static func runPacket(_ model: StatementsModel, packet: StatementPacketModel, workspace: WorkspaceModel) async {
		guard let name = model.setFileName else { return }
		await save(named: name, workspace: workspace) {
			guard let documents = await model.statementSet() else { return nil }
			let charts = await packet.chartContents()
			return StatementPDF.data(documents, title: String(name.dropLast(4)), format: model.format, packet: packet.packet, charts: charts, entity: model.entity?.name)
		}
	}

	static func save(named name: String, workspace: WorkspaceModel, data: () async -> Data?) async {
		let panel = NSSavePanel()
		panel.allowedContentTypes = [.pdf]
		panel.canCreateDirectories = true
		panel.nameFieldStringValue = name
		panel.prompt = "Export"
		guard await panel.beginOnKeyWindow() == .OK, let url = panel.url, let pdf = await data() else { return }
		do {
			try pdf.write(to: url, options: .atomic)
		} catch {
			workspace.alert = ErrorAlert(title: "Couldn't save the PDF", message: "\(error.localizedDescription) Try again, or choose another folder.")
		}
	}
}
