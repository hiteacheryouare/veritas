import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// The totals beside the To Budget figure. Each is its own accessibility element.
struct HeroStats: View {
	let stats: [ToBudgetHero.Stat]
	let ink: Color
	let dense: Bool

	var body: some View {
		HStack(alignment: .top, spacing: Spacing.s5) {
			ForEach(stats) { stat in
				VStack(alignment: .trailing, spacing: Spacing.s0) {
					Text(stat.title)
						.font(.text(.caption, weight: .medium))
						.foregroundStyle(ink)
					Text(stat.value)
						.font(.figures(dense ? .body : .heading, weight: .semibold))
						.foregroundStyle(ink)
						.lineLimit(1)
						.minimumScaleFactor(0.7)
				}
				.fixedSize()
				.accessibilityElement(children: .ignore)
				.accessibilityLabel("\(stat.title) \(stat.value)")
				.accessibilityIdentifier("budget.stat.\(stat.id)")
				.helpIfPresent(stat.help)
				.accessibilityHintIfPresent(stat.help)
			}
		}
	}
}

private extension View {
	@ViewBuilder func helpIfPresent(_ text: String?) -> some View {
		if let text { help(text) } else { self }
	}

	@ViewBuilder func accessibilityHintIfPresent(_ text: String?) -> some View {
		if let text { accessibilityHint(text) } else { self }
	}
}

/// Where the month's money went: one stretch per group, what's held, and what
/// is left as a hatched stretch. Widths are the core's amounts as weights.
struct AllocationBar: View {
	let hero: ToBudgetHero
	let ink: Color
	@Environment(\.shownMonth) private var shownMonth

	var body: some View {
		let entries = hero.barEntries
		WeightedRow(weights: entries.map { Double($0.weight) }, spacing: Spacing.s0) {
			ForEach(entries) { entry in
				segment(entry)
			}
		}
		.frame(height: 10)
		.clipShape(.rect(cornerRadius: Radius.bar))
		.motion(.fast, value: entries.map(\.weight))
		.still(whenChanging: shownMonth)
		.accessibilityHidden(true)
	}

	@ViewBuilder private func segment(_ entry: ToBudgetHero.Entry) -> some View {
		switch entry.kind {
		case .toBudget:
			Canvas { context, size in
				var stripes = Path()
				var x = -size.height
				while x < size.width {
					stripes.move(to: CGPoint(x: x, y: size.height))
					stripes.addLine(to: CGPoint(x: x + size.height, y: 0))
					x += 7
				}
				context.stroke(stripes, with: .color(ink.opacity(0.3)), lineWidth: 3)
			}
			.overlay { Rectangle().strokeBorder(ink.opacity(0.6), lineWidth: 1.5) }
		case .held:
			Rectangle().fill(ink.opacity(0.18))
		default:
			Rectangle().fill(ink.opacity(GroupShade.opacity(entry.position)))
		}
	}
}

/// Names each stretch of the bar. The bar and legend read as one element to VoiceOver.
struct AllocationLegend: View {
	let hero: ToBudgetHero
	let ink: Color

	var body: some View {
		WrapRow(spacing: Spacing.s2) {
			ForEach(hero.entries) { entry in
				HStack(spacing: Spacing.s1) {
					if entry.kind != .over, entry.kind != .reduced {
						RoundedRectangle(cornerRadius: Radius.bar)
							.fill(swatch(entry))
							.frame(width: 8, height: 8)
					}
					Text(entry.spoken)
						.font(.text(.caption, weight: .medium))
						.foregroundStyle(ink)
				}
				.padding(.trailing, Spacing.s2)
			}
		}
		.accessibilityHidden(true)
	}

	private func swatch(_ entry: ToBudgetHero.Entry) -> Color {
		switch entry.kind {
		case .toBudget: ink.opacity(0.4)
		case .held: ink.opacity(0.18)
		default: ink.opacity(GroupShade.opacity(entry.position))
		}
	}
}

/// A group's shade of the card's ink. The steps cover the chart palette's length
/// before they repeat, and the legend carries the name either way.
private enum GroupShade {
	static func opacity(_ position: Int) -> Double {
		let steps = max(ChartPalette.series.count, 2)
		return 0.84 - 0.54 * Double(position % steps) / Double(steps - 1)
	}
}

/// Lays children side by side with widths in proportion to `weights`.
struct WeightedRow: Layout {
	let weights: [Double]
	let spacing: CGFloat

	func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
		CGSize(width: proposal.width ?? 200, height: proposal.height ?? 10)
	}

	func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
		let total = weights.reduce(0, +)
		guard total > 0, subviews.count == weights.count else { return }
		let room = bounds.width - spacing * CGFloat(max(subviews.count - 1, 0))
		var x = bounds.minX
		for (subview, weight) in zip(subviews, weights) {
			let width = room * weight / total
			subview.place(at: CGPoint(x: x, y: bounds.minY), anchor: .topLeading, proposal: ProposedViewSize(width: width, height: bounds.height))
			x += width + spacing
		}
	}
}

/// Left to right, starting a new line when the next item doesn't fit.
struct WrapRow: Layout {
	let spacing: CGFloat

	func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
		let frames = place(subviews, width: proposal.width ?? .infinity)
		return CGSize(width: proposal.width ?? frames.map(\.maxX).max() ?? 0, height: frames.map(\.maxY).max() ?? 0)
	}

	func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
		for (subview, frame) in zip(subviews, place(subviews, width: bounds.width)) {
			subview.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
		}
	}

	private func place(_ subviews: Subviews, width: CGFloat) -> [CGRect] {
		var frames: [CGRect] = []
		var origin = CGPoint.zero
		var lineHeight: CGFloat = 0
		for subview in subviews {
			let size = subview.sizeThatFits(.unspecified)
			if origin.x > 0, origin.x + size.width > width {
				origin = CGPoint(x: 0, y: origin.y + lineHeight + spacing)
				lineHeight = 0
			}
			frames.append(CGRect(origin: origin, size: size))
			origin.x += size.width + spacing
			lineHeight = max(lineHeight, size.height)
		}
		return frames
	}
}
