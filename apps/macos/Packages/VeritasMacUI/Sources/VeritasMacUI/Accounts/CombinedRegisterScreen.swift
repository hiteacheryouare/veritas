import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// All accounts, On budget or Off budget: one register over every matching
/// account, with an Account column. Rows edit like any register's; Make
/// Transfer links two of them from different accounts.
struct CombinedRegisterScreen: View {
	@Bindable var workspace: WorkspaceModel
	let kind: CombinedRegister
	@State private var room = RegisterRoom.full
	@State private var register: RegisterModel
	@State private var editing: TransactionEditorModel?
	@State private var moving: MoveMoneyModel?
	@State private var deleting: [RegisterRow] = []
	@State private var deletingPayments: [RegisterRow] = []
	@State private var search = ""

	init(workspace: WorkspaceModel, kind: CombinedRegister, register: RegisterModel? = nil) {
		self.workspace = workspace
		self.kind = kind
		_register = State(initialValue: register ?? RegisterModel(workspace: workspace, scope: kind.scope))
	}

	private var isEmpty: Bool { register.hasLoaded && register.total == 0 && register.filter == RegisterModel.unfiltered }

	private func open(_ row: RegisterRow) {
		if row.transferAccountId != nil, row.lines.isEmpty {
			moving = MoveMoneyModel(workspace: workspace, fromID: row.accountId, editing: row)
		} else {
			editing = TransactionEditorModel(workspace: workspace, accountID: row.accountId, editing: row)
		}
	}

	private func add() {
		editing = TransactionEditorModel(workspace: workspace, accountID: nil)
	}

	var body: some View {
		VStack(alignment: .leading, spacing: 0) {
			VStack(alignment: .leading, spacing: Spacing.s3) {
				Text(kind.title)
					.font(.text(.title, weight: .semibold))
					.frame(height: 32, alignment: .leading)
					.accessibilityAddTraits(.isHeader)
					.accessibilityIdentifier("register.title")
				RegisterSummary(
					balance: register.totals?.balance, cleared: register.totals?.cleared, uncleared: register.totals?.uncleared,
					filtered: register.totals?.filtered, format: register.format
				)
				if !isEmpty, register.hasGraph, let plotHeight = room.plotHeight {
					BalanceGraphCard(register: register, height: plotHeight, isLiability: true)
				}
				RegisterFilters(register: register, search: $search, find: $workspace.isFindShown)
			}
			.padding(.horizontal, Spacing.s5)
			.padding(.top, Spacing.s2)
			.padding(.bottom, Spacing.s3)
			RegisterTable(model: register, notes: notesContext, open: open) { rows in
				Task {
					deletingPayments = await register.paymentsDeleted(with: rows)
					deleting = rows
				}
			}
			.overlay {
				if !register.hasLoaded {
					ScreenState(kind: .loading)
				} else if isEmpty {
					EmptyState(titles: DelightWords.Empty.combinedRegisterTitles, symbol: "tray.full", message: DelightWords.Empty.combinedRegisterMessage) {
						Button("Add Transaction", action: add)
							.buttonStyle(.primary)
							.disabled(register.isReadOnly)
							.accessibilityIdentifier("register.empty.action")
					}
					.frame(maxWidth: .infinity, maxHeight: .infinity)
					.accessibilityIdentifier("register.empty")
				} else if register.matchesNothing {
					RegisterNoMatch(register: register, search: $search)
				}
			}
		}
		.onGeometryChange(for: RegisterRoom.self) { RegisterRoom(height: $0.size.height) } action: { room = $0 }
		.loads(false, failure: register.failure, in: workspace) { await register.load() }
		.background(.surfaceWindow)
		.navigationTitle(kind.title)
		.navigationSubtitle(register.totals.map { register.format.currency($0.balance) } ?? " ")
		.focusedSceneValue(
			\.registerActions,
			RegisterActions(makeTransfer: register.canMakeTransfer ? { Task { await register.makeTransfer() } } : nil)
		)
		.toolbar {
			ToolbarItemGroup(placement: .primaryAction) {
				MoreMenu(identifier: "register.more") {
					Button {
						workspace.perform(.moveMoney)
					} label: {
						Label("Move Money", systemImage: "arrow.left.arrow.right")
					}
					.disabled(register.isReadOnly)
					.accessibilityIdentifier("register.moveMoney")
				}
			}
			ToolbarItem(placement: .primaryAction) {
				Button(action: add) {
					Label("Add Transaction", systemImage: "plus")
				}
				.labelStyle(.titleAndIcon)
				.buttonStyle(.primary)
				.disabled(register.isReadOnly)
				.help("Add transaction (⌘N)")
				.accessibilityIdentifier("register.add")
			}
			.sharedBackgroundVisibility(.hidden)
			.visibilityPriority(.high)
		}
		.takeover(item: $editing, size: .medium, onDismiss: { workspace.presentWithholdingOffer() }) { TransactionSheet(model: $0) }
		.takeover(item: $moving, size: .medium) { MoveMoneySheet(model: $0) }
		.takeover(item: $register.linking, onDismiss: { Task { await register.refreshMakeTransfer() } }) { LinkMoneySheet(model: $0) }
		.confirmsDeletion(of: $deleting, payments: deletingPayments, in: register, workspace: workspace)
		.task(id: workspace.changeCount) { await register.load() }
		.onChange(of: workspace.pendingTag, initial: true) { _, tag in
			guard kind == .all, let tag else { return }
			workspace.pendingTag = nil
			search = ""
			Task {
				await register.setFilter {
					$0 = RegisterModel.unfiltered
					$0.tag = tag
				}
			}
		}
		.containerIdentifier("screen.register")
		.accessibilityLabel(kind.title)
	}

	private var notesContext: RegisterNotesContext {
		RegisterNotesContext(
			tags: workspace.tagDirectory,
			edit: open,
			setTagColor: { tag, color in Task { await workspace.setTagColor(tag, color) } },
			tagColor: { TagColorModel(workspace: workspace, tag: $0) },
			manageTags: { workspace.perform(.manageTags) },
			isReadOnly: register.isReadOnly
		)
	}
}
