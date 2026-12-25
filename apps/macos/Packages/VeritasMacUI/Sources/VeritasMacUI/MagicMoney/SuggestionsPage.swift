import AppKit
import SwiftUI
import UniformTypeIdentifiers
import VeritasCore
import VeritasDesign
import VeritasKit

/// What AI apps suggested, grouped by the reply they came in, one card per
/// change. Every change is decided on its own: there is no approve-all (D87).
struct SuggestionsPage: View {
	let workspace: WorkspaceModel
	@State private var model: ProposalsModel
	@State private var hasLoaded = false

	init(workspace: WorkspaceModel, pasteboard: any TextPasteboard = SystemPasteboard()) {
		self.workspace = workspace
		_model = State(initialValue: ProposalsModel(workspace: workspace, pasteboard: pasteboard))
	}

	var body: some View {
		content
			.frame(maxWidth: .infinity, maxHeight: .infinity)
			.background(.surfaceWindow)
			.toolbar {
				ToolbarItemGroup(placement: .primaryAction) {
					Button(MagicMoneyWords.pasteReply) { Task { await model.paste() } }
						.disabled(workspace.readOnly != nil)
						.accessibilityIdentifier("suggestions.paste")
					MoreMenu(identifier: "suggestions.more") {
						Button(MagicMoneyWords.openReply) { Task { await openFile() } }
							.disabled(workspace.readOnly != nil)
							.accessibilityIdentifier("suggestions.open")
						Button(MagicMoneyWords.copyInstructions) { model.copyInstructions() }
							.accessibilityIdentifier("suggestions.copyInstructions")
						Divider()
						Button(MagicMoneyWords.remove) { model.removalRequest = model.selected }
							.disabled(model.selected == nil || workspace.readOnly != nil)
							.accessibilityIdentifier("suggestions.remove")
					}
				}
			}
			.takeoverConfirm(
				item: $model.removalRequest,
				title: { _ in MagicMoneyWords.removeQuestion },
				message: { $0.title }
			) { _ in
				ConfirmButton(MagicMoneyWords.remove, role: .destructive) { Task { await model.confirmRemoval() } }
					.accessibilityIdentifier("suggestions.remove.confirm")
			}
			.task(id: workspace.changeCount) {
				await model.load()
				hasLoaded = true
			}
			.task(id: workspace.isReplyPastePending) {
				guard workspace.isReplyPastePending else { return }
				workspace.isReplyPastePending = false
				await model.paste()
			}
			.outerContainerIdentifier("magicMoney.suggestions")
	}

	/// Loading, nothing yet, or the list beside the reply it selects. With
	/// nothing yet there is no list to show, so the empty state has the page.
	@ViewBuilder private var content: some View {
		if !hasLoaded {
			ScreenState(kind: .loading)
		} else if model.summaries.isEmpty {
			VStack(spacing: Spacing.s4) {
				if let problem = model.problem {
					ProblemNote(text: problem)
						.accessibilityIdentifier("suggestions.problem")
				}
				EmptyState(titles: DelightWords.Empty.suggestionsTitles, symbol: "tray", message: MagicMoneyWords.emptyLine) {
					HStack(spacing: Spacing.s2) {
						Button(MagicMoneyWords.pasteReply) { Task { await model.paste() } }
							.buttonStyle(.primary)
							.controlSize(.large)
							.disabled(workspace.readOnly != nil)
							.accessibilityIdentifier("suggestions.empty.paste")
						Button(MagicMoneyWords.connectMenu) { workspace.magicMoneyTab = .connect }
							.buttonStyle(.secondary)
							.controlSize(.large)
							.accessibilityIdentifier("suggestions.empty.connect")
					}
				}
				.accessibilityIdentifier("suggestions.empty")
				.reportsFrame("suggestions.empty")
			}
			.padding(Spacing.s5)
		} else {
			HStack(spacing: 0) {
				list
					.frame(width: 280)
					.reportsFrame("suggestions.list")
				Divider()
				detail
			}
		}
	}

	private var list: some View {
		List(selection: Binding(get: { model.selectedID }, set: { id in Task { await model.select(id) } })) {
			ForEach(model.summaries, id: \.id) { summary in
				ProposalRow(summary: summary)
					.tag(summary.id)
					.accessibilityIdentifier("suggestions.row.\(summary.id)")
			}
		}
		.listStyle(.sidebar)
		.scrollContentBackground(.hidden)
		.containerIdentifier("suggestions.list")
	}

