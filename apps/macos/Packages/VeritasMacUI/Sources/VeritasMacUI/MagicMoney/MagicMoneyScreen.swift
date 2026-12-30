import AppKit
import SwiftUI
import UniformTypeIdentifiers
import VeritasCore
import VeritasDesign
import VeritasKit

/// Everything AI on one page (design/layouts.md §4): connecting an AI app, a
/// snapshot for one that can't connect, and the Suggestions that come back.
/// Once a suggestion has arrived they lead; before that, connecting does.
struct MagicMoneyScreen: View {
	let workspace: WorkspaceModel
	@State private var model: ProposalsModel
	@State private var names = BudgetNames.empty
	@State private var selection: Suggestion.ID?
	/// Only the keyboard and a decision move the page: a click leaves the card where it is.
	@State private var scrollTarget: Suggestion.ID?
	@State private var opened: [Suggestion.ID: Bool] = [:]
	@FocusState private var hasKeyFocus: Bool
	@State private var press = SavePress()
	@State private var stops: [Suggestion.ID: (line: String, at: LinesToRead)] = [:]
	@Environment(ToastCenter.self) private var toasts: ToastCenter?
	@Environment(\.experienceLevel) private var level

	init(workspace: WorkspaceModel, pasteboard: any TextPasteboard = SystemPasteboard()) {
		self.init(workspace: workspace, model: ProposalsModel(workspace: workspace, pasteboard: pasteboard))
	}

	init(workspace: WorkspaceModel, model: ProposalsModel) {
		self.workspace = workspace
		_model = State(initialValue: model)
	}

	var body: some View {
		ScrollViewReader { scroller in
			ScrollView {
				VStack(alignment: .leading, spacing: Spacing.s6) {
					if model.hasLoaded { parts }
				}
				.frame(maxWidth: Size.conversation, alignment: .leading)
				.padding(Spacing.s5)
				.frame(maxWidth: .infinity)
			}
			.onChange(of: scrollTarget) { _, id in
				guard let id else { return }
				scrollTarget = nil
				Motion.perform(.settle) { scroller.scrollTo(id) }
			}
			.onChange(of: waiting.map(\.id)) { old, new in
				guard let gone = selection, !new.contains(gone), let index = old.firstIndex(of: gone) else { return }
				selection = old[index...].first(where: new.contains) ?? old[..<index].last(where: new.contains)
				scrollTarget = selection
			}
			.task(id: ScrollRequest(part: workspace.magicMoneyPart, isReady: model.hasLoaded)) {
				guard model.hasLoaded, let part = workspace.magicMoneyPart else { return }
				workspace.magicMoneyPart = nil
				Motion.perform(.settle) { scroller.scrollTo(part, anchor: .top) }
			}
		}
		.overlay { if !model.hasLoaded { ScreenState(kind: .loading) } }
		.background(.surfaceWindow)
		.focusable()
		.focusEffectDisabled()
		.focused($hasKeyFocus)
		.restoresKeyFocus($hasKeyFocus)
		.pageKeyPress(keys: [.upArrow, .downArrow]) { press in
			guard press.modifiers.isDisjoint(with: BudgetKeys.chordKeys) else { return .ignored }
			return moveSelection(by: press.key == .upArrow ? -1 : 1)
		}
		.pageKeyPress(keys: [.space], phases: .down) { _ in
			guard let selected, selected.card.hasDetails else { return .ignored }
			toggleDetails(of: selected)
			return .handled
		}
		.pageKeyPress(keys: [.return, .delete], phases: .down) { press in
			guard press.modifiers.contains(.command), let selected else { return .ignored }
			if press.key == .delete {
				dismiss(selected)
			} else if model.canApproveWithKeyboard(selected) {
				approve(selected)
			} else {
				return .ignored
			}
			return .handled
		}
		.takeoverConfirm(
			item: $model.dismissalRequest,
			title: { MagicMoneyWords.dismissAllQuestion($0.suggestions.count) },
			message: { _ in MagicMoneyWords.dismissAllLine }
		) { batch in
			ConfirmButton(MagicMoneyWords.dismissAll) {
				let document = workspace.overview?.document
				Task {
					let count = await model.confirmDismissal(of: batch) { offerUndo(ProposalWords.dismissedAll($0), step: $1, for: document) }
					if count == 0, model.problem != nil { showProblem() }
				}
			}
			.accessibilityIdentifier("suggestions.dismissAll.confirm")
		}
		.takeoverConfirm(
			item: $model.removalRequest,
			title: { _ in MagicMoneyWords.removeQuestion },
			message: { _ in MagicMoneyWords.removeLine }
		) { summary in
			ConfirmButton(MagicMoneyWords.remove, role: .destructive) { Task { await model.confirmRemoval(of: summary) } }
				.accessibilityIdentifier("suggestions.remove.confirm")
		}
		.readsBeforeSaving(model.linesToRead, $press)
		.task(id: workspace.changeCount) {
			names = await workspace.budgetNames()
			await model.loadIfChanged()
		}
		.task(id: workspace.isReplyPastePending) {
			guard workspace.isReplyPastePending else { return }
			workspace.isReplyPastePending = false
			await takeReply { await model.paste() }
		}
		.onAppear { Task { @MainActor in hasKeyFocus = true } }
		.containerIdentifier("screen.magicMoney")
	}

