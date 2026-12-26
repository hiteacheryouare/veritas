import AppKit
import PDFKit
import Testing
import VeritasCore
import VeritasKit
@testable import VeritasMacUI

/// The statement packet (ST-3.1) exported from fixtures/synthetic/all-features
/// through the real core, read back from the PDF the way a reader sees it.
@MainActor
struct StatementPacketOnRealBudgetTests {
	static let today = "2026-11-16"
	static let mainPage = "48f79e8a-0a29-4f3c-a7a3-9c04110766ad"
	static let spending2025 = "packet-spending-2025"

	/// A summary card over a fixed year of spending, so its figure is negative whatever today is.
	static let spendingCard = "INSERT INTO dashboard (id, type, width, height, x, y, meta, tombstone, dashboard_page_id) VALUES ('\(spending2025)', 'summary-card', 3, 2, 0, 20, "
		+ #"'{"name":"Spending in 2025","content":"{\"type\":\"sum\"}","timeFrame":{"start":"2025-01-01","end":"2025-12-31","mode":"static"},"conditions":[{"field":"amount","op":"lt","value":0},{"field":"transfer","op":"is","value":false}],"conditionsOp":"and"}', "#
		+ "0, '\(mainPage)')"

	@Test func aFullPacketPrintsTheCoresStatementsWithNotesChartsAndOneFootnote() async throws {
		try await withBudget(inserting: Self.spendingCard) { workspace in
			let model = StatementsModel(workspace: workspace, today: Self.today)
			await model.show(.incomeStatement)
			await model.choose(.year)
			await model.previous()
			#expect(model.packetYear == 2025)
			let documents = try #require(await model.statementSet())
			let entity = try #require(model.entity?.name)

			let packetModel = StatementPacketModel(workspace: workspace, year: model.packetYear, first: model.setFirstDay, last: model.effectiveEnd, periodTitle: model.setPeriodTitle)
			packetModel.addPreface()
			let preface = try #require(packetModel.packet.pages.first?.id)
			packetModel.packet.setText("# To the lender\n\nOur household year.", ofPage: preface)
			let notes: [StatementKind: String] = [
				.incomeStatement: "Income note: salary rose in March.",
				.ownersEquity: "Equity note: the brokerage was revalued.",
				.balanceSheet: "Balance note: cash is held at two banks.",
				.cashFlow: "Cash note: the car loan is paid monthly."
			]
			for (kind, text) in notes { packetModel.packet.setNote(text, for: kind) }
			await packetModel.loadChoices()
			packetModel.add(chart: .sankey)
			let card = try #require(packetModel.choices.first { $0.chart == .dashboardCard(id: Self.spending2025, title: "Spending in 2025") })
			packetModel.add(chart: card.chart)
			let charts = await packetModel.chartContents()
			#expect(charts.count == 2, "both chart pages have figures")

			let data = StatementPDF.data(documents, title: "Packet", format: model.format, packet: packetModel.packet, charts: charts, entity: entity)
			let pdf = try #require(PDFDocument(data: data))
			let pages = Self.pages(pdf)
			let footnote = StatementsScreenshotTests.flattened(StatementDocument.footnote)

			#expect(pages.joined(separator: " ").components(separatedBy: footnote).count - 1 == 1, "the footnote is printed once")
			#expect(pages.dropLast().allSatisfy { !$0.contains("to show what such a statement would look like") }, "and nowhere before the back page, not even in part")
			#expect(try #require(pages.last).contains("\(StatementDocument.footnoteMark) \(footnote)"), "on the back page")
			#expect(pages[0].contains("Financial statements") && pages[0].contains(entity))

			let starts = try documents.map { document in
				try #require(pages.indices.dropFirst().first { pages[$0].contains("\(entity) \(document.title)\(StatementDocument.footnoteMark)") }, "\(document.title) has its own page with the mark")
			}
			#expect(starts == starts.sorted(), "the statements keep the packet's order")
			for (index, document) in documents.enumerated() {
				let end = index + 1 < starts.count ? starts[index + 1] : pages.count - 1
				let span = pages[starts[index]..<end].joined(separator: " ")
				for line in document.lines {
					#expect(span.contains(line.title), "\(document.title): \(line.title)")
					if let amount = line.amount {
						#expect(span.contains(model.format.statement(amount)), "\(document.title): \(line.title) \(model.format.statement(amount))")
					}
				}
				let note = try #require(notes[document.kind])
				#expect(span.contains("Notes \(note)"), "\(document.title): its note under the heading Notes")
				#expect(!span.contains("Notes to") && !span.lowercased().contains("disclosure"))
			}

			let netWorth = try #require(documents.first { $0.kind == .balanceSheet }?.lines.last)
			let closing = try #require(documents.first { $0.kind == .ownersEquity }?.lines.last)
			#expect(netWorth.title == "Net worth" && closing.title == "Closing equity" && closing.amount == netWorth.amount, "ST-3 check 3 as printed")

			let sankeyPage = try #require(pages.firstIndex { $0.contains("Where the income went") && !$0.hasPrefix("Financial statements") })
			#expect(pages[sankeyPage].contains("2025"), "the chart's own period")
			let cardPage = try #require(pages.firstIndex { $0.contains("Spending in 2025") })
			let figure = try #require(charts.values.compactMap { content -> SummaryCardFigure? in
				if case .card(let card) = content { card.summaryFigure } else { nil }
			}.first)
			guard case .money(let spent) = figure else {
				Issue.record("the spending card's figure is money: \(figure)")
				return
			}
			#expect(spent < 0, "the fixture spent money in 2025")
			#expect(pages[cardPage].contains("−"), "a negative card figure keeps its true minus: \(pages[cardPage])")
			for page in [sankeyPage, cardPage] {
				#expect(pages[page].range(of: #"\(\$?[0-9][0-9,]*(\.[0-9]+)?\)"#, options: .regularExpression) == nil, "no parentheses on a chart page: \(pages[page])")
			}

