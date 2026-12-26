import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// Every rule as a sentence, grouped by the stage Actual runs it in
/// (R-RULE-2, R-RULE-3). Editable rules open the sentence editor; a bill's
/// rule opens its bill; the rest are read-only.
struct RulesScreen: View {
	static let stages: [RuleStage] = [.pre, .default, .post]

	let workspace: WorkspaceModel
	@State private var model: RulesModel

	init(workspace: WorkspaceModel, model: RulesModel? = nil) {
		self.workspace = workspace
		_model = State(initialValue: model ?? RulesModel(workspace: workspace))
	}

	var body: some View {
		ScrollView {
			VStack(alignment: .leading, spacing: Spacing.s6) {
				if !model.rules.isEmpty {
					Explainer("A rule fills in an envelope, payee or note on each transaction that matches it as it comes in.")
				}
				if model.isSearchable {
					SearchField(RuleWords.search, text: $model.query, identifier: "rules.search")
						.frame(maxWidth: 320)
				}
				let shown = model.shown
				if shown.isEmpty, !model.rules.isEmpty {
					Text(RuleWords.noMatch(model.query))
						.font(.text(.body))
						.foregroundStyle(.textSecondary)
						.accessibilityIdentifier("rules.noMatch")
				}
				let first = Self.stages.first { stage in shown.contains { $0.stage == stage } }
				ForEach(Self.stages, id: \.self) { stage in
					let rules = shown.filter { $0.stage == stage }
					if !rules.isEmpty {
						VStack(alignment: .leading, spacing: Spacing.s2) {
							HStack(spacing: Spacing.s1) {
								SectionTitle(RuleWords.stage(stage))
								if stage == first { WhatsThis(RuleWords.stages, RuleWords.stagesExplained) }
							}
							GroupedRows {
								ForEach(rules, id: \.id) { rule in
									RuleRow(model: model, workspace: workspace, rule: rule)
									if rule.id != rules.last?.id {
										Divider().padding(.leading, Spacing.s4)
									}
								}
							}
						}
						.containerIdentifier("rules.stage.\(RuleWords.stage(stage).lowercased())")
					}
				}
			}
			.padding(Spacing.s5)
			.frame(maxWidth: .infinity, alignment: .leading)
		}
		.loads(!model.hasLoaded, failure: model.failure, in: workspace) { await model.load() }
		.overlay {
			if model.hasLoaded, model.failure == nil, model.rules.isEmpty {
				EmptyState(titles: DelightWords.Empty.rulesTitles, symbol: Screen.rules.symbol, message: DelightWords.Empty.rulesMessage) {
					Button("New Rule") { model.startNew() }
						.buttonStyle(.primary)
						.controlSize(.large)
						.disabled(model.isReadOnly)
						.accessibilityIdentifier("rules.empty.action")
				}
				.accessibilityIdentifier("rules.empty")
			}
		}
		.background(.surfaceWindow)
		.toolbar {
			ToolbarItem(placement: .primaryAction) {
				Button {
					model.startNew()
				} label: {
					Label("New Rule", systemImage: "plus")
				}
				.buttonStyle(.primary)
				.labelStyle(.titleAndIcon)
				.disabled(model.isReadOnly)
				.accessibilityIdentifier("rules.new")
			}
			.sharedBackgroundVisibility(.hidden)
			.visibilityPriority(.high)
		}
		.takeover(isPresented: Binding(get: { model.editing != nil }, set: { if !$0 { model.cancelEditing() } }), size: .large) {
			RuleEditorSheet(model: model)
		}
		.takeover(isPresented: Binding(get: { model.applying != nil && model.editing == nil }, set: { if !$0 { model.applying = nil } }), size: .large) {
			RuleApplySheet(model: model)
		}
		.task(id: workspace.changeCount) { await model.load() }
		.containerIdentifier("screen.rules")
	}
}

private struct RuleRow: View {
	let model: RulesModel
	let workspace: WorkspaceModel
	let rule: RuleSentence
	@State private var showsReasons = false
	@State private var confirmsDelete = false
	@Environment(ToastCenter.self) private var toasts: ToastCenter?

	private var schedule: BillDate? {
		if case .bill(let scheduleId) = rule.access { return model.schedules[scheduleId] }
		return nil
	}

	private var filing: BillFiling? {
		if case .bill(let scheduleId) = rule.access { return model.filings[scheduleId] }
		return nil
	}

	/// Names the rule by its first condition, so each row's menu reads differently to VoiceOver.
	private var menuLabel: String {
		guard let first = rule.conditions.first else { return "Rule actions" }
		return "Actions for the rule where \(RuleWords.condition(first, names: model.names, format: model.format, schedule: schedule))"
	}

