import AppKit
import PDFKit
import SwiftUI
import Testing
import VeritasCore
import VeritasDesign
@testable import VeritasKit
@testable import VeritasMacUI

/// A PDF drawn a page at a time is the one drawn in one go, and stopping it saves nothing.
@MainActor
struct PagedPDFTests {
	private func workspace() async -> WorkspaceModel {
		let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat())
		await workspace.reopen(document: StubLaunch.budgetDocument)
		return workspace
	}

	private func tax() async throws -> TaxDocument {
		let model = TaxSummaryModel(workspace: await workspace(), thisYear: 2026)
		await model.load()
		return try #require(model.document)
	}

	private func picture(_ page: PDFPage?) throws -> Data {
		try #require(page?.thumbnail(of: CGSize(width: 306, height: 396), for: .mediaBox).tiffRepresentation)
	}

	private func samePages(_ whole: Data?, _ paged: PagedPDF) async throws {
		let meter = WorkMeter()
		let (drawnWhole, drawnPaged) = (try #require(whole), try #require(try await paged.data(on: meter)))
		let (one, other) = (try #require(PDFDocument(data: drawnWhole)), try #require(PDFDocument(data: drawnPaged)))
		#expect(one.pageCount == other.pageCount && one.pageCount == paged.pages.count)
		#expect(one.string == other.string)
		for index in 0..<one.pageCount {
			#expect(try picture(one.page(at: index)) == picture(other.page(at: index)), "page \(index + 1)")
		}
		#expect(meter.amount == WorkAmount(done: UInt64(paged.pages.count), total: UInt64(paged.pages.count)))
	}

	@Test func theTaxPagesAreTheSame() async throws {
		let document = try await tax()
		try await samePages(TaxPDF.data(document), TaxPDF.pages(document))
	}

	@Test func theStatementPagesAreTheSame() async throws {
		let model = StatementsModel(workspace: await workspace(), today: "2026-11-09")
		await model.show(.incomeStatement)
		let documents = try #require(await model.statementSet())
		try await samePages(StatementPDF.data(documents, title: "Household", format: model.format), StatementPDF.pages(documents, title: "Household", format: model.format))
	}

	@Test func theWrappedPagesAreTheSame() async throws {
		let model = WrappedModel(workspace: await workspace(), year: 2026, today: "2026-12-05")
		await model.load()
		let story = try #require(model.story)
		try await samePages(WrappedExport.pdf(story.moments, credit: story.credit), WrappedExport.pages(story.moments, credit: story.credit))
	}

	@Test func theWindowAnswersBetweenPages() async throws {
		let size = CGSize(width: 100, height: 100)
		var turns = 0
		let timer = Timer(timeInterval: 0.001, repeats: true) { _ in MainActor.assumeIsolated { turns += 1 } }
		RunLoop.main.add(timer, forMode: .common)
		defer { timer.invalidate() }
		let page: PagedPDF.Page = { context in
			context.beginPDFPage(nil)
			Thread.sleep(forTimeInterval: 0.01)
			context.endPDFPage()
		}
		_ = try await PagedPDF(size: size, pages: Array(repeating: page, count: 20)).data(on: WorkMeter())
		#expect(turns >= 10, "the run loop turned \(turns) times over 20 pages")
	}

	@Test func stoppingPartWaySavesNothing() async throws {
		let workspace = await workspace()
		let folder = URL.temporaryDirectory.appending(path: "paged-\(UUID().uuidString)", directoryHint: .isDirectory)
		try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
		defer { try? FileManager.default.removeItem(at: folder) }
		let file = folder.appending(path: "Tax.pdf")
		var drawn = 0
		let page: PagedPDF.Page = { context in
			context.beginPDFPage(nil)
			context.endPDFPage()
			drawn += 1
			if drawn == 3 { workspace.working.jobs.first?.cancel() }
		}
		let pages = PagedPDF(size: CGSize(width: 100, height: 100), pages: Array(repeating: page, count: 10))
		await PDFSaving.save(to: file, sealed: .init(budget: "Home", year: "2026"), workspace: workspace, failure: "Couldn't") { pages }
		#expect(drawn == 3)
		#expect(try FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false)).isEmpty)
		#expect(workspace.alert == nil && workspace.working.shown.allSatisfy { $0.saved == nil })

		drawn = 3
		await PDFSaving.save(to: file, sealed: .init(budget: "Home", year: "2026"), workspace: workspace, failure: "Couldn't") { pages }
		let saved = try #require(workspace.working.shown.first?.saved)
		#expect(saved.file == file && saved.page?.picture != nil && saved.page?.year == "2026")
		#expect(PDFDocument(url: file)?.pageCount == 10)
	}
}
