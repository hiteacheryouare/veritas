import SwiftUI
import VeritasDesign
import VeritasKit

/// The last screen of a story (design/layouts.md §3): every moment after the
/// opening back as a tile, so the year reads at a glance and a click reopens
/// any of them. Hide amounts applies here too, because the tiles read the same story.
struct WrappedWall: View {
	let moments: [WrappedMoment]
	let year: Int32
	/// Nil when the wall is drawn as a picture to share.
	var open: ((Int) -> Void)?

	private var surface: WrappedTheme { .of(.opening) }

	var body: some View {
		GeometryReader { proxy in
			let shown = moments.indices.filter { moments[$0].kind != .opening }
			let geometry = WrappedWallGeometry(window: proxy.size, tiles: shown.count)
			let rows = stride(from: 0, to: shown.count, by: WrappedWallGeometry.columns).map { Array(shown[$0..<min($0 + WrappedWallGeometry.columns, shown.count)]) }
			VStack(alignment: .leading, spacing: 0) {
				Text(WrappedWords.wallTitle(year))
					.font(WrappedType.line(TextSize.headline.rawValue))
					.foregroundStyle(surface.ink)
					.accessibilityAddTraits(.isHeader)
					.accessibilityIdentifier("wrapped.wall.title")
				Spacer(minLength: WrappedGrid.gutter)
				VStack(spacing: WrappedGrid.gutter) {
					ForEach(rows, id: \.self) { row in
						HStack(spacing: WrappedGrid.gutter) {
							ForEach(row, id: \.self) { index in
								WallTile(moment: moments[index], size: geometry.tile, action: open.map { open in { open(index) } })
							}
						}
					}
				}
				.frame(maxWidth: .infinity)
				Spacer(minLength: 0)
			}
			.frame(width: geometry.width)
			.frame(maxWidth: .infinity)
			.padding(.top, WrappedWallGeometry.top)
			.padding(.bottom, WrappedWallGeometry.bottom)
		}
		.accessibilityElement(children: .contain)
		.accessibilityIdentifier("wrapped.wall")
	}
}

private struct WallTile: View {
	let moment: WrappedMoment
	let size: CGSize
	let action: (() -> Void)?
	@State private var isHovering = false

	private var theme: WrappedTheme { .of(.ledger) }
	private var figureIsName: Bool { moment.figure.contains(where: \.isLetter) && moment.figure != WrappedWords.notApplicable }

	var body: some View {
		if let action {
			Button(action: action) { face }
				.buttonStyle(.plain)
				.onHover { isHovering = $0 }
				.accessibilityElement(children: .ignore)
				.accessibilityLabel(spoken)
				.accessibilityAddTraits(.isButton)
				.accessibilityIdentifier("wrapped.wall.\(moment.kind.rawValue)")
		} else {
			face
				.accessibilityElement(children: .ignore)
				.accessibilityLabel(spoken)
		}
	}

	private var spoken: String { [moment.figure, moment.line].compactMap(\.self).joined(separator: " ") }

	private var face: some View {
		let layout = WrappedTileLayout(tile: size)
		return VStack(alignment: .leading, spacing: Spacing.s0) {
			Text(moment.figure)
				.font(figureIsName ? .system(size: layout.figure.rawValue, weight: .semibold) : WrappedType.figure(layout.figure.rawValue))
				.lineLimit(1)
				.minimumScaleFactor(0.5)
				.frame(height: layout.figureHeight, alignment: .bottomLeading)
			Text(moment.line ?? "")
				.font(WrappedType.detail(TextSize.body.rawValue))
				.foregroundStyle(theme.ink.opacity(0.9))
				.lineLimit(2)
				.frame(height: WrappedTileLayout.line, alignment: .topLeading)
			Spacer(minLength: 0)
			if let chart = moment.chart {
				WrappedChartView(chart: chart, spoken: moment.spoken, theme: theme, tile: layout.chart)
					.environment(\.wrappedEntrance, false)
					.allowsHitTesting(false)
					.accessibilityHidden(true)
			} else if let detail = moment.detail {
				ViewThatFits(in: .vertical) {
					self.detail(detail, .body)
					self.detail(detail, .caption)
					Color.clear.frame(height: 0)
				}
				.frame(height: layout.chart.height, alignment: .bottomLeading)
			}
		}
		.foregroundStyle(theme.ink)
		.padding(layout.padding)
		.frame(width: size.width, height: size.height, alignment: .topLeading)
		.background(theme.background, in: .rect(cornerRadius: Radius.section))
		.overlay {
			RoundedRectangle(cornerRadius: Radius.section)
				.strokeBorder(theme.ink.opacity(isHovering ? 0.6 : 0), lineWidth: 2)
		}
		.clipShape(.rect(cornerRadius: Radius.section))
		.contentShape(.rect(cornerRadius: Radius.section))
		.motion(.instant, value: isHovering)
	}

	/// A moment without a chart says its detail here, whole or not at all: a figure is never cut short.
	private func detail(_ text: String, _ size: TextSize) -> some View {
		Text(text)
			.font(WrappedType.detail(size.rawValue))
			.foregroundStyle(theme.ink.opacity(0.9))
			.fixedSize(horizontal: false, vertical: true)
			.frame(maxWidth: .infinity, alignment: .leading)
	}
}