	var body: some View {
		HStack(alignment: .top, spacing: Spacing.s4) {
			RuleSentenceText(rule: rule, names: model.names, format: model.format, schedule: schedule, filing: filing)
				.frame(maxWidth: .infinity, alignment: .leading)
			VStack(alignment: .trailing, spacing: Spacing.s1) {
				trailing
				if !rule.runsInVeritas {
					Text("Only Actual runs this rule")
						.font(.text(.caption))
						.foregroundStyle(.textSecondary)
						.accessibilityIdentifier("rule.\(rule.id).actualOnly")
				}
			}
		}
		.padding(.horizontal, Spacing.s4)
		.padding(.vertical, Spacing.s3)
		.frame(minHeight: Size.row)
		.contentShape(.rect)
		.onTapGesture(count: 2) { open() }
		.contextMenu {
			if case .editable = rule.access { editableMenu }
		}
		.accessibilityElement(children: .contain)
		.takeoverConfirm("Delete this rule?", isPresented: $confirmsDelete, message: "Transactions it already changed keep those changes.") {
			ConfirmButton("Delete Rule", role: .destructive) {
				Task {
					if await model.delete(rule.id) {
						toasts?.offerUndo("Deleted the rule", in: workspace)
					}
				}
			}
			.accessibilityIdentifier("rule.\(rule.id).confirmDelete")
		}
		.accessibilityIdentifier("rule.\(rule.id)")
	}

	@ViewBuilder private var trailing: some View {
		switch rule.access {
		case .editable:
			MoreMenu(menuLabel, identifier: "rule.\(rule.id).menu") {
				editableMenu
			}
		case .bill(let scheduleId):
			Button(BillWords.open(model.filings[scheduleId] ?? .bill)) { Task { await model.openBill(scheduleId) } }
				.buttonStyle(.accentLink)
				.accessibilityIdentifier("rule.\(rule.id).openBill")
		case .editInActual(let reasons):
			Button {
				showsReasons = true
			} label: {
				Label("Can't Edit Here", systemImage: "exclamationmark.triangle")
			}
			.buttonStyle(.ghost)
			.foregroundStyle(.moneyLow)
			.accessibilityIdentifier("rule.\(rule.id).editInActual")
			.veritasPopover(isPresented: $showsReasons, arrowEdge: .bottom) {
				Text("This rule uses settings only Actual can edit: \(ListFormatter.localizedString(byJoining: reasons)).")
					.font(.text(.body))
					.fixedSize(horizontal: false, vertical: true)
					.frame(width: 260, alignment: .leading)
					.padding(Spacing.s3)
					.accessibilityIdentifier("rule.\(rule.id).reasons")
			}
		}
	}

	@ViewBuilder private var editableMenu: some View {
		Button("Edit…") { model.edit(rule) }
			.disabled(model.isReadOnly)
		Button("Apply to Existing…") { Task { await model.preview(.saved(ruleId: rule.id)) } }
			.disabled(model.isReadOnly)
		Divider()
		Button("Delete…", role: .destructive) { confirmsDelete = true }
			.disabled(model.isReadOnly)
	}

	private func open() {
		switch rule.access {
		case .editable: if !model.isReadOnly { model.edit(rule) }
		case .bill(let scheduleId): Task { await model.openBill(scheduleId) }
		case .editInActual: showsReasons = true
		}
	}
}

/// `When imported payee contains "AMZN"`, then each action on its own
/// indented line, split lines last.
struct RuleSentenceText: View {
	let rule: RuleSentence
	let names: BudgetNames
	let format: MoneyFormat
	var schedule: BillDate?
	var filing: BillFiling?

	var body: some View {
		let sentence = RuleWords.sentence(rule, names: names, format: format, schedule: schedule, filing: filing)
		VStack(alignment: .leading, spacing: Spacing.s0) {
			ForEach(Array(sentence.conditions.enumerated()), id: \.offset) { _, line in
				Text(line).foregroundStyle(.textPrimary)
			}
			ForEach(Array(sentence.actions.enumerated()), id: \.offset) { _, line in
				HStack(alignment: .firstTextBaseline, spacing: Spacing.s2) {
					Text("→").foregroundStyle(.textTertiary).accessibilityHidden(true)
					Text(line)
				}
				.foregroundStyle(.textSecondary)
				.padding(.leading, Spacing.s4)
			}
		}
		.font(.text(.body))
		.textSelection(.enabled)
	}
}
