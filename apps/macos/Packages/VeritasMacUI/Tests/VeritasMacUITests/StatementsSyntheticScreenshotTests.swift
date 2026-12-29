import AppKit
import SwiftUI
import Testing
import VeritasCore
import VeritasKit
@testable import VeritasMacUI

/// The balance sheet of fixtures/synthetic/all-features through the real core,
/// for the website guide, so every figure agrees with the budget's own accounts.
@MainActor
@Suite(.serialized, .processGlobals)
struct StatementsSyntheticScreenshotTests {
	static let output = URL(filePath: #filePath)
		.deletingLastPathComponent()
		.appending(path: "../../../../../../target/screenshots/insights")
		.standardizedFileURL
	static let today = "2026-10-20"

	@Test func theBalanceSheetOfTheSyntheticBudget() async throws {
		try await AppClock.$override.withValue(AppClock(day: Self.today)) {
			let budgets = URL.temporaryDirectory.appending(path: "veritas-statements-shot-\(UUID().uuidString)", directoryHint: .isDirectory)
			defer { try? FileManager.default.removeItem(at: budgets) }
			let (library, panels) = RealBudgets.library(in: budgets)
			let workspace = WorkspaceModel(library: library, localSettings: InMemoryBudgetSettings(), format: MoneyFormat(), panels: panels, preferences: InMemoryDefaults())
			await workspace.importActualZip(RealBudgets.fixture("all-features"))
			try #require(workspace.phase == .open)
			try #require(await workspace.renameBudget(to: "Our Budget"))
			let model = StatementsModel(workspace: workspace, today: Self.today)
			await model.show(.balanceSheet)
			let document = try #require(model.document)
			#expect(document.entity == "Our Budget")
			#expect(document.basis == "As of October 20, 2026")
			try render(StatementsScreen(workspace: workspace, model: model).frame(width: 900, height: 900), named: "statement-balanceSheet-synthetic")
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
