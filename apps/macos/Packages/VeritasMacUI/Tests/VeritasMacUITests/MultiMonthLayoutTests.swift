import AppKit
import SwiftUI
import Testing
import VeritasCore
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// design/layouts.md, multi-month budget: the header holds its three lines
/// in 64 points, and the widest figures a month shows fit their share of the
/// narrowest month without shrinking.
@MainActor
struct MultiMonthLayoutTests {
	private func size(_ view: some View) -> CGSize {
		NSHostingView(rootView: view).fittingSize
	}

	@Test(arguments: [true, false])
	func theMonthHeaderFitsItsNameToBudgetAndColumnHeads(showsSpent: Bool) async throws {
		let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat(), preferences: InMemoryDefaults())
		workspace.chooseMonthCount(3)
		await workspace.reopen(document: StubLaunch.budgetDocument)
		let screen = BudgetScreenModel(workspace: workspace, month: StubBudget.month)
		await screen.fit(3)
		await screen.open()
		let sheet = try #require(screen.sheet)
		let head = MonthHead(sheet: sheet, screen: screen, showsSpent: showsSpent, moveToCategory: {})
			.frame(width: MonthsLayout.monthColumn)
		#expect(size(head).height <= MonthsLayout.header, "the header needs \(size(head).height)")
	}

	private let layout = MonthFigures(shares: MonthsLayout.shares(showsSpent: true))
	/// The narrowest month, inside its hairline and padding.
	private let room = MonthsLayout.monthColumn - 1 - 2 * Spacing.s2

	private func width(_ amount: Int64, available: Bool = false) -> CGFloat {
		let format = MoneyFormat()
		if available {
			return size(AvailableLabel(amount: amount, tone: amount < 0 ? .overspent : .available, format: format, showsWord: false)).width
		}
		return size(Text(format.amount(amount)).font(.figures(.body))).width
	}

	private func expectEveryDigitShows(_ ideals: [CGFloat], _ columns: [(end: CGFloat, width: CGFloat)], sourceLocation: SourceLocation = #_sourceLocation) {
		for index in ideals.indices {
			#expect(columns[index].width >= ideals[index], "figure \(index) needs \(ideals[index]) of \(columns[index].width)", sourceLocation: sourceLocation)
			if index > 0 {
				#expect(columns[index - 1].end <= columns[index].end - ideals[index] - layout.spacing, "figure \(index - 1) clears figure \(index)", sourceLocation: sourceLocation)
			}
		}
	}

	@Test func fourDigitFiguresKeepTheirColumnsRightEdges() {
		let ideals = [width(999_999), width(999_999), width(999_999, available: true)]
		let shares = layout.widths(room, count: 3)
		let columns = layout.columns(room, ideals: ideals)
		let grid = [shares[0], shares[0] + layout.spacing + shares[1], room]
		#expect(zip(columns.map(\.end), grid).allSatisfy { abs($0 - $1) < 0.001 }, "every row lines up: \(columns.map(\.end))")
		expectEveryDigitShows(ideals, columns)
	}

	@Test func aWideAvailableMovesOnlyItsOwnRowsFiguresLeft() {
		let ideals = [width(165_000), width(0), width(-1_234_567, available: true)]
		let shares = layout.widths(room, count: 3)
		let columns = layout.columns(room, ideals: ideals)
		#expect(columns[2].end == room, "Available keeps its edge")
		#expect(columns[1].end < shares[0] + layout.spacing + shares[1], "Spent moves left of it")
		expectEveryDigitShows(ideals, columns)
	}

	@Test func aWideFirstFigureTakesRoomFromTheFigureBesideIt() {
		let total = size(Text(MoneyFormat().amount(181_000)).font(.figures(.body, weight: .semibold))).width
		let shares = layout.widths(room - 20, count: 3)
		let ideals = [max(total, shares[0] + 4), width(172_000), width(9_000)]
		let columns = layout.columns(room - 20, ideals: ideals)
		#expect(abs(columns[2].end - (room - 20)) < 0.001)
		expectEveryDigitShows(ideals, columns)
	}

	/// The hand check at the 1470 Auto boundary: a group's 1,810.00 sat 8 points from its
	/// 1,720.00. At the narrowest month a group row keeps the single-month column gap.
	@Test func aGroupRowKeepsTheColumnGapAtTheNarrowestMonth() {
		#expect(layout.spacing == EnvelopeLayout.columnGap)
		let semibold = { (amount: Int64) in self.size(Text(MoneyFormat().amount(amount)).font(.figures(.body, weight: .semibold))).width }
		for amounts: [Int64] in [[181_000, -172_000, 9_000], [999_999, -999_999, 999_999]] {
			let ideals = amounts.map(semibold)
			let columns = layout.columns(room, ideals: ideals)
			for index in ideals.indices.dropFirst() {
				let gap = columns[index].end - ideals[index] - columns[index - 1].end
				#expect(gap >= EnvelopeLayout.columnGap - 0.001, "\(amounts): figure \(index - 1) is \(gap) from figure \(index)")
			}
			#expect(columns.first.map { $0.end - ideals[0] } ?? -1 >= 0, "\(amounts) all fit the month")
		}
	}
}
