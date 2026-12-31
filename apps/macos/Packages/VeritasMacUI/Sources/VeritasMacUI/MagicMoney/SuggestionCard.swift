import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// Which reply a group of suggestions came in, and when.
struct SuggestionBatchHeader<Accessory: View>: View {
	let batch: SuggestionBatch
	@ViewBuilder let accessory: Accessory

	var body: some View {
		SectionHeader(
			batch.summary.title,
			subtitle: [ProposalWords.source(batch.summary.source), ProposalWords.received(batch.summary)].compactMap(\.self).joined(separator: ", ")
		) { accessory }
	}
}

/// One suggested change. Its face says what would change, what is wrong with
/// it, then the figures with the AI's reason, in PROP-9.4's order; the rest is
/// under Details (docs/finance/proposals.md PROP-9.5).
struct SuggestionCard: View {
	let model: ProposalsModel
	let suggestion: Suggestion
	let isSelected: Bool
	/// Why the last Approve saved nothing.
	var stopLine: String?
	@Binding var showsDetails: Bool
	let approve: () -> Void
	let dismiss: () -> Void

	private var card: ProposalCard { suggestion.card }
	private var format: MoneyFormat { model.format }
	private var isRefused: Bool {
		if case .refused = card.status { true } else { false }
	}

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s3) {
			Text(card.summary)
				.font(.text(.heading, weight: .semibold))
				.foregroundStyle(.textPrimary)
				.fixedSize(horizontal: false, vertical: true)
				.textSelection(.enabled)
				.accessibilityAddTraits(.isHeader)
				.accessibilityIdentifier("suggestion.summary.\(card.changeId)")
			status
			if model.changedNotices[suggestion.id] != nil || !card.stale.isEmpty || !card.warnings.isEmpty {
				VStack(alignment: .leading, spacing: Spacing.s1) { warnings }
			}
			SuggestionTable(changes: [SuggestionChange(suggestion, format: format)], toBudget: card.toBudget, format: format)
			if let problem = model.cardProblems[suggestion.id] {
				ProblemNote(text: problem)
					.accessibilityIdentifier("suggestion.problem.\(card.changeId)")
			} else if let stopLine {
				WarningLine(stopLine)
					.accessibilityIdentifier("suggestion.stopped.\(card.changeId)")
			}
			CardRule()
			footer
		}
		.suggestionSurface(tone: card.stale.isEmpty ? nil : .warning, isSelected: isSelected)
		.reportsFrame("suggestion.card.\(card.changeId)")
		.containerIdentifier("suggestion.card.\(card.changeId)")
		.accessibilityLabel(card.summary)
		.accessibilityAddTraits(isSelected ? .isSelected : [])
		.accessibilityActions {
			if model.canApprove(suggestion) { Button(model.approveTitle(suggestion), action: approve) }
			if model.canDismiss(suggestion) { Button(MagicMoneyWords.dismiss, action: dismiss) }
			if card.hasDetails {
				Button(showsDetails ? MagicMoneyWords.hideDetails : MagicMoneyWords.showDetails) { showsDetails.toggle() }
			}
		}
	}

	@ViewBuilder private var status: some View {
		ForEach(model.namesToChoose(on: suggestion), id: \.slot) { item in
			UnresolvedPicker(model: model, suggestion: suggestion, item: item)
		}
		if case .refused(let message) = card.status {
			WarningLine(message, tone: .danger)
				.accessibilityIdentifier("suggestion.refused.\(card.changeId)")
		}
	}

	@ViewBuilder private var warnings: some View {
		if let notice = model.changedNotices[suggestion.id] {
			WarningLine(notice)
				.accessibilityIdentifier("suggestion.changed.\(card.changeId)")
		}
		ForEach(card.stale, id: \.self) { WarningLine($0) }
			.accessibilityIdentifier("suggestion.stale.\(card.changeId)")
		ForEach(card.warnings, id: \.self) { WarningLine($0) }
	}

	@ViewBuilder private var footer: some View {
		if card.hasDetails {
			MoreOptions(MagicMoneyWords.details, identifier: "suggestion.details.\(card.changeId)", isExpanded: $showsDetails) {
				SuggestionFacts(model: model, card: card)
			} trailing: {
				decisions
			}
		} else {
			HStack(spacing: Spacing.s2) {
				Spacer(minLength: 0)
				decisions
			}
		}
	}

	private var decisions: some View {
		SuggestionDecisions(
			dismissTitle: MagicMoneyWords.dismiss, approveTitle: isRefused ? nil : model.approveTitle(suggestion),
			canDismiss: model.canDismiss(suggestion), canApprove: model.canApprove(suggestion), isWaiting: model.working.contains(suggestion.id),
			identifiers: ("suggestion.dismiss.\(card.changeId)", "suggestion.approve.\(card.changeId)"), dismiss: dismiss, approve: approve
		)
	}
}

