import AppKit
import PDFKit
import SwiftUI
import Testing
import VeritasCore
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// The Tax summary PDF (R-REP-8): the header, TAX-4's note, the conflict,
/// ST-10.3's brackets, TAX-8's limits, and TAX-5's footer on the back page.
@MainActor
struct TaxPDFTests {
	private func document() async throws -> TaxDocument {
		let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat())
		await workspace.reopen(document: StubLaunch.budgetDocument)
		let model = TaxSummaryModel(workspace: workspace, thisYear: 2026)
		await model.load()
		return try #require(model.document)
	}

	@Test func thePDFHasTheSummaryRowsAndLimits() async throws {
		let document = try await document()
		let pdf = try #require(PDFDocument(data: TaxPDF.data(document)))
		let text = try #require(pdf.string).split(whereSeparator: \.isWhitespace).joined(separator: " ")
		for expected in [
			"Household", "Tax summary", "Tax year 2026, in USD", "Summary", "Charitable giving", "130.00",
			"Business expenses", "\u{2212}15.00", "Refunds and reversals add up to more than what was counted.",
			"Needs a decision", "No total counts these, and each amount is shown as it was recorded.", "Tags name Medical and Education", "Known limits"
		] + TaxDocument.limits {
			#expect(text.contains(expected), "\(expected)")
		}
		for bucket in document.buckets {
			for row in bucket.rows {
				#expect(text.contains(row.amount), "\(bucket.name): \(row.id)")
			}
		}
		for (index, page) in pdf.reportPages.enumerated() {
			let text = try #require(page.string)
			#expect(!text.contains(TaxDocument.footer), "page \(index + 1) leaves the footer to the back page")
			#expect(text.contains("Household") && text.contains("Tax summary"), "page \(index + 1) has the header")
		}
		#expect(pdf.cover.contains("Tax summary") && pdf.cover.contains("Tax year 2026, in USD") && pdf.cover.contains("Household"))
		#expect(pdf.back.contains(TaxDocument.footer) && pdf.back.contains("Prepared with Veritas"))
		for banned in ["deductible", "taxable", "owed"] {
			#expect(!text.localizedCaseInsensitiveContains(banned))
		}
	}

	/// Enough W-2 rows that one meets the end of a page. Their notes wrap.
	private var wrappingNotes: TaxDocument {
		let wages = TaxBucketTotal(bucket: .w2Income, inflow: true, total: 412_000, count: 2, negative: true)
		let summary = TaxSummary(year: 2026, buckets: Array(repeating: wages, count: 24), detail: [], conflicts: 0, waitingInterest: [], offBudgetInterest: [], paidAddedInterest: false, summaryCsv: "", detailCsv: "")
		return TaxDocument(summary: summary, entity: "Home", currencyCode: "USD", format: MoneyFormat())
	}

	@Test func aNoteWrapsInsideTheMarginsAndStaysWithItsRow() throws {
		let document = wrappingNotes
		let pdf = try #require(PDFDocument(data: TaxPDF.data(document)))
		#expect(pdf.reportPages.count > 1)
		let words = TaxBuckets.takeHomeNote.split(separator: " ")
		let (beginning, ending) = (words.prefix(3).joined(separator: " "), try #require(words.last.map(String.init)))
		var rows = 0
		for (index, page) in pdf.reportPages.enumerated() {
			let text = try #require(page.string)
			let edges = TaxPDF.side - 1...TaxPDF.width - TaxPDF.side + 1
			for at in 0..<page.numberOfCharacters {
				let character = page.characterBounds(at: at)
				guard character.width > 0 else { continue }
				#expect(edges.contains(character.minX) && edges.contains(character.maxX), "page \(index + 1), character \(at)")
			}
			let begun = text.components(separatedBy: beginning).count - 1
			#expect(text.components(separatedBy: ending).count - 1 == begun, "page \(index + 1) has each note whole")
			let ends = pdf.findString(ending).filter { $0.pages.first == page }.map { $0.bounds(for: page).minY }
			#expect(ends.allSatisfy { $0 > TaxPDF.bottom }, "page \(index + 1) leaves its bottom margin clear")
			rows += begun
		}
		#expect(rows == document.buckets.count)
	}

	@Test func eachPageAsAnImage() async throws {
		try write(try await document(), to: "tax-pdf")
		try write(wrappingNotes, to: "tax-pdf-notes")
	}

	private func write(_ document: TaxDocument, to name: String) throws {
		let pdf = try #require(PDFDocument(data: TaxPDF.data(document)))
		let output = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../../../../target/screenshots/tax").standardizedFileURL
		try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
		for index in 0..<pdf.pageCount {
			let page = try #require(pdf.page(at: index))
			let image = page.thumbnail(of: CGSize(width: 1224, height: 1584), for: .mediaBox)
			let png = try #require(image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:))?.representation(using: .png, properties: [:]))
			try png.write(to: output.appending(path: "\(name)-page-\(index + 1).png"))
		}
	}

	@Test func categoryLabelsKeepTheirBrackets() throws {
		let labels = ReportLabels(hidden: true, archived: false, deleted: true, closedGoal: false, needsReview: false)
		let summary = TaxSummary(
			year: 2026,
			buckets: [TaxBucketTotal(bucket: .medical, inflow: false, total: 4_500, count: 1, negative: false)],
			detail: [TaxDetailRow(transactionId: "doctor", parentId: nil, date: "2026-02-11", bucket: .medical, fromTag: false, amount: -4_500, counted: 4_500, category: "Old Gym", accountName: "Checking", payee: "Clinic", categoryLabels: labels, notes: "", conflicting: [])],
			conflicts: 0, waitingInterest: [], offBudgetInterest: [], paidAddedInterest: false, summaryCsv: "", detailCsv: ""
		)
		let document = TaxDocument(summary: summary, entity: "Home", currencyCode: nil, format: MoneyFormat())
		let text = try #require(PDFDocument(data: TaxPDF.data(document))?.string)
		#expect(text.contains("(deleted) Old Gym (hidden)"))
		#expect(text.contains("Clinic"))
	}

	@Test func manyRowsRunOntoNumberedPages() throws {
		let rows = (1...120).map { index in
			TaxDetailRow(transactionId: "row-\(index)", parentId: nil, date: "2026-03-01", bucket: .charitable, fromTag: false, amount: -100, counted: 100, category: "Donations", accountName: "Checking", payee: "Payee \(index)", categoryLabels: nil, notes: "", conflicting: [])
		}
		let summary = TaxSummary(year: 2026, buckets: [TaxBucketTotal(bucket: .charitable, inflow: false, total: 12_000, count: 120, negative: false)], detail: rows, conflicts: 0, waitingInterest: [], offBudgetInterest: [], paidAddedInterest: false, summaryCsv: "", detailCsv: "")
		let document = TaxDocument(summary: summary, entity: "Home", currencyCode: "USD", format: MoneyFormat())
		let pdf = try #require(PDFDocument(data: TaxPDF.data(document)))
		let pages = pdf.reportPages
		#expect(pages.count > 1)
		let text = try #require(pdf.string)
		for index in 1...120 {
			#expect(text.contains("Payee \(index)"), "every row, once")
		}
		for (index, page) in pages.enumerated() {
			let page = try #require(page.string)
			#expect(page.contains("Page \(index + 1) of \(pages.count)"))
			#expect(page.contains("Amount"), "page \(index + 1) has the column header")
			if index > 0 {
				#expect(page.contains("Charitable giving, continued"), "page \(index + 1) names the table it continues")
			}
		}
	}

	@Test func anEmptyYearSaysSo() throws {
		let summary = TaxSummary(year: 2024, buckets: [], detail: [], conflicts: 0, waitingInterest: [], offBudgetInterest: [], paidAddedInterest: false, summaryCsv: "", detailCsv: "")
		let text = try #require(PDFDocument(data: TaxPDF.data(TaxDocument(summary: summary, entity: "Home", currencyCode: nil, format: MoneyFormat())))?.string)
		#expect(text.contains("Nothing in a tax bucket in 2024"))
		#expect(text.contains(TaxDocument.footer))
	}
}
