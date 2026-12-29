import AppKit
import PDFKit
import Testing
import VeritasCore
import VeritasKit
@testable import VeritasMacUI

@MainActor
struct StatementPacketPDFTests {
	private func statements() async throws -> (StatementsModel, [StatementDocument]) {
		let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat())
		await workspace.reopen(document: StubLaunch.budgetDocument)
		let model = StatementsModel(workspace: workspace, today: "2026-11-09")
		await model.show(.incomeStatement)
		await model.choose(.quarter)
		await model.previous()
		return (model, try #require(await model.statementSet()))
	}

	private func pages(_ pdf: PDFDocument) -> [String] {
		(0..<pdf.pageCount).map { StatementsScreenshotTests.flattened(pdf.page(at: $0)?.string ?? "") }
	}

	@Test func prefaceCustomPageAndNotesPrintInThePacketsOrder() async throws {
		let (model, documents) = try await statements()
		var packet = StatementPacket.standard()
		let added = packet.addPreface()
		let preface = try #require(added)
		packet.setText("# Dear lender\n\nHere is **the year**.\n\n- one\n- two", ofPage: preface)
		let custom = packet.addCustomPage()
		packet.setTitle("Year in review", ofPage: custom)
		packet.setText("Groceries went down.", ofPage: custom)
		packet.movePages(fromOffsets: IndexSet(integer: packet.pages.count - 1), toOffset: 3)
		packet.setNote("Cash is held at two banks.", for: .balanceSheet)

		let pdf = try #require(PDFDocument(data: StatementPDF.data(documents, title: "Household", format: model.format, packet: packet, entity: "Household")))
		let text = pages(pdf)
		func first(_ marker: String) throws -> Int { try #require(text.firstIndex { $0.contains(marker) && !$0.hasPrefix("Financial statements") }) }
		let positions = [try first("Dear lender"), try first("Household Income statement"), try first("Household Statement of owner's equity"), try first("Year in review"), try first("Household Balance sheet"), try first("Household Cash flow statement")]
		#expect(positions == positions.sorted() && Set(positions).count == 6, "preface, income statement, equity, the custom page, balance sheet, cash flow")
		#expect(text[positions[0]].contains("the year") && text[positions[3]].contains("Groceries went down."))
		let notes = try #require(text.firstIndex { $0.contains("Cash is held at two banks.") })
		#expect(notes > positions[4] && notes < positions[5], "the note follows its statement")
		#expect(text[notes].contains("Notes") || text[notes - 1].contains("Notes"))
		let total = pdf.pageCount - 2
		#expect(text[1].contains("Page 1 of \(total)") && text[pdf.pageCount - 2].contains("Page \(total) of \(total)"))
	}

	@Test func aLongNoteRunsOntoPagesOfItsOwn() async throws {
		let (model, documents) = try await statements()
		var packet = StatementPacket(pages: [PacketPage(content: .statement(.cashFlow))])
		packet.setNote((1...120).map { "Paragraph \($0) of the notes, long enough to take its own line or two on the page." }.joined(separator: "\n\n"), for: .cashFlow)
		let pdf = try #require(PDFDocument(data: StatementPDF.data(documents, title: "Household", format: model.format, packet: packet)))
		let text = pages(pdf)
		#expect(pdf.pageCount > 4)
		#expect(text.joined(separator: " ").contains("Paragraph 120 of the notes"), "nothing is cut off")
		#expect(text[1].contains("Cash flow statement") && !text[2].contains("Cash flow statement"))
	}

	@Test func aRemovedStatementLeavesThePacket() async throws {
		let (model, documents) = try await statements()
		var packet = StatementPacket.standard()
		packet.remove(packet.pages.first { $0.content == .statement(.balanceSheet) }!.id)
		let pdf = try #require(PDFDocument(data: StatementPDF.data(documents, title: "Household", format: model.format, packet: packet)))
		#expect(!pages(pdf).contains { $0.contains("Net worth") && $0.contains("Total assets") })
	}

	@Test func aChartPageDrawsTheCardUnderItsTitle() async throws {
		let (model, documents) = try await statements()
		let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat())
		await workspace.reopen(document: StubLaunch.budgetDocument)
		let packetModel = StatementPacketModel(workspace: workspace, year: 2026, first: "2026-07-01", last: "2026-09-30", periodTitle: "Q3 2026")
		await packetModel.loadChoices()
		let sankey = try #require(packetModel.choices.first { $0.chart == .sankey })
		packetModel.add(chart: sankey.chart)
		if let card = packetModel.choices.first(where: { if case .dashboardCard = $0.chart { true } else { false } }) {
			packetModel.add(chart: card.chart)
		}
		let charts = await packetModel.chartContents()
		#expect(charts.count == packetModel.packet.pages.count - 4)
		let pdf = try #require(PDFDocument(data: StatementPDF.data(documents, title: "Household", format: model.format, packet: packetModel.packet, charts: charts)))
		#expect(pdf.pageCount >= 4 + charts.count + 2)
		#expect(pages(pdf).contains { $0.contains("Money flow") && $0.contains("Q3 2026") })
		let box = try #require(pdf.page(at: 1)?.bounds(for: .mediaBox))
		#expect(box.size == CGSize(width: 612, height: 792), "US Letter portrait throughout")
	}

	@Test func aChartPageForADeletedCardIsMarkedMissing() async throws {
		let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat())
		await workspace.reopen(document: StubLaunch.budgetDocument)
		let model = StatementPacketModel(workspace: workspace, year: 2026, first: "2026-07-01", last: "2026-09-30", periodTitle: "Q3 2026")
		model.add(chart: .dashboardCard(id: "gone", title: "Old card"))
		let page = try #require(model.packet.pages.last)
		#expect(!model.isMissing(page), "not known until the dashboard has been read")
		await model.loadChoices()
		#expect(model.isMissing(page))
		model.add(chart: .sankey)
		#expect(!model.isMissing(try #require(model.packet.pages.last)))
	}

	@Test func theSavedPacketComesBackForTheSameBudgetAndYear() async throws {
		let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat())
		await workspace.reopen(document: StubLaunch.budgetDocument)
		let first = StatementPacketModel(workspace: workspace, year: 2026, first: "2026-01-01", last: "2026-12-31", periodTitle: "2026")
		first.addPreface()
		first.packet.setNote("Kept.", for: .incomeStatement)
		let again = StatementPacketModel(workspace: workspace, year: 2026, first: "2026-01-01", last: "2026-12-31", periodTitle: "2026")
		#expect(again.packet == first.packet)
		let other = StatementPacketModel(workspace: workspace, year: 2025, first: "2025-01-01", last: "2025-12-31", periodTitle: "2025")
		#expect(other.packet == .standard() || other.packet.pages.map(\.content) == StatementPacket.standard().pages.map(\.content))
	}
}
