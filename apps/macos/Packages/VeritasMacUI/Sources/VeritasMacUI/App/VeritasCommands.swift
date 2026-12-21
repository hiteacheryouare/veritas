import AppKit
import SwiftUI
import VeritasKit

struct VeritasCommands: Commands {
	@FocusedValue(\.workspace) private var model
	@FocusedValue(\.budgetMonths) private var budgetMonths
	@FocusedValue(\.goalActions) private var goalActions
	@FocusedValue(\.registerActions) private var registerActions
	@FocusedValue(\.tour) private var tour
	@Environment(\.openWindow) private var openWindow
	@AppStorage(SidebarLayout.orderKey, store: AppPreferences.store) private var sidebarOrder = ""
	@AppStorage(SidebarLayout.hiddenKey, store: AppPreferences.store) private var sidebarHidden = ""

	private var isOpen: Bool { model?.phase == .open }
	private var fieldUndo: FieldUndo { .shared }

	/// ⌘← and ⌘→ step the month wherever focus is in the window, except in a
	/// text field, where they move the caret to the line's ends as usual, and
	/// in a sheet, which is about something else.
	private func step(back: Bool) {
		let window = NSApp.keyWindow
		// A field that just closed can leave its detached editor as first
		// responder; only a field still on screen keeps the keys.
		if let editor = window?.firstResponder as? NSTextView, editor.superview != nil, editor.isEditable {
			if back { editor.moveToLeftEndOfLine(nil) } else { editor.moveToRightEndOfLine(nil) }
			return
		}
		guard window?.sheetParent == nil else { return }
		if back { budgetMonths?.previous() } else { budgetMonths?.next() }
	}

	/// View › Months: the Budget screen shows what fits of the chosen count.
	private func monthCount(_ count: Int?) -> Binding<Bool> {
		Binding(get: { model?.chosenMonthCount == count }, set: { _ in model?.chooseMonthCount(count) })
	}

	private var pageCovered: Bool { model?.isPageCovered == true }
	private var isOnboarding: Bool { model?.isOnboardingActive == true }
	private var storyOpen: Bool { model?.wrappedStoryYear != nil }

