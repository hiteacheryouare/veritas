import AppKit
import SwiftUI
import Testing
import VeritasCore
@testable import VeritasKit
@testable import VeritasMacUI

/// What's typed in one row and not in the draft yet stays with that row when the row above it goes.
@MainActor
@Suite(.serialized, .processGlobals)
struct TypedInItsRowTests {
	private typealias Press = ConfirmButtonPressTests
	private typealias Drawn = SaveAsksForWhatIsThereTests.Drawn

	private static func words(_ word: String) -> RuleCondition { RuleCondition(field: .importedPayee, op: .oneOf, value: .texts(texts: [word])) }
	private static func amount(_ amount: Int64) -> RuleCondition { RuleCondition(field: .amount, op: .is, value: .amount(amount: amount)) }

	private func rules(_ workspace: WorkspaceModel, _ conditions: [RuleCondition], _ actions: [RuleAction] = []) async -> RulesModel {
		let rules = RulesModel(workspace: workspace)
		await rules.load()
		let category = RuleAction(op: .set, field: .category, value: .id(id: rules.names.categoryGroups.first { !$0.isIncome }?.envelopes.first?.id), splitIndex: 0)
		rules.editing = RuleEditing(id: nil, draft: RuleDraft(stage: .default, conditionsOp: .and, conditions: conditions, actions: actions.isEmpty ? [category] : actions))
		return rules
	}

	private func removeButtons(_ label: String, in drawn: Drawn) -> [NSObject] {
		func walk(_ element: Any) -> [NSObject] {
			let own = Press.attribute("AXTitle", of: element) as? String == label && Press.attribute("AXRole", of: element) as? String == "AXButton"
			return (own ? [element as? NSObject].compactMap(\.self) : []) + (Press.attribute("AXChildren", of: element) as? [Any] ?? []).flatMap(walk)
		}
		return walk(drawn.host)
	}

