import AppKit
import SwiftUI
import Testing
import VeritasCore
@testable import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// A click outside a data-entry dialog, through the real takeover and the real core:
/// once the person has typed, the click is refused and nothing is lost; on an
/// untouched dialog it closes as × would. Esc, × and the click all run a dialog's
/// own close, so YNAB's cancel runs however it is closed. A window that changes
/// appearance while a form is up keeps what was typed.
///
/// The scrim's tap gesture can't be driven from a hosted window, so these call
/// the center's `closeFromOutside`, which is all the gesture does.
@MainActor
@Suite(.serialized)
struct TakeoverFormEditsTests {
	typealias J = TakeoverJourneyTests

	// MARK: Move money

	@Test func aClickOutsideMoveMoneyAfterTypingAnAmountKeepsTheAmount() async throws {
		try await withAllFeaturesBudget { workspace in
			let before = try await balances(workspace)
			let move = MoveMoneyModel(workspace: workspace, fromID: J.checking)
			let window = TakeoverWindow { PresentedOnce(size: .medium) { MoveMoneySheet(model: move) } }
			defer { window.close() }
			try #require(await window.until { !move.accounts.isEmpty })
			await window.settle(0.5)
			try await window.focusAmountField()
			try await window.type("250")

			window.center.closeFromOutside(try #require(window.center.entries.last))

			#expect(await !window.until(1) { window.center.entries.isEmpty }, "the dialog stays with 250 in it")
			#expect(move.amount.text == "250")
			await window.press(.escape)
			#expect(await window.until { window.center.entries.isEmpty }, "Esc still closes it")
			#expect(try await balances(workspace) == before)
		}
	}

	@Test func aClickOutsideAnUntouchedMoveMoneyClosesIt() async throws {
		try await withAllFeaturesBudget { workspace in
			let move = MoveMoneyModel(workspace: workspace, fromID: J.checking)
			let window = TakeoverWindow { PresentedOnce(size: .medium) { MoveMoneySheet(model: move) } }
			defer { window.close() }
			try #require(await window.until { !move.accounts.isEmpty })
			await window.settle(0.8)

			window.center.closeFromOutside(try #require(window.center.entries.last))

			#expect(await window.until { window.center.entries.isEmpty }, "nothing was typed, so the click closes it")
		}
	}

	// MARK: Move budget

	@Test func aClickOutsideMoveBudgetAfterTypingKeepsTheAmountAndMovesNothing() async throws {
		try await withScreen { screen, _ in
			let before = budgeted(screen)
			let window = TakeoverWindow { PresentedOnce(size: .small) { MoveBudgetSheet(screen: screen, from: J.groceries) } }
			defer { window.close() }
			try await window.waitForTextFocus()
			try await window.selectAllAndType("40")

			window.center.closeFromOutside(try #require(window.center.entries.last))

			#expect(await !window.until(1) { window.center.entries.isEmpty }, "the dialog stays with 40 in it")
			await window.press(.return)
			#expect(await window.until { window.center.entries.isEmpty }, "and Return still moves it")
			await screen.load()
			#expect(budgeted(screen)[J.groceries] == before[J.groceries].map { $0 - 4_000 })
		}
	}

	@Test func aClickOutsideAnUntouchedMoveBudgetClosesIt() async throws {
		try await withScreen { screen, _ in
			let window = TakeoverWindow { PresentedOnce(size: .small) { MoveBudgetSheet(screen: screen, from: J.groceries) } }
			defer { window.close() }
			try await window.waitForTextFocus()
			await window.settle(0.5)

			window.center.closeFromOutside(try #require(window.center.entries.last))

			#expect(await window.until { window.center.entries.isEmpty })
		}
	}

	// MARK: Bill editor

	@Test func aClickOutsideANewBillAfterTypingItsNameKeepsTheEditor() async throws {
		try await withAllFeaturesBudget { workspace in
			let bills = BillsModel(workspace: workspace)
			await bills.load()
			let count = bills.bills.count
			await bills.startNew(.bill)
			let editing = try #require(bills.editing)
			let window = TakeoverWindow { PresentedOnce(size: .medium) { BillEditor(model: bills, editing: editing) } }
			defer { window.close() }
			try await window.waitForTextFocus()
			try await window.type("Water bill")

			window.center.closeFromOutside(try #require(window.center.entries.last))

			#expect(await !window.until(1) { window.center.entries.isEmpty }, "the editor stays with the name in it")
			#expect(Self.fieldShowing("Water bill", in: window), "the typed name is still in its field")
			await window.press(.escape)
			#expect(await window.until { window.center.entries.isEmpty })
			await bills.load()
			#expect(bills.bills.count == count, "no bill was made")
		}
	}

	@Test func aClickOutsideAnUntouchedNewBillClosesIt() async throws {
		try await withAllFeaturesBudget { workspace in
			let bills = BillsModel(workspace: workspace)
			await bills.load()
			await bills.startNew(.bill)
			let editing = try #require(bills.editing)
			let window = TakeoverWindow { PresentedOnce(size: .medium) { BillEditor(model: bills, editing: editing) } }
			defer { window.close() }
			try await window.waitForTextFocus()
			await window.settle(0.8)

			window.center.closeFromOutside(try #require(window.center.entries.last))

			let closed = await window.until { window.center.entries.isEmpty }
			#expect(closed, "nothing was typed, so the click closes it")
		}
	}

	@Test func aClickOutsideAnUntouchedExistingBillClosesIt() async throws {
		try await withAllFeaturesBudget { workspace in
			let bills = BillsModel(workspace: workspace)
			await bills.load()
			await bills.edit(try #require(bills.bills.first))
			let editing = try #require(bills.editing)
			let window = TakeoverWindow { PresentedOnce(size: .medium) { BillEditor(model: bills, editing: editing) } }
			defer { window.close() }
			try #require(await window.until { window.center.isActive })
			await window.settle(0.8)

			window.center.closeFromOutside(try #require(window.center.entries.last))

			#expect(await window.until { window.center.entries.isEmpty })
		}
	}

	// MARK: Rule editor

	@Test func aClickOutsideANewRuleAfterTypingKeepsTheEditor() async throws {
		try await withAllFeaturesBudget { workspace in
			let rules = RulesModel(workspace: workspace)
			await rules.load()
			let count = rules.rules.count
			rules.startNew()
			let window = TakeoverWindow { PresentedOnce(size: .large) { RuleEditorSheet(model: rules) } }
			defer { window.close() }
			try #require(await window.until { window.center.isActive })
			await window.settle(0.5)
			try await window.focusFirstPlainField()
			try await window.type("Corner Cafe")
			#expect(rules.editing?.draft.conditions.first?.value == .text(text: "Corner Cafe"), "the typing reached the draft")

			window.center.closeFromOutside(try #require(window.center.entries.last))

			#expect(await !window.until(1) { window.center.entries.isEmpty }, "the editor stays with the condition in it")
			#expect(rules.editing?.draft.conditions.first?.value == .text(text: "Corner Cafe"))
			await window.press(.escape)
			#expect(await window.until { window.center.entries.isEmpty })
			await rules.load()
			#expect(rules.rules.count == count, "no rule was made")
		}
	}

	@Test func aClickOutsideAnUntouchedRuleClosesIt() async throws {
		try await withAllFeaturesBudget { workspace in
			let rules = RulesModel(workspace: workspace)
			await rules.load()
			rules.startNew()
			let window = TakeoverWindow { PresentedOnce(size: .large) { RuleEditorSheet(model: rules) } }
			defer { window.close() }
			try #require(await window.until { window.center.isActive })
			await window.settle(0.8)

			window.center.closeFromOutside(try #require(window.center.entries.last))

			#expect(await window.until { window.center.entries.isEmpty })
		}
	}

	// MARK: A dialog whose close does more: YNAB

	/// Esc is the × button's own key equivalent (`.cancelAction`), so pressing Esc runs the × button.
	enum Way: String, CaseIterable { case escape, outsideClick }

	@Test(arguments: Way.allCases)
	func everyWayOfClosingYNABRunsItsCancelOnce(_ way: Way) async throws {
		try await withYnab { workspace, model, cancels in
			let window = presentYnab(workspace)
			defer { window.close() }
			try #require(await window.until { !model.currencies.isEmpty })
			await window.settle(0.5)

			switch way {
			case .escape: await window.press(.escape)
			case .outsideClick: window.center.closeFromOutside(try #require(window.center.entries.last))
			}

			#expect(await window.until { window.center.entries.isEmpty }, "\(way) closes the import")
			#expect(workspace.ynabImport == nil)
			await window.settle(0.3)
			#expect(cancels.count == 1, "\(way) ran YNAB's cancel \(cancels.count) times")
		}
	}

	@Test func aClickOutsideYNABAfterRenamingTheBudgetKeepsItOpenAndCancelsNothing() async throws {
		try await withYnab { workspace, model, cancels in
			let window = presentYnab(workspace)
			defer { window.close() }
			try #require(await window.until { !model.currencies.isEmpty })
			await window.settle(0.5)
			try await window.waitForTextFocus()
			try await window.selectAllAndType("Household")

			window.center.closeFromOutside(try #require(window.center.entries.last))

			#expect(await !window.until(1) { window.center.entries.isEmpty })
			#expect(model.name == "Household")
			#expect(cancels.count == 0)
			await window.press(.escape)
			#expect(await window.until { window.center.entries.isEmpty })
			#expect(cancels.count == 1)
		}
	}

	// MARK: The window changes while a form is up

	@Test func switchingToDarkWhileTypingKeepsWhatWasTypedAndTheClickStillRefused() async throws {
		try await withAllFeaturesBudget { workspace in
			workspace.sheet = .addTransaction
			let window = TakeoverWindow {
				Color.clear.takeover(item: Binding(get: { workspace.sheet }, set: { workspace.sheet = $0 }), size: .medium) { _ in
					TransactionSheet(workspace: workspace, accountID: J.checking)
				}
			}
			defer { window.close() }
			window.window.appearance = NSAppearance(named: .aqua)
			try await window.waitForTextFocus()
			try await window.type("Trait Payee")
			let entry = try #require(window.center.entries.last?.id)

			window.window.appearance = NSAppearance(named: .darkAqua)
			await window.settle(0.6)

			#expect(window.center.entries.map(\.id) == [entry], "the same dialog is still up")
			#expect(Self.fieldShowing("Trait Payee", in: window), "the payee survived the appearance change")
			window.center.closeFromOutside(try #require(window.center.entries.last))
			#expect(await !window.until(1) { workspace.sheet == nil }, "the typed payee still keeps the dialog open")
			await window.press(.escape)
			#expect(await window.until { workspace.sheet == nil })
		}
	}

	// MARK: Two windows

	@Test func typingLandsAfterAnotherWindowTakesTheTextEditor() async throws {
		let first = TakeoverWindow { TypedField() }
		defer { first.close() }
		let second = TakeoverWindow { TypedField() }
		defer { second.close() }
		try await first.focusFirstPlainField()
		try await second.focusFirstPlainField()
		try await first.type("Corner Cafe")
		#expect(Self.fieldShowing("Corner Cafe", in: first))
		#expect(!Self.fieldShowing("Corner Cafe", in: second))
	}

	private struct TypedField: View {
		@State private var text = ""

		var body: some View { TextField("Name", text: $text) }
	}

	// MARK: Helpers

	static func fieldShowing(_ text: String, in window: TakeoverWindow) -> Bool {
		TakeoverWindow.textField(in: window.host) { $0.stringValue == text } != nil
			|| (window.window.firstResponder as? NSTextView)?.string == text
	}

	private func presentYnab(_ workspace: WorkspaceModel) -> TakeoverWindow {
		TakeoverWindow(size: CGSize(width: 1100, height: 760)) {
			Color.clear.takeover(item: Binding(get: { workspace.ynabImport }, set: { workspace.ynabImport = $0 }), size: .large) { model in
				YnabImportSheet(model: model)
			}
		}
	}

	@MainActor final class Count {
		var count = 0
	}

	private func withYnab(_ body: (WorkspaceModel, YnabImportModel, Count) async throws -> Void) async throws {
		let budgets = URL.temporaryDirectory.appending(path: "veritas-takeover-ynab-\(UUID().uuidString)", directoryHint: .isDirectory)
		defer { try? FileManager.default.removeItem(at: budgets) }
		let (library, panels) = RealBudgets.library(in: budgets)
		let workspace = WorkspaceModel(library: library, localSettings: InMemoryBudgetSettings(), format: MoneyFormat(), panels: panels)
		let cancels = Count()
		let model = YnabImportModel(
			workspace: workspace, library: library, files: try Self.ynabFiles(), today: "2026-12-01", cancelled: { cancels.count += 1 }
		)
		workspace.ynabImport = model
		try await body(workspace, model, cancels)
		await workspace.closeBudget()
	}

	static func ynabFiles() throws -> [YnabFile] {
		try ["checking-Register.csv", "checking-Plan.csv"].map { name in
			let url = URL(filePath: #filePath).deletingLastPathComponent()
				.appending(path: "../../../../../../fixtures/synthetic/providers/ynab/\(name)").standardizedFileURL
			return YnabFile(name: name, bytes: try Data(contentsOf: url))
		}
	}

	private func balances(_ workspace: WorkspaceModel) async throws -> [String: Int64] {
		let list = try #require(await workspace.report { try await $0.accounts() })
		return Dictionary(uniqueKeysWithValues: list.accounts.map { ($0.id, $0.total) })
	}

	private func budgeted(_ screen: BudgetScreenModel) -> [String: Int64] {
		Dictionary(uniqueKeysWithValues: (screen.sheet?.groups ?? []).flatMap(\.envelopes).map { ($0.id, $0.budgeted) })
	}

	private func withScreen(_ body: (BudgetScreenModel, WorkspaceModel) async throws -> Void) async throws {
		try await withAllFeaturesBudget { workspace in
			let screen = BudgetScreenModel(workspace: workspace, month: J.october)
			await screen.load()
			try await body(screen, workspace)
		}
	}
}