	@ViewBuilder private var parts: some View {
		let leads = !model.summaries.isEmpty
		if leads || model.problem != nil { suggestions }
		ConnectionCard(workspace: workspace, names: names)
			.id(MagicMoneyPart.connection)
		if !leads, model.problem == nil, !model.didFailToLoad, workspace.bridge?.isOn == true { suggestions }
		SnapshotCard(workspace: workspace, names: names, isPrimary: workspace.bridge?.isOn != true, proposals: model, pasteReply: { Task { await takeReply { await model.paste() } } }, openReply: { Task { await openFile() } })
			.id(MagicMoneyPart.snapshot)
		if !model.earlier.isEmpty {
			EarlierSuggestions(model: model, format: model.format)
		}
	}

	private var suggestions: some View {
		VStack(alignment: .leading, spacing: Spacing.s4) {
			Text(MagicMoneyWords.suggestionsTitle)
				.font(.text(.title, weight: .semibold))
				.foregroundStyle(.textPrimary)
				.accessibilityAddTraits(.isHeader)
				.padding(.leading, Spacing.s1)
			if let problem = model.problem {
				ProblemNote(text: problem)
					.accessibilityIdentifier("suggestions.problem")
			}
			if model.waiting.isEmpty {
				EmptyState(titles: DelightWords.Empty.suggestionsTitles, symbol: "tray", message: MagicMoneyWords.emptyLine) {}
					.cardSurface()
					.accessibilityIdentifier("suggestions.empty")
					.reportsFrame("suggestions.empty")
			}
			ForEach(model.waiting) { batch in
				VStack(alignment: .leading, spacing: Spacing.s2) {
					SuggestionBatchHeader(batch: batch) {
						if batch.suggestions.count > 1 {
							Button(MagicMoneyWords.dismissAll) { model.dismissalRequest = batch }
								.buttonStyle(.ghost)
								.disabled(!model.canDismissAll(batch))
								.accessibilityIdentifier("suggestions.dismissAll.\(batch.id)")
						}
					}
					.padding(.leading, Spacing.s1)
					VStack(alignment: .leading, spacing: Spacing.s4) {
						ForEach(batch.suggestions) { suggestion in
							SuggestionCard(
								model: model,
								suggestion: suggestion,
								isSelected: hasKeyFocus && selection == suggestion.id,
								explainsReason: waiting.first(where: \.card.hasReason)?.id == suggestion.id,
								stopLine: stopLine(on: suggestion.id),
								showsDetails: Binding(get: { isOpen(suggestion.id) }, set: { open(suggestion.id, $0) }),
								approve: { approve(suggestion) },
								dismiss: { dismiss(suggestion) }
							)
							.id(suggestion.id)
							.simultaneousGesture(TapGesture().onEnded { selection = suggestion.id })
							.motionTransition(.fade)
						}
					}
				}
				.padding(.bottom, batch.id == model.waiting.last?.id ? 0 : Spacing.s2)
			}
		}
		.motion(.settle, value: model.waiting.flatMap(\.suggestions).map(\.id))
		.containerIdentifier("magicMoney.suggestions")
		.id(MagicMoneyPart.suggestions)
	}