/// Clean budget changes for one month, a row each, and one button for the ones that are checked (PROP-11).
struct SuggestionGroupCard: View {
	let model: ProposalsModel
	let group: SuggestionGroup
	/// The change the keys are on.
	let current: Suggestion.ID?
	var stopLine: String?
	@Binding var showsDetails: Bool
	let check: (Bool, Suggestion) -> Void
	let approve: () -> Void
	let dismiss: () -> Void

	private var count: Int { group.checked.count }

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s3) {
			Text(group.shown.title)
				.font(.text(.heading, weight: .semibold))
				.foregroundStyle(.textPrimary)
				.fixedSize(horizontal: false, vertical: true)
				.textSelection(.enabled)
				.accessibilityAddTraits(.isHeader)
			if let notice = model.groupNotices[group.id] {
				WarningLine(notice)
					.accessibilityIdentifier("suggestion.changed.\(group.name)")
			}
			SuggestionTable(
				changes: group.suggestions.map { SuggestionChange($0, format: model.format) }, toBudget: group.shown.toBudget, format: model.format,
				checks: SuggestionChecks(isChecked: group.isChecked, isEnabled: model.canCheck(group), current: current, set: check)
			)
			.motion(.fast, value: group.checked)
			ForEach(group.shown.warnings, id: \.self) { WarningLine($0) }
				.accessibilityIdentifier("suggestion.groupWarning.\(group.name)")
			if let problem = model.groupProblems[group.id] {
				ProblemNote(text: problem)
					.accessibilityIdentifier("suggestion.problem.\(group.name)")
			} else if let stopLine {
				WarningLine(stopLine)
					.accessibilityIdentifier("suggestion.stopped.\(group.name)")
			}
			CardRule()
			MoreOptions(MagicMoneyWords.details, identifier: "suggestion.details.\(group.name)", isExpanded: $showsDetails) {
				VStack(alignment: .leading, spacing: Spacing.s3) {
					ForEach(Array(group.shown.details.enumerated()), id: \.offset) { Text($0.element) }
				}
				.font(.text(.body))
				.foregroundStyle(.textSecondary)
				.fixedSize(horizontal: false, vertical: true)
			} trailing: {
				SuggestionDecisions(
					dismissTitle: MagicMoneyWords.dismiss(count), approveTitle: MagicMoneyWords.approve(count),
					dismissLabel: count == 0 ? nil : MagicMoneyWords.spokenDismiss(count), approveLabel: count == 0 ? nil : MagicMoneyWords.spokenApprove(count),
					canDismiss: model.canDismiss(group), canApprove: model.canApprove(group), isWaiting: model.isWorking(group) || !group.isCurrent,
					identifiers: ("suggestion.dismissGroup.\(group.name)", "suggestion.approveGroup.\(group.name)"), dismiss: dismiss, approve: approve
				)
				.valueChange(count)
			}
		}
		.suggestionSurface(tone: nil, isSelected: current != nil)
		.reportsFrame("suggestion.group.\(group.name)")
		.containerIdentifier("suggestion.group.\(group.name)")
		.accessibilityLabel(group.shown.title)
		.accessibilityAddTraits(current != nil ? .isSelected : [])
		.accessibilityActions {
			if model.canApprove(group) { Button(MagicMoneyWords.spokenApprove(count), action: approve) }
			if model.canDismiss(group) { Button(MagicMoneyWords.spokenDismiss(count), action: dismiss) }
			Button(showsDetails ? MagicMoneyWords.hideDetails : MagicMoneyWords.showDetails) { showsDetails.toggle() }
		}
	}
}

