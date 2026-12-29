import AppKit
import SwiftUI
import Testing
import VeritasCore
import VeritasKit
@testable import VeritasMacUI

/// Three months side by side on fixtures/synthetic/all-features through the
/// real core, for the website guide: the stub budget repeats one month.
@MainActor
@Suite(.serialized, .processGlobals)
struct BudgetMonthsSyntheticScreenshotTests {
	static let output = URL(filePath: #filePath)
		.deletingLastPathComponent()
		.appending(path: "../../../../../../target/screenshots/budget")
		.standardizedFileURL

	@Test func threeMonthsOfTheSyntheticBudget() async throws {
		try await AppClock.$override.withValue(AppClock(day: "2026-10-20")) {
			let budgets = URL.temporaryDirectory.appending(path: "veritas-months-shot-\(UUID().uuidString)", directoryHint: .isDirectory)
			defer { try? FileManager.default.removeItem(at: budgets) }
			let (library, panels) = RealBudgets.library(in: budgets)
			let workspace = WorkspaceModel(library: library, format: MoneyFormat(), panels: panels, preferences: InMemoryDefaults())
			workspace.chooseMonthCount(nil)
			await workspace.importActualZip(RealBudgets.fixture("all-features"))
			try #require(workspace.phase == .open)
			let screen = BudgetScreenModel(workspace: workspace, month: Month(year: 2026, month: 10))
			await screen.fit(MonthsLayout.fitting(pageWidth: 1028))
			await screen.open()
			try render(BudgetScreen(workspace: workspace, screen: screen).frame(width: 1028, height: 760), named: "budget-months-synthetic")
			await workspace.closeBudget()
		}
	}

	private func render(_ view: some View, named name: String) throws {
		try FileManager.default.createDirectory(at: Self.output, withIntermediateDirectories: true)
		for (appearance, suffix) in [(NSAppearance.Name.aqua, "light"), (.darkAqua, "dark")] {
			let host = NSHostingView(rootView: view.tint(Color.accentFill).background(.surfaceRaised))
			host.frame.size = host.fittingSize
			let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
			window.isReleasedWhenClosed = false
			defer { window.close() }
			window.appearance = NSAppearance(named: appearance)
			window.contentView = host
			host.layoutSubtreeIfNeeded()
			RunLoop.main.run(until: .now.addingTimeInterval(0.4))
			host.layoutSubtreeIfNeeded()
			let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
			host.cacheDisplay(in: host.bounds, to: bitmap)
			let png = try #require(bitmap.representation(using: .png, properties: [:]))
			try png.write(to: Self.output.appending(path: "\(name)-\(suffix).png"))
		}
	}
}