	private var detail: some View {
		ScrollView {
			VStack(alignment: .leading, spacing: Spacing.s4) {
				if let problem = model.problem {
					ProblemNote(text: problem)
						.accessibilityIdentifier("suggestions.problem")
				}
				if let detail = model.detail {
					Text(detail.title)
						.font(.text(.title, weight: .semibold))
						.accessibilityAddTraits(.isHeader)
					ForEach(detail.cards, id: \.changeId) { card in
						ProposalCardView(model: model, workspace: workspace, card: card)
					}
				}
			}
			.padding(Spacing.s5)
			.frame(maxWidth: 720, alignment: .leading)
			.frame(maxWidth: .infinity, alignment: .leading)
		}
		.containerIdentifier("suggestions.detail")
	}

	private func openFile() async {
		let panel = NSOpenPanel()
		panel.allowedContentTypes = [.json, UTType(filenameExtension: "md") ?? .plainText, .plainText]
		panel.allowsMultipleSelection = false
		panel.canChooseDirectories = false
		panel.prompt = "Open"
		guard await panel.beginOnKeyWindow() == .OK, let url = panel.url else { return }
		await model.importFile(url)
	}
}

private struct ProposalRow: View {
	let summary: ProposalSummary

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s1) {
			Text(summary.title)
				.lineLimit(2)
			Text([ProposalWords.source(summary.source), ProposalWords.received(summary)].compactMap(\.self).joined(separator: ", "))
				.font(.text(.caption))
				.foregroundStyle(.textSecondary)
			Text(ProposalWords.pending(summary.pending))
				.font(.text(.caption))
				.foregroundStyle(.textSecondary)
		}
		.padding(.vertical, Spacing.s1)
	}
}

private struct ProposalCardView: View {
	let model: ProposalsModel
	let workspace: WorkspaceModel
	@Environment(ToastCenter.self) private var toasts: ToastCenter?
	let card: ProposalCard

