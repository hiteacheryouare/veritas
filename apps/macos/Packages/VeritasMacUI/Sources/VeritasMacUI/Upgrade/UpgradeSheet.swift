import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// "Upgrade to Veritas features" (docs/finance/migration.md MIG-1.3): the
/// offer after an import, then Overview, Review and Confirm. Only Confirm
/// has the button that writes.
struct UpgradeSheet: View {
	@Bindable var model: UpgradeModel
	let format: MoneyFormat
	@State private var showsMore = false
	@Environment(\.dismissTakeover) private var dismiss

	var body: some View {
		TakeoverDialog("Upgrade to Veritas features") {
			if let failure = model.failure, model.step != .offer {
				LoadFailureView(failure: failure, place: .card, identifier: "upgrade.failure") { await model.load() }
			} else {
				switch model.step {
				case .offer: offer
				case .overview: overview
				case .accounts: accounts
				case .review: review
				case .confirm: confirm
				}
			}
		} footer: {
			footer
		}
		.task { await model.load() }
		.takeover(item: $model.question, size: .small) { question in
			UpgradeQuestionSheet(model: model, question: question, format: format)
		}
		.tracksUnsavedEdits(unsavedDraft, isReady: model.suggestions != nil)
		.containerIdentifier("sheet.upgrade")
	}

	private var unsavedDraft: [AnyHashable] {
		[
			model.ticked, model.consentShowGoalsGroup, model.writesNoteInActual, model.kinds, model.displayNames, model.icons,
			model.pendingLabels, model.targets.mapValues(\.text),
		]
	}

	@ViewBuilder private var footer: some View {
		switch model.step {
		case .offer:
			Button("Not Now", role: .cancel) { dismiss() }
				.buttonStyle(.secondary)
				.accessibilityIdentifier("upgrade.notNow")
			Button("Show Me") { model.step = .overview }
				.buttonStyle(.primary)
				.keyboardShortcut(.defaultAction)
				.accessibilityIdentifier("upgrade.showMe")
		case .overview:
			Button(model.hasNothing ? "Close" : "Cancel", role: .cancel) { dismiss() }
				.buttonStyle(.secondary)
			if !model.hasNothing {
				Button("Continue") { model.step = model.hasAccountsStep ? .accounts : .review }
					.buttonStyle(.primary)
					.keyboardShortcut(.defaultAction)
					.disabled(model.failure != nil)
					.accessibilityIdentifier("upgrade.review")
			}
		case .accounts:
			Button("Back") { model.step = .overview }
				.buttonStyle(.secondary)
			Button("Continue") { continueFromAccounts() }
				.buttonStyle(.primary)
				.keyboardShortcut(.defaultAction)
				.disabled(model.failure != nil || (model.counts.isEmpty && model.pendingLabels.isEmpty))
				.accessibilityIdentifier("upgrade.accountsContinue")
		case .review:
			Button("Back") { model.step = model.hasAccountsStep ? .accounts : .overview }
				.buttonStyle(.secondary)
			Button("Continue") { Task { await model.continueToConfirm() } }
				.buttonStyle(.primary)
				.keyboardShortcut(.defaultAction)
				.disabled(model.failure != nil || (model.ticked.isEmpty && model.pendingLabels.isEmpty))
				.accessibilityIdentifier("upgrade.continue")
		case .confirm:
			Button("Back") { model.step = model.counts.isEmpty ? .accounts : .review }
				.buttonStyle(.secondary)
			Button("Apply") {
				Task {
					if await model.apply() { dismiss() }
				}
			}
			.buttonStyle(.primary)
			.keyboardShortcut(.defaultAction)
			.disabled(!model.canApply)
			.accessibilityIdentifier("upgrade.apply")
		}
	}

	// MIG-1.1

	private var offer: some View {
		VStack(alignment: .leading, spacing: Spacing.s4) {
			Text(UpgradeWords.offer)
				.fixedSize(horizontal: false, vertical: true)
		}
	}

	// MIG-1.3 (1)

