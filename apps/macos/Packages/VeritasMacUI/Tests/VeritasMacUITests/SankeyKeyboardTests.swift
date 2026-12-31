import AppKit
import SwiftUI
import Testing
import VeritasCore
@testable import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// Money flow by keys: Tab reaches the nodes only, the arrow keys walk a node's
/// ribbons and light each with its amount, and Space opens what is lit.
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

	@Test func rightWalksTheRibbonsLeavingANodeAndLeftTheOnesComingIn() {
		func ribbon(_ flow: Int, from: Int, to: Int, at y: CGFloat) -> SankeyCanvas.Step {
			SankeyCanvas.Step(flow: flow, from: from, to: to, leaves: y, arrives: y)
		}
		let ribbons = [ribbon(0, from: 0, to: 1, at: 0), ribbon(1, from: 1, to: 2, at: 0), ribbon(2, from: 1, to: 3, at: 20)]
		#expect(SankeyCanvas.ribbon(after: nil, from: 1, key: .rightArrow, in: ribbons) == 1)
		#expect(SankeyCanvas.ribbon(after: .flow(1), from: 1, key: .downArrow, in: ribbons) == 2)
		#expect(SankeyCanvas.ribbon(after: .flow(2), from: 1, key: .downArrow, in: ribbons) == 2, "the last ribbon stays put")
		#expect(SankeyCanvas.ribbon(after: .flow(2), from: 1, key: .upArrow, in: ribbons) == 1)
		#expect(SankeyCanvas.ribbon(after: .flow(2), from: 1, key: .leftArrow, in: ribbons) == 0)
		#expect(SankeyCanvas.ribbon(after: nil, from: 0, key: .leftArrow, in: ribbons) == nil, "nothing comes into the first column")
	}

	@Test(.enabled("the Mac's keyboard navigation setting is off") { await MainActor.run { NSApplication.shared.isFullKeyboardAccessEnabled } })
	func tabStopsAtNodesAndTheArrowsLightARibbonThatSpaceOpens() async throws {
		let opened = Opened()
		let format = MoneyFormat(currencySymbol: "")
		let window = TakeoverWindow(size: CGSize(width: 800, height: 480)) {
			SankeyCanvas(report: Self.report, format: format) { opened.nodes.append($0) }
		}
		defer { window.close() }
		let income = "sankey.node.income"
		_ = try await Press.find(income, in: window)
		var reached: Set<String> = []
		for _ in 0..<8 {
			window.window.selectNextKeyView(nil)
			await window.settle(0.1)
			for id in ["sankey.flow.incomeCategory.paycheck.income", "sankey.flow.income.category.groceries"] where isFocused(id, in: window) {
				reached.insert(id)
			}
			if isFocused(income, in: window) { break }
		}
		#expect(reached.isEmpty, "Tab never stops on a ribbon")
		try #require(isFocused(income, in: window), "Tab reaches the node")

		await window.pressNow(.right)
		let readout = Press.element("sankey.readout", in: window.host)
		#expect(readout.map(Press.spoken).map { $0.joined(separator: " ") }?.contains("Total → Groceries") == true, "Right lights the ribbon leaving the node, with its amount")

		await window.pressNow(.space)
		#expect(await window.until(5) { opened.nodes.last?.key.id == "groceries" }, "Space opens the node the lit ribbon carries money to")
	}

	@Test func voiceOverPressesARibbonThoughThePointerPassesThroughIt() async throws {
		let opened = Opened()
		let window = TakeoverWindow(size: CGSize(width: 800, height: 480)) {
			SankeyCanvas(report: Self.report, format: MoneyFormat(currencySymbol: "")) { opened.nodes.append($0) }
		}
		defer { window.close() }
		let flow = "sankey.flow.income.category.groceries"
		let ribbon = try await Press.find(flow, in: window)
		#expect((ribbon.value(forKey: "accessibilityHelp") as? String)?.isEmpty == false, "the ribbon has a hint, as the nodes do")
		try await Press.press(flow, in: window)
		#expect(await window.until(5) { opened.nodes.last?.key.id == "groceries" })
	}

	/// In a month that spends more than comes in, Total has nothing to open. The window is never shown.
	@Test func onlyWhatAnswersAPressIsAButtonToVoiceOver() async throws {
		let none = ReportLabels(hidden: false, archived: false, deleted: false, closedGoal: false, needsReview: false)
		func node(_ kind: SankeyNodeKind, _ id: String?, _ name: String, _ value: Int64, count: UInt64, column: UInt8) -> SankeyNode {
			SankeyNode(key: SankeyNodeKey(kind: kind, id: id), name: name, value: value, labels: none, count: count, column: column)
		}
		let report = SankeyReport(
			first: "2026-11", last: "2026-11",
			nodes: [
				node(.incomeCategory, "paycheck", "Paycheck", 40_000, count: 2, column: 0), node(.shortfall, nil, "", 20_000, count: 0, column: 0),
				node(.income, nil, "", 60_000, count: 0, column: 1), node(.category, "groceries", "Groceries", 50_000, count: 3, column: 2),
				node(.unallocated, nil, "", 10_000, count: 0, column: 2)
			],
			flows: [
				SankeyFlow(from: 0, to: 2, value: 40_000), SankeyFlow(from: 1, to: 2, value: 20_000),
				SankeyFlow(from: 2, to: 3, value: 50_000), SankeyFlow(from: 2, to: 4, value: 10_000)
			]
		)
		let window = UnshownWindow(size: CGSize(width: 800, height: 480)) {
			SankeyCanvas(report: report, format: MoneyFormat(currencySymbol: "")) { _ in }
		}
		defer { window.close() }
		func isButton(_ id: String) async throws -> Bool {
			Press.attribute("AXRole", of: try await window.element("sankey.\(id)")) as? String == NSAccessibility.Role.button.rawValue
		}
		for id in ["node.incomeCategory.paycheck", "node.shortfall", "node.category.groceries", "flow.income.category.groceries"] {
			#expect(try await isButton(id), "\(id) is a button")
		}
		for id in ["node.income", "node.unallocated", "flow.income.unallocated"] {
			#expect(try await !isButton(id), "\(id) opens nothing")
		}
	}

	private func isFocused(_ identifier: String, in window: TakeoverWindow) -> Bool {
		guard let button = Press.element(identifier, in: window.host), button.responds(to: NSSelectorFromString("isAccessibilityFocused")) else { return false }
		return button.value(forKey: "accessibilityFocused") as? Bool == true
	}
}
