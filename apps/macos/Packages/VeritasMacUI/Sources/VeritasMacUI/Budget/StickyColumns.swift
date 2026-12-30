import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// Whether the budget's column header has reached the toolbar. Only the header reads it, so
/// crossing that edge never redraws a row.
@MainActor @Observable
final class BudgetScroll {
	static let page = "budget.page"
	static let rows = "budget.rows"

	private(set) var isStuck = false
	@ObservationIgnored fileprivate var headerTop = CGFloat.infinity

	func set(_ stuck: Bool) {
		if isStuck != stuck { isStuck = stuck }
	}
}

extension View {
	/// Goes on the scroll view. `BudgetHeaderTop` goes in its content, right before the header.
	func tracksStuckHeader(_ scroll: BudgetScroll) -> some View {
		onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > scroll.headerTop + 0.5 } action: { _, stuck in
			scroll.set(stuck)
		}
	}

	/// The stuck header's look (design/layouts.md §16): opaque from edge to edge of the page,
	/// with a hairline once rows pass under it.
	func stuckHeader(_ isStuck: Bool) -> some View {
		modifier(StuckHeader(isStuck: isStuck))
	}
}

struct BudgetHeaderTop: View {
	let scroll: BudgetScroll

	var body: some View {
		Color.clear
			.frame(height: 0)
			.onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(BudgetScroll.page)).minY } action: { scroll.headerTop = $0 }
	}
}

private struct StuckHeader: ViewModifier {
	let isStuck: Bool
	@Environment(\.colorSchemeContrast) private var contrast

	func body(content: Content) -> some View {
		content
			.foregroundStyle(ink)
			.background { Color.surfaceWindow.padding(.horizontal, -Spacing.s5) }
			.overlay(alignment: .bottom) {
				Rectangle()
					.fill(contrast == .increased ? Color.textTertiary : Color.edgeGrouped)
					.frame(height: 1)
					.padding(.horizontal, -Spacing.s5)
					.opacity(isStuck ? 1 : 0)
			}
			.motion(.fast, value: isStuck)
	}

	private var ink: Color {
		if contrast == .increased { return .textPrimary }
		return isStuck ? .textSecondary : .textTertiary
	}
}

/// The one-month budget's column names. Once they reach the toolbar, To Budget joins them at the
/// end of the name column, so an edit far down the budget still shows what it did.
struct StickyColumns: View {
	let scroll: BudgetScroll
	let sheet: BudgetMonth
	let screen: BudgetScreenModel
	let moveToCategory: () -> Void
	@State private var isShowingActions = false
	@Environment(\.showsSpentColumn) private var showsSpent

	private var isStuck: Bool { scroll.isStuck }
	private var showsToBudget: Bool { isStuck && !screen.isTracking }

	var body: some View {
		EnvelopeGrid(dense: false, nameSpansBar: true) {
			HStack(spacing: Spacing.s3) {
				Text("Envelope")
					.fixedSize()
					.accessibilityHidden(true)
				Spacer(minLength: 0)
				if !screen.isTracking { toBudget }
			}
		} bar: {
			EmptyView()
		} budgeted: {
			Text("Budgeted").accessibilityHidden(true)
		} spent: {
			Text("Spent").accessibilityHidden(true)
		} available: {
			Text("Available").accessibilityHidden(true)
		}
		.font(.text(.caption))
		.lineLimit(1)
		.accessibilityElement(children: .contain)
		.accessibilityLabel(["Envelope", "Budgeted", showsSpent ? "Spent" : nil, "Available"].compactMap(\.self).joined(separator: ", "))
		.accessibilityAddTraits(.isHeader)
		.accessibilityIdentifier("budget.columns")
		.frame(height: Size.pinnedHeader)
		.stuckHeader(isStuck)
		.reportsFrame("budget.columns")
	}

	private var toBudget: some View {
		Button {
			isShowingActions = true
		} label: {
			ViewThatFits(in: .horizontal) {
				HStack(alignment: .firstTextBaseline, spacing: Spacing.s2) {
					Text(ToBudgetWords.label(sheet.toBudgetState))
						.font(.text(.caption))
					toBudgetFigure
				}
				.fixedSize()
				toBudgetFigure
					.fixedSize()
			}
			.contentShape(.rect)
		}
		.buttonStyle(.plain)
		.help(ToBudgetWords.label(sheet.toBudgetState))
		.veritasPopover(isPresented: $isShowingActions, arrowEdge: .bottom) {
			ToBudgetActionsPopover(screen: screen, close: { isShowingActions = false }, moveToCategory: {
				isShowingActions = false
				moveToCategory()
			})
		}
		.accessibilityLabel("\(ToBudgetWords.label(sheet.toBudgetState)) \(screen.format.currency(sheet.toBudget))")
		.accessibilityHint("Shows what you can do with it")
		.accessibilityIdentifier("budget.columns.toBudget")
		.opacity(showsToBudget ? 1 : 0)
		.offset(y: showsToBudget ? 0 : -4)
		.motion(showsToBudget ? .press : .leave, value: showsToBudget)
		.allowsHitTesting(showsToBudget)
		.accessibilityHidden(!showsToBudget)
	}

	private var toBudgetFigure: some View {
		Text(screen.format.amount(sheet.toBudget))
			.font(.figures(.body, weight: .semibold))
			.foregroundStyle(sheet.toBudget < 0 ? Color(ColorToken.moneyOverspent) : Color.textPrimary)
			.rowFigureChange(sheet.toBudget)
	}
}