	private var overview: some View {
		VStack(alignment: .leading, spacing: Spacing.s4) {
			if model.suggestions == nil {
				ScreenState(kind: .loading)
			} else if model.hasNothing {
				Text(UpgradeModel.nothingToUpgrade)
					.foregroundStyle(.textSecondary)
					.accessibilityIdentifier("upgrade.nothing")
			} else {
				GroupedRows {
					ForEach(Array(model.counts.enumerated()), id: \.element.conversion) { index, line in
						if index > 0 { Divider().padding(.leading, Spacing.s4) }
						LabeledRow(Self.overviewLine(line.conversion, count: line.count)) { EmptyView() }
					}
				}
			}
			if model.hasDismissed {
				MoreOptions(identifier: "upgrade.more", isExpanded: $showsMore) {
					Toggle("Show dismissed", isOn: $model.showsDismissed)
						.toggleStyle(.checkbox).veritasToggle()
						.accessibilityIdentifier("upgrade.showDismissed")
				}
			}
			if !model.applied.isEmpty {
				applied
			}
		}
	}

	/// MIG-1.5: each upgraded item keeps its own Revert.
	private var applied: some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			Text("Upgraded")
				.font(.text(.body, weight: .semibold))
			GroupedRows {
				ForEach(Array(model.applied.enumerated()), id: \.element.key) { index, item in
					if index > 0 { Divider().padding(.leading, Spacing.s4) }
					LabeledRow(Self.conversionName(item.conversion)) {
						if item.closed {
							Text("Closed").foregroundStyle(.textSecondary)
						} else {
							Button("Revert") { Task { await model.revert(item.key) } }
								.buttonStyle(.ghost)
								.accessibilityIdentifier("upgrade.revert.\(item.key)")
						}
					}
				}
			}
			ForEach(model.revertNotes, id: \.self) { note in
				ProblemNote(text: note)
			}
		}
	}

	// MIG-1.3 (2), MIG-11

	private var accounts: some View {
		VStack(alignment: .leading, spacing: Spacing.s4) {
			VStack(alignment: .leading, spacing: Spacing.s3) {
				ForEach(model.accountRows, id: \.detected.accountId) { row in
					UpgradeAccountRow(model: model, row: row, format: format)
				}
			}
		}
	}

	private func continueFromAccounts() {
		if model.counts.isEmpty {
			Task { await model.continueToConfirm() }
		} else {
			model.step = .review
		}
	}

	// MIG-1.3 (3)

	private var review: some View {
		VStack(alignment: .leading, spacing: Spacing.s4) {
			if let notice = model.oldScaleNotice {
				Text(notice)
					.font(.text(.caption))
					.foregroundStyle(.textSecondary)
					.fixedSize(horizontal: false, vertical: true)
					.accessibilityIdentifier("oldScaleNotice")
			}
			VStack(alignment: .leading, spacing: Spacing.s3) {
				ForEach(model.visible, id: \.key) { suggestion in
					UpgradeRow(model: model, suggestion: suggestion, format: format)
				}
			}
			if let problem = model.problem {
				ProblemNote(text: problem)
			}
			Button("Select Suggested") { model.selectSuggested() }
				.buttonStyle(.ghost)
				.accessibilityIdentifier("upgrade.selectSuggested")
		}
	}

	// MIG-1.3 (3), MIG-2.4

	private var confirm: some View {
		VStack(alignment: .leading, spacing: Spacing.s4) {
			VStack(alignment: .leading, spacing: Spacing.s4) {
				ForEach(model.accountChangeLines, id: \.self) { line in
					Text(line)
						.fixedSize(horizontal: false, vertical: true)
						.accessibilityIdentifier("upgrade.confirm.accountType")
				}
				ForEach(model.confirming, id: \.key) { suggestion in
					VStack(alignment: .leading, spacing: Spacing.s1) {
						Text(suggestion.subjectName)
							.font(.text(.body, weight: .semibold))
						ForEach(suggestion.confirmLines, id: \.self) { line in
							Text(line).fixedSize(horizontal: false, vertical: true)
						}
						if let preview = suggestion.goalPreview {
							ForEach(UpgradeWords.goalLines(preview, format: format), id: \.self) { line in
								Text(line).fixedSize(horizontal: false, vertical: true)
							}
						}
						if let change = suggestion.kindChange {
							Text(UpgradeWords.kindChange(change, format: format, reverting: false))
								.fixedSize(horizontal: false, vertical: true)
						}
						ForEach(suggestion.effects, id: \.report) { effect in
							Text(UpgradeWords.effect(effect, format: format))
								.foregroundStyle(.textSecondary)
						}
						if model.writesNoteInActual.contains(suggestion.key) {
							Text("Exports also carry this target, as a #goal note and as each month's goal.")
								.foregroundStyle(.textSecondary)
						}
					}
					.accessibilityElement(children: .combine)
					.accessibilityIdentifier("upgrade.confirm.\(suggestion.key)")
				}
			}
			.frame(maxWidth: .infinity, alignment: .leading)
			if model.needsGoalsGroupConsent {
				Toggle("Show the Goals group again", isOn: $model.consentShowGoalsGroup)
					.toggleStyle(.checkbox).veritasToggle()
					.accessibilityIdentifier("upgrade.showGoalsGroup")
			}
			if let problem = model.problem {
				ProblemNote(text: problem)
			}
		}
	}

	static func conversionName(_ conversion: MigrationConversion) -> String {
		switch conversion {
		case .report: "Net worth card"
		case .goal: "Goal"
		case .kind: "Debt paydown or savings envelope"
		case .bill: "Bill name"
		}
	}

	static func overviewLine(_ conversion: MigrationConversion, count: Int) -> String {
		switch conversion {
		case .report: count == 1 ? "1 report that matches the Net worth card" : "\(count) reports that match the Net worth card"
		case .goal: count == 1 ? "1 envelope that looks like a goal" : "\(count) envelopes that look like goals"
		case .kind: count == 1 ? "1 envelope marked as debt or savings" : "\(count) envelopes marked as debt or savings"
		case .bill: count == 1 ? "1 bill we can name" : "\(count) bills we can name"
		}
	}
}

