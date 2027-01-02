import SwiftUI
import VeritasDesign
import VeritasKit

/// The open budget's name at the top of the sidebar, as a menu of the budgets
/// opened recently and the ways to open another. Rename…, from the menu or a
/// right-click, turns the name into a field in place.
struct BudgetSwitcher: View {
	let model: WorkspaceModel

	var body: some View {
		if model.isRenamingBudget {
			BudgetNameField(model: model, name: name)
		} else {
			switcher
				.contextMenu {
					renameButton
				}
		}
	}

	private var renameButton: some View {
		Button(DocumentWords.renameMenu) { model.startRenamingBudget() }
			.disabled(!model.canRenameBudget)
			.accessibilityIdentifier("budgetSwitcher.rename")
	}

	private var switcher: some View {
		Menu {
			RecentBudgetItems(model: model)
			Divider()
			renameButton
			Divider()
			Button("Open…") { model.showOpenPicker() }
			Button("New Budget…") { model.startNewBudget() }
			Menu("Import") {
				Button("From Actual…") { model.isImportPanelShown = true }
				Button("From YNAB…") { model.isYnabPickerShown = true }
					.disabled(!model.canImportYnab)
				Button("Bank File…") { model.isTransactionFilePickerShown = true }
					.disabled(model.importTargetAccount == nil)
				Button("CSV from Another App…") { model.isAppCsvPickerShown = true }
					.disabled(!model.canImportAppCsv)
			}
			Divider()
			DeleteBudgetMenu(model: model)
		} label: {
			HStack(spacing: Spacing.s1) {
				Text(name)
					.font(.text(.body, weight: .semibold))
					.foregroundStyle(.textPrimary)
					.lineLimit(1)
				Image(systemName: "chevron.up.chevron.down")
					.imageScale(.small)
					.foregroundStyle(.textSecondary)
					.accessibilityHidden(true)
				WhenBusy(model.openingName != nil) { WorkingMark("Opening") }
			}
			.keepsClear("budget.name")
			.frame(maxWidth: .infinity, alignment: .leading)
			.contentShape(.rect)
			.accessibilityElement(children: .ignore)
		}
		.menuStyle(.button)
		.buttonStyle(.plain)
		.menuIndicator(.hidden)
		.disabled(model.phase == .working)
		.help("Switch budget")
		.accessibilityLabel(name)
		.accessibilityIdentifier("budgetSwitcher")
	}

	private var name: String {
		model.overview?.name ?? RecentBudgetItems.untitled
	}
}

/// The budget's name as a field, like a Finder rename: Return or clicking
/// away renames, Escape keeps the old name.
private struct BudgetNameField: View {
	let model: WorkspaceModel
	@State private var draft: String
	@State private var isDone = false
	@FocusState private var isFocused: Bool

	init(model: WorkspaceModel, name: String) {
		self.model = model
		_draft = State(initialValue: name)
	}

	var body: some View {
		TextField("Budget name", text: $draft)
			.font(.text(.body, weight: .semibold))
			.veritasField()
			.keepsClear("budget.field")
			.focused($isFocused)
			.onSubmit(commit)
			.onExitCommand(perform: cancel)
			.onChange(of: isFocused) { _, focused in
				if !focused { commit() }
			}
			.focusOnAppear($isFocused)
			.accessibilityLabel("Budget name")
			.accessibilityIdentifier("budgetSwitcher.nameField")
	}

	private func commit() {
		guard !isDone else { return }
		isDone = true
		let typed = draft
		Task { await model.renameBudget(to: typed) }
	}

	private func cancel() {
		isDone = true
		model.isRenamingBudget = false
	}
}

/// The recent budgets other than the open one, most recent first. The sidebar
/// menu and File › Open Recent share them.
struct RecentBudgetItems: View {
	static let untitled = "Untitled budget"

	let model: WorkspaceModel

	var body: some View {
		ForEach(model.recents.entries(besides: model.overview?.document)) { budget in
			let isAvailable = model.recents.isAvailable(budget)
			Button {
				Task { await model.switchTo(budget) }
			} label: {
				Text(budget.name ?? Self.untitled)
				Text(isAvailable ? budget.place : "Missing from \(budget.place)")
			}
			.disabled(!isAvailable || model.phase == .working)
			.accessibilityIdentifier("recentBudget.\(budget.name ?? Self.untitled)")
		}
	}
}

/// The Veritas lockup above the budget's name, with its coin turned over on certain days. It's
/// decoration, so VoiceOver skips it. At launch the launch logo lands on it, so it stays hidden until then.
struct SidebarLockup: View {
	/// Above design/brand's 11 pt minimum, with half of it as clear space above and below.
	static let capHeight: CGFloat = 13

	var seasonal = SeasonalState.none
	/// The launch logo lands with its $ up, so the coin turns from there.
	@State private var landed: Date?
	@Environment(\.launchCovers) private var isCovered
	@Environment(\.sidebarLockupMoved) private var moved

	var body: some View {
		let coin = seasonal.coin
		OncePerEvent(effect: .coin, name: "coin.\(coin?.layer.rawValue ?? "")", marker: coin == nil ? nil : seasonal.day, isPreview: seasonal.isPretend) { phase in
			TurnedLockup(capHeight: Self.capHeight, back: phase == .waiting ? nil : coin.map { CoinBack($0.side) }, turningFrom: phase.start ?? landed)
		}
		.foregroundStyle(Color.accent)
		.padding(.vertical, Self.capHeight / 2)
		.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { moved?($0) }
		.opacity(isCovered ? 0 : 1)
		.accessibilityHidden(true)
		.onChange(of: isCovered) { _, covered in
			if !covered { landed = .now }
		}
	}
}

extension EnvironmentValues {
	/// The launch logo still covers the window.
	@Entry var launchCovers = false
	/// Where the sidebar's lockup draws, for the launch logo to land on.
	@Entry var sidebarLockupMoved: ((CGRect) -> Void)? = nil
}
