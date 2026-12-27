import AppKit
import SwiftUI
import Testing
import VeritasCore
import VeritasDesign
@testable import VeritasKit
@testable import VeritasMacUI

/// The wall's charts at the sizes its tiles give them. The views draw from the
/// geometry checked here, so a mark that fits in it fits on the tile.
@MainActor
struct WrappedWallLayoutTests {
	nonisolated static let windows = [CGSize(width: 927, height: 560), CGSize(width: 1000, height: 640), CGSize(width: 1280, height: 800), CGSize(width: 1440, height: 900), CGSize(width: 2560, height: 1440)]

	private func model() async -> (WorkspaceModel, WrappedModel) {
		let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat())
		await workspace.reopen(document: StubLaunch.budgetDocument)
		let model = WrappedModel(workspace: workspace, year: 2026, today: WrappedScreenshotTests.today)
		await model.load()
		return (workspace, model)
	}

	private func chart(_ window: CGSize) -> CGSize {
		WrappedTileLayout(tile: WrappedWallGeometry(window: window, tiles: 8).tile).chart
	}

	private func column(_ slot: Int, _ share: Int64?) -> WrappedMoment.Column {
		WrappedMoment.Column(id: "\(slot)", slot: slot, name: "", letter: "", share: share, isBiggest: false, isRefund: (share ?? 0) < 0, spoken: "")
	}

	private func points(_ values: [Int64]) -> [WrappedMoment.Point] {
		values.enumerated().map { WrappedMoment.Point(id: "\($0)", slot: $0, name: "", value: $1, spoken: "") }
	}

	@Test(arguments: windows) func theTilesStayInsideTheWindowsMargins(window: CGSize) {
		for tiles in [1, 4, 5, 8] {
			let wall = WrappedWallGeometry(window: window, tiles: tiles)
			#expect(wall.width <= window.width - WrappedGrid.margin * 2 + 0.01)
			let height = WrappedWallGeometry.titleHeight + (wall.tile.height + WrappedGrid.gutter) * CGFloat(wall.rows)
			#expect(WrappedWallGeometry.top + height + WrappedWallGeometry.bottom <= window.height + 0.01)
		}
		#expect(WrappedWallGeometry(window: CGSize(width: 1280, height: 800), tiles: 8).tile == CGSize(width: 270, height: 230))
	}

	@Test(arguments: windows) func aTilesTextAndChartFillItExactly(window: CGSize) {
		let tile = WrappedWallGeometry(window: window, tiles: 8).tile
		let layout = WrappedTileLayout(tile: tile)
		let faces = NSLayoutManager()
		let figure = NSFont.systemFont(ofSize: layout.figure.rawValue, weight: .heavy)
		let line = NSFont.systemFont(ofSize: TextSize.body.rawValue, weight: .medium)
		#expect(faces.defaultLineHeight(for: figure) <= layout.figureHeight)
		#expect(faces.defaultLineHeight(for: line) * 2 <= WrappedTileLayout.line)
		#expect(layout.chart.height >= 40, "\(layout.chart)")
		#expect(layout.figureHeight + Spacing.s0 + WrappedTileLayout.line + layout.chart.height + layout.padding * 2 < tile.height)
		#expect(layout.chart.width == tile.width - layout.padding * 2)
	}

	@Test(arguments: windows) func theTallestColumnFitsItsChart(window: CGSize) {
		let size = chart(window)
		let frame = CGRect(origin: .zero, size: size)
		let years: [[Int64?]] = [
			[80, 90, 210, 85, 95, 100, 88, 92, 81, 79, 30, nil],
			[1000] + Array(repeating: 1, count: 11),
			[100, -300, 400, 1, -1, 0, 250, 100, 90, 80, 70, 60],
			[-400, -10, 1]
		]
		for year in years {
			let columns = year.enumerated().map { column($0, $1) }
			for typical in [nil, Int64(90), 1200] {
				let geometry = WrappedMonthsGeometry(size: size, columns: columns, reference: typical.map { .init(share: $0, label: "") })
				let floor = geometry.showsInitials ? size.height - 20 : size.height
				var tallest = CGRect.zero
				for (slot, share) in year.enumerated() {
					guard let share else { continue }
					let bar = geometry.bar(slot, share: share)
					#expect(frame.insetBy(dx: -0.01, dy: -0.01).contains(bar), "\(share) at \(bar) in \(size)")
					#expect(bar.maxY <= floor + 0.01, "a column clears the month initials")
					if bar.height > tallest.height { tallest = bar }
				}
				#expect(tallest.height > 0)
				if let typical { #expect((0...floor).contains(geometry.y(typical))) }
			}
		}
	}

	@Test(arguments: windows) func theHighestPointAndItsMarkFitTheirChart(window: CGSize) {
		let size = chart(window)
		let frame = CGRect(origin: .zero, size: size)
		for values in [[71, 70, 68, 75, 79, 83, 87, 93, 99, 104, 111], [5, 4, 3, 2, 1, 0, -1, -2, -3, -4, -5, -6], [9, 9, 9], [1, 1_000_000_000]] as [[Int64]] {
			let points = points(values)
			let geometry = WrappedLineGeometry(size: size, points: points)
			let floor = geometry.showsInitials ? size.height - 20 : size.height
			for point in points {
				let center = geometry.point(point)
				let mark = CGRect(x: center.x, y: center.y, width: 0, height: 0).insetBy(dx: -WrappedLineGeometry.mark / 2, dy: -WrappedLineGeometry.mark / 2)
				#expect(frame.insetBy(dx: -0.01, dy: -0.01).contains(mark), "\(point.value) at \(mark) in \(size)")
				#expect(mark.maxY <= floor + 0.01, "a mark clears the month initials")
			}
		}
	}

	@Test(arguments: windows) func theCalendarAndTheRankingFitTheirCharts(window: CGSize) {
		let size = chart(window)
		let calendar = WrappedCalendarGeometry.tile(size)
		#expect(calendar.size.width <= size.width + 0.01 && calendar.size.height <= size.height + 0.01, "\(calendar.size) in \(size)")
		#expect(calendar.cell >= 1.5 && calendar.gap > calendar.spacing)
		for count in 1...6 {
			let ranking = WrappedTileRankingLayout(height: size.height, of: count)
			#expect(ranking.rows >= 1 && ranking.height <= size.height, "\(count) rows in \(size)")
			#expect(ranking.showsText, "\(count) rows lose their names in \(size)")
		}
	}

	/// The year this was reported on: every tile has something under its words.
	@Test func everyTileOfTheStubYearHasAChart() async throws {
		let (_, model) = await model()
		for redacted in [false, true] {
			let moments = try #require(model.story(redacted: redacted, hidesNames: redacted)).moments.filter { $0.kind != .opening }
			#expect(moments.count == 8)
			for moment in moments { #expect(moment.chart != nil, "\(moment.kind)") }
		}
	}

	@Test func theWallAtItsSizes() async throws {
		let (workspace, model) = await model()
		model.showWall()
		let pictures = ReportScreenshotTests()
		for size in [CGSize(width: 927, height: 560), CGSize(width: 1000, height: 640), CGSize(width: 1280, height: 800), CGSize(width: 1440, height: 900)] {
			try pictures.render(WrappedStoryView(workspace: workspace, model: model), named: "wall-\(Int(size.width))", size: size, settle: 0.8)
		}
		model.hidesAmounts = true
		try pictures.render(WrappedStoryView(workspace: workspace, model: model), named: "wall-1000-hidden", size: CGSize(width: 1000, height: 640), settle: 0.8)
		var bare = try #require(model.story(redacted: false)).moments
		for index in bare.indices {
			bare[index].chart = nil
			if bare[index].kind == .paidDown { bare[index].detail = nil }
		}
		try pictures.render(WrappedExport.wall(bare, year: 2026, credit: "Household"), named: "wall-without-charts", size: WrappedCanvas.wall, settle: 0.8)
	}
}
