import SwiftUI
import VeritasDesign
import VeritasKit

/// Where a moment is drawn: filling the story's window, or on a share card
/// or PDF page, a fixed portrait canvas with the credit along its foot.
enum WrappedStyle {
	case story
	case card(credit: String)
}

enum WrappedCanvas {
	/// A share card and a PDF page: 4:5, saved at 2x as 1080 by 1350.
	static let card = CGSize(width: 540, height: 675)
	/// The whole wall as one picture: 16:10, saved at 2x as 2560 by 1600.
	static let wall = CGSize(width: 1280, height: 800)
}

/// The story's 12-column grid (design/layouts.md §3): margins 64, gutters 24.
/// The figure takes columns 1 to 7 and the chart 8 to 12.
struct WrappedGrid {
	static let margin = Spacing.s8
	static let gutter = Spacing.s5
	static let columns = 12
	/// Below this the figure and the chart stack instead.
	static let landscapeMinimum: CGFloat = 760
	static let chartHeight: CGFloat = 420

	let width: CGFloat

	var column: CGFloat {
		(width - Self.margin * 2 - Self.gutter * CGFloat(Self.columns - 1)) / CGFloat(Self.columns)
	}

	func span(_ count: Int) -> CGFloat {
		column * CGFloat(count) + Self.gutter * CGFloat(count - 1)
	}
}

extension EnvironmentValues {
	/// December: snow falls behind the story's figure block.
	@Entry var wrappedSnow = false
}

/// One moment: its figure, the words after it, a detail line and a chart.
/// It draws only the story's own text, so the screen, the card and the PDF
/// say the same thing.
struct WrappedMomentView: View {
	let moment: WrappedMoment
	let style: WrappedStyle

	private var theme: WrappedTheme { .of(moment.kind) }

	/// The calendar takes the height the text leaves and sizes its days to it.
	private var fillsHeight: Bool {
		if case .calendar? = moment.chart { true } else { false }
	}

	private struct Sizes {
		let margin: CGFloat
		let figure: CGFloat
		let line: CGFloat
		let detail: CGFloat
		let chartWidth: CGFloat
		let bottom: CGFloat

		init(_ style: WrappedStyle, _ size: CGSize) {
			switch style {
			case .story:
				let width = size.width
				margin = max(28, width * 0.09)
				figure = min(max(width * 0.1, 56), 132)
				line = min(max(width * 0.03, 22), 36)
				detail = min(max(width * 0.014, 16), 20)
				chartWidth = min(640, width - margin * 2)
				bottom = 96
			case .card:
				margin = 44
				figure = 92
				line = 30
				detail = 18
				chartWidth = size.width - margin * 2
				bottom = 28
			}
		}
	}

	@Environment(\.wrappedSnow) private var snows

	/// A name reads at display size; an amount, count or year at hero size.
	private var figureIsName: Bool { moment.figure.contains(where: \.isLetter) && moment.figure != WrappedWords.notApplicable }

	var body: some View {
		GeometryReader { proxy in
			if case .story = style, proxy.size.width >= WrappedGrid.landscapeMinimum {
				landscape(proxy.size)
			} else {
				portrait(proxy.size)
			}
		}
		.environment(\.colorScheme, .dark)
		.accessibilityElement(children: .contain)
		.accessibilityLabel(moment.title)
		.accessibilityIdentifier("wrapped.moment.\(moment.kind.rawValue)")
	}

