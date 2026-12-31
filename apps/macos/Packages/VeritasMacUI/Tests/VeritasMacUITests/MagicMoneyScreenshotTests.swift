import AppKit
import SwiftUI
import Testing
import VeritasCore
import VeritasDesign
import VeritasKit
import VeritasTestSupport
@testable import VeritasMacUI

/// Magic Money in each of its states, light and dark, at the page widths a 1000 and a 1440 pt
/// window leave, into target/screenshots/magic-money. The budget is the all-features fixture.
@MainActor
@Suite(.serialized, .processGlobals)
struct MagicMoneyScreenshotTests {
	static let output = URL(filePath: #filePath)
		.deletingLastPathComponent()
		.appending(path: "../../../../../../target/screenshots/magic-money")
		.standardizedFileURL
	static let groceries = "fc093a41-2d11-4d98-a211-e5db92205f23"
	static let funMoney = "b07b454d-836a-4659-877c-e69391584e6b"
	static let diningOut = "fffcd498-80e7-4984-b378-87cee6b5625c"
	static let rent = "63f26a17-4832-430e-b385-2a693a684509"
	static let vacation = "0c2998b7-d4f3-42d6-aca6-ef72ed399ca8"
	static let gifts = "30470428-ba0a-4bfc-8c4a-ba901a52c302"

	@Test func everyStateIsDrawn() async throws {
		let scratch = URL.temporaryDirectory.appending(path: "veritas-magic-\(UUID().uuidString)", directoryHint: .isDirectory)
		defer { try? FileManager.default.removeItem(at: scratch) }
		let suite = TestDefaults.suite("magic-money-screenshots")
		let defaults = try #require(UserDefaults(suiteName: suite))
		defer { defaults.removePersistentDomain(forName: suite) }
		let (library, panels) = RealBudgets.library(in: scratch.appending(path: "budgets", directoryHint: .isDirectory))
		let workspace = WorkspaceModel(
			library: library, localSettings: InMemoryBudgetSettings(), format: MoneyFormat(), panels: panels,
			bridgeRoot: scratch.appending(path: "bridge", directoryHint: .isDirectory), bridgeDefaults: defaults
		)
		await workspace.importActualZip(RealBudgets.fixture("all-features"))
		let bridge = try #require(workspace.bridge)
		DetailsKind.forgetChoices()

		try await render(workspace, "first-run", height: 900)
		let consent = AIAccessConsent(workspace: workspace, bridge: bridge)
		try await render(consent.frame(width: 560).padding(Spacing.s5), "consent", width: 620, height: 800)
		try await render(AIAccessConsent(workspace: workspace, bridge: bridge, isChoosing: true).frame(width: 560).padding(Spacing.s5), "consent-choosing", width: 620, height: 800)

		await bridge.turnOn()
		#expect(bridge.isOn)
		try await render(workspace, "connected", height: 1300)

		let text = try await reply(for: workspace)
		var refusal: String?
		_ = await workspace.change(inline: { refusal = $0 }, { try await $0.importProposal(text: text, source: .paste) })
		try #require(refusal == nil)
		try await render(workspace, "waiting", height: 2900)
		try await render(workspace, "waiting-experienced", height: 3500, level: .experienced)
		workspace.go(to: .screen(.magicMoney))
		#expect(workspace.pendingProposalChanges > 0)
		try await render(SidebarView(model: workspace).background(.surfaceRaised), "sidebar-waiting", width: Size.sidebar, height: 1100)

		let id = try #require(try await workspace.quietly { try await $0.proposals() }?.first?.id)
		_ = await workspace.change { try await $0.rejectWaitingChanges(proposalId: id) }
		try await render(workspace, "decided", height: 1400)
		await bridge.turnOff()
		await workspace.closeBudget()
	}

	/// A shared card in each state its check boxes can be in, a card of each other shape, and long names in the two narrower layouts.
	@Test func everyCardIsDrawn() async throws {
		try await withAllFeaturesBudget { workspace in
			let november = Month(year: 2026, month: 11)
			@MainActor func month() async throws -> BudgetMonth { try #require(await workspace.budgetMonth(november)) }
			let rows = try await month().groups.flatMap(\.envelopes)
			let rent = try #require(rows.first { $0.id == Self.rent }).budgeted
			// Two dollars are left to budget, and the three changes take three.
			#expect(await workspace.perform(.setBudget(month: november, categoryId: Self.rent, amount: rent + (try await month().toBudget) - 200)))
			#expect(await workspace.perform(.createGoal(name: "New bike", target: 90_000, targetDate: "2027-06-01", icon: nil, color: nil)))
			let goal = try #require(try await workspace.quietly { try await $0.goals(today: WorkspaceModel.today()) }?.goals.first { $0.name == "New bike" })
			let now = try await month().groups.flatMap(\.envelopes)
			@MainActor func amount(_ id: String, _ more: Int64) throws -> String {
				let minor = try #require(now.first { $0.id == id }).budgeted + more
				return String(format: "%lld.%02lld", minor / 100, minor % 100)
			}
			let anything = RegisterFilter(search: nil, status: nil, from: nil, to: nil, categoryId: nil, payeeId: nil, uncategorized: false)
			let newest = RegisterSort(key: .date, ascending: false)
			let page = try await workspace.quietly { try await $0.register(.all, filter: anything, sort: newest, offset: 0, limit: 200) }
			let transaction = try #require(page?.rows.first { row in
				guard let envelope = row.categoryId, row.transferAccountId == nil, row.lines.isEmpty else { return false }
				return row.amount < -1_000 && envelope != Self.gifts
			})
			let text = try await reply(for: workspace, changes: [
				["id": "a", "op": "budget.set", "month": "2026-11", "category": ["categoryId": Self.groceries], "amount": try amount(Self.groceries, 150), "reason": "You went over on groceries in September and October."],
				["id": "b", "op": "budget.move", "month": "2026-11", "from": ["categoryId": Self.vacation], "to": ["categoryId": Self.diningOut], "amount": "4.00", "reason": "Dining out usually runs a little over before the holidays."],
				["id": "c", "op": "budget.set", "month": "2026-11", "category": ["categoryId": Self.gifts], "amount": try amount(Self.gifts, 150), "reason": "You buy most of your gifts in November."],
				["id": "goal", "op": "goal.update", "goal": ["goalId": goal.id, "name": goal.name], "target": "1100.00", "reason": "The bike you liked costs a little more this year."],
				["id": "row", "op": "transaction.categorize", "transaction": ["transactionId": transaction.id], "category": ["categoryId": Self.gifts], "reason": "You've put this shop in Gifts before."]
			])
			let model = ProposalsModel(workspace: workspace, pasteboard: SystemPasteboard())
			await model.importText(text, source: .paste)
			try #require(model.problem == nil, "\(model.problem ?? "")")

			@MainActor func group() throws -> SuggestionGroup {
				try #require(model.items.lazy.compactMap { if case .group(let group) = $0 { group } else { nil } }.first)
			}
			@MainActor func drawGroup(_ name: String, current: Int? = nil) async throws {
				let shown = try group()
				let card = SuggestionGroupCard(model: model, group: shown, current: current.map { shown.suggestions[$0].id }, showsDetails: .constant(false), check: { _, _ in }, approve: {}, dismiss: {})
				try await render(card.frame(width: Size.conversation).padding(Spacing.s5), name, width: Size.conversation + 2 * Spacing.s5, height: 440)
			}
			let all = try group()
			#expect(all.suggestions.count == 3 && !all.shown.warnings.isEmpty, "\(all.shown)")
			try await drawGroup("group-below-zero")
			await model.setChecked(false, all.suggestions[2], in: all.id)
			#expect(try group().shown.warnings.isEmpty)
			try await drawGroup("group-one-unchecked")
			try await drawGroup("group-selected-row", current: 1)
			for suggestion in all.suggestions.prefix(2) { await model.setChecked(false, suggestion, in: all.id) }
			try await drawGroup("group-none-checked")

			for (id, name) in [("goal", "card-changed-goal"), ("row", "card-recategorized")] {
				let suggestion = try #require(model.waiting.lazy.flatMap(\.suggestions).first { $0.card.changeId == id })
				#expect(suggestion.card.status == .ready, "\(suggestion.card.status)")
				let card = SuggestionCard(model: model, suggestion: suggestion, isSelected: false, showsDetails: .constant(false), approve: {}, dismiss: {})
				try await render(card.frame(width: Size.conversation).padding(Spacing.s5), name, width: Size.conversation + 2 * Spacing.s5, height: 320)
			}

			let long = all.suggestions.map { suggestion in
				var changed = suggestion
				changed.card.figures = suggestion.card.figures.map { figure in
					ProposalFigure(subject: "\(figure.subject), household supplies and everything from the corner shop", label: figure.label, before: .amount(amount: 123_456_789), after: .amount(amount: 123_457_089), afterTone: figure.afterTone)
				}
				return SuggestionChange(changed, format: model.format)
			}
			for (name, width) in [("table-long-names", CGFloat(620)), ("table-long-names-narrow", 460), ("table-long-names-stacked", 300)] {
				let table = SuggestionTable(
					changes: long, toBudget: [ProposalToBudget(month: november, before: 123_456_789, after: 123_456_489, afterTone: .income)], format: model.format,
					checks: SuggestionChecks(isChecked: { _ in true }, isEnabled: true, current: nil) { _, _ in }
				)
				try await render(table.frame(width: width).padding(Spacing.s5), name, width: width + 2 * Spacing.s5, height: 760)
			}
		}
	}

