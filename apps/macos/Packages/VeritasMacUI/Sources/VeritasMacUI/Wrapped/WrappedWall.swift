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

	static let tile = CGSize(width: 270, height: 230)
	static let columns = 4
	static let top = Spacing.s8 + Spacing.s5
	static let bottom = Spacing.s8 + Spacing.s6
	static let titleHeight: CGFloat = 40

	private var surface: WrappedTheme { .of(.opening) }

	var body: some View {
		GeometryReader { proxy in
			let shown = moments.indices.filter { moments[$0].kind != .opening }
			let available = proxy.size.width - WrappedGrid.margin * 2
			let rows = stride(from: 0, to: shown.count, by: Self.columns).map { Array(shown[$0..<min($0 + Self.columns, shown.count)]) }
			let tall = proxy.size.height - Self.top - Self.bottom - Self.titleHeight - WrappedGrid.gutter * CGFloat(rows.count)
			let height = min(Self.tile.height, tall / CGFloat(max(rows.count, 1)))
			let width = min(Self.tile.width, (available - WrappedGrid.gutter * CGFloat(Self.columns - 1)) / CGFloat(Self.columns))
			VStack(alignment: .leading, spacing: Spacing.s5) {
				Text(WrappedWords.wallTitle(year))
					.font(WrappedType.line(TextSize.headline.rawValue))
					.foregroundStyle(surface.ink)
					.accessibilityAddTraits(.isHeader)
					.accessibilityIdentifier("wrapped.wall.title")
				Spacer(minLength: 0)
				VStack(spacing: WrappedGrid.gutter) {
					ForEach(rows, id: \.self) { row in
						HStack(spacing: WrappedGrid.gutter) {
							ForEach(row, id: \.self) { index in
								WallTile(moment: moments[index], size: CGSize(width: width, height: height), action: open.map { open in { open(index) } })
							}
						}
					}
				}
				.frame(maxWidth: .infinity)
				Spacer(minLength: 0)
			}
			.padding(.horizontal, WrappedGrid.margin)
			.padding(.top, Self.top)
			.padding(.bottom, Self.bottom)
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

	/// Only the charts that draw no figures go on a tile, and only on a tile
	/// tall enough for them: a figure is never cut short to fit.
	private var chart: WrappedMoment.Chart? {
		guard size.height >= 200 else { return nil }
		switch moment.chart {
		case .months?, .line?, .calendar?, .timeline?: return moment.chart
		default: return nil
		}
	}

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
		VStack(alignment: .leading, spacing: Spacing.s1) {
			Text(moment.figure)
				.font(figureIsName ? .system(size: TextSize.title.rawValue, weight: .semibold) : WrappedType.figure(TextSize.headline.rawValue))
				.lineLimit(1)
				.minimumScaleFactor(0.5)
			if let line = moment.line {
				Text(line)
					.font(WrappedType.detail(TextSize.body.rawValue))
					.foregroundStyle(theme.ink.opacity(0.9))
					.lineLimit(2)
			}
			Spacer(minLength: Spacing.s2)
			if let chart {
				WrappedChartView(chart: chart, spoken: moment.spoken, theme: theme)
					.frame(maxWidth: .infinity, maxHeight: size.height * 0.4, alignment: .bottomLeading)
					.clipped()
					.environment(\.wrappedEntrance, false)
					.allowsHitTesting(false)
					.accessibilityHidden(true)
			}
		}
		.foregroundStyle(theme.ink)
		.padding(Spacing.s4)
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
}
