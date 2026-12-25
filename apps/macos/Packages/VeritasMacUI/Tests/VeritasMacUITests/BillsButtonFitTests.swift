import AppKit
import SwiftUI
import Testing
import VeritasCore
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// A button in Bills › Upcoming never cuts its label short. Income bills say
/// Received where expense bills say Paid, and the tray's actions column was
/// sized for Paid, so the paycheck's button read "Recei…" even at 1240 pt.
/// Checked at the page's narrowest (the minimum window less the sidebar, which
/// holds whether the sidebar sits beside the page or under it) and at the
/// screenshot's width.
@MainActor
@Suite(.serialized)
struct BillsButtonFitTests {
	@MainActor final class Widths {
		var byID: [String: CGFloat] = [:]
	}

	private static var pageWidths: [CGFloat] { [PageMinimumWidthTests.available, BillsScreenshotTests.size.width] }

	@Test func everyPaidAndReceivedButtonShowsItsWholeLabel() async throws {
		for width in Self.pageWidths {
			let (workspace, model) = await Self.loaded()
			try #require(model.tray.contains { $0.isIncome } && model.tray.contains { !$0.isIncome }, "the tray has an income bill and an expense bill")
			let widths = Widths()
			let ids = model.tray.map { "upcoming.\($0.billId).paid" }
			let window = try await host(BillsScreen(workspace: workspace, model: model), width: width, widths: widths) {
				ids.allSatisfy { widths.byID[$0] != nil }
			}
			defer { window.close() }

			for item in model.tray {
				let label = BillWords.paid(isIncome: item.isIncome)
				let natural = Self.naturalWidth(Button(label) {}.buttonStyle(.ghost).controlSize(.small))
				let laidOut = try #require(widths.byID["upcoming.\(item.billId).paid"])
				#expect(laidOut >= natural - 0.5, "at \(Int(width)): \(item.billId)'s \(label) needs \(natural) and got \(laidOut)")
			}
		}
	}

	/// The room the date, amount and actions don't need goes to the names; the
	/// route moves under the name before a name is cut, and an amount never is.
	@Test func everyUpcomingNameAndAmountShowsWhole() async throws {
		for width in Self.pageWidths {
			let (workspace, model) = await Self.loaded()
			let widths = Widths()
			let ids = model.tray.flatMap { ["upcoming.\($0.billId).name", "upcoming.\($0.billId).amount"] }
			let window = try await host(BillsScreen(workspace: workspace, model: model), width: width, widths: widths) {
				ids.allSatisfy { widths.byID[$0] != nil }
			}
			defer { window.close() }

			for item in model.tray {
				let name = UpcomingRow.name(item)
				let naturalName = Self.naturalWidth(Text(name).font(.text(.body, weight: .semibold)))
				let laidOutName = try #require(widths.byID["upcoming.\(item.billId).name"])
				#expect(laidOutName >= naturalName - 0.5, "at \(Int(width)): \(name) needs \(naturalName) and got \(laidOutName)")
				let amount = try #require(model.bill(item.billId)?.draft?.amount ?? item.scheduledAmount.map { .exact(amount: $0) })
				let naturalAmount = Self.naturalWidth(BillAmountLabel(amount: amount, isIncome: item.isIncome, format: model.format, weight: .semibold))
				let laidOutAmount = try #require(widths.byID["upcoming.\(item.billId).amount"])
				#expect(laidOutAmount >= naturalAmount - 0.5, "at \(Int(width)): \(name)'s amount needs \(naturalAmount) and got \(laidOutAmount)")
			}
		}
	}

	@Test func theRouteMovesUnderTheNameOnlyWhenBothDontFit() {
		let widths = BillColumnWidths(status: 0, amount: 156, actions: 110)
		let besides = 2 * Spacing.s4 + UpcomingRow.dateWidth + 156 + 110 + 4 * Spacing.s4
		#expect(!UpcomingRow.stacksRoute(rowWidth: besides + 301, nameWidth: 100, routeWidth: 200, widths: widths))
		#expect(UpcomingRow.stacksRoute(rowWidth: besides + 300, nameWidth: 100, routeWidth: 200, widths: widths))
		#expect(!UpcomingRow.stacksRoute(rowWidth: 0, nameWidth: 100, routeWidth: 200, widths: widths), "not before the row is measured")
	}

	@Test func markReceivedShowsItsWholeLabelWhileAnIncomeBillIsBeingPaid() async throws {
		for width in Self.pageWidths {
			let (workspace, model) = await Self.loaded()
			let income = try #require(model.tray.first { $0.isIncome })
			let id = "upcoming.\(income.billId).markPaid"
			let widths = Widths()
			let window = try await host(BillsScreen(workspace: workspace, model: model, paying: income.billId), width: width, widths: widths) {
				widths.byID[id] != nil
			}
			defer { window.close() }

			let label = BillWords.markPaid(isIncome: true)
			let natural = Self.naturalWidth(Button(label) {}.buttonStyle(.primary).controlSize(.small))
			let laidOut = try #require(widths.byID[id])
			#expect(laidOut >= natural - 0.5, "at \(Int(width)): \(label) needs \(natural) and got \(laidOut)")
		}
	}

	private static func loaded() async -> (WorkspaceModel, BillsModel) {
		let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat())
		await workspace.reopen(document: StubLaunch.budgetDocument)
		let model = BillsModel(workspace: workspace)
		await model.load()
		return (workspace, model)
	}

	private func host(_ view: some View, width: CGFloat, widths: Widths, until ready: () -> Bool) async throws -> NSWindow {
		let size = CGSize(width: width, height: BillsScreenshotTests.size.height)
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
		try #require(ready(), "every button reported its width")
		return window
	}

	private static func naturalWidth(_ button: some View) -> CGFloat {
		NSHostingView(rootView: button.fixedSize()).fittingSize.width
	}
}