/// Dismiss and Approve. A spinner takes Approve's place once it has been busy long enough to notice.
private struct SuggestionDecisions: View {
	let dismissTitle: String
	let approveTitle: String?
	var dismissLabel: String?
	var approveLabel: String?
	let canDismiss: Bool
	let canApprove: Bool
	let isWaiting: Bool
	let identifiers: (dismiss: String, approve: String)
	let dismiss: () -> Void
	let approve: () -> Void
	@State private var showsSpinner = false

	var body: some View {
		HStack(spacing: Spacing.s2) {
			Button(dismissTitle, action: dismiss)
				.buttonStyle(.ghost)
				.disabled(!canDismiss)
				.accessibilityLabel(dismissLabel ?? dismissTitle)
				.accessibilityIdentifier(identifiers.dismiss)
			if let approveTitle {
				Button(approveTitle, action: approve)
					.buttonStyle(.secondary)
					.disabled(!canApprove)
					.accessibilityLabel(approveLabel ?? approveTitle)
					.opacity(showsSpinner ? 0 : 1)
					.overlay { if showsSpinner { ProgressView().controlSize(.small) } }
					.task(id: isWaiting) {
						showsSpinner = false
						guard isWaiting else { return }
						try? await Task.sleep(for: .milliseconds(250))
						if !Task.isCancelled { showsSpinner = true }
					}
					.accessibilityIdentifier(identifiers.approve)
			}
		}
	}
}

private extension View {
	func suggestionSurface(tone: Tone?, isSelected: Bool) -> some View {
		padding(Spacing.s4)
			.frame(maxWidth: .infinity, alignment: .leading)
			.cardSurface(tone: tone)
			.overlay {
				RoundedRectangle(cornerRadius: Radius.section, style: .continuous).strokeBorder(Color.focusRing, lineWidth: 2).opacity(isSelected ? 1 : 0)
			}
			.motion(.fast, value: isSelected)
	}
}

extension ProposalCard {
	var hasReason: Bool { !reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

	/// Whether `SuggestionFacts` has anything to show.
	var hasDetails: Bool {
		transaction != nil || countedBefore != nil || !notes.isEmpty || !large.isEmpty || rule != nil
	}
}

/// What Details holds, in PROP-9.5's order.
private struct SuggestionFacts: View {
	let model: ProposalsModel
	let card: ProposalCard

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s3) {
			if let row = card.transaction {
				Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: Spacing.s4, verticalSpacing: Spacing.s1) {
					fact(MagicMoneyWords.Fact.date, row.day)
					if let payee = row.payee { fact(MagicMoneyWords.Fact.payee, payee) }
					fact(MagicMoneyWords.Fact.account, row.account)
					fact(MagicMoneyWords.Fact.amount, model.format.currency(row.amount))
					if let before = card.countedBefore { fact(MagicMoneyWords.Fact.countedBefore, before) }
				}
			}
			ForEach(card.notes, id: \.self) { line($0) }
			ForEach(card.large, id: \.self) { line($0) }
			if let draft = card.rule {
				let lines = model.ruleLines(draft)
				VStack(alignment: .leading, spacing: Spacing.s1) {
					Text(draft.conditionsOp == .or ? MagicMoneyWords.Fact.whenAny : MagicMoneyWords.Fact.whenAll)
						.foregroundStyle(.textSecondary)
					ForEach(lines.when, id: \.self) { Text($0) }
					Text(MagicMoneyWords.Fact.then)
						.foregroundStyle(.textSecondary)
					ForEach(lines.then, id: \.self) { Text($0) }
				}
				if let matches = card.ruleMatches { line(matches) }
			}
		}
		.font(.text(.body))
		.foregroundStyle(.textPrimary)
		.fixedSize(horizontal: false, vertical: true)
	}

	private func line(_ text: String) -> some View {
		Text(text)
			.foregroundStyle(.textSecondary)
	}

	private func fact(_ label: String, _ value: String) -> some View {
		GridRow {
			Text(label)
				.foregroundStyle(.textSecondary)
			Text(value)
		}
		.accessibilityElement(children: .combine)
	}
}

