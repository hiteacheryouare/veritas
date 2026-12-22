import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// The Rules area says "envelope" (PLAN.md §5.4), while the rule Actual reads
/// keeps its `category` field: a rule saved in Veritas opens unchanged in Actual.
@MainActor
struct RulesEnvelopeWordsTests {
	typealias F = AllFeatures

	private struct StoredPart: Equatable {
		let field: String
		let op: String
		let value: String?
	}

	private struct StoredRule: Equatable {
		let conditions: [StoredPart]
		let actions: [StoredPart]
		/// Both columns re-serialized with sorted keys, so a byte-level change shows.
		let canonical: [String]
	}

	private func parts(_ json: String) throws -> (parts: [StoredPart], canonical: String) {
		let list = try #require(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [[String: Any]], "\(json)")
		let parts = list.map { part in
			StoredPart(field: part["field"] as? String ?? "", op: part["op"] as? String ?? "", value: part["value"] as? String)
		}
		let canonical = try JSONSerialization.data(withJSONObject: list, options: [.sortedKeys])
		return (parts, String(decoding: canonical, as: UTF8.self))
	}

	private func stored(_ budget: RealBudget, rule id: String) async throws -> StoredRule {
		let rows = try await budget.sqlite("SELECT conditions, actions FROM rules WHERE id = '\(id)'")
		let row = try #require(rows.first, "the rule is in the file Actual reads")
		let conditions = try parts(row[0])
		let actions = try parts(row[1])
		return StoredRule(conditions: conditions.parts, actions: actions.parts, canonical: [conditions.canonical, actions.canonical])
	}

	@Test func aRuleThatSetsAnEnvelopeReadsEnvelopeAndIsStoredAsActualsCategory() async throws {
		try await RealBudget.with { budget in
			let model = RulesModel(workspace: budget.workspace)
			await model.load()
			let before = Set(model.rules.map(\.id))
			model.startNew()
			model.editing?.draft = RuleDraft(
				stage: .default, conditionsOp: .and,
				conditions: [
					RuleCondition(field: .importedPayee, op: .contains, value: .text(text: "Hardware Store")),
					RuleCondition(field: .category, op: .is, value: .id(id: F.household))
				],
				actions: [RuleAction(op: .set, field: .category, value: .id(id: F.gifts), splitIndex: 0)]
			)
			#expect(await model.save(), "\(String(describing: model.editing?.problem))")
			let created = try #require(model.rules.first { !before.contains($0.id) })

			let household = try #require(model.names.category(F.household))
			let gifts = try #require(model.names.category(F.gifts))
			let sentence = created.conditions.map { RuleWords.condition($0, names: model.names, format: model.format) }
				+ created.actions.map { RuleWords.action($0, names: model.names, format: model.format) }
			#expect(sentence.contains("envelope is \(household)"))
			#expect(sentence.contains("set envelope to \(gifts)"))
			#expect(!sentence.joined().localizedCaseInsensitiveContains("category"), "\(sentence)")

			let file = try await stored(budget, rule: created.id)
			#expect(file.conditions.map(\.field) == ["imported_description", "category"])
			#expect(file.conditions.last == StoredPart(field: "category", op: "is", value: F.household))
			#expect(file.actions == [StoredPart(field: "category", op: "set", value: F.gifts)])
		}
	}

	@Test func savingAnExistingEnvelopeRuleWithoutChangesLeavesItsFileRowAlone() async throws {
		try await RealBudget.with { budget in
			let model = RulesModel(workspace: budget.workspace)
			await model.load()
			let rule = try #require(model.rules.first { rule in
				rule.access == .editable && rule.actions.contains { $0.field == .category }
			}, "all-features has an editable rule that sets an envelope")
			let before = try await stored(budget, rule: rule.id)
			#expect(before.actions.contains { $0.field == "category" })

			model.edit(rule)
			#expect(await model.save(), "\(String(describing: model.editing?.problem))")

			let after = try await stored(budget, rule: rule.id)
			#expect(after.canonical == before.canonical)
		}
	}
}
