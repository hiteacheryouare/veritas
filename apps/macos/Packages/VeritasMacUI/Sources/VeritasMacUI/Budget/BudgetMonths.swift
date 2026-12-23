import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// design/layouts.md, multi-month budget.
enum MonthsLayout {
	static let nameColumn = Size.budgetEnvelopeColumn
	static let monthColumn = Size.budgetMonthColumn
	static let row = Size.budgetMonthRow
	static let bar = Size.budgetMonthBar
	static let header = Size.budgetMonthHeader

	/// Budgeted, Spent and Available split a month 30/30/40: Available also carries its state icon.
	static func shares(showsSpent: Bool) -> [CGFloat] {
		showsSpent ? [3, 3, 4] : [3, 4]
	}

	/// How many months fit a page this wide, inside its gutters.
	static func fitting(pageWidth: CGFloat) -> Int {
		BudgetMonthCount.fitting(width: pageWidth - 2 * Spacing.s5, nameColumn: nameColumn, monthColumn: monthColumn)
	}
}

/// The envelope column pinned on the left, then one cell per month, each
/// month set off by a hairline. Header, group heads and rows share it.
struct MonthsGrid<Name: View, Cell: View>: View {
	let months: [Month]
	@ViewBuilder let name: Name
	@ViewBuilder let cell: (Month) -> Cell

	var body: some View {
		HStack(spacing: 0) {
			name
				.frame(width: MonthsLayout.nameColumn - Spacing.s4 - Spacing.s2, alignment: .leading)
				.padding(.leading, Spacing.s4)
				.padding(.trailing, Spacing.s2)
			// Keyed by place, so stepping the range changes each column's figures instead of sliding columns.
			ForEach(Array(months.enumerated()), id: \.offset) { _, month in
				Divider()
				cell(month)
					.frame(minWidth: 0, maxWidth: .infinity)
			}
		}
	}
}

/// A month's figures at fixed shares of its width, each against its share's
/// trailing edge, so every row's digits line up at their full size. A figure
/// wider than its share keeps every digit: the figures left of it in that
/// row move left to make room. Figures keep the single-month budget's column
/// gap at every width.
struct MonthFigures: Layout {
	let shares: [CGFloat]
	var spacing: CGFloat = EnvelopeLayout.columnGap

	func widths(_ total: CGFloat, count: Int) -> [CGFloat] {
		let shares = count == self.shares.count ? self.shares : Array(repeating: 1, count: count)
		let room = max(total - spacing * CGFloat(max(count - 1, 0)), 0)
		let sum = shares.reduce(0, +)
		return shares.map { room * $0 / sum }
	}

	/// Each figure's trailing edge and the width it's offered, given how wide
	/// each wants to be. Edges sit on the shares; a wide figure moves the
	/// figures beside it only as far as it needs, left first.
	func columns(_ total: CGFloat, ideals: [CGFloat]) -> [(end: CGFloat, width: CGFloat)] {
		let shares = widths(total, count: ideals.count)
		var ends = shares.indices.map { shares[...$0].reduce(0, +) + spacing * CGFloat($0) }
		for index in ends.indices.dropLast().reversed() {
			ends[index] = min(ends[index], ends[index + 1] - ideals[index + 1] - spacing)
		}
		var columns: [(end: CGFloat, width: CGFloat)] = []
		var start: CGFloat = 0
		for index in ends.indices {
			let end = min(max(ends[index], start + ideals[index]), total)
			columns.append((end, max(end - start, 0)))
			start = end + spacing
		}
		return columns
	}

	func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
		let ideal = subviews.map { $0.sizeThatFits(.unspecified) }
		guard let width = proposal.width else {
			return CGSize(width: ideal.map(\.width).reduce(0, +) + spacing * CGFloat(max(subviews.count - 1, 0)), height: ideal.map(\.height).max() ?? 0)
		}
		let heights = zip(subviews, columns(width, ideals: ideal.map(\.width))).map { $0.sizeThatFits(ProposedViewSize(width: $1.width, height: nil)).height }
		return CGSize(width: width, height: heights.max() ?? 0)
	}

	func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
		let ideals = subviews.map { $0.sizeThatFits(.unspecified).width }
		for (subview, column) in zip(subviews, columns(bounds.width, ideals: ideals)) {
			subview.place(at: CGPoint(x: bounds.minX + column.end, y: bounds.midY), anchor: .trailing, proposal: ProposedViewSize(width: column.width, height: nil))
		}
	}
}

/// The sticky head over the months: the month count menu in the corner over
/// the names, then each month's name, its To Budget and the column heads.
/// This month's name is in the accent.
struct MonthsHeader: View {
	let screen: BudgetScreenModel
	let moveToCategory: () -> Void
	@Environment(\.showsSpentColumn) private var showsSpent

	var body: some View {
		MonthsGrid(months: screen.months) {
			MonthCountMenu(screen: screen, isEditing: screen.editing != nil)
				.padding(.vertical, Spacing.s1)
				.frame(maxHeight: .infinity, alignment: .topLeading)
		} cell: { month in
			if let sheet = screen.sheets.first(where: { $0.month == month }) {
				MonthHead(sheet: sheet, screen: screen, showsSpent: showsSpent, moveToCategory: moveToCategory)
			}
		}
		.frame(height: MonthsLayout.header)
		.background(.surfaceWindow)
		.overlay(alignment: .bottom) { Divider() }
	}
}