	// MARK: Keys and decisions

	private var waiting: [Suggestion] { model.waiting.flatMap(\.suggestions) }
	private var selected: Suggestion? { waiting.first { $0.id == selection } }

	private func moveSelection(by step: Int) -> KeyPress.Result {
		let ids = waiting.map(\.id)
		guard !ids.isEmpty else { return .ignored }
		if let current = selection.flatMap({ ids.firstIndex(of: $0) }) {
			selection = ids[min(max(current + step, 0), ids.count - 1)]
		} else {
			selection = step > 0 ? ids.first : ids.last
		}
		scrollTarget = selection
		SelectionSpeech.say(selected?.card.summary)
		return .handled
	}

	private func isOpen(_ id: Suggestion.ID) -> Bool {
		opened[id] ?? DetailsKind.suggestion.startsOpen(at: level)
	}

	private func open(_ id: Suggestion.ID, _ isOpen: Bool) {
		// The others keep the state they have now: only cards that arrive later follow this choice.
		for other in waiting where opened[other.id] == nil { opened[other.id] = self.isOpen(other.id) }
		opened[id] = isOpen
		DetailsKind.suggestion.remember(isOpen: isOpen)
	}

	private func toggleDetails(of suggestion: Suggestion) {
		Motion.perform(isOpen(suggestion.id) ? .leave : .settle) { open(suggestion.id, !isOpen(suggestion.id)) }
	}

	private func stopLine(on id: Suggestion.ID) -> String? {
		stops[id].flatMap { model.linesToRead(on: [id]).saysTheSame(as: $0.at) ? $0.line : nil }
	}

	private func approve(_ suggestion: Suggestion) {
		guard !NSEvent.isRepeatClick(), model.canApprove(suggestion), let read = press.lines() else { return }
		let document = workspace.overview?.document, id = suggestion.id, title = model.approveTitle(suggestion)
		stops[id] = nil
		Task {
			if await model.approve(suggestion, having: read, decided: { offerUndo(ProposalWords.approved(suggestion.card.op), step: $0, for: document) }) { return }
			let now = model.linesToRead(on: [id])
			// Approve can be called something else by now.
			stops[id] = press.held(by: now, since: read, on: model.approveTitle(suggestion) == title ? title : nil, why: model.cardProblems[id] ?? model.changedNotices[id]).map { ($0, now) }
		}
	}

	private func dismiss(_ suggestion: Suggestion) {
		guard !NSEvent.isRepeatClick(), model.canDismiss(suggestion) else { return }
		let document = workspace.overview?.document
		Task {
			let isDone = await model.dismiss(suggestion) { offerUndo(ProposalWords.dismissed, step: $0, for: document) }
			if !isDone, let problem = model.cardProblems[suggestion.id] { AccessibilityNotification.Announcement(problem).post() }
		}
	}

	/// Another budget may have opened while the change was saved, and Undo would act on that one.
	private func offerUndo(_ message: String, step: Int, for document: URL?) {
		guard workspace.overview?.document == document else { return }
		toasts?.offerUndo(message, in: workspace, step: step)
	}

	/// What comes back, or why it couldn't be read, is at the top of the page.
	private func takeReply(_ read: () async -> Void) async {
		await read()
		workspace.magicMoneyPart = .suggestions
		showProblem()
	}

	private func showProblem() {
		guard let problem = model.problem else { return }
		workspace.magicMoneyPart = .suggestions
		AccessibilityNotification.Announcement(problem).post()
	}

	private func openFile() async {
		let panel = NSOpenPanel()
		panel.allowedContentTypes = [.json, UTType(filenameExtension: "md") ?? .plainText, .plainText]
		panel.allowsMultipleSelection = false
		panel.canChooseDirectories = false
		panel.prompt = "Open"
		guard await panel.beginOnKeyWindow() == .OK, let url = panel.url else { return }
		await takeReply { await model.importFile(url) }
	}
}

private struct ScrollRequest: Hashable {
	let part: MagicMoneyPart?
	let isReady: Bool
}
