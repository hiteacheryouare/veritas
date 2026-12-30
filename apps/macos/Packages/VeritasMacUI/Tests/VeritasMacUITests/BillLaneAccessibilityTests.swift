import AppKit
import SwiftUI
import Testing
import VeritasKit
@testable import VeritasMacUI

/// A bill lane holding a single card keeps that card's own name, so VoiceOver and the journeys can find it.
@MainActor
@Suite(.serialized, .processGlobals)
struct BillLaneAccessibilityTests {
	private func bills(showsCalendar: Bool) async -> TakeoverWindow {
		let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat())
		await workspace.reopen(document: StubLaunch.budgetDocument)
		return TakeoverWindow(size: CGSize(width: 1100, height: 800)) { BillsScreen(workspace: workspace, showsCalendar: showsCalendar) }
	}

	@Test func theOnlyPausedBillIsNamedInItsLane() async throws {
		try await AppClock.$override.withValue(AppClock(day: "2026-11-15")) {
			let window = await bills(showsCalendar: false)
			defer { window.close() }
			try await ConfirmButtonPressTests.press("bills.paused", in: window)
			_ = try await ConfirmButtonPressTests.find("bill.gym", in: window)
		}
	}

	@Test func aDayWithOneBillNamesItsCard() async throws {
		try await AppClock.$override.withValue(AppClock(day: "2026-11-15")) {
			let window = await bills(showsCalendar: true)
			defer { window.close() }
			try await ConfirmButtonPressTests.press("bills.calendar.day.2026-11-15", in: window)
			_ = try await ConfirmButtonPressTests.find("calendar.electric.due", in: window)
		}
	}
}
