import AppKit
import SwiftUI
import Testing
import VeritasCore
@testable import VeritasDesign
@testable import VeritasKit
@testable import VeritasMacUI

/// An amount in a card's or a report's settings is saved as it was typed, or Save stays and says why.
@MainActor
@Suite(.serialized, .processGlobals)
struct ReportAmountTests {
	private typealias Press = ConfirmButtonPressTests

	@MainActor
	private final class Added {
		var config: WidgetConfig?
	}

	private func workspace() async -> WorkspaceModel {
		let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat())
		await workspace.reopen(document: StubLaunch.budgetDocument)
		return workspace
	}

	/// A card with one amount to type, over the 50.00 it opens on.
	private func adding(_ kind: WidgetKind, _ setUp: (inout WidgetConfig) throws -> Void, _ run: (TakeoverWindow, Added) async throws -> Void) async throws {
		let workspace = await workspace(), dashboard = DashboardModel(workspace: workspace), added = Added()
		await dashboard.load()
		let card = try #require(dashboard.sheets.flatMap(\.cards).first { $0.kind == kind })
		let editor = CardEditorModel(workspace: workspace, card: card, kind: kind, target: .new)
		await editor.load()
		try setUp(&editor.config)
		let window = TakeoverWindow(size: CGSize(width: 1100, height: 900)) {
			PresentedOnce(size: .large) {
				CardEditor(model: editor, reports: []) { config in
					added.config = config
					return true
				}
			}
		}
		defer { window.close() }
		await window.settle(0.6)
		try #require(await window.until { TakeoverWindow.textField(in: window.host) { $0 is FocusingTextField } != nil }, "an amount field")
		try await window.focusAmountField()
		try await run(window, added)
	}

	private func savesOnlyWhatWasTyped(_ window: TakeoverWindow, _ added: Added, _ amount: () -> Int64?) async throws {
		try await window.selectAllAndType("100")
		await window.settle(0.4)
		try await window.type("+")
		await window.settle(0.4)
		await window.pressInField(.return)
		let problem = try await Press.find("editor.amountProblem", in: window)
		#expect(Press.spoken(in: problem).joined().contains("100+") && added.config == nil && !window.center.entries.isEmpty)

		let editor = try #require(window.window.firstResponder as? NSTextView)
		editor.insertText("20", replacementRange: NSRange(location: NSNotFound, length: 0))
		await window.pressInField(.return)
		#expect(await window.until(20) { added.config != nil && window.center.entries.isEmpty })
		#expect(amount() == 12_000, "Return straight after the last digit")
	}

	@Test func aFiltersAmount() async throws {
		try await adding(.summary) { $0.conditions = [RuleCondition(field: .amount, op: .is, value: .amount(amount: 5_000))] } _: { window, added in
			try await savesOnlyWhatWasTyped(window, added) { if case .amount(let amount)? = added.config?.conditions.first?.value { amount } else { nil } }
		}
	}

	@Test func aOneOffWithdrawal() async throws {
		try await adding(.monteCarlo) {
			var plan = try #require($0.monteCarlo)
			plan.lumpSums = [plan.newLumpSum]
			plan.lumpSums[0].amount = 5_000
			$0.monteCarlo = plan
		} _: { window, added in
			try await savesOnlyWhatWasTyped(window, added) { added.config?.monteCarlo?.lumpSums.first?.amount }
		}
	}
}
