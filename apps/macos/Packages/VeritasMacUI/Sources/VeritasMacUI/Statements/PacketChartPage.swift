import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// A report or dashboard chart as a packet page: its title and period over the
/// chart as the screen draws it, on the same margins as the statements.
@MainActor
enum PacketChartPage {
	static func draw(_ content: PacketChartContent, format: MoneyFormat, number: String?, in context: CGContext, size: CGSize) {
		let page = PacketChartPageView(content: content, format: format, number: number)
			.frame(width: size.width, height: size.height)
			.background(.surfacePaper)
			.environment(\.colorScheme, .light)
		ImageRenderer(content: page).render { _, draw in
			context.beginPDFPage(nil)
			draw(context)
			context.endPDFPage()
		}
	}
}

private struct PacketChartPageView: View {
	let content: PacketChartContent
	let format: MoneyFormat
	let number: String?

	private var ink: Color { .textPaper }

	var body: some View {
		VStack(spacing: 0) {
			VStack(spacing: Spacing.s1) {
				Text(title)
					.font(StatementPaper.font(PaperMetrics.titleSize, .semibold))
					.lineLimit(2)
				if let subtitle {
					Text(subtitle)
						.font(StatementPaper.font(PaperMetrics.basisSize))
						.foregroundStyle(ink.opacity(PaperMetrics.secondaryOpacity))
						.lineLimit(2)
				}
			}
			.multilineTextAlignment(.center)
			.padding(.bottom, PaperMetrics.headerGap)
			chart
				.frame(maxWidth: .infinity)
				.frame(height: 440)
			Spacer(minLength: 0)
		}
		.padding(.top, PaperMetrics.top)
		.padding(.horizontal, PaperMetrics.side)
		.padding(.bottom, PaperMetrics.bottom + StatementPDF.footer)
		.foregroundStyle(ink)
		.overlay(alignment: .bottom) {
			if let number {
				Text(number)
					.font(StatementPaper.font(PaperMetrics.pageNumberSize))
					.foregroundStyle(ink.opacity(PaperMetrics.secondaryOpacity))
					.padding(.bottom, PaperMetrics.bottom - 12 - PaperMetrics.pageNumberSize)
			}
		}
	}

	private var title: String {
		switch content {
		case .card(let card): card.title ?? card.kind?.title ?? card.rawKind
		case .sankey: "Where the income went"
		}
	}

	private var subtitle: String? {
		switch content {
		case .card(let card): card.subtitle
		case .sankey(_, let period): period
		}
	}

	@ViewBuilder private var chart: some View {
		switch content {
		case .card(let card):
			WidgetBody(card: card, format: format, expanded: true)
		case .sankey(let report, _):
			let scale = 468.0 / 760
			SankeyCanvas(report: report, format: format) { _ in }
				.frame(width: 760, height: 560)
				.scaleEffect(scale, anchor: .topLeading)
				.frame(width: 468, height: 560 * scale, alignment: .topLeading)
		}
	}
}
