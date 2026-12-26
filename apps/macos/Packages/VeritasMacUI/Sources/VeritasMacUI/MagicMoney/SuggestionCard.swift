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
/// it, the figures and the AI's reason, in PROP-9.4's order; the rest is under
/// Details (docs/finance/proposals.md PROP-9.5).
struct SuggestionCard: View {
	let model: ProposalsModel
	let suggestion: Suggestion
	let isSelected: Bool
	/// The first reason on the page says whose words it is; the rest only carry the label.
	let explainsReason: Bool
	@Binding var showsDetails: Bool
	let approve: () -> Void
	let dismiss: () -> Void
	@State private var showsSpinner = false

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
			VStack(alignment: .leading, spacing: Spacing.s1) { warnings }
			SuggestionFigures(card: card, format: format)
			if card.hasReason { SuggestionReason(text: card.reason, isExplained: explainsReason) }
			if let problem = model.cardProblems[suggestion.id] {
				ProblemNote(text: problem)
					.accessibilityIdentifier("suggestion.problem.\(card.changeId)")
			}
			Divider().overlay(Color.separator)
			footer
		}
		.padding(Spacing.s4)
		.frame(maxWidth: .infinity, alignment: .leading)
		.cardSurface(tone: card.stale.isEmpty ? nil : .warning)
		.overlay {
			RoundedRectangle(cornerRadius: Radius.section, style: .continuous).strokeBorder(Color.focusRing, lineWidth: 2).opacity(isSelected ? 1 : 0)
		}
		.motion(.fast, value: isSelected)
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

	@ViewBuilder private var decisions: some View {
		Button(MagicMoneyWords.dismiss, action: dismiss)
			.buttonStyle(.ghost)
			.disabled(!model.canDismiss(suggestion))
			.accessibilityIdentifier("suggestion.dismiss.\(card.changeId)")
		if !isRefused {
			Button(model.approveTitle(suggestion), action: approve)
				.buttonStyle(.secondary)
				.disabled(!model.canApprove(suggestion))
				.opacity(showsSpinner ? 0 : 1)
				.overlay { if showsSpinner { ProgressView().controlSize(.small) } }
				.task(id: model.working.contains(suggestion.id)) {
					showsSpinner = false
					guard model.working.contains(suggestion.id) else { return }
					try? await Task.sleep(for: .milliseconds(250))
					if !Task.isCancelled { showsSpinner = true }
				}
				.accessibilityIdentifier("suggestion.approve.\(card.changeId)")
		}
	}
}

/// Before and after for each figure the change moves, To Budget last.
private struct SuggestionFigures: View {
	let card: ProposalCard
	let format: MoneyFormat

	private struct Row: Identifiable {
		let id: Int
		let subject: String
		/// Blank when the row above has the same subject.
		let shownSubject: String
		let label: String
		let before: String?
		let after: String
		let tone: VeritasDesign.MoneyTone?
	}

	private var rows: [Row] {
		var rows: [Row] = []
		func add(_ subject: String, _ label: String, _ before: String?, _ after: String, _ tone: VeritasDesign.MoneyTone?) {
			rows.append(Row(id: rows.count, subject: subject, shownSubject: rows.last?.subject == subject ? "" : subject, label: label, before: before, after: after, tone: tone))
		}
		// A new goal has no figures before it, only the ones it starts with.
		let isNew = card.figures.allSatisfy { $0.before == .nothing }
		for figure in card.figures {
			add(figure.subject, figure.label, isNew ? nil : ProposalWords.value(figure.before, format: format), ProposalWords.value(figure.after, format: format), figure.afterTone?.design)
		}
		for pair in card.toBudget {
			add(MagicMoneyWords.toBudget, ProposalWords.month(pair.month), format.currency(pair.before), format.currency(pair.after), pair.afterTone.design)
		}
		return rows
	}

	var body: some View {
		let rows = rows
		if !rows.isEmpty {
			ViewThatFits(in: .horizontal) {
				Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: Spacing.s4, verticalSpacing: Spacing.s2) {
					ForEach(rows) { row in
						GridRow {
							Text(row.shownSubject)
								.frame(width: Size.budgetEnvelopeColumn, alignment: .leading)
							Text(row.label)
								.foregroundStyle(.textSecondary)
								.frame(maxWidth: .infinity, alignment: .leading)
							if let before = row.before {
								figure(before)
									.gridColumnAlignment(.trailing)
								arrow
							}
							after(row)
								.gridColumnAlignment(.trailing)
						}
						.accessibilityElement(children: .ignore)
						.accessibilityLabel(spoken(row))
					}
				}
				.frame(maxWidth: .infinity, alignment: .leading)
				VStack(alignment: .leading, spacing: Spacing.s2) {
					ForEach(rows) { row in
						VStack(alignment: .leading, spacing: Spacing.s0) {
							Text("\(row.subject), \(row.label)")
								.foregroundStyle(.textSecondary)
								.fixedSize(horizontal: false, vertical: true)
							HStack(alignment: .firstTextBaseline, spacing: Spacing.s2) {
								if let before = row.before {
									figure(before)
									arrow
								}
								after(row)
							}
						}
						.accessibilityElement(children: .ignore)
						.accessibilityLabel(spoken(row))
					}
				}
			}
			.font(.text(.body))
			.foregroundStyle(.textPrimary)
		}
	}

	private var arrow: some View {
		Image(systemName: "arrow.right")
			.imageScale(.small)
			.foregroundStyle(.textTertiary)
	}

	private func figure(_ text: String) -> some View {
		Text(text)
			.font(.figures(.body))
			.foregroundStyle(.textSecondary)
			.fixedSize()
	}

	private func after(_ row: Row) -> some View {
		HStack(spacing: Spacing.s1) {
			if let symbol = row.tone?.symbol {
				Image(systemName: symbol)
					.imageScale(.small)
			}
			Text(row.after)
				.font(.figures(.body, weight: .semibold))
				.fixedSize()
		}
		.foregroundStyle(row.tone.map { Color($0.text) } ?? .textPrimary)
	}

	private func spoken(_ row: Row) -> String {
		MagicMoneyWords.spokenFigure(subject: row.subject, label: row.label, before: row.before, after: row.after)
	}
}

/// The AI's own words, set apart from ours (PROP-9.7).
private struct SuggestionReason: View {
	let text: String
	let isExplained: Bool

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s0) {
			HStack(spacing: Spacing.s1) {
				Text(MagicMoneyWords.aiSays)
					.foregroundStyle(.textSecondary)
				if isExplained { WhatsThis(MagicMoneyWords.aiSays, MagicMoneyWords.aiSaysHelp) }
			}
			Text("\u{201C}\(text)\u{201D}")
				.foregroundStyle(.textPrimary)
				.textSelection(.enabled)
		}
		.font(.text(.body))
		.fixedSize(horizontal: false, vertical: true)
		.accessibilityElement(children: .contain)
		.accessibilityIdentifier("suggestion.reason")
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

/// Something to look at before approving, in words and a symbol.
private struct WarningLine: View {
	let text: String
	let tone: Tone

	init(_ text: String, tone: Tone = .warning) {
		self.text = text
		self.tone = tone
	}

	var body: some View {
		HStack(alignment: .firstTextBaseline, spacing: Spacing.s2) {
			Image(systemName: tone == .danger ? "xmark.octagon.fill" : "exclamationmark.triangle")
				.imageScale(.small)
				.accessibilityHidden(true)
			Text(text)
				.fixedSize(horizontal: false, vertical: true)
		}
		.font(.text(.body))
		.foregroundStyle(Color.tone(tone, .ink))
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
