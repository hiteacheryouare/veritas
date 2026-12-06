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
				VStack(alignment: .trailing, spacing: 2) {
					Text(stat.title)
						.font(.text(.caption))
						.foregroundStyle(ink.opacity(0.85))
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
			}
		}
	}
}

private extension View {
	@ViewBuilder func helpIfPresent(_ text: String?) -> some View {
		if let text { help(text) } else { self }
	}
}

/// Where the month's money went: one stretch per group, what's held, and what
/// is left as a hatched stretch. Widths are the core's amounts as weights.
struct AllocationBar: View {
	let hero: ToBudgetHero
	let ink: Color
	@Environment(\.shownMonth) private var shownMonth

	private static let groupOpacities = [0.8, 0.62, 0.46, 0.32]

	var body: some View {
		let entries = hero.barEntries
		WeightedRow(weights: entries.map { Double($0.weight) }, spacing: 2) {
			ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
				segment(entry, groupIndex: index)
			}
		}
		.frame(height: 10)
		.clipShape(.rect(cornerRadius: 5))
		.motion(.fast, value: entries.map(\.weight))
		.still(whenChanging: shownMonth)
		.accessibilityHidden(true)
	}

	@ViewBuilder private func segment(_ entry: ToBudgetHero.Entry, groupIndex: Int) -> some View {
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
			Rectangle().fill(ink.opacity(Self.groupOpacities[groupIndex % Self.groupOpacities.count]))
		}
	}
}

/// Names each stretch of the bar. The bar and legend read as one element to VoiceOver.
struct AllocationLegend: View {
	let hero: ToBudgetHero
	let ink: Color

	var body: some View {
		WrapRow(spacing: Spacing.s2) {
			ForEach(Array(hero.entries.enumerated()), id: \.element.id) { index, entry in
				HStack(spacing: 5) {
					if entry.kind != .over {
						RoundedRectangle(cornerRadius: 2)
							.fill(swatch(entry, index: index))
							.frame(width: 8, height: 8)
					}
					Text(entry.spoken)
						.font(.text(.caption))
						.foregroundStyle(ink.opacity(0.9))
				}
				.padding(.trailing, Spacing.s2)
			}
		}
		.accessibilityHidden(true)
	}

	private func swatch(_ entry: ToBudgetHero.Entry, index: Int) -> Color {
		switch entry.kind {
		case .toBudget: ink.opacity(0.4)
		case .held: ink.opacity(0.18)
		default: ink.opacity([0.8, 0.62, 0.46, 0.32][index % 4])
		}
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
