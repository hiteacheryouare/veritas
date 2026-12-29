import AppKit
import SwiftUI
import Testing
import VeritasCore
@testable import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// Money flow's ribbons by keys: Tab reaches each after the nodes, lights it with its amount, and Space opens it.
@MainActor
@Suite(.serialized, .processGlobals)
struct SankeyKeyboardTests {
	private typealias Press = ConfirmButtonPressTests

	@MainActor
	private final class Opened {
		var nodes: [SankeyNode] = []
	}

	private static let report: SankeyReport = {
		let none = ReportLabels(hidden: false, archived: false, deleted: false, closedGoal: false, needsReview: false)
		func node(_ kind: SankeyNodeKind, _ id: String?, _ name: String, column: UInt8) -> SankeyNode {
			SankeyNode(key: SankeyNodeKey(kind: kind, id: id), name: name, value: 60_000, labels: none, count: 3, column: column)
		}
		return SankeyReport(
			first: "2026-11", last: "2026-11",
			nodes: [node(.incomeCategory, "paycheck", "Paycheck", column: 0), node(.income, nil, "", column: 1), node(.category, "groceries", "Groceries", column: 2)],
			flows: [SankeyFlow(from: 0, to: 1, value: 60_000), SankeyFlow(from: 1, to: 2, value: 60_000)]
		)
	}()

	@Test(.enabled("the Mac's keyboard navigation setting is off") { await MainActor.run { NSApplication.shared.isFullKeyboardAccessEnabled } })
	func tabReachesARibbonLightsItAndSpaceOpensIt() async throws {
		let opened = Opened()
		let format = MoneyFormat(currencySymbol: "")
		let window = TakeoverWindow(size: CGSize(width: 800, height: 480)) {
			SankeyCanvas(report: Self.report, format: format) { opened.nodes.append($0) }
		}
		defer { window.close() }
		let flow = "sankey.flow.income.category.groceries"
		_ = try await Press.find(flow, in: window)
		for _ in 0..<8 where !isFocused(flow, in: window) {
			window.window.selectNextKeyView(nil)
			await window.settle(0.1)
		}
		try #require(isFocused(flow, in: window), "Tab reaches the ribbon")
		let readout = Press.element("sankey.readout", in: window.host)
		#expect(readout.map(Press.spoken).map { $0.joined(separator: " ") }?.contains("Income → Groceries") == true, "the focused ribbon is lit with its amount")

		await window.pressNow(.space)
		#expect(await window.until(5) { opened.nodes.last?.key.id == "groceries" }, "Space opens the node the ribbon carries money to")
	}

	private func isFocused(_ identifier: String, in window: TakeoverWindow) -> Bool {
		guard let button = Press.element(identifier, in: window.host), button.responds(to: NSSelectorFromString("isAccessibilityFocused")) else { return false }
		return button.value(forKey: "accessibilityFocused") as? Bool == true
	}
}