/// One suggestion on the Review step: its box, why, and what the user sets.
private struct UpgradeRow: View {
	let model: UpgradeModel
	let suggestion: MigrationSuggestion
	let format: MoneyFormat

	private func text(_ signal: MigrationSignal) -> String {
		UpgradeWords.signalText(signal, format: format)
	}

	/// MIG-6.3: any symbol the user likes, the proposed one first.
	static func icons(including proposed: String?) -> [String] {
		var seen = Set<String>()
		return ([proposed].compactMap(\.self) + ["arrow.down.circle", "banknote"] + GoalIcon.symbols)
			.filter { seen.insert($0).inserted }
	}

	private var isTicked: Bool { model.ticked.contains(suggestion.key) }

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			Toggle(isOn: Binding(get: { isTicked }, set: { _ in model.toggle(suggestion) })) {
				VStack(alignment: .leading, spacing: Spacing.s0) {
					Text(suggestion.subjectName).font(.text(.body, weight: .semibold))
					Text(UpgradeSheet.conversionName(suggestion.conversion))
						.font(.text(.caption))
						.foregroundStyle(.textSecondary)
				}
			}
			.toggleStyle(.checkbox).veritasToggle()
			.disabled(!model.isTickable(suggestion) && !isTicked)
			.accessibilityIdentifier("upgrade.tick.\(suggestion.key)")
			VStack(alignment: .leading, spacing: Spacing.s1) {
				Text("Why we suggest this")
					.font(.text(.caption, weight: .semibold))
					.foregroundStyle(.textTertiary)
				ForEach(suggestion.signals, id: \.code) { signal in
					Text(text(signal)).fixedSize(horizontal: false, vertical: true)
				}
				if suggestion.conversion == .goal, !suggestion.conflicts.isEmpty {
					Text("These disagree, so check the target: \(suggestion.conflicts.joined(separator: ", ")).")
						.foregroundStyle(.textSecondary)
				} else {
					ForEach(suggestion.conflicts, id: \.self) { conflict in
						Text(conflict).foregroundStyle(.textSecondary)
					}
				}
				if let reason = model.blockedReason(suggestion) {
					ProblemNote(text: reason)
				}
			}
			.padding(.leading, Spacing.s5)
			if suggestion.conversion == .goal, isTicked, let field = model.targets[suggestion.key] {
				HStack {
					Text("Target")
					AmountTextField(field: field, takesFocus: false, label: "\(suggestion.subjectName), target") { _ in }
						.frame(width: 140)
						.accessibilityIdentifier("upgrade.target.\(suggestion.key)")
					if let date = suggestion.proposal.targetDate {
						Text("by \(UpgradeWords.day(date))").foregroundStyle(.textSecondary)
					}
				}
				.padding(.leading, Spacing.s5)
				if let now = suggestion.availableNow {
					Text(UpgradeWords.holdsNow(now, format: format)).foregroundStyle(.textSecondary)
						.padding(.leading, Spacing.s5)
				}
				if let problem = field.problem {
					ProblemNote(text: problem).padding(.leading, Spacing.s5)
				}
				if !suggestion.targetInActual {
					Toggle("Keep this target in exports", isOn: Binding(
						get: { model.writesNoteInActual.contains(suggestion.key) },
						set: { on in
							if on { model.writesNoteInActual.insert(suggestion.key) } else { model.writesNoteInActual.remove(suggestion.key) }
						}
					))
					.toggleStyle(.checkbox).veritasToggle()
					.padding(.leading, Spacing.s5)
					.accessibilityIdentifier("upgrade.noteInActual.\(suggestion.key)")
				}
			}
			if suggestion.conversion == .kind, isTicked {
				Picker("Kind", selection: Binding(get: { model.kind(for: suggestion) }, set: { model.kinds[suggestion.key] = $0 })) {
					Text("Debt paydown").tag(CategoryKind.debtPrincipal)
					Text("Savings").tag(CategoryKind.savings)
				}
				.pickerStyle(.radioGroup)
				.horizontalRadioGroupLayout()
				.padding(.leading, Spacing.s5)
				.accessibilityIdentifier("upgrade.kind.\(suggestion.key)")
			}
			if suggestion.conversion == .bill, isTicked {
				HStack {
					Text("Name")
					TextField("Name", text: Binding(get: { model.displayName(for: suggestion) }, set: { model.displayNames[suggestion.key] = $0 }))
						.veritasField()
						.labelsHidden()
						.frame(width: 220)
						.accessibilityIdentifier("upgrade.billName.\(suggestion.key)")
				}
				.padding(.leading, Spacing.s5)
				HStack {
					Text("Icon")
					Picker("Icon", selection: Binding(get: { model.icon(for: suggestion) }, set: { model.icons[suggestion.key] = $0 })) {
						Text("None").tag("")
						ForEach(UpgradeRow.icons(including: suggestion.proposal.icon), id: \.self) { symbol in
							Image(systemName: symbol).tag(symbol)
						}
					}
					.labelsHidden()
					.fixedSize()
					.accessibilityIdentifier("upgrade.billIcon.\(suggestion.key)")
				}
				.padding(.leading, Spacing.s5)
			}
			HStack {
				Spacer()
				Button(suggestion.dismissed ? "Suggest Again" : "Don't Suggest Again") {
					Task { await model.setDismissed(suggestion, !suggestion.dismissed) }
				}
				.buttonStyle(.accentLink)
				.font(.text(.caption))
				.accessibilityIdentifier("upgrade.dismiss.\(suggestion.key)")
			}
		}
		.padding(Spacing.s3)
		.cardSurface()
	}
}