	private func render(_ workspace: WorkspaceModel, _ name: String, height: CGFloat, level: ExperienceLevel = .some) async throws {
		for width in [CGFloat(780), 1188] {
			try await render(MagicMoneyScreen(workspace: workspace).environment(\.experienceLevel, level), "\(name)-\(Int(width))", width: width, height: height)
		}
	}

	private func render(_ view: some View, _ name: String, width: CGFloat, height: CGFloat) async throws {
		try FileManager.default.createDirectory(at: Self.output, withIntermediateDirectories: true)
		for (appearance, suffix) in [(NSAppearance.Name.aqua, "light"), (.darkAqua, "dark")] {
			let host = NSHostingView(rootView: view.frame(width: width, height: height).tint(Color.accentFill).background(.surfaceWindow))
			let window = NSWindow(contentRect: CGRect(x: -10_000, y: -10_000, width: width, height: height), styleMask: [.borderless], backing: .buffered, defer: false)
			window.isReleasedWhenClosed = false
			window.appearance = NSAppearance(named: appearance)
			window.contentView = host
			defer { window.close() }
			for _ in 0..<16 {
				host.layoutSubtreeIfNeeded()
				try await Task.sleep(for: .milliseconds(25))
			}
			let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
			host.cacheDisplay(in: host.bounds, to: bitmap)
			try #require(bitmap.representation(using: .png, properties: [:])).write(to: Self.output.appending(path: "\(name)-\(suffix).png"))
		}
	}

