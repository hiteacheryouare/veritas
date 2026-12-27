import AppKit
import SwiftUI
import Testing
import VeritasCore
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// The real large dialogs, on the real core, at the window sizes people use: every step of
/// each one keeps its title row and footer on the card, so nothing is clipped off its top
/// or bottom. The dialog's own frame must sit inside the card, and the card inside the window.
@MainActor
@Suite(.serialized)
struct TakeoverRealFitTests {
	typealias J = TakeoverJourneyTests

	nonisolated static let sizes = [CGSize(width: 1280, height: 800), CGSize(width: 900, height: 600)]

	@MainActor
	final class Frame {
		var rect: CGRect = .zero
		var window: CGRect = .zero
	}

	struct Measured<Content: View>: View {
		let frame: Frame
		@ViewBuilder let content: () -> Content

		var body: some View {
			content().onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame.rect = $0 }
		}
	}

	/// The dialog presented over a window-filling view whose global frame places the window's
	/// content, since a titled window's global space starts above its title bar.
	struct Presented<Content: View>: View {
		let frame: Frame
		let size: TakeoverSize
		@ViewBuilder let content: () -> Content

		var body: some View {
			PresentedOnce(size: size) { Measured(frame: frame, content: content) }
				.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame.window = $0 }
		}
	}

	/// Where the takeover draws the card for `size` in the window's content.
	static func card(_ size: TakeoverSize, in window: CGRect, dialog: CGRect) -> CGRect {
		let maxHeight = window.height - 2 * Spacing.s5
		let height = size == .large ? min(Size.dialogLargeHeight, maxHeight) : min(dialog.height, maxHeight)
		return CGRect(x: window.midX - size.width / 2, y: window.midY - height / 2, width: size.width, height: height)
	}

	static func misfit(_ name: String, _ frame: Frame, _ size: TakeoverSize, in window: CGSize) -> String? {
		let dialog = frame.rect
		guard dialog.height > 0, frame.window.size == window else { return "\(name): the dialog never laid out in a \(window) window (\(frame.window))" }
		let card = card(size, in: frame.window, dialog: dialog)
		let bounds = frame.window.insetBy(dx: 0, dy: Spacing.s5)
		guard card.insetBy(dx: -0.5, dy: -0.5).contains(dialog), bounds.insetBy(dx: -0.5, dy: -0.5).contains(card) else {
			return "\(name) at \(Int(window.width))×\(Int(window.height)): the dialog spans \(dialog.minY)…\(dialog.maxY), the card \(card.minY)…\(card.maxY)"
		}
		return nil
	}

	// MARK: CSV import

	/// Monarch's export header, from fixtures/synthetic/providers/csv/monarch.csv, with enough
	/// accounts, categories and rows that every step is taller than the card.
	static func monarchExport() -> Data {
		let accounts = ["Everyday Checking", "Rainy Day Savings", "Sapphire Card", "Joint Checking", "Holiday Fund", "Brokerage Cash"]
		let categories = ["Dining", "Groceries", "Paycheck", "Rent", "Utilities", "Fuel", "Pharmacy", "Gifts", "Travel", "Streaming", "Pets", "Insurance", "Phone", "Coffee Shops"]
		var lines = ["Date,Merchant,Category,Account,Original Statement,Notes,Amount,Tags,Owner,Id"]
		for row in 0..<48 {
			let day = String(format: "2026-11-%02d", row % 28 + 1)
			let amount = row % 7 == 0 ? "2500.00" : String(format: "-%d.%02d", 4 + row * 3, row * 7 % 100)
			lines.append("\(day),Merchant number \(row) with a longer name,\(categories[row % categories.count]),\(accounts[row % accounts.count]),STATEMENT \(row),,\(amount),,Sam,m-\(row)")
		}
		return Data(lines.joined(separator: "\n").utf8)
	}

	@Test(arguments: sizes)
	func everyStepOfTheCSVImportFitsItsCard(window size: CGSize) async throws {
		try await withAllFeaturesBudget { workspace in
			let model = CsvImportModel(workspace: workspace, file: Self.monarchExport(), fileName: "Monarch export.csv", source: .app(expected: nil), today: "2026-12-01")
			let frame = Frame()
			let window = TakeoverWindow(size: size) { Presented(frame: frame, size: .large) { CsvImportSheet(model: model) } }
			defer { window.close() }
			var misfits: [String] = []
			// The first step waits on the sheet's first render and four core reads while the whole parallel run is starting.
			try #require(await window.until(180) { model.problem != nil || (model.mapper != nil && model.canContinueFromMapper) }, "the Monarch file maps")
			try #require(model.canContinueFromMapper, "the Monarch file maps: \(String(describing: model.problem))")
			await window.settle(0.4)
			misfits += [Self.misfit("mapper", frame, .large, in: size)].compactMap { $0 }

			await model.continueFromMapper()
			try #require(await window.until(60) { model.step == .accounts }, "\(model.steps), \(String(describing: model.problem))")
			await window.settle(0.4)
			misfits += [Self.misfit("accounts", frame, .large, in: size)].compactMap { $0 }

			for index in model.accountDrafts.indices { model.setAccount(index, pick: .existing(J.checking)) }
			await model.settle()
			model.next()
			try #require(await window.until(60) { model.step == .categories }, "\(String(describing: model.problem))")
			await window.settle(0.4)
			misfits += [Self.misfit("categories", frame, .large, in: size)].compactMap { $0 }

			await model.settle()
			model.next()
			try #require(await window.until(60) { model.step == .review && model.canApply }, "\(String(describing: model.problem))")
			await window.settle(0.4)
			misfits += [Self.misfit("review", frame, .large, in: size)].compactMap { $0 }
			#expect(misfits.isEmpty, "\(misfits.joined(separator: "\n"))")
		}
	}

	// MARK: YNAB import

	@Test(arguments: sizes)
	func everyStepOfTheYNABImportFitsItsCard(window size: CGSize) async throws {
		let budgets = URL.temporaryDirectory.appending(path: "veritas-fit-ynab-\(UUID().uuidString)", directoryHint: .isDirectory)
		defer { try? FileManager.default.removeItem(at: budgets) }
		let (library, panels) = RealBudgets.library(in: budgets)
		let workspace = WorkspaceModel(library: library, localSettings: InMemoryBudgetSettings(), format: MoneyFormat(), panels: panels)
		let model = YnabImportModel(workspace: workspace, library: library, files: try TakeoverFormEditsTests.ynabFiles(), today: "2026-12-01")
		let frame = Frame()
		let window = TakeoverWindow(size: size) { Presented(frame: frame, size: .large) { YnabImportSheet(model: model) } }
		defer { window.close() }
		var misfits: [String] = []
		try #require(await window.until(60) { !model.currencies.isEmpty })
		model.choose(currency: "USD")
		model.name = "A budget brought over from YNAB with a long name"
		await model.settle()
		try #require(await window.until(60) { model.canContinue }, "\(model.blockers)")
		await window.settle(0.4)
		misfits += [Self.misfit("basics", frame, .large, in: size)].compactMap { $0 }

		model.next()
		try #require(await window.until(60) { model.step == .accounts })
		await window.settle(0.4)
		misfits += [Self.misfit("accounts", frame, .large, in: size)].compactMap { $0 }
		model.setKind(.checking, for: "Checking")
		model.setKind(.savings, for: "Savings")
		await model.settle()
		try #require(await window.until(60) { model.canContinue })

		model.next()
		try #require(await window.until(60) { model.step == .categories })
		await window.settle(0.4)
		misfits += [Self.misfit("categories", frame, .large, in: size)].compactMap { $0 }
		try #require(await window.until(60) { model.canContinue })

		model.next()
		try #require(await window.until(60) { model.step == .review })
		await window.settle(0.4)
		misfits += [Self.misfit("review", frame, .large, in: size)].compactMap { $0 }
		#expect(misfits.isEmpty, "\(misfits.joined(separator: "\n"))")
		await workspace.closeBudget()
	}

	// MARK: Rule editor

	@Test(arguments: sizes)
	func aRuleWithManyConditionsAndActionsFitsItsCard(window size: CGSize) async throws {
		try await withAllFeaturesBudget { workspace in
			let rules = RulesModel(workspace: workspace)
			await rules.load()
			rules.startNew()
			let draft = try #require(rules.editing?.draft)
			let condition = try #require(draft.conditions.first)
			let action = try #require(draft.actions.first)
			rules.editing?.draft.conditions = Array(repeating: condition, count: 10)
			rules.editing?.draft.actions = Array(repeating: action, count: 6)
			let frame = Frame()
			let window = TakeoverWindow(size: size) { Presented(frame: frame, size: .large) { RuleEditorSheet(model: rules) } }
			defer { window.close() }
			try #require(await window.until(60) { window.center.isActive && frame.rect.height > 0 })
			await window.settle(0.6)
			#expect(Self.misfit("rule editor", frame, .large, in: size) == nil, "\(Self.misfit("rule editor", frame, .large, in: size) ?? "")")
		}
	}

	// MARK: Bill editor

	@Test(arguments: sizes)
	func theBillEditorFitsTheWindowNewAndExisting(window size: CGSize) async throws {
		try await withAllFeaturesBudget { workspace in
			let bills = BillsModel(workspace: workspace)
			await bills.load()
			var misfits: [String] = []
			for existing in [false, true] {
				if existing {
					await bills.edit(try #require(bills.bills.first))
				} else {
					await bills.startNew(.bill)
				}
				let editing = try #require(bills.editing)
				let frame = Frame()
				let window = TakeoverWindow(size: size) { Presented(frame: frame, size: .medium) { BillEditor(model: bills, editing: editing) } }
				try #require(await window.until(60) { window.center.isActive && frame.rect.height > 0 })
				await window.settle(0.6)
				misfits += [Self.misfit(existing ? "an existing bill" : "a new bill", frame, .medium, in: size)].compactMap { $0 }
				window.close()
				bills.cancelEditing()
			}
			#expect(misfits.isEmpty, "\(misfits.joined(separator: "\n"))")
		}
	}

	// MARK: Tax buckets

	@Test(arguments: sizes)
	func theTaxBucketsDialogFitsItsCard(window size: CGSize) async throws {
		try await withAllFeaturesBudget { workspace in
			let model = TaxSetupModel(workspace: workspace)
			let frame = Frame()
			let window = TakeoverWindow(size: size) { Presented(frame: frame, size: .medium) { TaxSetupSheet(model: model) } }
			defer { window.close() }
			try #require(await window.until(60) { model.isLoaded && window.center.isActive && frame.rect.height > 0 })
			await window.settle(0.6)
			#expect(Self.misfit("tax buckets", frame, .medium, in: size) == nil, "\(Self.misfit("tax buckets", frame, .medium, in: size) ?? "")")
		}
	}

	// MARK: Settings

	@Test(arguments: sizes)
	func everySettingsSectionFitsItsCard(window size: CGSize) async throws {
		let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat())
		await workspace.reopen(document: StubLaunch.budgetDocument)
		var misfits: [String] = []
		for group in SettingsGroup.allCases {
			let frame = Frame()
			let window = TakeoverWindow(size: size) { Presented(frame: frame, size: .large) { SettingsPopup(model: workspace, group: group) } }
			try #require(await window.until(60) { window.center.isActive && frame.rect.height > 0 })
			await window.settle(0.4)
			misfits += [Self.misfit("Settings › \(group.rawValue)", frame, .large, in: size)].compactMap { $0 }
			window.close()
		}
		#expect(misfits.isEmpty, "\(misfits.joined(separator: "\n"))")
	}
}
