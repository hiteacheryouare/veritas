import AppKit
import SwiftUI
import VeritasKit

struct VeritasCommands: Commands {
	@FocusedValue(\.workspace) private var model
	@FocusedValue(\.budgetMonths) private var budgetMonths
	@FocusedValue(\.budgetMenu) private var budgetMenu
	@FocusedValue(\.goalActions) private var goalActions
	@FocusedValue(\.registerActions) private var registerActions
	@FocusedValue(\.cardMoney) private var cardMoney
	@FocusedValue(\.tour) private var tour
	@Environment(\.openWindow) private var openWindow
	@AppStorage(SidebarLayout.orderKey, store: AppPreferences.store) private var sidebarOrder = ""
	@AppStorage(SidebarLayout.hiddenKey, store: AppPreferences.store) private var sidebarHidden = ""

	private var isOpen: Bool { model?.phase == .open }
	private var fieldUndo: FieldUndo { .shared }

	/// ⌘← and ⌘→ step the month wherever focus is in the window, except in a
	/// text field, where they move the caret to the line's ends as usual, and
	/// under a dialog, which is about something else.
	private func step(back: Bool) {
		let window = NSApp.keyWindow
		// A field that just closed can leave its detached editor as first
		// responder; only a field still on screen keeps the keys.
		if let editor = window?.firstResponder as? NSTextView, editor.superview != nil, editor.isEditable {
			if back { editor.moveToLeftEndOfLine(nil) } else { editor.moveToRightEndOfLine(nil) }
			return
		}
		guard window?.sheetParent == nil, !pageCovered else { return }
		if back { budgetMonths?.previous() } else { budgetMonths?.next() }
	}

	/// View › Months: the Budget screen shows what fits of the chosen count.
	private func monthCount(_ count: Int?) -> Binding<Bool> {
		Binding(get: { model?.chosenMonthCount == count }, set: { _ in model?.chooseMonthCount(count) })
	}

	private var pageCovered: Bool { model?.isPageCovered == true }
	private var isOnboarding: Bool { model?.isOnboardingActive == true }
	private var storyOpen: Bool { model?.wrappedStoryYear != nil }
	private var touring: Bool { tour?.current != nil }