	private var format: MoneyFormat { model.format }

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s3) {
			header
			if let notice = model.changedNotices[card.changeId] {
				Line(text: notice, tone: .warning)
					.accessibilityIdentifier("suggestion.changed.\(card.changeId)")
			}
			figures
			toBudget
			rule
			transaction
			ForEach(card.notes, id: \.self) { Line(text: $0, tone: .plain) }
			ForEach(card.warnings, id: \.self) { Line(text: $0, tone: .warning) }
			ForEach(card.large, id: \.self) { Line(text: $0, tone: .warning) }
			ForEach(card.stale, id: \.self) { Line(text: $0, tone: .warning) }
				.accessibilityIdentifier("suggestion.stale.\(card.changeId)")
			status
			footer
		}
		.frame(maxWidth: .infinity, alignment: .leading)
		.card()
		.containerIdentifier("suggestion.card.\(card.changeId)")
	}

	private var header: some View {
		VStack(alignment: .leading, spacing: Spacing.s1) {
			HStack(alignment: .firstTextBaseline) {
				Text(ProposalWords.op(card.op))
					.font(.text(.heading, weight: .semibold))
				if let month = card.month {
					Text(ProposalWords.month(month))
						.foregroundStyle(.textSecondary)
				}
			}
			Text(card.reason)
				.font(.text(.body))
				.foregroundStyle(.textSecondary)
				.textSelection(.enabled)
		}
	}

	@ViewBuilder private var figures: some View {
		if !card.figures.isEmpty {
			Grid(alignment: .leading, horizontalSpacing: Spacing.s4, verticalSpacing: Spacing.s1) {
				ForEach(Array(card.figures.enumerated()), id: \.offset) { _, figure in
					GridRow {
						Text(figure.subject)
						Text(figure.label)
							.foregroundStyle(.textSecondary)
						Text("\(ProposalWords.value(figure.before, format: format)) \u{2192} \(ProposalWords.value(figure.after, format: format))")
					}
					.font(.text(.body))
				}
			}
		}
	}

	@ViewBuilder private var toBudget: some View {
		ForEach(Array(card.toBudget.enumerated()), id: \.offset) { _, pair in
			Text("To Budget, \(ProposalWords.month(pair.month)): \(format.currency(pair.before)) \u{2192} \(format.currency(pair.after))")
				.font(.text(.body))
		}
	}

	@ViewBuilder private var rule: some View {
		if let draft = card.rule {
			let lines = model.ruleLines(draft)
			VStack(alignment: .leading, spacing: Spacing.s1) {
				Text(draft.conditionsOp == .or ? "When any of these match" : "When all of these match")
					.foregroundStyle(.textSecondary)
				ForEach(lines.when, id: \.self) { Text($0) }
				Text("Then")
					.foregroundStyle(.textSecondary)
				ForEach(lines.then, id: \.self) { Text($0) }
				if let matches = card.ruleMatches {
					Text(matches)
						.foregroundStyle(.textSecondary)
				}
			}
			.font(.text(.body))
		}
	}

	@ViewBuilder private var transaction: some View {
		if let row = card.transaction {
			Text([row.date, row.payee, row.account, format.currency(row.amount)].compactMap(\.self).joined(separator: "  "))
				.font(.text(.body))
		}
	}

	@ViewBuilder private var status: some View {
		switch card.status {
		case .ready:
			EmptyView()
		case .needsPick(let unresolved):
			ForEach(Array(unresolved.enumerated()), id: \.offset) { _, item in
				UnresolvedPicker(model: model, card: card, item: item)
			}
		case .refused(let message):
			Line(text: message, tone: .warning)
				.accessibilityIdentifier("suggestion.refused.\(card.changeId)")
		}
	}

	@ViewBuilder private var footer: some View {
		if let state = ProposalWords.state(card.state) {
			Text(state)
				.font(.text(.body, weight: .semibold))
				.foregroundStyle(.textSecondary)
				.accessibilityIdentifier("suggestion.state.\(card.changeId)")
		} else {
			HStack {
				Button(model.approveTitle(card)) {
					Task {
						if await model.approve(card) { toasts?.offerUndo(ProposalWords.approved(card.op), in: workspace) }
					}
				}
					.buttonStyle(.secondary)
					.disabled(!model.canApprove(card))
					.accessibilityIdentifier("suggestion.approve.\(card.changeId)")
				Button(MagicMoneyWords.dismiss) { Task { await model.reject(card) } }
					.buttonStyle(.ghost)
					.accessibilityIdentifier("suggestion.dismiss.\(card.changeId)")
			}
		}
	}
}

private struct Line: View {
	enum Tone { case plain, warning }

	let text: String
	let tone: Tone

	var body: some View {
		switch tone {
		case .plain:
			Text(text)
				.font(.text(.caption))
				.foregroundStyle(.textSecondary)
				.fixedSize(horizontal: false, vertical: true)
		case .warning:
			Label(text, systemImage: "exclamationmark.triangle")
				.font(.text(.caption))
				.foregroundStyle(.moneyLow)
				.fixedSize(horizontal: false, vertical: true)
		}
	}
}

private struct UnresolvedPicker: View {
	let model: ProposalsModel
	let card: ProposalCard
	let item: ProposalUnresolved

	private var choices: [ProposalChoice] {
		item.choices.isEmpty ? model.allChoices(of: item.kind) : item.choices
	}

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s1) {
			if item.choices.isEmpty {
				Text(ProposalWords.noMatch(kind: item.kind, asked: item.asked))
					.font(.text(.body))
				if !item.closest.isEmpty {
					Text(ProposalWords.closest(item.closest))
						.font(.text(.caption))
						.foregroundStyle(.textSecondary)
				}
			} else {
				Text("The AI app asked for \u{201C}\(item.asked)\u{201D}.")
					.font(.text(.body))
			}
			Picker("Choose \(ProposalWords.article(ProposalWords.noun(item.kind)))", selection: Binding(
				get: { model.pickedID(for: item.slot, in: card) ?? "" },
				set: { id in Task { await model.pick(id, for: item.slot, in: card) } }
			)) {
				Text("Choose…").tag("")
				ForEach(choices, id: \.id) { choice in
					Text(choice.label).tag(choice.id)
				}
			}
			.fixedSize()
			.accessibilityIdentifier("suggestion.pick.\(card.changeId).\(item.slot)")
		}
	}
}
