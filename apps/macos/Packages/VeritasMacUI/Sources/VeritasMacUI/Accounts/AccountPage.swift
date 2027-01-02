import SwiftUI
import VeritasDesign

/// An account's page. The table keeps its least height, and past that what stands between the title
/// and the filters scrolls (design/layouts.md §6).
struct AccountPage<Title: View, Over: View, Filters: View, Table: View>: View {
	@ViewBuilder let title: Title
	@ViewBuilder let over: Over
	@ViewBuilder let filters: Filters
	@ViewBuilder let table: Table
	@State private var position = ScrollPosition()
	@State private var edges = Edges()
	@State private var reach = Reach()
	@State private var width: CGFloat?
	@State private var tabs = 0
	@State private var repeats = RapidRepeat()

	private struct Edges: Equatable {
		var scrolls = false
		var hasMoreAbove = false
		var hasMoreBelow = false
		var height: CGFloat = 0
	}

	/// Where it is scrolled to, for the next key. The page doesn't redraw for it.
	private final class Reach {
		var top: CGFloat = 0
		var shown: CGFloat = 0
		var content: CGFloat = 0
		/// Where the last key was taking it, so quick keys each count in full.
		var target: CGFloat = 0
	}

	var body: some View {
		AccountPageLayout {
			title
			ScrollViewReader { scroller in
				ScrollView {
					over
						.padding(.horizontal, Spacing.s5)
						.padding(.vertical, Spacing.s1)
						// A scroll bar that takes room stands in the margin, so nothing over the table moves or wraps when it comes.
						.frame(width: width)
						.frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
				}
				// The page's room for a toast goes under its last row, and this is above the table.
				.contentMargins(.bottom, 0, for: .scrollContent)
				.scrollPosition($position)
				.scrollBounceBehavior(.basedOnSize)
				// Shadows fade out past an edge with nothing beyond it.
				.scrollClipDisabled()
				.clipShape(Reaching(above: edges.hasMoreAbove ? 0 : Spacing.s5, below: edges.hasMoreBelow ? 0 : Spacing.s5))
				.scrollIndicatorsFlash(onAppear: true)
				.scrollIndicatorsFlash(trigger: edges.height)
				.onScrollGeometryChange(for: Edges.self) { scroll in
					let shown = scroll.visibleRect, content = scroll.contentSize.height
					return Edges(
						scrolls: content > shown.height + 1, hasMoreAbove: content > shown.height + 1 && shown.minY > Spacing.s1,
						hasMoreBelow: shown.maxY < content - Spacing.s1, height: content.rounded()
					)
				} action: { _, now in edges = now }
				.onScrollGeometryChange(for: [CGFloat].self) { [$0.visibleRect.minY, $0.visibleRect.height, $0.contentSize.height] } action: { _, now in
					(reach.top, reach.shown, reach.content) = (now[0], now[1], now[2])
				}
				.environment(\.pageTabs, tabs)
				.environment(\.pageReveal) { id in Motion.perform(.fast) { scroller.scrollTo(id) } }
			}
			.overlay(alignment: .top) { if edges.hasMoreAbove { edge } }
			.overlay(alignment: .bottom) { if edges.hasMoreBelow { edge } }
			.pageKeyPress(keys: [.pageUp, .pageDown, .home, .end], action: scroll)
			.pageKeyPress(keys: [.tab, KeyEquivalent("\u{19}")]) { _ in
				tabs += 1
				return .ignored
			}
			filters
			table
		}
		.onGeometryChange(for: CGFloat.self, of: \.size.width) { width = $0 }
	}

	private var edge: some View {
		Rectangle().fill(Color.separator).frame(height: 1)
	}

	private func scroll(_ press: KeyPress) -> KeyPress.Result {
		guard edges.scrolls, press.modifiers.isDisjoint(with: [.command, .option, .control, .shift]) else { return .ignored }
		let end = max(0, reach.content - reach.shown), screen = max(Size.row, reach.shown - Size.row)
		let isRapid = repeats.isRapid(), top = isRapid ? reach.target : reach.top
		let next = switch press.key {
		case .pageUp: top - screen
		case .pageDown: top + screen
		case .home: 0.0
		default: end
		}
		reach.target = min(max(0, next), end)
		if isRapid { position.scrollTo(y: reach.target) } else { Motion.perform(.fast) { position.scrollTo(y: reach.target) } }
		return .handled
	}
}

/// Its own rectangle and some room over and under it.
private struct Reaching: Shape {
	let above: CGFloat
	let below: CGFloat

	func path(in rect: CGRect) -> Path {
		Path(CGRect(x: rect.minX, y: rect.minY - above, width: rect.width, height: rect.height + above + below))
	}
}

/// Its title, what scrolls, its filters, then the table.
private struct AccountPageLayout: Layout {
	private static func leastTable(in page: CGFloat) -> CGFloat { page < 600 ? 104 : 164 }

	func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
		let width = proposal.width ?? subviews.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0
		if let height = proposal.height { return CGSize(width: width, height: height) }
		let above = subviews.dropLast().map { height(of: $0, width: width) }.reduce(0, +)
		return CGSize(width: width, height: above + Self.leastTable(in: .infinity))
	}

	func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
		var heights = subviews.dropLast().map { height(of: $0, width: bounds.width) }
		let room = bounds.height - heights[0] - heights[2] - Self.leastTable(in: bounds.height)
		heights[1] = min(heights[1], max(0, room))
		heights.append(max(0, bounds.height - heights.reduce(0, +)))
		var top = bounds.minY
		for (subview, height) in zip(subviews, heights) {
			subview.place(at: CGPoint(x: bounds.minX, y: top), proposal: ProposedViewSize(width: bounds.width, height: height))
			top += height
		}
	}

	private func height(of subview: LayoutSubview, width: CGFloat) -> CGFloat {
		subview.sizeThatFits(ProposedViewSize(width: width, height: nil)).height
	}
}

extension EnvironmentValues {
	@Entry var pageReveal: @MainActor (AnyHashable) -> Void = { _ in }
	/// Counts Tab, which can move the keys inside a row that was scrolled away.
	@Entry var pageTabs = 0
}

extension View {
	/// Scrolls the account's page to this when the keys arrive in it.
	func revealsWhenFocused(_ id: String) -> some View { modifier(RevealsWhenFocused(id: id)) }
}

private struct RevealsWhenFocused: ViewModifier {
	let id: String
	@FocusState private var hasKeys: Bool
	@Environment(\.pageReveal) private var reveal
	@Environment(\.pageTabs) private var tabs

	func body(content: Content) -> some View {
		content
			.focused($hasKeys)
			.id(id)
			.onChange(of: hasKeys) { if hasKeys { reveal(id) } }
			.onChange(of: tabs) { Task { if hasKeys { reveal(id) } } }
	}
}