/// What a Revert asks before it writes: MIG-5.6's reversed confirm, or
/// MIG-4.7's group picker.
struct UpgradeQuestionSheet: View {
	let model: UpgradeModel
	let question: UpgradeModel.Question
	let format: MoneyFormat
	@State private var groups: [EnvelopeGroup] = []
	@State private var group: String?
	@Environment(\.dismissTakeover) private var dismiss

	var body: some View {
		TakeoverDialog(title) {
			VStack(alignment: .leading, spacing: Spacing.s4) {
				switch question {
				case .kind(_, let change, let effects, let replaces):
					if let replaces {
						Text("You've changed it to \(UpgradeWords.kindName(replaces)) since, and reverting replaces that.")
					}
					Text(UpgradeWords.kindChange(change, format: format, reverting: true))
						.fixedSize(horizontal: false, vertical: true)
					ForEach(effects, id: \.report) { effect in
						Text(UpgradeWords.effect(effect, format: format)).foregroundStyle(.textSecondary)
					}
				case .group(_, let message):
					Text(message).fixedSize(horizontal: false, vertical: true)
					Picker("Group", selection: $group) {
						Text("Choose a group").tag(String?.none)
						ForEach(groups, id: \.id) { group in
							Text(group.name).tag(String?.some(group.id))
						}
					}
					.accessibilityIdentifier("upgrade.chooseGroup")
				}
			}
		} footer: {
			Button("Cancel", role: .cancel) { model.question = nil }
				.buttonStyle(.secondary)
			switch question {
			case .kind(let key, _, _, _):
				Button("Revert") { Task { await model.revert(key, confirmed: true) } }
					.buttonStyle(.primary)
					.keyboardShortcut(.defaultAction)
					.accessibilityIdentifier("upgrade.confirmRevert")
			case .group(let key, _):
				Button("Move It There") {
					guard let group else { return }
					Task { await model.revert(key, groupID: group) }
				}
				.buttonStyle(.primary)
				.keyboardShortcut(.defaultAction)
				.disabled(group == nil)
			}
		}
		.task {
			if case .group = question {
				groups = await model.liveGroups()
			}
		}
		.tracksUnsavedEdits([group])
	}

