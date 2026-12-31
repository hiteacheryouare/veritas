import AppKit
import SwiftUI
import Testing
import VeritasCore
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// The month stepper marks the calendar month with a dot and offers Today from
/// any other month. Pictures go to target/screenshots/month.
@MainActor
@Suite(.serialized, .processGlobals)
struct MonthMarkerScreenshotTests {
	static let output = URL(filePath: #filePath)
		.deletingLastPathComponent()
		.appending(path: "../../../../../../target/screenshots/month")
		.standardizedFileURL

	private func screen(at month: Month) async -> BudgetScreenModel {
		let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat())
		await workspace.reopen(document: StubLaunch.budgetDocument)
		let screen = BudgetScreenModel(workspace: workspace, month: month)
		await screen.load()
		return screen
	}

	@Test func theStepperMarksThisMonthAndOffersTodayFromOthers() async throws {
		try await AppClock.$override.withValue(AppClock(day: "2026-11-15")) {
			let here = await screen(at: StubBudget.month)
			#expect(!here.isAwayFromThisMonth())
			try render(MonthStepper(screen: here, isEditing: false), named: "stepper-this-month")
			let away = await screen(at: Month(year: 2026, month: 10))
			#expect(away.isAwayFromThisMonth())
			try render(MonthStepper(screen: away, isEditing: false), named: "stepper-other-month")
			await away.goToThisMonth()
			#expect(!away.isAwayFromThisMonth())
		}
	}

	@Test func theRangePickerNamesThisMonthInItsChoices() throws {
		let picker = MonthRangePicker(period: ReportPeriod(first: Month(year: 2026, month: 9), last: Month(year: 2026, month: 11)), thisMonth: Month(year: 2026, month: 11), apply: { _, _ in })
		try render(picker, named: "range-picker")
	}

	private func render(_ view: some View, named name: String) throws {
		try FileManager.default.createDirectory(at: Self.output, withIntermediateDirectories: true)
		for (appearance, suffix) in [(NSAppearance.Name.aqua, "light"), (.darkAqua, "dark")] {
			let host = NSHostingView(rootView: view.padding(24).tint(Color.accentFill).background(.surfaceWindow))
			host.frame.size = host.fittingSize
			let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
			window.appearance = NSAppearance(named: appearance)
			window.contentView = host
			host.layoutSubtreeIfNeeded()
			RunLoop.main.run(until: .now.addingTimeInterval(0.3))
			host.frame.size = host.fittingSize
			host.layoutSubtreeIfNeeded()
			let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
			host.cacheDisplay(in: host.bounds, to: bitmap)
			let png = try #require(bitmap.representation(using: .png, properties: [:]))
			try png.write(to: Self.output.appending(path: "\(name)-\(suffix).png"))
		}
	}
}
