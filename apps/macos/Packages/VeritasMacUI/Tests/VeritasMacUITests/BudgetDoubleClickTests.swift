import SwiftUI
import Testing
import VeritasCore
@testable import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// Move Budget, Cover and Close, double-clicked with the mouse on the real core
/// (fixtures/synthetic/all-features). A double-click is one change, and its second
/// click alone, as when it lands on a dialog the first one opened, is none.
@MainActor
@Suite(.serialized, .processGlobals)
struct BudgetDoubleClickTests {
	private var current: Month { BudgetScreenModel.currentMonth() }
	private static let funMoney = "b07b454d-836a-4659-877c-e69391584e6b"
	private static let diningOut = "fffcd498-80e7-4984-b378-87cee6b5625c"

	/// Fun Money holding 100.00 and Dining Out 10.00 over.
	private func withScreen(_ body: (BudgetScreenModel, WorkspaceModel) async throws -> Void) async throws {
		try await withAllFeaturesBudget { workspace in
			let screen = BudgetScreenModel(workspace: workspace, month: current)
			await screen.load()
			for (id, available) in [(Self.funMoney, Int64(10_000)), (Self.diningOut, -1_000)] {
				let row = try #require(screen.envelope(id))
				try #require(await workspace.perform(.setBudget(month: current, categoryId: id, amount: row.budgeted - row.available + available)))
			}
			await screen.load()
			try #require(screen.envelope(Self.funMoney)?.available == 10_000 && screen.envelope(Self.diningOut)?.available == -1_000)
			try await body(screen, workspace)
		}
	}

	private func doubleClick(_ identifier: String, in window: TakeoverWindow, _ workspace: WorkspaceModel) async throws {
		let steps = workspace.stepCount
		let point = try await window.middle(of: identifier)
		window.click(point, count: 2)
		await window.settle(0.5)
		#expect(workspace.stepCount == steps, "a second click by itself does nothing")

		window.click(point, count: 1)
		window.click(point, count: 2)
		await window.pressNow(.return)
	}

	@Test func doubleClickingMoveBudgetMovesItOnce() async throws {
		try await withScreen { screen, workspace in
			let before = try #require(screen.sheet)
			let steps = workspace.stepCount
			let window = TakeoverWindow { PresentedOnce(size: .small) { MoveBudgetSheet(screen: screen, from: Self.funMoney) } }
			defer { window.close() }
			try await window.waitForTextFocus()
			try await window.selectAllAndType("40")

			try await doubleClick("moveBudget.move", in: window, workspace)

			#expect(await window.until { window.center.entries.isEmpty }, "it closes")
			await screen.load()
			#expect(workspace.stepCount == steps + 1)
			#expect(screen.envelope(Self.funMoney)?.available == 6_000)
			#expect(screen.sheet?.toBudget == before.toBudget + 4_000)
		}
	}

	@Test func doubleClickingCoverInItsPopoverCoversOnce() async throws {
		try await withScreen { screen, workspace in
			let fun = try #require(screen.envelope(Self.funMoney))
			let missing = max(1_000 - (try #require(screen.sheet).toBudget), 0)
			try #require(await workspace.perform(.setBudget(month: current, categoryId: Self.funMoney, amount: fun.budgeted - missing)))
			await screen.load()
			let before = try #require(screen.sheet)
			try #require(before.toBudget >= 1_000, "To Budget, which the popover opens on, can cover it")
			let steps = workspace.stepCount
			let dining = try #require(screen.envelope(Self.diningOut))
			var closes = 0
			let window = TakeoverWindow { CoverPopover(screen: screen, envelope: dining, split: { _ in }, close: { closes += 1 }) }
			defer { window.close() }

			try await doubleClick("cover.cover", in: window, workspace)

			#expect(await window.until { closes > 0 })
			await window.settle(0.5)
			#expect(closes == 1 && workspace.stepCount == steps + 1)
			await screen.load()
			#expect(screen.envelope(Self.diningOut)?.available == 0)
			#expect(screen.sheet?.toBudget == before.toBudget - 1_000)
		}
	}

	@Test func doubleClickingCoverInItsDialogCoversOnce() async throws {
		try await withScreen { screen, workspace in
			let steps = workspace.stepCount
			let cover = screen.coverSplitter(for: try #require(screen.envelope(Self.diningOut)), from: Self.funMoney)
			try await confirm(cover, saying: "Covered Dining Out", in: workspace)
			await screen.load()
			#expect(workspace.stepCount == steps + 1)
			#expect(screen.envelope(Self.diningOut)?.available == 0)
			#expect(screen.envelope(Self.funMoney)?.available == 9_000)
		}
	}

	@Test func doubleClickingCloseClosesOnceAndUndoBringsItBack() async throws {
		try await withScreen { screen, workspace in
			let before = try #require(screen.sheet)
			let steps = workspace.stepCount
			let toasts = try await confirm(screen.closer(for: Self.funMoney, name: "Fun Money"), saying: "Closed Fun Money", in: workspace)
			await screen.load()
			#expect(workspace.stepCount == steps + 1)
			#expect(screen.sheet?.toBudget == before.toBudget + 10_000)

			await toasts.undoCurrent()
			await screen.load()
			#expect(screen.sheet == before)
		}
	}

	@discardableResult
	private func confirm(_ model: BudgetSplitModel, saying message: String, in workspace: WorkspaceModel) async throws -> ToastCenter {
		let toasts = ToastCenter.held()
		let window = TakeoverWindow { PresentedOnce(size: .medium) { BudgetSplit(model) }.environment(toasts) }
		defer { window.close() }
		try #require(await window.until { window.center.isActive && model.canSave })
		await window.settle(0.8)

		try await doubleClick("split.confirm", in: window, workspace)

		#expect(await window.until { !window.center.isActive }, "it closes")
		#expect(await window.until { toasts.current != nil }, "and offers Undo")
		#expect(toasts.current?.message == message)
		return toasts
	}
}