			let inner = pdf.pageCount - 2
			for index in 1...inner where !pages[index].contains("Page \(index) of \(inner)") {
				Issue.record("page \(index) is numbered as Page \(index) of \(inner): \(pages[index].suffix(40))")
			}
		}
	}

	@Test func aPacketWithNoStatementHasTheBareCoverAndStillEndsOnTheFootnote() async throws {
		try await withBudget(inserting: "SELECT 1") { workspace in
			let model = StatementsModel(workspace: workspace, today: Self.today)
			await model.show(.incomeStatement)
			await model.choose(.quarter)
			await model.previous()
			let documents = try #require(await model.statementSet())
			let entity = try #require(model.entity?.name)
			var packet = StatementPacket(pages: [PacketPage(content: .chart(.sankey))])
			let custom = packet.addCustomPage()
			packet.setTitle("Our plan", ofPage: custom)
			packet.setText("Pay off the car.", ofPage: custom)
			packet.setNote("Not printed without its statement.", for: .balanceSheet)
			let packetModel = StatementPacketModel(workspace: workspace, year: model.packetYear, first: model.setFirstDay, last: model.effectiveEnd, periodTitle: model.setPeriodTitle)
			packetModel.packet = packet
			let charts = await packetModel.chartContents()

			let pdf = try #require(PDFDocument(data: StatementPDF.data(documents, title: "Packet", format: model.format, packet: packet, charts: charts, entity: entity)))
			let pages = Self.pages(pdf)
			#expect(pdf.pageCount == 4, "cover, the chart, the custom page and the back page")
			let cover = pages[0].replacingOccurrences(of: entity, with: "")
			#expect(pages[0].contains("Financial statements") && pages[0].contains(entity))
			#expect(!cover.contains(StatementDocument.footnoteMark) && cover.rangeOfCharacter(from: .decimalDigits) == nil, "no period and no asterisk on the cover: \(pages[0])")
			#expect(!pages.dropLast().contains { $0.contains(StatementDocument.footnoteMark) })
			let footnote = StatementsScreenshotTests.flattened(StatementDocument.footnote)
			#expect(pages[3].contains("\(StatementDocument.footnoteMark) \(footnote)"), "a chart-only packet still ends on the footnote")
			#expect(pages.joined(separator: " ").components(separatedBy: footnote).count - 1 == 1)
			#expect(!pages.contains { $0.contains("Not printed without its statement.") })
		}
	}

	@Test func notesFollowTheStatementAndItsUnexplainedNotice() async throws {
		try await withBudget(inserting: "SELECT 1") { workspace in
			let model = StatementsModel(workspace: workspace, today: Self.today)
			await model.show(.ownersEquity)
			await model.choose(.year)
			await model.previous()
			let real = try #require(model.document)
			#expect(real.unexplained == nil, "the fixture's equity closes")
			let gap = StatementDocument(kind: .ownersEquity, entity: real.entity, basis: real.basis, lines: real.lines, unexplained: 1000)
			var packet = StatementPacket(pages: [PacketPage(content: .statement(.ownersEquity))])
			packet.setNote("The brokerage statement arrived late.", for: .ownersEquity)

			let pdf = try #require(PDFDocument(data: StatementPDF.data([gap], title: "Equity", format: model.format, packet: packet)))
			let expected = try #require(gap.notice(format: model.format))
			#expect(expected.hasSuffix("10.00 short of closing equity. Choose Budget › Check Budget for Problems… to find the transactions behind the gap."), "\(expected)")
			let page = try #require(pdf.page(at: pdf.pageCount - 2), "the statement fits one page")
			#expect(pdf.pageCount == 3)
			func box(_ text: String) throws -> CGRect {
				let found = pdf.findString(text, withOptions: []).filter { $0.pages.contains(page) }
				return try #require(found.first, "\(text) is on the statement's page").bounds(for: page)
			}
			let closing = try box("Closing equity")
			let notice = try box("short of closing equity")
			let heading = try box("Notes")
			let note = try box("The brokerage statement arrived late.")
			#expect(closing.minY > notice.maxY, "the notice sits below the last line: \(closing) \(notice)")
			#expect(notice.minY > heading.maxY, "the notes start below the notice: \(notice) \(heading)")
			#expect(heading.minY > note.maxY, "the note sits under its heading")
		}
	}

	@Test func notesAreKeptPerYearOnThisMacAndNeverWrittenToTheBudget() async throws {
		let suite = "veritas-packet-\(UUID().uuidString)"
		let defaults = try #require(UserDefaults(suiteName: suite))
		defer { defaults.removePersistentDomain(forName: suite) }
		let marker = "packet-note-\(UUID().uuidString)"
		try await withBudget(inserting: Self.spendingCard, settings: BookmarkedBudgetSettings(defaults: defaults)) { workspace in
			let directory = try #require(workspace.overview?.document)
			let model = StatementsModel(workspace: workspace, today: Self.today)
			await model.show(.incomeStatement)
			await model.setCustom(first: Month(year: 2025, month: 12), last: Month(year: 2026, month: 2))
			#expect(model.packetYear == 2026, "a December to February export keys by the year it ends in")
			let packetModel = StatementPacketModel(workspace: workspace, year: model.packetYear, first: model.setFirstDay, last: model.effectiveEnd, periodTitle: model.setPeriodTitle)
			packetModel.addPreface()
			packetModel.add(chart: .sankey)
			packetModel.add(chart: .dashboardCard(id: Self.spending2025, title: "Spending in 2025"))
			packetModel.packet.setNote(marker, for: .balanceSheet)

			await model.choose(.year)
			#expect(model.packetYear == 2026 && model.effectiveEnd == Self.today, "the year so far ends today")
			let again = StatementPacketModel(workspace: workspace, year: model.packetYear, first: model.setFirstDay, last: model.effectiveEnd, periodTitle: model.setPeriodTitle)
			#expect(again.packet == packetModel.packet, "every export ending in 2026 shares the layout and notes")

			await model.show(.balanceSheet)
			await model.setAsOf("2026-03-31")
			#expect(model.statementYear == 2026)
			#expect(workspace.statementPacket(year: model.statementYear)?.note(.balanceSheet) == marker, "a single balance sheet as of 2026 prints the note")
			await model.setAsOf("2025-12-31")
			#expect(model.statementYear == 2025)
			#expect(workspace.statementPacket(year: model.statementYear) == nil, "2025 has its own, empty packet")

			await workspace.closeBudget()
			let saved = try #require(BookmarkedBudgetSettings(defaults: defaults).statementPacket(for: directory, year: 2026), "kept after the budget closes")
			#expect(saved == packetModel.packet, "the chart pages and notes survive the saved form")
			let scratch = directory.deletingLastPathComponent().deletingLastPathComponent()
			let files = try #require(FileManager.default.enumerator(at: scratch, includingPropertiesForKeys: [.isRegularFileKey]))
				.compactMap { $0 as? URL }
				.filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
			#expect(files.contains { $0.lastPathComponent == "db.sqlite" && $0.pathComponents.dropLast(2).last == "WorkingCopies" }, "the scan covered the working copy")
			#expect(files.contains { $0.pathExtension == "veritas" })
			for file in files {
				let bytes = try Data(contentsOf: file)
				#expect(bytes.range(of: Data(marker.utf8)) == nil, "\(file.lastPathComponent) holds no packet text")
			}
		}
	}

	/// VT-37: the balance sheet's own caption prints, and VAL-5.7's footnote never does, with an asset overdue today.
	@Test func theBalanceSheetPrintsItsUpdatedCaptionAndNeverThePastUpdateFootnote() async throws {
		try await withBudget(inserting: "SELECT 1") { workspace in
			let brokerage = "3128ef6e-0073-4914-b33a-9808cc093fa4"
			let values = AssetValuesModel(workspace: workspace, accountID: brokerage, today: { Self.today })
			await values.load()
			await values.setCadence(.monthly)
			let editor = values.editor()
			editor.date = try #require(CivilDate.date("2026-09-30"))
			editor.amount.type("5000")
			try #require(await editor.save())
			await values.load()
			#expect(values.status?.overdue == true, "monthly from Sep 30 is overdue on \(Self.today)")

			let model = StatementsModel(workspace: workspace, today: Self.today)
			await model.show(.balanceSheet)
			let documents = try #require(await model.statementSet())
			let sheet = try #require(documents.first { $0.kind == .balanceSheet })
			#expect(sheet.basis.hasPrefix("As of November 16, 2026"))
			#expect(sheet.lines.contains { $0.id == "account.\(brokerage)" && $0.caption == "Updated Sep 30" })

			let entity = try #require(model.entity?.name)
			let pdf = try #require(PDFDocument(data: StatementPDF.data(documents, title: "Statements", format: model.format, entity: entity)))
			let printed = Self.pages(pdf).joined(separator: " ")
			#expect(printed.contains("Updated Sep 30"), "VAL-5.3: the caption prints")
			#expect(!printed.contains("past its update date") && !printed.contains("past their update date"), "VAL-5.7: the footnote is screen only")
		}
	}

	private static func pages(_ pdf: PDFDocument) -> [String] {
		(0..<pdf.pageCount).map { StatementsScreenshotTests.flattened(pdf.page(at: $0)?.string ?? "") }
	}

	/// Opens all-features with `sql` applied to its file first, and keeps the
	/// scratch folder until `body` and the close are done.
	private func withBudget(inserting sql: String, settings: LocalBudgetSettings = InMemoryBudgetSettings(), _ body: (WorkspaceModel) async throws -> Void) async throws {
		let budgets = URL.temporaryDirectory.appending(path: "veritas-real-\(UUID().uuidString)", directoryHint: .isDirectory)
		defer { try? FileManager.default.removeItem(at: budgets) }
		let (library, panels) = RealBudgets.library(in: budgets)
		let workspace = WorkspaceModel(library: library, localSettings: settings, format: MoneyFormat(), panels: panels)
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