	var body: some Commands {
		CommandGroup(replacing: .appInfo) {
			Button("About Veritas") { openWindow(id: AboutView.windowID) }
		}
		CommandGroup(replacing: .appSettings) {
			Button("Settings…") { model?.go(to: .screen(.settings)) }
				.keyboardShortcut(",")
				.disabled(!isOpen || isOnboarding || model?.isTakeoverShown == true)
		}
		CommandGroup(replacing: .newItem) {
			Button("New Budget…") { model?.startNewBudget() }
				.keyboardShortcut("n", modifiers: [.command, .shift])
				.disabled(model == nil || model?.phase == .working || pageCovered)
			Button("New Window") { openWindow(id: WorkspaceWindow.id) }
				.keyboardShortcut("n", modifiers: [.command, .option])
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
			Divider()
			Menu(Self.importMenu) {
				Button("From Actual…") { model?.isImportPanelShown = true }
					.disabled(model == nil || model?.phase == .working || pageCovered)
				Button("From YNAB…") { model?.isYnabPickerShown = true }
					.disabled(model == nil || model?.canImportYnab != true || pageCovered)
				Divider()
				Button(Self.bankFile) { model?.isTransactionFilePickerShown = true }
					.disabled(model?.importTargetAccount == nil || pageCovered)
				Button("CSV from Another App…") { model?.isAppCsvPickerShown = true }
					.disabled(model?.canImportAppCsv != true || pageCovered)
				Divider()
				Button("Saved CSV Mappings…") { model?.showCsvMappings() }
					.disabled(!isOpen || model?.readOnly != nil || pageCovered)
			}
			Menu("Export") {
				Button("To Actual…") {
					guard let model else { return }
					Task { await ExportPanel.saveActual(for: model) }
				}
				.disabled(!isOpen || model?.canExport != true || pageCovered)
				Divider()
				Button("JSON…") {
					guard let model else { return }
					Task { await ExportPanel.saveJSON(for: model) }
				}
				.disabled(!isOpen || pageCovered)
				Button("CSV…") {
					guard let model else { return }
					Task { await ExportPanel.saveCSV(for: model) }
				}
				.disabled(!isOpen || pageCovered)
				Button("YNAB CSV…") {
					guard let model else { return }
					Task { await ExportPanel.saveYNAB(for: model) }
				}
				.disabled(!isOpen || pageCovered)
				Button("OFX…") {
					guard let model else { return }
					Task { await ExportPanel.saveOFX(for: model) }
				}
				.disabled(!isOpen || pageCovered)
			}
			Button(DocumentWords.watchFolderMenu) { model?.askToWatchFolder() }
				.disabled(model?.canWatchFolder != true || pageCovered)
				.accessibilityIdentifier("menu.watchFolder")
			Divider()
			Button("Back Up Now") {
				guard let settings = model?.settings else { return }
				Task {
					guard let problem = await settings.backUpNow() else { return }
					AccessibilityNotification.Announcement(problem).post()
				}
			}
			.disabled(!isOpen || model?.settings?.folderState.url == nil || model?.settings?.isBackingUp == true || pageCovered)
			Button("Restore from Snapshot…") { model?.showSettings(target: "snapshots.list") }
				.disabled(!isOpen || pageCovered)
			Divider()
			Button(DocumentWords.renameBudgetMenu) { model?.startRenamingBudget() }
				.disabled(model?.canRenameBudget != true || pageCovered)
			Button("Show Budget in Finder") { revealBudget() }
				.disabled(!isOpen || model?.overview?.document == nil)
			Divider()
		}
		CommandGroup(after: .saveItem) {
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
				.disabled((fieldUndo.undoTitle == nil && (model?.canUndo != true || isOnboarding || model?.isTakeoverShown == true)) || storyOpen)
			Button(fieldUndo.redoTitle ?? model?.redoMenuTitle ?? UndoMenuTitle.redo(nil)) { undo(redo: true) }
				.keyboardShortcut("z", modifiers: [.command, .shift])
				.disabled((fieldUndo.redoTitle == nil && (model?.canRedo != true || isOnboarding || model?.isTakeoverShown == true)) || storyOpen)
		}
		CommandGroup(after: .pasteboard) {
			Divider()
			Button("Find…") { model?.isFindShown = true }
				.keyboardShortcut("f")
				.disabled(!isOpen || pageCovered || model?.offersFind != true)
		}
		CommandGroup(before: .toolbar) {
			Toggle("Dense Rows", isOn: Binding(get: { model?.isDense ?? false }, set: { _ in model?.toggleDense() }))
				.keyboardShortcut("d", modifiers: [.command, .shift])
				.disabled(model?.canToggleDense != true || pageCovered)
			Toggle("Show Hidden Envelopes", isOn: Binding(get: { model?.showsHiddenEnvelopes ?? false }, set: { model?.showsHiddenEnvelopes = $0 }))
				.keyboardShortcut("h", modifiers: [.command, .shift])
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
			Menu("Sidebar") {
				ForEach(sidebarLayout.order, id: \.self) { screen in
					Toggle(screen.title, isOn: Binding(
						get: { !sidebarLayout.isHidden(screen) },
						set: { shown in arrangeSidebar { $0.setHidden(screen, !shown) } }
					))
					.disabled(!sidebarLayout.isHidden(screen) && sidebarLayout.visible.count <= 1)
				}
				Divider()
				Button("Move Section Up") { moveCurrentSection(by: -1) }
					.keyboardShortcut(.upArrow, modifiers: [.command, .option])
					.disabled(!canMoveCurrentSection(by: -1))
				Button("Move Section Down") { moveCurrentSection(by: 1) }
					.keyboardShortcut(.downArrow, modifiers: [.command, .option])
					.disabled(!canMoveCurrentSection(by: 1))
				Divider()
				Button("Reset Sidebar Order") { arrangeSidebar { $0.resetOrder() } }
					.disabled(sidebarLayout.order == Screen.sections)
			}
			Divider()
		}
		CommandMenu("Go") {
			ForEach(sidebarLayout.order, id: \.self) { screen in
				Button(screen.title) { model?.open(section: screen) }
					.keyboardShortcut(sidebarLayout.shortcutNumber(of: screen).map { KeyboardShortcut(KeyEquivalent(Character(String($0)))) })
					.disabled(!isOpen || pageCovered)
			}
			Divider()
			// While the tour shows a card, ⌘[ is the card's Back, as it was before Go had one.
			Button("Back") { if touring { tour?.back() } else { model?.goBack() } }
				.keyboardShortcut("[")
				.disabled(touring ? tour?.canGoBack != true : !isOpen || pageCovered || model?.canGoBack != true)
			Button("Forward") { model?.goForward() }
				.keyboardShortcut("]")
				.disabled(!isOpen || pageCovered || model?.canGoForward != true)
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
			Button("Replay the Budgeting Lesson") { model?.replayLesson() }
				.disabled(model == nil || isOnboarding || model?.phase == .working || model?.isTakeoverShown == true)
			Button("Show the Tour Again") {
				guard let model, let tour else { return }
				Task { tour.replay(await model.tourBudget()) }
			}
			.disabled(!isOpen || tour == nil || storyOpen || isOnboarding || model?.isTakeoverShown == true)
			Button("Assign This Month's Money…") { Task { await model?.startFinishingSetup() } }
				.disabled(!isOpen || pageCovered || model?.readOnly != nil)
			if let article = LearnArticle.zeroSumBudgeting {
				Link(LearnArticle.linkTitle, destination: article)
			}
			if let issues = ProblemReport.page {
				Link(ProblemReport.title, destination: issues)
			}
		}
		#if DEBUG
		CommandMenu("Debug") {
			Button(ErrorSample.pages.title) { model?.show(.pages) }
			Menu("Show a File Problem") {
				ForEach(ErrorSample.troubles, id: \.self) { sample in Button(sample.title) { model?.show(sample) } }
			}
			Menu("Show an Alert") {
				ForEach(ErrorSample.alerts, id: \.self) { sample in Button(sample.title) { model?.show(sample) } }
			}
		}
		#endif
		CommandMenu("Budget") {
			Button("Move Budget…") { budgetMenu?.moveBudget?() }
				.disabled(budgetMenu?.moveBudget == nil || pageCovered)
			Button("Add Envelope…") { budgetMenu?.addEnvelope?() }
				.disabled(budgetMenu?.addEnvelope == nil || pageCovered)
			Button("Add Group…") { budgetMenu?.addGroup?() }
				.disabled(budgetMenu?.addGroup == nil || pageCovered)
			Button(SplitWords.closeEnvelopeItem) { budgetMenu?.closeEnvelope?() }
				.disabled(budgetMenu?.closeEnvelope == nil || pageCovered)
			Divider()
			Menu("Goal") {
				Button("Close Goal…") { goalActions?.close?() }
					.disabled(goalActions?.close == nil || pageCovered)
				Button("Change Target…") { goalActions?.changeTarget?() }
					.disabled(goalActions?.changeTarget == nil || pageCovered)
				Button("Change Icon…") { goalActions?.changeIcon?() }
					.disabled(goalActions?.changeIcon == nil || pageCovered)
				Button("Reopen Goal") { goalActions?.reopen?() }
					.disabled(goalActions?.reopen == nil || pageCovered)
			}
			Divider()
			Button("Collapse All Groups") { budgetMenu?.collapseAll?() }
				.disabled(budgetMenu?.collapseAll == nil || pageCovered)
			Button("Expand All Groups") { budgetMenu?.expandAll?() }
				.disabled(budgetMenu?.expandAll == nil || pageCovered)
			Divider()
			Button("Check Budget for Problems…") { model?.showIntegrityReport() }
				.disabled(!isOpen || pageCovered)
			Button("Upgrade to Veritas Features…") { model?.showUpgrade() }
				.disabled(!isOpen || model?.readOnly != nil || pageCovered)
		}
		CommandMenu("Transactions") {
			Button("Add Transaction…") { model?.perform(.addTransaction) }
				.keyboardShortcut("n")
				.disabled(!isOpen || pageCovered)
			Button("Move Money…") { model?.perform(.moveMoney) }
				.disabled(!isOpen || model?.readOnly != nil || pageCovered)
			Button(Self.markAsMoveMoney) { registerActions?.makeTransfer?() }
				.disabled(registerActions?.makeTransfer == nil || pageCovered)
			Divider()
			Button(WalletWords.addCardMenu) { model?.perform(.addCard) }
				.disabled(!isOpen || model?.readOnly != nil || pageCovered)
			ForEach([CardMoneyModel.Action.spend, .load, .updateBalance], id: \.self) { action in
				Button(action.menuTitle(for: cardMoney?.kind)) { cardMoney?.open(action) }
					.disabled(cardMoney?.available.contains(action) != true || pageCovered)
			}
			Divider()
			Button(Self.bankFileShort) { model?.isTransactionFilePickerShown = true }
				.disabled(model?.importTargetAccount == nil || pageCovered)
		}
		CommandMenu(MagicMoneyWords.title) {
			Button(MagicMoneyWords.connectMenu) { model?.openMagicMoney(.connection) }
				.disabled(!isOpen || pageCovered)
			Button(MagicMoneyWords.copySnapshotMenu) { model?.openMagicMoney(.snapshot) }
				.disabled(!isOpen || pageCovered)
			Button(MagicMoneyWords.pasteReplyMenu) { model?.pasteAIReply() }
				.disabled(!isOpen || model?.readOnly != nil || pageCovered)
			Divider()
			Button(MagicMoneyWords.reviewMenu(model?.pendingProposalChanges ?? 0)) { model?.openMagicMoney(.suggestions) }
				.disabled(!isOpen || pageCovered)
			Divider()
			Button(MagicMoneyWords.settingsMenu) { model?.showSettings(target: "magicMoney.access") }
				.disabled(!isOpen || isOnboarding || model?.isTakeoverShown == true)
		}
	}