	@Test func aWordInARule() async throws {
		try await withAllFeaturesBudget { workspace in
			let rules = await rules(workspace, [Self.words("cafe"), Self.words("market"), Self.words("harbor")])
			let known = Set(rules.rules.map(\.id)), drawn = Drawn(RuleEditorSheet(model: rules))
			let remove = try #require(try await drawn.element("ruleEditor.condition.0.remove"))
			try #require(drawn.fields("Add").count == 3)
			try await drawn.type("amber", in: drawn.fields("Add")[0])
			try await drawn.type("lamp", in: drawn.fields("Add")[2])
			drawn.press(remove)
			_ = try await drawn.elementNow("")
			#expect(drawn.fields("Add").map(\.stringValue) == ["", "lamp"], "the first row's word goes with it, and the last row's stays")

			drawn.press(try #require(try await drawn.element("ruleEditor.save")))
			for _ in 0..<200 where rules.editing != nil || rules.rules.allSatisfy({ known.contains($0.id) }) { try await Task.sleep(for: .milliseconds(25)) }
			let saved = try #require(rules.rules.first { !known.contains($0.id) }, "\(rules.editing?.problem ?? "")")
			#expect(saved.conditions.map(\.value) == [.texts(texts: ["market"]), .texts(texts: ["harbor", "lamp"])])
		}
	}

	@Test func anAmountInARule() async throws {
		try await withAllFeaturesBudget { workspace in
			let rules = await rules(workspace, [Self.amount(1_000), Self.amount(2_000)]), drawn = Drawn(RuleEditorSheet(model: rules))
			let remove = try #require(try await drawn.element("ruleEditor.condition.0.remove"))
			let fields = TakeoverWindow.views(in: drawn.host, of: FocusingTextField.self)
			try #require(fields.map(\.stringValue) == ["10.00", "20.00"])
			try await drawn.type("7+", in: fields[0])
			try await drawn.type("9+", in: fields[1])
			drawn.press(try #require(drawn.now("ruleEditor.addCondition")))
			_ = try await drawn.elementNow("")
			#expect(TakeoverWindow.views(in: drawn.host, of: FocusingTextField.self).map(\.stringValue) == ["7+", "9+"], "another row changes neither")
			drawn.press(remove)
			_ = try await drawn.elementNow("")
			#expect(TakeoverWindow.views(in: drawn.host, of: FocusingTextField.self).map(\.stringValue) == ["9+"])
			#expect(rules.editing?.draft.conditions.first == Self.amount(2_000))

			drawn.press(try #require(drawn.now("ruleEditor.save")))
			let problem = try #require(try await drawn.element("ruleEditor.problem"))
			#expect(Press.spoken(in: problem).joined().contains("9+"))
		}
	}

	@Test func aPercentInASplit() async throws {
		try await withAllFeaturesBudget { workspace in
			let lines = [UInt32(1), 2].map { RuleAction(op: .setSplitAmount, field: nil, value: .percent(percent: 10), splitIndex: $0) }
			let rules = await rules(workspace, [Self.words("market")], lines), drawn = Drawn(RuleEditorSheet(model: rules))
			let remove = try #require(try await drawn.element("ruleEditor.split.1.remove"))
			try await drawn.type("3x", in: try #require(drawn.fields("10").first))
			#expect(drawn.fields("10").count == 1)
			drawn.press(remove)
			_ = try await drawn.elementNow("")
			#expect(drawn.fields("3x").isEmpty && drawn.fields("10").count == 1)
			try await drawn.type("4x", in: try #require(drawn.fields("10").first))
			drawn.press(try #require(drawn.now("ruleEditor.addSplit") ?? drawn.now("ruleEditor.split.1.addAction")))
			_ = try await drawn.elementNow("")
			#expect(drawn.fields("4x").count == 1)
		}
	}

	@Test func aWordInABillsExtraSettings() async throws {
		try await withAllFeaturesBudget { workspace in
			let bills = BillsModel(workspace: workspace)
			await bills.load()
			await bills.startNew(.bill)
			for word in ["cafe", "market"] {
				bills.editing?.extras?.addBillExtraCondition()
				bills.editing?.extras?.draft.conditions[word == "cafe" ? 0 : 1] = Self.words(word)
			}
			let drawn = Drawn(BillEditor(model: bills, editing: try #require(bills.editing)))
			let remove = try #require(try await drawn.element("billEditor.extra.condition.0.remove"))
			try await drawn.type("amber", in: try #require(drawn.fields("Add").first))
			drawn.press(remove)
			_ = try await drawn.elementNow("")
			#expect(drawn.fields("Add").map(\.stringValue) == [""])
		}
	}

	private func card(_ kind: WidgetKind, _ setUp: (inout WidgetConfig) throws -> Void) async throws -> Drawn {
		let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat())
		await workspace.reopen(document: StubLaunch.budgetDocument)
		let dashboard = DashboardModel(workspace: workspace)
		await dashboard.load()
		let editor = CardEditorModel(workspace: workspace, card: try #require(dashboard.sheets.flatMap(\.cards).first { $0.kind == kind }), kind: kind, target: .new)
		await editor.load()
		try setUp(&editor.config)
		return Drawn(CardEditor(model: editor, reports: []) { _ in true })
	}

	@Test func anAmountInAReportsFilter() async throws {
		let drawn = try await card(.summary) { $0.conditions = [Self.amount(1_000), Self.amount(2_000), Self.amount(3_000)] }
		_ = try #require(try await drawn.element(Drawn.amount))
		try await drawn.type("7+", in: try #require(drawn.fields("10.00").first))
		try await drawn.type("9+", in: try #require(drawn.fields("30.00").first))
		drawn.press(try #require(removeButtons("Remove Filter", in: drawn).first))
		_ = try await drawn.elementNow("")
		#expect(TakeoverWindow.views(in: drawn.host, of: FocusingTextField.self).map(\.stringValue) == ["20.00", "9+"])
	}

	@Test func anAmountInAOneOffWithdrawal() async throws {
		let drawn = try await card(.monteCarlo) {
			var plan = try #require($0.monteCarlo)
			plan.lumpSums = [plan.newLumpSum, plan.newLumpSum]
			(plan.lumpSums[0].amount, plan.lumpSums[1].amount) = (5_100, 5_200)
			$0.monteCarlo = plan
		}
		let remove = try #require(try await drawn.element("widgetConfig.lumpSum.remove"))
		try await drawn.type("7+", in: try #require(drawn.fields("51.00").first))
		try await drawn.type("9+", in: try #require(drawn.fields("52.00").first))
		drawn.press(remove)
		_ = try await drawn.elementNow("")
		#expect(drawn.fields("7+").isEmpty && drawn.fields("9+").count == 1)
	}
}