	/// Three changes that share a card, one of most other kinds, one that moved since, one that is refused and one whose envelope isn't settled.
	private func reply(for workspace: WorkspaceModel) async throws -> String {
		try await reply(for: workspace, changes: [
			["id": "set", "op": "budget.set", "month": "2026-12", "category": ["categoryId": Self.groceries], "amount": "450.00", "reason": "You spent more on groceries than you set aside in each of the last three months, so a bigger budget should fit better."],
			["id": "more", "op": "budget.set", "month": "2026-11", "category": ["categoryId": Self.groceries], "amount": "144.50", "reason": "You went over on groceries in September and October."],
			["id": "rent", "op": "budget.set", "month": "2026-11", "category": ["categoryId": Self.rent], "amount": "3.00", "reason": "Your rent goes up in December, and this is a start."],
			["id": "shift", "op": "budget.move", "month": "2026-11", "from": ["categoryId": Self.vacation], "to": ["categoryId": Self.gifts], "amount": "4.00", "reason": "Gifts usually run a little over before the holidays."],
			["id": "move", "op": "budget.move", "month": "2026-12", "from": ["categoryId": Self.funMoney], "to": ["categoryId": Self.diningOut], "amount": "38.20", "expect": ["fromAvailable": "9999.00"], "reason": "You've spent more on dining out than you set aside this month, and Fun money has some left."],
			["id": "goal", "op": "goal.create", "name": "Japan trip", "target": "1500.00", "targetDate": "2028-06-01", "reason": "You said you'd like to go in two years. A goal shows what to set aside each month."],
			["id": "rule", "op": "rule.create", "match": "all", "conditions": [["field": "importedPayee", "op": "contains", "value": "CORNER MARKET"]], "actions": [["field": "category", "value": ["categoryId": Self.groceries]]], "reason": "You put every Corner Market purchase in Groceries yourself."],
			["id": "pick", "op": "budget.set", "month": "2026-12", "category": ["name": "Hobbies and crafts"], "amount": "60.00", "reason": "You buy supplies most months, and there's no budget for them yet."],
			["id": "bad", "op": "budget.set", "month": "2026-12", "category": ["name": "Income"], "amount": "5000.00", "reason": "This is what you expect to earn."]
		])
	}

	private func reply(for workspace: WorkspaceModel, changes: [[String: Any]]) async throws -> String {
		let asOf = Date().ISO8601Format()
		let export = try #require(try await workspace.quietly { try await $0.aiSnapshot(aiSnapshotDefaults(), today: WorkspaceModel.today(), asOf: asOf) })
		let snapshot = try #require(try JSONSerialization.jsonObject(with: Data(export.json.utf8)) as? [String: Any])
		let reply: [String: Any] = [
			"format": "veritas.proposal", "version": 1, "title": "Make December fit",
			"basedOn": ["budgetId": try #require(snapshot["budgetId"] as? String), "asOf": asOf], "changes": changes
		]
		return String(decoding: try JSONSerialization.data(withJSONObject: reply), as: UTF8.self)
	}
}
