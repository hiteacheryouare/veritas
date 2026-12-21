import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// design/layouts.md, multi-month budget. The column widths are the
/// `size-budget-envelope-column` and `size-budget-month-column` tokens.
enum MonthsLayout {
	static let nameColumn: CGFloat = 220
	static let monthColumn: CGFloat = 240
	static let row: CGFloat = 32
	static let bar: CGFloat = 3
	static let header: CGFloat = 64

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
				.frame(width: MonthsLayout.nameColumn - Spacing.s4, alignment: .leading)
				.padding(.leading, Spacing.s4)
			ForEach(months, id: \.self) { month in
				Divider()
				cell(month)
					.frame(minWidth: 0, maxWidth: .infinity)
			}
		}
	}
}

/// The sticky head over the months: each month's name, its To Budget and
/// the column heads. This month's name is in the accent.
struct MonthsHeader: View {
	let screen: BudgetScreenModel
	let moveToCategory: () -> Void
	@Environment(\.showsSpentColumn) private var showsSpent

	var body: some View {
		MonthsGrid(months: screen.months) {
			Color.clear
		} cell: { month in
			if let sheet = screen.sheets.first(where: { $0.month == month }) {
				MonthHead(sheet: sheet, screen: screen, showsSpent: showsSpent, moveToCategory: moveToCategory)
			}
		}
		.frame(height: MonthsLayout.header)
		.background(.surfaceWindow)
	}
}

private struct MonthHead: View {
	let sheet: BudgetMonth
	let screen: BudgetScreenModel
	let showsSpent: Bool
	let moveToCategory: () -> Void
	@State private var isShowingActions = false

	private var isCurrent: Bool { MonthMarker.isCurrent(sheet.month) }
	private var isFocused: Bool { screen.month == sheet.month }
	private var name: String { BudgetMonthsWords.monthName(sheet.month) }

	private var state: ToBudgetState {
		sheet.toBudget < 0 ? .overbudgeted : sheet.toBudget == 0 ? .zero : .positive
	}

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s1) {
			Text(name)
				.font(.text(.heading, weight: .semibold))
				.foregroundStyle(isCurrent ? Color.accent : Color.textPrimary)
				.accessibilityLabel(MonthMarker.spoken(name, isCurrent: isCurrent))
				.accessibilityAddTraits(.isHeader)
				.accessibilityIdentifier("budget.month.\(sheet.month.firstDay.prefix(7))")
			if !screen.isTracking {
				toBudget
			}
			Spacer(minLength: 0)
			HStack(spacing: Spacing.s2) {
				Text("Budgeted").frame(maxWidth: .infinity, alignment: .trailing)
				if showsSpent {
					Text("Spent").frame(maxWidth: .infinity, alignment: .trailing)
				}
				Text("Available").frame(maxWidth: .infinity, alignment: .trailing)
			}
			.font(.text(.caption))
			.foregroundStyle(.textTertiary)
			.lineLimit(1)
			.accessibilityHidden(true)
		}
		.padding(.horizontal, Spacing.s2)
		.padding(.vertical, Spacing.s1)
		.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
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
			.minimumScaleFactor(0.8)
			.contentShape(.rect)
		}
		.buttonStyle(.plain)
		.popover(isPresented: $isShowingActions, arrowEdge: .bottom) {
			ToBudgetActionsPopover(screen: screen, moveToCategory: {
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

/// "3 Months ▾": Auto, or a fixed count. A count wider than the window is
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
			Label(BudgetMonthsWords.count(screen.monthCount), systemImage: "calendar").labelStyle(.titleOnly)
		}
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
