import PDFKit
import Testing
@testable import VeritasMacUI

extension PDFDocument {
	/// The report's own pages, between the cover and the back page.
	var reportPages: [PDFPage] {
		pageCount > 2 ? (1..<(pageCount - 1)).compactMap { page(at: $0) } : []
	}

	var cover: String { page(at: 0)?.string ?? "" }
	var back: String { page(at: pageCount - 1)?.string ?? "" }
}

/// The cover and back page every exported report PDF carries (R-REP-7, R-REP-8).
@MainActor
struct ReportCoverTests {
	@Test func aCoverAndBackPageSayWhatTheReportIsAndWhenItWasMade() throws {
		let exported = try #require(Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 11, day: 30)))
		let cover = ReportCover(report: "Balance sheet", period: "As of September 30, 2026, in USD", budget: "Household", footnote: "* Not advice.", exported: exported)
		let data = NSMutableData()
		var box = CGRect(x: 0, y: 0, width: PaperMetrics.width, height: PaperMetrics.height)
		let consumer = try #require(CGDataConsumer(data: data as CFMutableData))
		let context = try #require(CGContext(consumer: consumer, mediaBox: &box, nil))
		ReportCoverPages.drawCover(cover, in: context, size: box.size)
		ReportCoverPages.drawBackPage(cover, in: context, size: box.size)
		context.closePDF()
		let pdf = try #require(PDFDocument(data: data as Data))
		#expect(pdf.pageCount == 2)
		for expected in ["Balance sheet", "As of September 30, 2026, in USD", "Household"] {
			#expect(pdf.cover.contains(expected), "\(expected)")
		}
		#expect(!pdf.cover.contains("Not advice"), "the legal line is on the back page only")
		for expected in ["Prepared with Veritas", cover.exportedDay, "Household", "* Not advice."] {
			#expect(pdf.back.contains(expected), "\(expected)")
		}
		#expect(pdf.page(at: 0)?.bounds(for: .mediaBox).size == box.size, "the cover is the report's own page size")
	}
}
