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
		}
	}
}
