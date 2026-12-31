import Testing
@testable import VeritasMacUI

@MainActor
struct PictureHouseholdTests {
	@Test func theHouseholdOpensWithEverythingVeritasKeeps() async throws {
		try await PictureHousehold.open { _ in }
	}
}
