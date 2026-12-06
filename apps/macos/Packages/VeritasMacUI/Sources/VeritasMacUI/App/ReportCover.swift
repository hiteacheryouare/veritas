import AppKit
import SwiftUI
import VeritasDesign
import VeritasKit

/// What an exported report's cover and back page say (R-REP-7, R-REP-8).
struct ReportCover {
	/// "Balance sheet", "Tax summary".
	let report: String
	/// The period or as-of date, one line per statement in a set.
	let period: String
	let budget: String
	/// The legal line the report carries, printed once on the back page.
	let footnote: String?
	var exported = AppClock.shared.now

	var exportedDay: String {
		exported.formatted(date: .long, time: .omitted)
	}
}

/// The cover that opens and the back page that closes every exported report
/// PDF, drawn as vectors on the report's own page size so their text stays
/// selectable. Paper is always light, as the statements are.
@MainActor
enum ReportCoverPages {
	static func drawCover(_ cover: ReportCover, in context: CGContext, size: CGSize) {
		draw(ReportCoverPage(cover: cover), in: context, size: size)
	}

	static func drawBackPage(_ cover: ReportCover, in context: CGContext, size: CGSize) {
		draw(ReportBackPage(cover: cover), in: context, size: size)
	}

	private static func draw(_ page: some View, in context: CGContext, size: CGSize) {
		let content = page
			.frame(width: size.width, height: size.height)
			.background(.surfacePaper)
			.environment(\.colorScheme, .light)
		ImageRenderer(content: content).render { _, draw in
			context.beginPDFPage(nil)
			draw(context)
			context.endPDFPage()
		}
	}

	static let side: CGFloat = 54
	static let band: CGFloat = 216
	static var ink: Color { Color(rgba: ColorToken.textPaper.light) }
	static var secondary: Color { ink.opacity(PaperMetrics.secondaryOpacity) }
	static var brand: Color { Color(rgba: ColorToken.brand.light) }
}

/// A brand band with the lockup, then the report's name, period and budget.
private struct ReportCoverPage: View {
	let cover: ReportCover

	var body: some View {
		VStack(alignment: .leading, spacing: 0) {
			VeritasLockup(capHeight: 20)
				.foregroundStyle(Color(rgba: ColorToken.textOnBrand.light))
				.padding(ReportCoverPages.side)
				.frame(maxWidth: .infinity, minHeight: ReportCoverPages.band, alignment: .bottomLeading)
				.background(ReportCoverPages.brand)
			VStack(alignment: .leading, spacing: 10) {
				Text(cover.report)
					.font(.system(size: 34, weight: .semibold, design: .serif))
					.foregroundStyle(ReportCoverPages.ink)
				Text(cover.period)
					.font(.system(size: 15))
					.foregroundStyle(ReportCoverPages.ink)
				Text(cover.budget)
					.font(.system(size: 15))
					.foregroundStyle(ReportCoverPages.secondary)
			}
			.padding(.horizontal, ReportCoverPages.side)
			.padding(.top, 48)
			Spacer()
		}
	}
}

/// A large mark, who prepared it and when, and the report's legal line.
private struct ReportBackPage: View {
	let cover: ReportCover

	var body: some View {
		VStack(spacing: 0) {
			Spacer()
			VeritasStackedLockup(capHeight: 40)
				.foregroundStyle(ReportCoverPages.brand)
			VStack(spacing: 6) {
				Text("Prepared with Veritas")
					.font(.system(size: 15, weight: .semibold))
					.foregroundStyle(ReportCoverPages.ink)
				Text(cover.exportedDay)
				Text(cover.budget)
			}
			.font(.system(size: 12))
			.foregroundStyle(ReportCoverPages.secondary)
			.padding(.top, 36)
			Spacer()
			if let footnote = cover.footnote {
				Text(footnote)
					.font(.system(size: PaperMetrics.footnoteSize))
					.foregroundStyle(ReportCoverPages.secondary)
					.multilineTextAlignment(.leading)
					.frame(maxWidth: .infinity, alignment: .leading)
					.fixedSize(horizontal: false, vertical: true)
					.padding(.horizontal, ReportCoverPages.side)
					.padding(.bottom, PaperMetrics.bottom)
			}
		}
	}
}
