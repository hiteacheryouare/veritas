import Foundation
import Testing
import VeritasKit
@testable import VeritasMacUI

/// Every page's toolbar, with its Title Case buttons, fits a 1200 or 1280
/// wide window without sending anything to the » menu. ToolbarFitTests checks
/// the report pages; this covers the rest, registers included.
@MainActor
@Suite(.serialized)
struct ToolbarFitEveryPageTests {
	nonisolated static let pages: [Destination] = Screen.allCases
		.filter { ![.settings, .wrapped].contains($0) }
		.map { Destination.screen($0) }
		+ [.account(id: "checking"), .account(id: "brokerage"), .combined(.all), .combined(.offBudget)]

	@Test(arguments: pages, [1200.0, 1280.0])
	func nothingOnThePagesToolbarGoesIntoTheOverflowMenu(destination: Destination, width: Double) async throws {
		let toolbar = try await ToolbarProbe.toolbar(on: destination, width: width)
		#expect(toolbar.hidden.isEmpty, "in the » menu at \(Int(width)): \(toolbar.hidden), shown: \(toolbar.labels)")
	}
}
