import AppKit
import SwiftUI
import Testing
import VeritasCore
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// A bill card never cuts its Mark Paid… or its amount short, and the pay
/// popover's Mark Received fits as well as Mark Paid. Checked at the page's
/// narrowest (the minimum window less the sidebar, which holds whether the
/// sidebar sits beside the page or under it) and at the screenshot's width.
@MainActor
@Suite(.serialized)
struct BillsButtonFitTests {
	@MainActor final class Widths {
		var byID: [String: CGFloat] = [:]
	}

	private static var pageWidths: [CGFloat] { [PageMinimumWidthTests.available, BillsScreenshotTests.size.width] }

	private static func cards(_ model: BillsModel) throws -> [BillCard] {
		let overview = try #require(model.overview)
		return overview.needsYou + overview.comingUp
	}

	@Test func everyMarkPaidButtonOnACardShowsItsWholeLabel() async throws {
		for width in Self.pageWidths {
			let (workspace, model) = await Self.loaded()
			let payable = try Self.cards(model).filter { !($0.autoPost && $0.status == .upcoming) }
			try #require(!payable.isEmpty, "the stub has cards with Mark Paid…")
			let widths = Widths()
			let ids = payable.map { "bill.\($0.billId).markPaid" }
			let window = try await host(BillsScreen(workspace: workspace, model: model), width: width, widths: widths) {
				ids.allSatisfy { widths.byID[$0] != nil }
			}
			defer { window.close() }

			for card in payable {
				let label = BillWords.markPaidEllipsis(isIncome: card.receives)
				let natural = Self.naturalWidth(Button(label) {}.buttonStyle(.ghost).controlSize(.small))
				let laidOut = try #require(widths.byID["bill.\(card.billId).markPaid"])
				#expect(laidOut >= natural - 0.5, "at \(Int(width)): \(card.billId)'s \(label) needs \(natural) and got \(laidOut)")
			}
		}
	}

	@Test func everyCardsAmountShowsWhole() async throws {
		for width in Self.pageWidths {
			let (workspace, model) = await Self.loaded()
			let cards = try Self.cards(model)
			let widths = Widths()
			let ids = cards.map { "bill.\($0.billId).amount" }
			let window = try await host(BillsScreen(workspace: workspace, model: model), width: width, widths: widths) {
				ids.allSatisfy { widths.byID[$0] != nil }
			}
			defer { window.close() }

			for card in cards {
				let natural = Self.naturalWidth(BillMoney(figure: card.amount, look: BillLook(card), format: model.format, word: BillWords.cardWord(card)))
				let laidOut = try #require(widths.byID["bill.\(card.billId).amount"])
				#expect(laidOut >= natural - 0.5, "at \(Int(width)): \(card.billId)'s amount needs \(natural) and got \(laidOut)")
			}
		}
	}

	@Test func thePayPopoversMarkReceivedFitsAsWellAsMarkPaid() async throws {
		let (_, model) = await Self.loaded()
		let cards = try Self.cards(model)
		let income = try #require(cards.first { $0.receives }, "the stub has money coming in")
		let bill = try #require(cards.first { !$0.receives })
		for card in [income, bill] {
			let id = "bill.\(card.billId).pay.confirm"
			let widths = Widths()
			let window = try await host(BillPayPopover(card: card, model: model) {}, width: BillPayPopover.width, widths: widths) {
				widths.byID[id] != nil
			}
			defer { window.close() }

			let label = BillWords.markPaid(isIncome: card.receives)
			let natural = Self.naturalWidth(Button(label) {}.buttonStyle(.primary))
			let laidOut = try #require(widths.byID[id])
			#expect(laidOut >= natural - 0.5, "\(label) needs \(natural) and got \(laidOut)")
		}
	}

	private static func loaded() async -> (WorkspaceModel, BillsModel) {
		let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat())
		await workspace.reopen(document: StubLaunch.budgetDocument)
		let model = BillsModel(workspace: workspace)
		await model.load()
		return (workspace, model)
	}

	/// Tall enough that every lane is laid out, since the grids are lazy.
	private func host(_ view: some View, width: CGFloat, widths: Widths, until ready: () -> Bool) async throws -> NSWindow {
		let size = CGSize(width: width, height: 2_400)
		let host = NSHostingView(rootView: view
			.environment(\.frameReported) { id, reported in widths.byID[id] = reported.width }
			.frame(width: size.width, height: size.height))
		let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
		window.isReleasedWhenClosed = false
		window.contentView = host
		for _ in 0..<100 where !ready() {
			host.layoutSubtreeIfNeeded()
			try await Task.sleep(for: .milliseconds(20))
		}
		try #require(ready(), "every control reported its width")
		return window
	}

	private static func naturalWidth(_ view: some View) -> CGFloat {
		NSHostingView(rootView: view.fixedSize()).fittingSize.width
	}
}