	var body: some Commands {
		CommandGroup(replacing: .appInfo) {
			Button("About Veritas") { openWindow(id: AboutView.windowID) }
		}
		CommandGroup(replacing: .appSettings) {
			Button("Settings…") { model?.go(to: .screen(.settings)) }
				.keyboardShortcut(",")
				.disabled(!isOpen || isOnboarding)
		}
		CommandGroup(replacing: .newItem) {
			Button("Add Transaction…") { model?.perform(.addTransaction) }
				.keyboardShortcut("n")
				.disabled(!isOpen || pageCovered)
			Button("New Window") { openWindow(id: WorkspaceWindow.id) }
				.keyboardShortcut("n", modifiers: [.command, .option])
			Divider()
			Button("New Budget…") { model?.startNewBudget() }
				.disabled(model == nil || model?.phase == .working || pageCovered)
			Button("Open Budget…") { model?.showOpenPicker() }
				.keyboardShortcut("o")
				.disabled(model == nil || model?.phase == .working || pageCovered)
			Menu("Open Recent") {
				if let model {
					RecentBudgetItems(model: model)
					Divider()
					Button("Clear Menu") { model.recents.clear() }
				}
			}
			.disabled(model == nil || model?.phase == .working || pageCovered || model?.recents.entries.isEmpty != false)
			Button("Import from Actual…") { model?.isImportPanelShown = true }
				.disabled(model == nil || model?.phase == .working || pageCovered)
			Button(YnabWords.menuTitle) { model?.isYnabPickerShown = true }
				.disabled(model == nil || model?.canImportYnab != true || pageCovered)
			Button("Import Transactions…") { model?.isTransactionFilePickerShown = true }
				.disabled(model?.importTargetAccount == nil || pageCovered)
			Button("Import from Another App…") { model?.isAppCsvPickerShown = true }
				.disabled(model?.canImportAppCsv != true || pageCovered)
			Button("CSV Mappings…") { model?.showCsvMappings() }
				.disabled(!isOpen || model?.readOnly != nil || pageCovered)
			Button("Export to Actual…") {
				guard let model else { return }
				Task { await ExportPanel.run(for: model) }
			}
			.disabled(!isOpen || model?.canExport != true || pageCovered)
			Button("Export as JSON…") {
				guard let model else { return }
				Task { await ExportPanel.saveJSON(for: model) }
			}
			.disabled(!isOpen || pageCovered)
			Button("Export as CSV…") {
				guard let model else { return }
				Task { await ExportPanel.saveCSV(for: model) }
			}
			.disabled(!isOpen || pageCovered)
			Button("Export as YNAB CSV…") {
				guard let model else { return }
				Task { await ExportPanel.saveYNAB(for: model) }
			}
			.disabled(!isOpen || pageCovered)
			Button("Export as OFX…") {
				guard let model else { return }
				Task { await ExportPanel.saveOFX(for: model) }
			}
			.disabled(!isOpen || pageCovered)
			Button("Share with an AI…") { model?.perform(.shareWithAI) }
				.disabled(!isOpen || pageCovered)
			Button("Upgrade to Veritas Features…") { model?.showUpgrade() }
				.disabled(!isOpen || model?.readOnly != nil || pageCovered)
			Button(DocumentWords.watchFolderMenu) { model?.askToWatchFolder() }
				.disabled(model?.canWatchFolder != true || pageCovered)
				.accessibilityIdentifier("menu.watchFolder")
			Button("Close Budget") {
				guard let model else { return }
				Task { await model.closeBudget() }
			}
			.disabled(!isOpen || pageCovered)
			if let model {
				DeleteBudgetMenu(model: model)
			}
		}
		CommandGroup(replacing: .undoRedo) {
			Button(fieldUndo.undoTitle ?? model?.undoMenuTitle ?? UndoMenuTitle.undo(nil)) { undo(redo: false) }
				.keyboardShortcut("z")
				.disabled((fieldUndo.undoTitle == nil && (model?.canUndo != true || isOnboarding)) || storyOpen)
			Button(fieldUndo.redoTitle ?? model?.redoMenuTitle ?? UndoMenuTitle.redo(nil)) { undo(redo: true) }
				.keyboardShortcut("z", modifiers: [.command, .shift])
				.disabled((fieldUndo.redoTitle == nil && (model?.canRedo != true || isOnboarding)) || storyOpen)
		}
		CommandGroup(after: .pasteboard) {
			Divider()
			Button("Find") { model?.isFindShown = true }
				.keyboardShortcut("f")
				.disabled(!isOpen || pageCovered)
		}
		CommandGroup(before: .toolbar) {
			Toggle("Dense", isOn: Binding(get: { model?.isDense ?? false }, set: { _ in model?.toggleDense() }))
				.keyboardShortcut("d")
				.disabled(model?.canToggleDense != true || pageCovered)
			Toggle("Show Hidden Envelopes", isOn: Binding(get: { model?.showsHiddenEnvelopes ?? false }, set: { model?.showsHiddenEnvelopes = $0 }))
				.disabled(model?.canToggleDense != true || storyOpen)

			Menu("Months") {
				Toggle(BudgetMonthsWords.auto, isOn: monthCount(nil))
				Divider()
				ForEach(1...BudgetMonthCount.most, id: \.self) { count in
					Toggle(BudgetMonthsWords.count(count), isOn: monthCount(count))
						.disabled(count > (model?.fittingMonthCount ?? 1))
				}
			}
			.disabled(model?.canToggleDense != true || pageCovered)
			Divider()
		}
		CommandMenu("Go") {
			let layout = SidebarLayout(order: sidebarOrder, hidden: sidebarHidden, startScreen: "")
			ForEach(layout.order, id: \.self) { screen in
				Button(screen.title) { model?.go(to: .screen(screen)) }
					.keyboardShortcut(layout.shortcutNumber(of: screen).map { KeyboardShortcut(KeyEquivalent(Character(String($0)))) })
					.disabled(!isOpen || pageCovered)
			}
			Button(Screen.proposals.title) { model?.go(to: .screen(.proposals)) }
				.disabled(!isOpen || pageCovered)
			Divider()
			Button("Previous Month") { step(back: true) }
				.keyboardShortcut(.leftArrow, modifiers: .command)
				.disabled(budgetMonths?.canGoBack != true || pageCovered)
			Button("Next Month") { step(back: false) }
				.keyboardShortcut(.rightArrow, modifiers: .command)
				.disabled(budgetMonths?.canGoForward != true || pageCovered)
			Divider()
			Button("Go to Anything…") { model?.isPaletteShown = true }
				.keyboardShortcut("k")
				.disabled(!isOpen || pageCovered)
		}
		CommandGroup(after: .help) {
			Button("Replay the budgeting lesson") { model?.replayLesson() }
				.disabled(model == nil || isOnboarding || model?.phase == .working)
			Button("Show the tour again") {
				guard let model, let tour else { return }
				Task { tour.replay(await model.tourBudget()) }
			}
			.disabled(!isOpen || tour == nil || storyOpen || isOnboarding)
			if let article = LearnArticle.zeroSumBudgeting {
				Link(LearnArticle.linkTitle, destination: article)
			}
		}
		CommandMenu("Transactions") {
			Button("Make Transfer") { registerActions?.makeTransfer?() }
				.disabled(registerActions?.makeTransfer == nil || pageCovered)
		}
		CommandMenu("Goal") {
			Button("Close Goal…") { goalActions?.close?() }
				.disabled(goalActions?.close == nil)
			Button("Change Target…") { goalActions?.changeTarget?() }
				.disabled(goalActions?.changeTarget == nil)
			Button("Change Icon…") { goalActions?.changeIcon?() }
				.disabled(goalActions?.changeIcon == nil)
			Button("Reopen Goal") { goalActions?.reopen?() }
				.disabled(goalActions?.reopen == nil)
		}
	}

	/// While a text field is editing, ⌘Z belongs to its own text undo.
	private func undo(redo: Bool) {
		if let undoManager = FieldUndo.manager(redo: redo) {
			redo ? undoManager.redo() : undoManager.undo()
			return
		}
		guard let model else { return }
		Task { redo ? await model.redo() : await model.undo() }
	}
}
