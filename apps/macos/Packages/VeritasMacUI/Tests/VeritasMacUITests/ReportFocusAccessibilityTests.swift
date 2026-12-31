import AppKit
import SwiftUI
import Testing
import VeritasCore
import VeritasDesign
import VeritasKit
import VeritasTestSupport
@testable import VeritasMacUI

/// A report opened full size keeps its own name under the screen's, so VoiceOver and the journeys can tell which report is up.
@MainActor
@Suite(.serialized, .processGlobals)
struct ReportFocusAccessibilityTests {
	@Test(arguments: [StandardReport.cashFlow, .netWorth, .incomeVsExpense])
	func aStandardReportIsNamedInsideTheFocusScreen(_ kind: StandardReport) async throws {
		try await AppClock.$override.withValue(AppClock(day: "2026-11-15")) {
			let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat())
			await workspace.reopen(document: StubLaunch.budgetDocument)
			let window = TakeoverWindow(size: CGSize(width: 1100, height: 800)) {
				ReportFocusScreen(workspace: workspace, report: .standard(kind))
			}
			defer { window.close() }
			_ = try await ConfirmButtonPressTests.find("screen.reportFocus", in: window)
			_ = try await ConfirmButtonPressTests.find("report.\(kind.rawValue)", in: window)
		}
	}

	@Test func aStandardReportRowOpensItsReportInTheWholeWorkspace() async throws {
		try await AppClock.$override.withValue(AppClock(day: "2026-11-15")) {
			let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat(), preferences: InMemoryDefaults())
			await workspace.reopen(document: StubLaunch.budgetDocument)
			workspace.go(to: .screen(.reports))
			let suite = TestDefaults.suite("veritas-report-focus")
			defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
			let defaults = try #require(UserDefaults(suiteName: suite))
			let window = TakeoverWindow(size: CGSize(width: 1200, height: 800)) {
				CoveredWorkspace(model: workspace, tour: GuidedTour(defaults: defaults)).environment(ToastCenter.held())
			}
			defer { window.close() }
			try await ConfirmButtonPressTests.press("reportRow.standard:cashFlow", in: window)
			#expect(await window.until(10) { workspace.destination == .report(.standard(.cashFlow)) })
			_ = try await ConfirmButtonPressTests.find("screen.reportFocus", in: window)
			_ = try await ConfirmButtonPressTests.find("report.cashFlow", in: window)
			_ = try await ConfirmButtonPressTests.find("standard.cashFlow.0.opening", in: window)
		}
	}
}