	private var title: String {
		switch question {
		case .kind: "Count this envelope as spending again?"
		case .group: "Which group should it go in?"
		}
	}
}

/// MIG-11.1: one open account with its detected type and a picker.
private struct UpgradeAccountRow: View {
	let model: UpgradeModel
	let row: MigrationAccount
	let format: MoneyFormat

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			HStack {
				Text(row.chosen.name).font(.text(.body, weight: .semibold))
				Spacer()
				Text(format.currency(row.chosen.balance)).font(.figures(.body))
				Text(row.chosen.offBudget ? "Off budget" : "On budget").foregroundStyle(.textSecondary)
			}
			HStack {
				Picker(row.chosen.name, selection: Binding(get: { row.chosen.label }, set: { code in
					if let choice = row.chosen.choices.first(where: { $0.code == code }) { Task { await model.choose(choice, for: row) } }
				})) {
					if row.chosen.label == nil { Text(row.chosen.headline).tag(String?.none) }
					ForEach(row.chosen.choiceGroups) { group in
						Section(group.title) {
							ForEach(group.choices, id: \.code) { choice in Text(choice.title).tag(Optional(choice.code)) }
						}
					}
				}
				.labelsHidden()
				.fixedSize()
				.disabled(model.isReadOnly)
				.accessibilityIdentifier("upgrade.accountType.\(row.detected.accountId)")
				Spacer()
			}
			if row.chosen.title != row.chosen.headline {
				Text(row.chosen.title).font(.text(.body, weight: .semibold))
			}
			Text(row.chosen.sentence).fixedSize(horizontal: false, vertical: true)
			Text(row.chosen.reason).foregroundStyle(.textSecondary)
			if let line = row.chosen.onBudgetLoanLine {
				Text(line).foregroundStyle(.textSecondary).fixedSize(horizontal: false, vertical: true)
			}
			if let actual = row.chosen.actualType {
				Text("Imported type: \(actual)").foregroundStyle(.textSecondary)
			}
		}
		.padding(Spacing.s3)
		.cardSurface()
		.containerIdentifier("upgrade.account.\(row.detected.accountId)")
	}
}