	private func landscape(_ size: CGSize) -> some View {
		let grid = WrappedGrid(width: size.width)
		return ZStack(alignment: .topLeading) {
			theme.background
			HStack(alignment: .center, spacing: WrappedGrid.gutter) {
				VStack(alignment: .leading, spacing: 0) {
					VStack(alignment: .leading, spacing: Spacing.s4) {
						Text(moment.figure)
							.font(figureIsName ? .system(size: TextSize.display.rawValue, weight: .semibold) : WrappedType.figure(TextSize.hero.rawValue))
							.tracking(figureIsName ? 0 : -TextSize.hero.rawValue * 0.03)
							.lineLimit(figureIsName ? 2 : 1)
							.minimumScaleFactor(0.4)
							.fixedSize(horizontal: false, vertical: true)
							.accessibilityIdentifier("wrapped.figure")
						if let line = moment.line {
							Text(line)
								.font(WrappedType.line(TextSize.headline.rawValue))
								.fixedSize(horizontal: false, vertical: true)
								.accessibilityIdentifier("wrapped.line")
						}
					}
					.foregroundStyle(theme.ink)
					.accessibilityElement(children: .combine)
					.accessibilityAddTraits(.isHeader)
					.accessibilityIdentifier("wrapped.headline")
					if let detail = moment.detail {
						Text(detail)
							.font(WrappedType.detail(TextSize.body.rawValue))
							.foregroundStyle(theme.ink.opacity(0.9))
							.fixedSize(horizontal: false, vertical: true)
							.padding(.top, Spacing.s5)
							.accessibilityIdentifier("wrapped.detail")
					}
				}
				.frame(width: grid.span(7), alignment: .leading)
				.frame(maxHeight: .infinity)
				.background {
					if snows {
						SnowField(flake: theme.snow, edge: theme.snowEdge)
							.padding(.vertical, -Spacing.s8)
					}
				}
				if let chart = moment.chart {
					WrappedChartView(chart: chart, spoken: moment.spoken, theme: theme)
						.frame(width: grid.span(5))
						.frame(maxHeight: fillsHeight ? WrappedGrid.chartHeight : nil)
						.frame(maxHeight: WrappedGrid.chartHeight)
				} else {
					Spacer(minLength: 0)
				}
			}
			.padding(.horizontal, WrappedGrid.margin)
			.padding(.top, Spacing.s8 + Spacing.s5)
			.padding(.bottom, Spacing.s8 + Spacing.s6)
			.frame(width: size.width, height: size.height)
		}
	}

	private func portrait(_ size: CGSize) -> some View {
		GeometryReader { proxy in
			let sizes = Sizes(style, proxy.size)
			ZStack(alignment: .topLeading) {
				theme.background
				VStack(alignment: .leading, spacing: 0) {
					if !fillsHeight { Spacer(minLength: 0) }
					VStack(alignment: .leading, spacing: 0) {
						Text(moment.figure)
							.font(WrappedType.figure(sizes.figure))
							.tracking(-sizes.figure * 0.03)
							.lineLimit(1)
							.minimumScaleFactor(0.3)
							.accessibilityIdentifier("wrapped.figure")
						if let line = moment.line {
							Text(line)
								.font(WrappedType.line(sizes.line))
								.fixedSize(horizontal: false, vertical: true)
								.padding(.top, sizes.line * 0.5)
								.accessibilityIdentifier("wrapped.line")
						}
					}
					.foregroundStyle(theme.ink)
					.accessibilityElement(children: .combine)
					.accessibilityAddTraits(.isHeader)
					.accessibilityIdentifier("wrapped.headline")
					if let detail = moment.detail {
						Text(detail)
							.font(WrappedType.detail(sizes.detail))
							.foregroundStyle(theme.ink.opacity(0.9))
							.fixedSize(horizontal: false, vertical: true)
							.frame(maxWidth: sizes.chartWidth, alignment: .leading)
							.padding(.top, 16)
							.accessibilityIdentifier("wrapped.detail")
					}
					if let chart = moment.chart {
						WrappedChartView(chart: chart, spoken: moment.spoken, theme: theme)
							.frame(maxWidth: sizes.chartWidth)
							.frame(maxHeight: fillsHeight ? .infinity : nil, alignment: .top)
							.padding(.bottom, fillsHeight ? 20 : 0)
							.padding(.top, 28)
					}
					if !fillsHeight { Spacer(minLength: 0) }
					if case .card(let credit) = style {
						HStack {
							Wordmark()
								.fill(theme.ink)
								.frame(width: Wordmark.width(capHeight: 14), height: Wordmark.height(capHeight: 14))
								.accessibilityHidden(true)
							Spacer()
							Text(credit)
								.font(WrappedType.detail(14))
								.foregroundStyle(theme.ink.opacity(0.9))
						}
					}
				}
				.padding(.horizontal, sizes.margin)
				.padding(.top, 72)
				.padding(.bottom, sizes.bottom)
				.frame(maxWidth: .infinity, alignment: .leading)
			}
		}
	}
}
