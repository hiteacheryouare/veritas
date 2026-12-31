import Testing
import VeritasCore
import VeritasKit
@testable import VeritasMacUI

@Suite(.serialized, .processGlobals)
@MainActor
struct PictureHouseholdTests {
	@Test func theDashboardIsTheOneANewBudgetOpensWith() async throws {
		func cards(_ page: DashboardPage?) -> [String] {
			(page?.widgets ?? []).map { "\($0.kind) at \($0.x),\($0.y), \($0.width)×\($0.height): \($0.config)" }.sorted()
		}
		let made = try await AppClock.$override.withValue(AppClock(day: PictureHousehold.today)) {
			try await PictureHousehold.newBudget(at: .envelopes) { workspace, _ in cards(try await PictureHousehold.dashboard(of: workspace)) }
		}
		let shown = try await PictureHousehold.open { cards(try await PictureHousehold.dashboard(of: $0)) }
		#expect(made.count == 8)
		#expect(shown == made)
	}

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
			for loan in ["Mortgage", "Car Loan"] {
				let bill = try #require(bills.bills.first { $0.name == loan })
				let paid = bills.names.payees.first { $0.id == bill.payeeId }?.transferAccountId
				#expect(paid.flatMap { bills.names.account($0) } == loan, "\(loan)'s bill pays the \(loan) account")
				#expect(bills.route(bill) == "Checking → Loan Principal")
			}
			let calendar = BillCalendarModel(workspace: workspace)
			await calendar.load()
			let states = (1...14).flatMap { calendar.day(String(format: "2026-12-%02d", $0))?.entries.map(\.state) ?? [] }
			#expect(states.filter { $0 == .missed }.count == 1)
			#expect(states.filter { $0 == .paid }.count == 4)

			let automations = BillsModel(workspace: workspace, page: .automations)
			await automations.load()
			let scheduled = try #require(automations.automations)
			#expect(scheduled.needsYou.map(\.shownName) == ["Snow Removal"])
			#expect(scheduled.needsYou.first?.status == .missed)
			let weekly = try #require(scheduled.comingUp.first { $0.shownName == "Weekly Savings" })
			#expect(weekly.date == "2026-12-21")
			#expect(automations.route(try #require(automations.bill(weekly.billId))) == "Checking → Savings")
			#expect(scheduled.paused.map(\.shownName) == ["Cash Allowance"])
			#expect(scheduled.finished.map(\.shownName) == ["Water Heater"])

			let wallet = WalletModel(workspace: workspace)
			await wallet.reload()
			let cards = wallet.sections.flatMap(\.cards)
			#expect(cards.filter { $0.kind == .gift }.map(\.name) == ["Paper Lantern Books", "Velvet Moth Cinema"])
			#expect(cards.filter { $0.kind == .credit }.map(\.name).sorted() == ["Credit Card", "Travel Card"])
			#expect(wallet.usedUp.map(\.name) == ["Kettle Owl Cafe"])

			#expect(await workspace.pinnedItems().map(\.title) == ["Checking"])

			let forecast = ForecastModel(workspace: workspace, today: { PictureHousehold.today })
			await forecast.load()
			let projected = try #require(forecast.forecast)
			#expect(projected.shortfalls.isEmpty, "\(projected.shortfalls)")
			#expect(projected.baseline.horizons.map(\.netWorth) == [22_141_463, 23_409_390, 25_191_637, 26_181_427])
		}
	}
}