	static let importMenu = "Import"
	static let bankFile = "Bank File (OFX, QFX, QIF, CSV)…"
	private static let bankFileShort = "Import Bank File…"
	static let markAsMoveMoney = "Mark as Move Money"

	private var sidebarLayout: SidebarLayout {
		SidebarLayout(order: sidebarOrder, hidden: sidebarHidden, startScreen: "")
	}

	private func arrangeSidebar(_ change: (inout SidebarLayout) -> Void) {
		var stored = SidebarLayout.stored()
		change(&stored)
		stored.save()
	}

	/// The section whose row marks the page on screen, which ⌥⌘↑ and ⌥⌘↓ move.
	private var currentSection: Screen? {
		guard isOpen, let model, !model.isSettingsShown else { return nil }
		return model.destination.section
	}

	private func canMoveCurrentSection(by offset: Int) -> Bool {
		guard let currentSection, !pageCovered else { return false }
		return sidebarLayout.canMoveVisible(currentSection, by: offset)
	}

	private func moveCurrentSection(by offset: Int) {
		guard let currentSection else { return }
		arrangeSidebar { $0.moveVisible(currentSection, by: offset) }
	}

	private func revealBudget() {
		guard let document = model?.overview?.document else { return }
		#if DEBUG
		if StubLaunch.current != nil { return }
		#endif
		NSWorkspace.shared.activateFileViewerSelecting([document])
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