private struct UnresolvedPicker: View {
	let model: ProposalsModel
	let suggestion: Suggestion
	let item: ProposalUnresolved

	private var choices: [ProposalChoice] {
		model.choices(for: item, on: suggestion)
	}

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s1) {
			if item.choices.isEmpty {
				Text(ProposalWords.noMatch(kind: item.kind, asked: item.asked))
				if !item.closest.isEmpty {
					Text(ProposalWords.closest(item.closest))
						.font(.text(.caption))
						.foregroundStyle(.textSecondary)
				}
			} else {
				Text(ProposalWords.asked(item.asked))
			}
			Picker(ProposalWords.choose(item.kind), selection: Binding(
				get: { model.pickedID(for: item.slot, in: suggestion) ?? "" },
				set: { id in Task { await model.pick(id, for: item.slot, in: suggestion) } }
			)) {
				Text("Choose…").tag("")
				ForEach(choices, id: \.id) { choice in
					Text(choice.label).tag(choice.id)
				}
			}
			.disabled(model.working.contains(suggestion.id))
			.frame(maxWidth: Size.popover, alignment: .leading)
			.help(choices.first { $0.id == model.pickedID(for: item.slot, in: suggestion) }?.label ?? "")
			.accessibilityIdentifier("suggestion.pick.\(suggestion.card.changeId).\(item.slot)")
		}
		.font(.text(.body))
		.fixedSize(horizontal: false, vertical: true)
	}
}

/// What the person already approved or dismissed, one card per reply.
struct EarlierSuggestions: View {
	let model: ProposalsModel
	let format: MoneyFormat

	var body: some View {
		let batches = model.earlier
		CollapsedLane(title: MagicMoneyWords.earlier, count: batches.reduce(0) { $0 + $1.suggestions.count }, identifier: "suggestions.earlier") {
			VStack(alignment: .leading, spacing: Spacing.s4) {
				ForEach(batches) { batch in
					VStack(alignment: .leading, spacing: Spacing.s3) {
						SuggestionBatchHeader(batch: batch) {
							if batch.summary.pending == 0 {
								Button(MagicMoneyWords.remove) { model.removalRequest = batch.summary }
									.buttonStyle(.ghost)
									.disabled(model.isReadOnly)
									.accessibilityIdentifier("suggestions.remove.\(batch.id)")
							}
						}
						ForEach(batch.suggestions) { suggestion in
							VStack(alignment: .leading, spacing: Spacing.s0) {
								Text(suggestion.card.summary)
									.foregroundStyle(.textPrimary)
									.fixedSize(horizontal: false, vertical: true)
								if let state = ProposalWords.state(suggestion.card.state) {
									Text(state)
										.font(.text(.caption))
										.foregroundStyle(.textSecondary)
										.accessibilityIdentifier("suggestion.state.\(suggestion.card.changeId)")
								}
							}
							.accessibilityElement(children: .contain)
						}
					}
					.frame(maxWidth: .infinity, alignment: .leading)
					.card()
				}
			}
			.font(.text(.body))
		}
	}
}
