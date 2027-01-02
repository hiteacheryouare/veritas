import AppKit
import SwiftUI
import Testing
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

@MainActor
@Suite(.serialized, .processGlobals)
struct PageArrowKeysTests {
	@Test func noPageBeepsWithItsData() async throws {
		try await withAllFeaturesBudget { workspace in
			try await expectSilence(workspace, "full")
		}
	}

	@Test func noPageBeepsWhileEmpty() async throws {
		let budgets = URL.temporaryDirectory.appending(path: "veritas-arrows-\(UUID().uuidString)", directoryHint: .isDirectory)
		defer { try? FileManager.default.removeItem(at: budgets) }
		let (library, panels) = RealBudgets.library(in: budgets)
		let workspace = WorkspaceModel(library: library, localSettings: InMemoryBudgetSettings(), format: MoneyFormat(), panels: panels)
		await workspace.createBudget(NewBudget(name: "Household", currencyCode: "USD", numberStyle: .commaDot, accounts: [], hasRetirementPlan: false, hasHealthSavingsAccount: false))
		try #require(workspace.phase == .open)
		try await expectSilence(workspace, "empty")
		await workspace.closeBudget()
	}

	@Test func noPageBeepsWhileASuggestionWaits() async throws {
		try await withAllFeaturesBudget { workspace in
			try #require(await workspace.change { try await $0.importProposal(text: try await ConfirmedItemTests.reply(for: workspace), source: .paste) } != nil)
			try await expectSilence("Magic Money, a suggestion waiting") { MagicMoneyScreen(workspace: workspace) }
		}
	}

	@Test func magicMoneyKeepsTheKeysOnceNothingWaits() async throws {
		try await withAllFeaturesBudget { workspace in
			try #require(await workspace.change { try await $0.importProposal(text: try await ConfirmedItemTests.reply(for: workspace), source: .paste) } != nil)
			let id = try #require(try await workspace.quietly { try await $0.proposals() }?.first?.id)
			let window = TakeoverWindow(size: CGSize(width: 1000, height: 1400)) { MagicMoneyScreen(workspace: workspace).environment(ToastCenter.held()) }
			defer { window.close() }
			try await ConfirmButtonPressTests.press("suggestions.dismissAll.\(id)", in: window)
			try #require(await window.until { workspace.overview?.undoName == "Dismiss Suggestions" })
			await window.settle(1)

			#expect(window.window.firstResponder !== window.window, "the page let go of the keys")
			#expect(try await arrowsLeftUnhandled(in: window) == 0)
		}
	}

	private func expectSilence(_ workspace: WorkspaceModel, _ data: String) async throws {
		try await expectSilence("Magic Money, \(data)") { MagicMoneyScreen(workspace: workspace) }
		workspace.chooseMonthCount(1)
		try await expectSilence("Budget, \(data)") { BudgetScreen(workspace: workspace) }
		try await expectSilence("Bills, \(data)") { BillsScreen(workspace: workspace) }
		try await expectSilence("Bill calendar, \(data)", takesKeys: false) { BillsScreen(workspace: workspace, showsCalendar: true) }
		try await expectSilence("Goals, \(data)") { GoalsScreen(workspace: workspace).environment(ToastCenter.held()) }
		try await expectSilence("Wallet, \(data)") { WalletScreen(workspace: workspace) }
		try await expectSilence("Forecast, \(data)") { ForecastScreen(workspace: workspace) }
		try await expectSilence("What-ifs, \(data)") { WhatIfsScreen(workspace: workspace) }
		try await expectSilence("Statements, \(data)") { StatementsScreen(workspace: workspace) }
		try await expectSilence("Tax, \(data)") { TaxScreen(workspace: workspace) }
		try await expectSilence("Net profit, \(data)") { NetProfitScreen(workspace: workspace) }
		try await expectSilence("Sankey, \(data)") { SankeyScreen(workspace: workspace) }
		try await expectSilence("Wrapped, \(data)") { WrappedStoryView(workspace: workspace, year: 2026) }
	}

	private func expectSilence(_ page: String, takesKeys: Bool = true, @ViewBuilder content: () -> some View) async throws {
		let view = content()
		let workspaceAsks = FocusAsks()
		let window = TakeoverWindow(size: CGSize(width: 1200, height: 1000)) {
			HStack(spacing: 0) {
				SidebarStandIn().frame(width: 1, height: 1)
				view.modifier(AskedForKeys(asks: workspaceAsks))
			}
		}
		defer { window.close() }
		await window.settle(1.5)
		workspaceAsks.count += 1
		await window.settle(0.5)
		#expect(!(window.window.firstResponder is SidebarStandIn.Sink) == takesKeys, "\(page) \(takesKeys ? "never took" : "took") the keys, so the count says nothing")
		let unhandled = try await arrowsLeftUnhandled(in: window)
		#expect(unhandled == 0, "\(page) left \(unhandled) of 16 arrow presses unhandled")
	}

	private func arrowsLeftUnhandled(in window: TakeoverWindow) async throws -> Int {
		let keys = try #require(window.window as? KeyWindow)
		for key in [TakeoverWindow.Key.down, .up, .left, .right] {
			for repeats in 0..<4 {
				window.window.sendEvent(NSEvent.keyEvent(
					with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
					windowNumber: window.window.windowNumber, context: nil, characters: key.characters,
					charactersIgnoringModifiers: key.characters, isARepeat: repeats > 0, keyCode: key.code
				)!)
			}
			await window.settle(0.1)
		}
		return keys.unhandledKeys
	}
}

@MainActor
@Observable
private final class FocusAsks {
	var count = 0
}

private struct AskedForKeys: ViewModifier {
	let asks: FocusAsks

	func body(content: Content) -> some View {
		content.environment(\.focusRequest, asks.count)
	}
}

private struct SidebarStandIn: NSViewRepresentable {
	func makeNSView(context: Context) -> NSView { Sink() }
	func updateNSView(_ view: NSView, context: Context) {}

	final class Sink: NSView {
		override var acceptsFirstResponder: Bool { true }
		override func keyDown(with event: NSEvent) {}
		override func viewDidMoveToWindow() {
			super.viewDidMoveToWindow()
			window?.makeFirstResponder(self)
		}
	}
}