struct MonthHead: View {
	let sheet: BudgetMonth
	let screen: BudgetScreenModel
	let showsSpent: Bool
	let moveToCategory: () -> Void
	@State private var isShowingActions = false

	private var isCurrent: Bool { MonthMarker.isCurrent(sheet.month) }
	private var isFocused: Bool { screen.month == sheet.month }
	private var name: String { BudgetMonthsWords.monthName(sheet.month) }

	private var state: ToBudgetState { sheet.toBudgetState }

	var body: some View {
		VStack(alignment: .leading, spacing: 0) {
			Text(name)
				.font(.text(.heading, weight: .semibold))
				.foregroundStyle(isCurrent ? Color.accent : Color.textPrimary)
				.accessibilityLabel(MonthMarker.spoken(name, isCurrent: isCurrent))
				.accessibilityAddTraits(.isHeader)
				.accessibilityIdentifier("budget.month.\(sheet.month.firstDay.prefix(7))")
			if !screen.isTracking {
				toBudget
			}
			Spacer(minLength: Spacing.s1)
			MonthFigures(shares: MonthsLayout.shares(showsSpent: showsSpent)) {
				Text("Budgeted")
				if showsSpent {
					Text("Spent")
				}
				Text("Available")
			}
			.font(.text(.caption))
			.foregroundStyle(.textTertiary)
			.lineLimit(1)
			.accessibilityHidden(true)
		}
		.padding(.horizontal, Spacing.s2)
		.padding(.vertical, Spacing.s1)
		.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
		.background(isFocused ? AnyShapeStyle(.accentSoft) : AnyShapeStyle(.clear))
		.accessibilityElement(children: .contain)
		.accessibilityAddTraits(isFocused ? .isSelected : [])
	}

	private var toBudget: some View {
		Button {
			screen.focus(sheet.month)
			Task {
				await screen.readFocusedActions()
				isShowingActions = true
			}
		} label: {
			HStack(spacing: Spacing.s1) {
				Text(ToBudgetWords.label(state))
					.font(.text(.caption))
					.foregroundStyle(.textSecondary)
				Spacer(minLength: Spacing.s1)
				AvailableLabel(amount: sheet.toBudget, tone: sheet.toBudgetTone.design, format: screen.format, showsWord: false)
			}
			.lineLimit(1)
			.contentShape(.rect)
		}
		.buttonStyle(.plain)
		.veritasPopover(isPresented: $isShowingActions, arrowEdge: .bottom) {
			ToBudgetActionsPopover(screen: screen, close: { isShowingActions = false }, moveToCategory: {
				isShowingActions = false
				moveToCategory()
			})
		}
		.modifier(FocusedTourAnchor(isFocused: isFocused))
		.accessibilityLabel("\(name), \(ToBudgetWords.label(state)) \(screen.format.currency(sheet.toBudget))")
		.accessibilityHint("Shows ways to assign it")
		.accessibilityIdentifier("budget.month.\(sheet.month.firstDay.prefix(7)).toBudget")
	}
}

/// The tour points at To Budget in the focused month.
private struct FocusedTourAnchor: ViewModifier {
	let isFocused: Bool

	func body(content: Content) -> some View {
		if isFocused {
			content.tourAnchor(.toBudget)
		} else {
			content
		}
	}
}

/// "3 Months": Auto, or a fixed count. A count wider than the window is
/// disabled with what would make it fit.
struct MonthCountMenu: View {
	let screen: BudgetScreenModel
	let isEditing: Bool

	var body: some View {
		Menu {
			Toggle(BudgetMonthsWords.auto, isOn: choice(nil))
			Divider()
			ForEach(1...BudgetMonthCount.most, id: \.self) { count in
				let fits = count <= screen.fittingMonthCount
				Toggle(BudgetMonthsWords.count(count), isOn: choice(count))
					.disabled(!fits)
					.help(fits ? "" : BudgetMonthsWords.widen(count))
			}
		} label: {
			HStack(spacing: Spacing.s1) {
				Text(BudgetMonthsWords.count(screen.monthCount))
					.font(.text(.body, weight: .semibold))
					.foregroundStyle(.textSecondary)
				Image(systemName: "chevron.up.chevron.down")
					.imageScale(.small)
					.foregroundStyle(.textTertiary)
					.accessibilityHidden(true)
			}
			.contentShape(.rect)
		}
		.menuStyle(.button)
		.buttonStyle(.plain)
		.menuIndicator(.hidden)
		.fixedSize()
		.disabled(isEditing)
		.help(BudgetMonthsWords.menuHelp)
		.accessibilityLabel(BudgetMonthsWords.menuHelp)
		.accessibilityValue(BudgetMonthsWords.count(screen.monthCount))
		.accessibilityIdentifier("budget.monthCount")
	}

	private func choice(_ count: Int?) -> Binding<Bool> {
		Binding(get: { screen.chosenMonthCount == count }, set: { _ in
			Task { await screen.chooseMonthCount(count) }
		})
	}
}
