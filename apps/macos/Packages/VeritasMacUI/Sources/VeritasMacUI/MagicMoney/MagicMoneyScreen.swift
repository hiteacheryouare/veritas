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
	@State private var openedGroups: Set<SuggestionGroup.ID> = []
	@FocusState private var hasKeyFocus: Bool
	@State private var press = SavePress()
	@State private var stops: [SuggestionItem.ID: (line: String, at: LinesToRead)] = [:]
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
		.waits(!model.hasLoaded)
		.background(.surfaceWindow)
		.focusable()
		.focusEffectDisabled()
		.focused($hasKeyFocus)
		.restoresKeyFocus($hasKeyFocus)
		.pageKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow]) { press in
			guard press.modifiers.isDisjoint(with: BudgetKeys.chordKeys) else { return .ignored }
			if press.key == .upArrow || press.key == .downArrow { moveSelection(by: press.key == .upArrow ? -1 : 1) }
			return .handled
		}
		.pageKeyPress(keys: [.space], phases: .down) { _ in
			switch selectedItem {
			case .group(let group):
				guard let selected, model.canCheck(group) else { return .ignored }
				check(!group.isChecked(selected), selected, in: group)
			case .single(let suggestion):
				guard suggestion.card.hasDetails else { return .ignored }
				toggleDetails(of: suggestion)
			case nil:
				break
			}
			return .handled
		}
		.pageKeyPress(keys: [.return, .delete], phases: .down) { press in
			guard press.modifiers.contains(.command), let selectedItem else { return .ignored }
			switch (selectedItem, press.key == .delete) {
			case (.single(let suggestion), true): dismiss(suggestion)
			case (.group(let group), true): dismiss(group)
			case (.single(let suggestion), false) where model.canApproveWithKeyboard(suggestion): approve(suggestion)
			case (.group(let group), false) where model.canApprove(group): approve(group)
			default: return .ignored
			}
			return .handled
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
		.onAppear { takeKeysIfWaiting() }
		.onChange(of: waiting.isEmpty) { takeKeysIfWaiting() }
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
			EarlierSuggestions(model: model, format: model.format, remove: remove)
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
							Button(MagicMoneyWords.dismissAll) { dismissAll(in: batch) }
								.buttonStyle(.ghost)
								.disabled(!model.canDismissAll(batch))
								.accessibilityIdentifier("suggestions.dismissAll.\(batch.id)")
						}
					}
					.padding(.leading, Spacing.s1)
					VStack(alignment: .leading, spacing: Spacing.s4) {
						ForEach(model.items(in: batch)) { item in
							card(for: item)
								.motionTransition(.fade)
						}
					}
				}
				.padding(.bottom, batch.id == model.waiting.last?.id ? 0 : Spacing.s2)
			}
		}
		.motion(.settle, value: waiting.map(\.id))
		.containerIdentifier("magicMoney.suggestions")
		.id(MagicMoneyPart.suggestions)
	}

	@ViewBuilder private func card(for item: SuggestionItem) -> some View {
		switch item {
		case .single(let suggestion):
			SuggestionCard(
				model: model,
				suggestion: suggestion,
				isSelected: hasKeyFocus && selection == suggestion.id,
				stopLine: stopLine(on: item),
				showsDetails: Binding(get: { isOpen(suggestion.id) }, set: { open(suggestion.id, $0) }),
				approve: { approve(suggestion) },
				dismiss: { dismiss(suggestion) }
			)
			.id(suggestion.id)
			.simultaneousGesture(TapGesture().onEnded { selection = suggestion.id })
		case .group(let group):
			SuggestionGroupCard(
				model: model,
				group: group,
				current: hasKeyFocus ? group.suggestions.first { $0.id == selection }?.id : nil,
				stopLine: stopLine(on: item),
				showsDetails: Binding(get: { openedGroups.contains(group.id) }, set: { if $0 { openedGroups.insert(group.id) } else { openedGroups.remove(group.id) } }),
				check: { check($0, $1, in: group) },
				approve: { approve(group) },
				dismiss: { dismiss(group) }
			)
			.simultaneousGesture(TapGesture().onEnded {
				if !group.suggestions.contains(where: { $0.id == selection }) { selection = group.suggestions.first?.id }
			})
		}
	}

	// MARK: Keys and decisions

	/// In the order they're on the page, where a group's changes are together.
	private var waiting: [Suggestion] { model.items.flatMap(\.suggestions) }
	private var selected: Suggestion? { waiting.first { $0.id == selection } }
	private var selectedItem: SuggestionItem? { model.items.first { $0.suggestions.contains { $0.id == selection } } }

	// Quirk: when the page lets go of the keys, they go to the window, which beeps at every one.
	private func takeKeysIfWaiting() {
		guard !waiting.isEmpty else { return }
		Task { @MainActor in hasKeyFocus = true }
	}

	private func moveSelection(by step: Int) {
		let ids = waiting.map(\.id)
		guard !ids.isEmpty else { return }
		if let current = selection.flatMap({ ids.firstIndex(of: $0) }) {
			selection = ids[min(max(current + step, 0), ids.count - 1)]
		} else {
			selection = step > 0 ? ids.first : ids.last
		}
		scrollTarget = selection
		if case .group(let group) = selectedItem, let selected {
			SelectionSpeech.say(MagicMoneyWords.spoken(selected.card.summary, isChecked: group.isChecked(selected)))
		} else {
			SelectionSpeech.say(selected?.card.summary)
		}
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

	private func stopLine(on item: SuggestionItem) -> String? {
		stops[item.id].flatMap { model.linesToRead(on: item).saysTheSame(as: $0.at) ? $0.line : nil }
	}

	private func check(_ isChecked: Bool, _ suggestion: Suggestion, in group: SuggestionGroup) {
		selection = suggestion.id
		Task {
			await model.setChecked(isChecked, suggestion, in: group.id)
			guard let now = model.group(group.id), now.isCurrent, now.isChecked(suggestion) == isChecked else { return }
			AccessibilityNotification.Announcement(MagicMoneyWords.spokenTogether(now.shown, format: model.format)).post()
		}
	}

	private func approve(_ group: SuggestionGroup) {
		guard !NSEvent.isRepeatClick(), model.canApprove(group), let read = press.lines() else { return }
		let document = workspace.overview?.document, item = SuggestionItem.group(group), title = MagicMoneyWords.approve(group.checked.count)
		let op = group.suggestions.first { group.isChecked($0) }?.card.op ?? ""
		stops[item.id] = nil
		Task {
			if await model.approve(group.id, having: read, decided: { count, step in
				offerUndo(count == 1 ? ProposalWords.approved(op) : ProposalWords.approvedAll(count), icon: count == 1 ? .approved(op) : .done, step: step, for: document)
			}) { return }
			guard let now = model.group(group.id) else { return }
			let lines = model.linesToRead(on: now)
			stops[item.id] = press.held(by: lines, since: read, on: MagicMoneyWords.approve(now.checked.count) == title ? title : nil, why: model.groupProblems[group.id] ?? model.groupNotices[group.id]).map { ($0, lines) }
		}
	}

	private func dismiss(_ group: SuggestionGroup) {
		guard !NSEvent.isRepeatClick(), model.canDismiss(group) else { return }
		let document = workspace.overview?.document
		Task {
			let isDone = await model.dismiss(group.id) { count, step in
				offerUndo(count == 1 ? ProposalWords.dismissed : ProposalWords.dismissedAll(count), icon: .removed, step: step, for: document)
			}
			if !isDone, let problem = model.groupProblems[group.id] { AccessibilityNotification.Announcement(problem).post() }
		}
	}

	private func approve(_ suggestion: Suggestion) {
		guard !NSEvent.isRepeatClick(), model.canApprove(suggestion), let read = press.lines() else { return }
		let document = workspace.overview?.document, id = suggestion.id, item = SuggestionItem.ID.single(id), title = model.approveTitle(suggestion)
		stops[item] = nil
		Task {
			if await model.approve(suggestion, having: read, decided: { offerUndo(ProposalWords.approved(suggestion.card.op), icon: .approved(suggestion.card.op), step: $0, for: document) }) { return }
			let now = model.linesToRead(on: [id])
			// Approve can be called something else by now.
			stops[item] = press.held(by: now, since: read, on: model.approveTitle(suggestion) == title ? title : nil, why: model.cardProblems[id] ?? model.changedNotices[id]).map { ($0, now) }
		}
	}

	private func dismiss(_ suggestion: Suggestion) {
		guard !NSEvent.isRepeatClick(), model.canDismiss(suggestion) else { return }
		let document = workspace.overview?.document
		Task {
			let isDone = await model.dismiss(suggestion) { offerUndo(ProposalWords.dismissed, icon: .removed, step: $0, for: document) }
			if !isDone, let problem = model.cardProblems[suggestion.id] { AccessibilityNotification.Announcement(problem).post() }
		}
	}

	private func dismissAll(in batch: SuggestionBatch) {
		guard !NSEvent.isRepeatClick(), model.canDismissAll(batch) else { return }
		let document = workspace.overview?.document
		Task {
			let count = await model.dismissAll(in: batch) { offerUndo($0 == 1 ? ProposalWords.dismissed : ProposalWords.dismissedAll($0), icon: .removed, step: $1, for: document) }
			if count == 0, model.problem != nil { showProblem() }
		}
	}

	private func remove(_ summary: ProposalSummary) {
		guard !NSEvent.isRepeatClick() else { return }
		let document = workspace.overview?.document
		Task {
			let isDone = await model.remove(summary) { offerUndo(ProposalWords.removed, icon: .removed, step: $0, for: document) }
			if !isDone, model.problem != nil { showProblem() }
		}
	}

	/// Another budget may have opened while the change was saved, and Undo would act on that one.
	private func offerUndo(_ message: String, icon: ToastIcon, step: Int, for document: URL?) {
		guard workspace.overview?.document == document else { return }
		toasts?.offerUndo(message, icon: icon, in: workspace, step: step)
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
