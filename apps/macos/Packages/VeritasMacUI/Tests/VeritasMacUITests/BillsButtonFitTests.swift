import AppKit
import SwiftUI
import Testing
import VeritasCore
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// A bill card never cuts or shrinks its amount or its Mark Paid…, the three
/// figures fit their columns, cards in a row are one height, and the pay
/// popover's Mark Received fits as well as Mark Paid. Checked at the page's
/// narrowest (the minimum window less the sidebar, which holds whether the
/// sidebar sits beside the page or under it), at the screenshot's width, and
/// just past the four-across break, where a card is at its narrowest.
@MainActor
@Suite(.serialized, .processGlobals)
struct BillsButtonFitTests {
	@MainActor final class Frames {
		var byID: [String: CGRect] = [:]
		func natural(_ id: String) -> CGFloat? { byID["natural.\(id)"]?.width }
	}

	private static var pageWidths: [CGFloat] {
		let scrollBar: CGFloat = 16
		let fourAcross = 4 * BillsScreen.cardWidth + 3 * Spacing.s4 + 2 * Spacing.s5 + scrollBar
		return [PageMinimumWidthTests.available, BillsScreenshotTests.size.width, fourAcross]
	}

	private static func cards(_ model: BillsModel) throws -> [BillCard] {
		try #require(model.overview != nil)
		return model.cards
	}

	@Test func everyMarkPaidButtonOnACardShowsItsWholeLabel() async throws {
		for width in Self.pageWidths {
			let (workspace, model) = await Self.loaded()
			let payable = try Self.cards(model).filter { !($0.autoPost && $0.status == .upcoming) }
			try #require(!payable.isEmpty, "the stub has cards with Mark Paid…")
			let frames = Frames()
			let naturals = Dictionary(uniqueKeysWithValues: payable.map { card in
				("bill.\(card.billId).markPaid", AnyView(Button(BillWords.markPaidEllipsis(isIncome: card.receives)) {}.buttonStyle(.ghost).controlSize(.small)))
			})
			let window = try await host(BillsScreen(workspace: workspace, model: model), width: width, frames: frames, naturals: naturals)
			defer { window.close() }

			for card in payable {
				let label = BillWords.markPaidEllipsis(isIncome: card.receives)
				let natural = try #require(frames.natural("bill.\(card.billId).markPaid"))
				let laidOut = try #require(frames.byID["bill.\(card.billId).markPaid"]).width
				#expect(laidOut >= natural - 0.5, "at \(Int(width)): \(card.billId)'s \(label) needs \(natural) and got \(laidOut)")
			}
		}
	}

	/// The figures never scale, so an amount is whole as long as it stays
	/// inside its card; when one line doesn't fit, it takes a second.
	@Test func everyCardsAmountStaysInsideItsCard() async throws {
		for width in Self.pageWidths {
			let (workspace, model) = await Self.loaded()
			let cards = try Self.cards(model)
			let frames = Frames()
			let ids = cards.flatMap { ["bill.\($0.billId).amount", "bill.\($0.billId).card"] }
			let window = try await host(BillsScreen(workspace: workspace, model: model), width: width, frames: frames, waitingFor: ids)
			defer { window.close() }

			for card in cards {
				let amount = try #require(frames.byID["bill.\(card.billId).amount"])
				let surface = try #require(frames.byID["bill.\(card.billId).card"])
				let overrun = amount.maxX - (surface.maxX - Spacing.s4)
				#expect(overrun <= 0.5, "at \(Int(width)): \(card.billId)'s amount runs \(overrun) past its card")
			}
		}
	}

	@Test func theThreeFiguresFitTheirColumns() async throws {
		for width in Self.pageWidths {
			let (workspace, model) = await Self.loaded()
			let frames = Frames()
			let columns = ["bills.leftToPay", "bills.paid", "bills.comingIn"]
			let window = try await host(BillsScreen(workspace: workspace, model: model), width: width, frames: frames, waitingFor: columns)
			defer { window.close() }

			let figures = try columns.map { try #require(frames.byID[$0]) }
			for (index, figure) in figures.enumerated() {
				#expect(figure.maxX <= width - Spacing.s5 - Spacing.s4 + 0.5, "at \(Int(width)): \(columns[index]) runs past the card")
				if index > 0, figure.minY == figures[index - 1].minY {
					#expect(figures[index - 1].maxX <= figure.minX, "at \(Int(width)): \(columns[index - 1]) runs into \(columns[index])")
				}
			}
		}
	}

	@Test func cardsInARowAreOneHeight() async throws {
		for width in Self.pageWidths {
			let (workspace, model) = await Self.loaded()
			let overview = try #require(model.overview)
			let frames = Frames()
			let lanes = [
				overview.needsYou.map { "bill.\($0.billId).card" },
				overview.comingUp.map { "bill.\($0.billId).card" },
				overview.paychecks.map { "bill.\($0.billId).card" },
			]
			let window = try await host(BillsScreen(workspace: workspace, model: model), width: width, frames: frames, waitingFor: lanes.flatMap(\.self))
			defer { window.close() }

			if width >= BillsScreenshotTests.size.width {
				let comingUp = try overview.comingUp.map { try #require(frames.byID["bill.\($0.billId).card"]) }
				#expect(Set(comingUp.map { $0.minY.rounded() }).count < comingUp.count, "at \(Int(width)): cards sit side by side")
			}
			for lane in lanes {
				let rows = Dictionary(grouping: try lane.map { try #require(frames.byID[$0]) }) { $0.minY.rounded() }
				for (top, row) in rows {
					let heights = row.map(\.height)
					#expect((heights.max() ?? 0) - (heights.min() ?? 0) < 0.5, "at \(Int(width)): the row at \(top) has heights \(heights)")
				}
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
			let label = BillWords.markPaid(isIncome: card.receives)
			let frames = Frames()
			let window = try await host(BillPayPopover(card: card, model: model) {}, width: BillPayPopover.width, frames: frames, naturals: [id: AnyView(Button(label) {}.buttonStyle(.primary))])
			defer { window.close() }

			let natural = try #require(frames.natural(id))
			let laidOut = try #require(frames.byID[id]).width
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

	/// Each natural copy is laid out unseen in the same window, so it measures
	/// with the page's display scale and environment.
	private func host(_ view: some View, width: CGFloat, frames: Frames, naturals: [String: AnyView] = [:], waitingFor waited: [String] = []) async throws -> NSWindow {
		let size = CGSize(width: width, height: 2_400)
		let root = ZStack(alignment: .topLeading) {
			view
			VStack(alignment: .leading) {
				ForEach(naturals.keys.sorted(), id: \.self) { id in
					naturals[id]?.fixedSize().reportsFrame("natural.\(id)")
				}
			}
			.fixedSize()
			.opacity(0)
			.allowsHitTesting(false)
			.accessibilityHidden(true)
		}
		let host = NSHostingView(rootView: root
			.environment(\.frameReported) { id, reported in frames.byID[id] = reported }
			.frame(width: size.width, height: size.height))
		let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
		window.isReleasedWhenClosed = false
		window.contentView = host
		let ids = waited + naturals.keys.flatMap { [$0, "natural.\($0)"] }
		for _ in 0..<100 where !ids.allSatisfy({ frames.byID[$0] != nil }) {
			host.layoutSubtreeIfNeeded()
			try await Task.sleep(for: .milliseconds(20))
		}
		try #require(ids.allSatisfy { frames.byID[$0] != nil }, "every control reported its frame")
		host.layoutSubtreeIfNeeded()
		try await Task.sleep(for: .milliseconds(100))
		return window
	}
}
