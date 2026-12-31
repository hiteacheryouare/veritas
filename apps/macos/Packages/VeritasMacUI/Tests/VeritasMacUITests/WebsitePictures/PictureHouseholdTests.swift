import Testing
import VeritasCore
import VeritasKit
@testable import VeritasMacUI

@MainActor
struct PictureHouseholdTests {
	@Test func theHouseholdOpensWithEverythingVeritasKeeps() async throws {
		try await PictureHousehold.open { workspace in
			let net = NetProfitModel(workspace: workspace, thisMonth: PictureHousehold.month)
			await net.load()
			let december = try #require(net.report?.months.last)
			#expect(december.expenses.total == 317_132)
			#expect(december.savings.total == 80_000)
			#expect(december.debtPaydown.total == 70_092)
			#expect(december.netProfit.total == -175_932)

			let sankey = SankeyModel(workspace: workspace)
			await sankey.load()
			#expect(sankey.report?.nodes.first { $0.key.kind == .shortfall }?.value == 326_024)

			_ = try await PictureHousehold.envelope("Tax & Insurance", in: workspace)

			let bills = BillsModel(workspace: workspace)
			await bills.load()
			let overview = try #require(bills.overview)
			#expect(overview.needsYou.map(\.shownName) == ["Chimney Inspection", "Phone"])
			#expect(overview.needsYou.first?.date == "2026-12-07")
			#expect(overview.needsYou.first?.status == .missed)
			#expect(overview.paidCards.map(\.shownName) == ["Mortgage", "Internet", "School Paycheck", "Electric", "Car Loan"])
			#expect(overview.paid == 308_352)
			#expect(overview.paused.map(\.shownName) == ["Gym"])
			#expect(bills.bills.filter { $0.filing != .scheduled }.allSatisfy { $0.icon != nil })
			let calendar = BillCalendarModel(workspace: workspace)
			await calendar.load()
			let states = (1...14).flatMap { calendar.day(String(format: "2026-12-%02d", $0))?.entries.map(\.state) ?? [] }
			#expect(states.filter { $0 == .missed }.count == 1)
			#expect(states.filter { $0 == .paid }.count == 4)
		}
	}
}
