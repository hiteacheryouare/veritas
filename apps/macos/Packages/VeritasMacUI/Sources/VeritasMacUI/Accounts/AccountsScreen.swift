import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// Every account with its cleared, uncleared and total balance (R-ACC-1):
/// on budget, off budget, then closed.
struct AccountsScreen: View {
	static let figureMinimum: CGFloat = 110
	private static let menuWidth: CGFloat = 40

	@Bindable var workspace: WorkspaceModel
	@State private var model: AccountsModel
	@State private var isCreating = false
	@State private var isManagingPayees = false
	@State private var renaming: AccountDetail?
	@State private var noting: AccountDetail?
	@State private var closing: AccountDetail?
	@State private var choosingPicture: AccountDetail?
	@State private var loanTerms: (account: AccountDetail, model: LoanTermsModel)?
	@State private var typing: AccountTypeModel?
	@State private var valued: ValuedAccountsModel
	@State private var valueEditor: AssetValueEditorModel?
	@State private var updatingAll: UpdateAllValuesModel?
	@State private var figureWidths: [String: CGFloat] = [:]

	/// Cleared, Uncleared and Balance share one width, so a heading and its
	/// figures stay lined up however wide the widest figure is.
	private var figureColumn: CGFloat {
		max(Self.figureMinimum, (figureWidths.values.max() ?? 0).rounded(.up))
	}

	init(workspace: WorkspaceModel, model: AccountsModel? = nil) {
		self.workspace = workspace
		_model = State(initialValue: model ?? AccountsModel(workspace: workspace))
		_valued = State(initialValue: ValuedAccountsModel(workspace: workspace))
	}

	var body: some View {
		ScrollView {
			VStack(alignment: .leading, spacing: Spacing.s5) {
				section("On budget", model.onBudget)
				if !model.onBudget.isEmpty {
					Explainer("On budget accounts hold the money your envelopes spend from. Off budget accounts, like a mortgage or investments, are tracked but kept out of your envelopes.")
				}
				section("Off budget", model.offBudget)
				section("Closed", model.closed)
			}
			.padding(.top, Spacing.s2)
			.padding(.horizontal, Spacing.s5)
			.padding(.bottom, Spacing.s6)
			.frame(maxWidth: .infinity, alignment: .leading)
		}
		.overlay {
			if model.list == nil {
				ScreenState(kind: .loading)
			} else if model.onBudget.isEmpty, model.offBudget.isEmpty, model.closed.isEmpty {
				EmptyState(titles: DelightWords.Empty.accountsTitles, symbol: "building.columns", message: DelightWords.Empty.accountsMessage) {
					Button("New Account") { isCreating = true }
						.buttonStyle(.primary)
						.disabled(model.isReadOnly)
						.accessibilityIdentifier("accounts.empty.action")
				}
				.accessibilityIdentifier("accounts.empty")
			}
		}
		.background(.surfaceWindow)
		.toolbar {
			ToolbarItemGroup(placement: .primaryAction) {
				if !valued.overdue.isEmpty, !model.isReadOnly {
					Button {
						updatingAll = UpdateAllValuesModel(workspace: workspace)
					} label: {
						Label("Update All Values…", systemImage: "pencil.and.list.clipboard")
					}
					.labelStyle(.titleAndIcon)
					.buttonStyle(.secondary)
					.accessibilityIdentifier("accounts.updateAllValues")
				}
				MoreMenu(identifier: "accounts.more") {
					Button {
						isManagingPayees = true
					} label: {
						Label("Payees", systemImage: "person.2")
					}
					.accessibilityIdentifier("accounts.payees")
				}
			}
			ToolbarItem(placement: .primaryAction) {
				Button {
					isCreating = true
				} label: {
					Label("New Account", systemImage: "plus")
				}
				.labelStyle(.titleAndIcon)
				.buttonStyle(.primary)
				.disabled(model.isReadOnly)
				.accessibilityIdentifier("accounts.new")
			}
			.sharedBackgroundVisibility(.hidden)
			.visibilityPriority(.high)
		}
		.takeover(isPresented: $isCreating, size: .small) { NewAccountSheet(model: model) }
		.takeover(isPresented: $isManagingPayees, size: .large) { PayeesSheet(model: PayeesModel(workspace: workspace)) }
		.takeover(item: $closing, size: .small) { account in
			CloseAccountSheet(model: model, account: account, workspace: workspace)
		}
		.takeover(item: $valueEditor, size: .medium) { UpdateValueSheet(model: $0, delete: nil) }
		.takeover(item: $updatingAll, size: .medium) { UpdateAllValuesSheet(model: $0) }
		.takeover(item: Binding(get: { model.flipConfirm }, set: { if $0 == nil { model.cancelFlip() } }), size: .medium) { OffBudgetFlipSheet(model: model, confirm: $0) }
		.takeover(item: $typing, size: .medium, onDismiss: { Task { await model.load() } }) { AccountTypeSheet(model: $0) }
		.takeover(item: $choosingPicture, size: .medium) { account in
			AccountIdentitySheet(model: AccountIdentityPickerModel(workspace: workspace, accountID: account.id), name: account.name)
		}
		.takeover(item: Binding(get: { loanTerms?.model }, set: { if $0 == nil { loanTerms = nil } }), size: .small) { terms in
			LoanTermsSheet(name: loanTerms?.account.name ?? "", terms: terms) {
				guard let id = loanTerms?.account.id else { return false }
				return await terms.save(to: id)
			}
		}
		.veritasPopover(item: $renaming) { account in
			NamePrompt(title: "Rename account", action: "Rename", name: account.name, close: { renaming = nil }) { name in
				await model.rename(account.id, to: name)
			}
		}
		.veritasPopover(item: $noting) { account in
			NotePrompt(text: account.note ?? "", onClose: { noting = nil }) { text in await model.setNote(account.id, text) }
		}
		.task(id: workspace.changeCount) {
			await model.load()
			await valued.load(model.offBudget.map(\.id))
		}
		.containerIdentifier("screen.accounts")
	}

	@ViewBuilder private func section(_ title: String, _ accounts: [AccountDetail]) -> some View {
		if !accounts.isEmpty {
			VStack(alignment: .leading, spacing: Spacing.s2) {
				SectionTitle(title)
				GroupedRows {
					HStack(spacing: 0) {
						HStack(spacing: Spacing.s3) {
							Spacer(minLength: 0)
							heading("Cleared")
							heading("Uncleared")
							heading("Balance")
						}
						.padding(.horizontal, Spacing.s4)
						Color.clear
							.frame(width: Self.menuWidth)
							.padding(.trailing, Spacing.s2)
					}
					.frame(height: 26)
					ForEach(accounts) { account in
						Divider().padding(.leading, Spacing.s4)
						HStack(spacing: 0) {
							AccountRow(
								account: account, format: model.format, shown: workspace.identities.shown(forAccount: account.id, name: account.name),
								badge: valued.badge(account.id),
								column: figureColumn,
								measured: { key, width in
									if figureWidths[key] != width { figureWidths[key] = width }
								},
								editNote: { if !model.isReadOnly { noting = account } }
							) {
								workspace.go(to: .account(id: account.id), arrival: .drill)
							}
							MoreMenu("More for \(account.name)", identifier: "account.\(account.id).more") { menu(account) }
								.frame(width: Self.menuWidth)
								.padding(.trailing, Spacing.s2)
						}
						.contextMenu { menu(account) }
					}
				}
			}
		}
	}

	private func heading(_ text: String) -> some View {
		Text(text)
			.font(.text(.caption))
			.foregroundStyle(.textTertiary)
			.frame(width: figureColumn, alignment: .trailing)
			.reportsFrame("accounts.heading.\(text)")
	}

	@ViewBuilder private func menu(_ account: AccountDetail) -> some View {
		Button("Open Register") { workspace.go(to: .account(id: account.id), arrival: .drill) }
		if !account.closed {
			Button("Account Type…") { typing = AccountTypeModel(workspace: workspace, accountID: account.id) }
		}
		Divider()
		Group {
			editingMenu(account)
		}
		.disabled(model.isReadOnly)
	}

	@ViewBuilder private func editingMenu(_ account: AccountDetail) -> some View {
		Button("Rename…") { renaming = account }
		Button("Change Picture…") { choosingPicture = account }
		Button(account.note == nil ? "Add Note…" : "Edit Note…") { noting = account }
		if !account.closed {
			Button("Move Up") { Task { await model.move(account.id, by: -1) } }
				.disabled(!model.canMove(account.id, by: -1))
			Button("Move Down") { Task { await model.move(account.id, by: 1) } }
				.disabled(!model.canMove(account.id, by: 1))
			Divider()
			Button(account.offBudget ? "Move On Budget" : "Move Off Budget") {
				Task { await model.requestFlip(account.id) }
			}
			if let terms = model.loans[account.id] {
				Button("Loan Details…") { loanTerms = (account, model.loanTermsEditor(terms)) }
			}
			if valued.canUpdate(account.id) {
				Button("Update Value…") {
					valueEditor = AssetValueEditorModel(workspace: workspace, accountID: account.id, accountName: account.name, editing: nil, today: WorkspaceModel.today())
				}
			}
			Button("Close Account…") { closing = account }
		} else {
			Button("Reopen Account") { Task { await model.reopen(account.id) } }
		}
	}
}

private struct AccountRow: View {
	let account: AccountDetail
	let format: MoneyFormat
	let shown: AccountIdentityShown
	let badge: String?
	let column: CGFloat
	let measured: (String, CGFloat) -> Void
	let editNote: () -> Void
	let open: () -> Void

	var body: some View {
		Button(action: open) {
			HStack(spacing: Spacing.s3) {
				AccountTile(shown: shown, size: 24, account: account.id, name: account.name)
					.accessibilityHidden(true)
				HStack(spacing: Spacing.s3) {
					Text(account.name)
						.font(.text(.body, weight: .medium))
						.lineLimit(1)
						.truncationMode(.tail)
					if let note = account.note {
						NoteIndicator(note: note, edit: editNote)
					}
					if let badge {
						ValueBadge(text: badge)
					}
				}
				.frame(maxWidth: .infinity, alignment: .leading)
				figure(account.cleared, slot: "Cleared", weight: .regular)
				figure(account.uncleared, slot: "Uncleared", weight: .regular)
				figure(account.total, slot: "Balance", weight: .semibold)
			}
			.padding(.horizontal, Spacing.s4)
			.frame(minHeight: Size.row)
			.contentShape(.rect)
		}
		.buttonStyle(.plain)
		.foregroundStyle(account.closed ? Color.textSecondary : Color.textPrimary)
		.accessibilityElement(children: .ignore)
		.accessibilityLabel("\(account.name), balance \(format.amount(account.total)), cleared \(format.amount(account.cleared)), uncleared \(format.amount(account.uncleared))\(badge.map { ", " + $0 } ?? "")\(account.note.map { ", note: " + $0 } ?? "")")
		.accessibilityAddTraits(.isButton)
		.accessibilityIdentifier("account.\(account.id)")
	}

	private func figure(_ amount: Int64, slot: String, weight: Font.Weight) -> some View {
		Text(format.amount(amount))
			.font(.figures(.body, weight: weight))
			.lineLimit(1)
			.fixedSize()
			.onGeometryChange(for: CGFloat.self) { $0.size.width } action: { measured("\(account.id).\(slot)", $0) }
			.reportsFrame("account.\(account.id).\(slot)")
			.frame(width: column, alignment: .trailing)
	}
}

/// An account's note, edited in a popover. Clearing it removes the note.
struct NotePrompt: View {
	@State var text: String
	let onClose: () -> Void
	let save: (String) async -> Bool

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s3) {
			Text("Note").font(.text(.heading, weight: .semibold))
			TextField("Note", text: $text, axis: .vertical)
				.lineLimit(3...6)
				.frame(width: 280)
				.accessibilityIdentifier("accountNote.text")
			HStack {
				Spacer()
				Button("Cancel", role: .cancel) { onClose() }
					.buttonStyle(.secondary)
				Button("Save") { Task { if await save(text) { onClose() } } }
					.buttonStyle(.primary)
					.keyboardShortcut(.defaultAction)
			}
		}
		.padding(Spacing.s4)
	}
}

/// A new account: name, kind, and what's in it today (or owed, for debt).
private struct NewAccountSheet: View {
	let model: AccountsModel
	@State private var name = ""
	@State private var kind = NewAccountKind.checking
	@State private var balance = AmountFieldModel(amount: 0, style: .commaDot, reader: CoreAmountReader())
	@State private var loan: LoanTermsModel?
	@FocusState private var isNameFocused: Bool

	private var isLoan: Bool { model.canSetLoanTerms && kind.isLoan }
	@Environment(\.dismissTakeover) private var dismiss

	var body: some View {
		TakeoverDialog("New account") {
			VStack(alignment: .leading, spacing: Spacing.s4) {
				GroupedRows {
					LabeledRow("Name") {
						TextField("Name", text: $name)
							.labelsHidden()
							.textFieldStyle(.plain)
							.multilineTextAlignment(.trailing)
							.focused($isNameFocused)
							.frame(width: 220)
							.accessibilityIdentifier("newAccount.name")
					}
					Divider()
					LabeledRow("Type") {
						Picker("Type", selection: $kind) {
							ForEach(NewAccountKind.allCases, id: \.self) { Text($0.title).tag($0) }
						}
						.formPicker()
					}
					Divider()
					LabeledRow(kind.isOwed ? "Owed today" : "Balance today") {
						AmountTextField(field: balance, takesFocus: false) { _ in }
							.frame(width: 120)
					}
				}
				if isLoan, let loan {
					LoanTermsRows(terms: loan)
				}
				if let problem = loan?.problem, isLoan {
					ProblemNote(text: problem)
				}
			}
		} footer: {
			Button("Cancel", role: .cancel) { dismiss() }
				.buttonStyle(.secondary)
			Button("Add Account") {
				Task {
					guard let amount = await balance.commit() else { return }
					var terms: LoanTerms?
					if isLoan, let loan {
						guard let typed = await loan.terms() else { return }
						terms = typed
					}
					if await model.create(name: name.trimmingCharacters(in: .whitespaces), kind: kind, startingBalance: amount, loan: terms) { dismiss() }
				}
			}
			.buttonStyle(.primary)
			.keyboardShortcut(.defaultAction)
			.disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
			.accessibilityIdentifier("newAccount.add")
		}
		.task { loan = model.loanTermsEditor() }
		.focusOnAppear($isNameFocused)
		.tracksUnsavedEdits([name, kind, balance.text, loan?.rateText, loan?.payment.text, loan?.paymentDay, loan?.lender])
		.containerIdentifier("sheet.newAccount")
	}
}

/// Actual's close: a balance moves to another account as a "Closing account"
/// transfer, with an envelope when it leaves the budget.
struct CloseAccountSheet: View {
	let model: AccountsModel
	let account: AccountDetail
	@State private var values: AssetValuesModel
	@State private var destination: String?
	@State private var closingDate = CivilDate.date(WorkspaceModel.today()) ?? AppClock.shared.now
	@State private var closingValue = AmountFieldModel(amount: 0, style: .commaDot, reader: CoreAmountReader())
	@State private var problem: String?

	/// VAL-2.6: a valued account with a balance closes on a stated value instead of a transfer.
	private var needsValue: Bool { values.hasValues && account.total != 0 }
	@State private var category: String?
	@State private var envelopes: [EnvelopeGroup] = []
	@Environment(\.dismissTakeover) private var dismiss
	@Environment(\.identities) private var identities
	@Environment(ToastCenter.self) private var toasts: ToastCenter?

	init(model: AccountsModel, account: AccountDetail, workspace: WorkspaceModel, destination: String? = nil) {
		self.model = model
		self.account = account
		_destination = State(initialValue: destination)
		_values = State(initialValue: AssetValuesModel(workspace: workspace, accountID: account.id))
	}

	private func closed() {
		dismiss()
		toasts?.offerUndo("Closed \(account.name)", in: model.workspace)
	}

	var body: some View {
		TakeoverDialog("Close \(account.name)?") {
			content
		} footer: {
			Button("Cancel", role: .cancel) { dismiss() }
				.buttonStyle(.secondary)
			Button("Close Account", role: .destructive) {
				Task {
					if needsValue {
						guard let value = await closingValue.commit() else {
							problem = closingValue.problem
							return
						}
						if await model.closeValued(account.id, date: CivilDate.text(closingDate), value: value, inline: { problem = $0 }) { closed() }
					} else if await model.close(account.id, transferTo: destination, category: category) {
						closed()
					}
				}
			}
			.buttonStyle(.destructive)
			.keyboardShortcut(.defaultAction)
			.disabled(!needsValue && account.total != 0 && destination == nil)
			.accessibilityIdentifier("closeAccount.close")
		}
		.task {
			await values.load()
			envelopes = await model.envelopes()
		}
		.tracksUnsavedEdits([destination, category, closingDate, closingValue.text])
		.containerIdentifier("sheet.closeAccount")
	}

	private var content: some View {
		VStack(alignment: .leading, spacing: Spacing.s4) {
			if needsValue {
				Text("Enter what it was worth on the closing date, or 0 if it's gone.")
				GroupedRows {
					LabeledRow("Date") {
						DatePicker("Date", selection: $closingDate, in: ...(CivilDate.date(WorkspaceModel.today()) ?? AppClock.shared.now), displayedComponents: .date)
							.veritasDatePicker()
							.labelsHidden()
							.accessibilityIdentifier("closeAccount.valueDate")
					}
					Divider()
					LabeledRow("Value") {
						AmountTextField(field: closingValue, takesFocus: true) { _ in }
							.frame(width: 140)
							.accessibilityIdentifier("closeAccount.value")
					}
				}
				if let problem {
					ProblemNote(text: problem)
						.accessibilityIdentifier("closeAccount.problem")
				}
			} else if account.total != 0 {
				Text("Before it closes, its balance of \(model.format.currency(account.total)) moves to the account you choose.")
				Picker("Move it to", selection: $destination) {
					Text("Choose an account").tag(String?.none)
					ForEach(model.open.filter { $0.id != account.id }) { other in
						AccountMenuLabel(name: other.name, shown: identities.shown(forAccount: other.id, name: other.name), account: other.id).tag(String?.some(other.id))
					}
				}
				.formPicker(upTo: 360)
				.accessibilityIdentifier("closeAccount.destination")
				if model.closingNeedsCategory(account.id, into: destination) {
					LabeledRow("Envelope") {
						EnvelopeMenu(groups: envelopes, selection: $category)
					}
				}
			}
		}
	}
}

/// ST-11.6: what moving an account on or off budget does to history, shown
/// before anything is written.
private struct OffBudgetFlipSheet: View {
	let model: AccountsModel
	let confirm: OffBudgetFlipConfirm
	@Environment(\.dismissTakeover) private var dismiss

	var body: some View {
		TakeoverDialog(confirm.title) {
			VStack(alignment: .leading, spacing: Spacing.s2) {
				if let summary = confirm.summary {
					Text(summary).accessibilityIdentifier("flip.summary")
					ForEach(confirm.changes, id: \.self) { Text($0).padding(.leading, Spacing.s3) }
				}
				if let envelope = confirm.envelopeLine {
					Text(envelope).accessibilityIdentifier("flip.envelope")
				}
				Text(confirm.effectsHeading).accessibilityIdentifier("flip.effects")
				ForEach(confirm.effects, id: \.self) { Text($0).padding(.leading, Spacing.s3) }
			}
		} footer: {
			Button("Cancel", role: .cancel) { dismiss() }
				.buttonStyle(.secondary)
				.accessibilityIdentifier("flip.cancel")
			Button(confirm.action) {
				Task { await model.confirmFlip() }
			}
			.buttonStyle(.primary)
			.keyboardShortcut(.defaultAction)
			.accessibilityIdentifier("flip.confirm")
		}
		.containerIdentifier("sheet.offBudgetFlip")
	}
}

/// Rename, merge, favorite and category learning (R-ACC-5).
struct PayeesSheet: View {
	@State var model: PayeesModel
	@State private var renaming: PayeeDetail?
	@State var merging = false
	@Environment(\.dismissTakeover) private var dismiss

	var body: some View {
		TakeoverDialog("Payees", scrolls: false) {
			content
		} footer: {
			if model.mergeable.count > 1 {
				Button("Merge \(model.mergeable.count) Payees…") { merging = true }
					.buttonStyle(.secondary)
					.accessibilityIdentifier("payees.merge")
			}
			Spacer()
			Button("Done") { dismiss() }
				.buttonStyle(.primary)
				.keyboardShortcut(.defaultAction)
		}
		.veritasPopover(item: $renaming) { payee in
			NamePrompt(title: "Rename payee", action: "Rename", name: payee.name, close: { renaming = nil }) { name in
				await model.rename(payee.id, to: name)
			}
		}
		.takeoverConfirm("Merge into which payee?", isPresented: $merging, message: "The others' transactions move to the one you keep.", cancelTakesReturn: true) {
			ForEach(model.mergeable) { payee in
				ConfirmButton("Keep \(payee.name)") { Task { await model.merge(into: payee.id) } }
					.confirmSecondary()
			}
		}
		.task { await model.load() }
		.containerIdentifier("sheet.payees")
	}

	private var content: some View {
		@Bindable var model = model
		return VStack(alignment: .leading, spacing: Spacing.s3) {
			SearchField("Search payees", text: $model.search, identifier: "payees.search")
				.frame(width: 240)
			Table(model.shown, selection: $model.selection) {
				TableColumn("Name") { payee in
					Text(payee.transferAccountId == nil ? payee.name : "\(payee.name) (account)")
						.foregroundStyle(payee.transferAccountId == nil ? Color.textPrimary : Color.textSecondary)
				}
				TableColumn("Transactions") { payee in
					Text(payee.transactions.formatted()).monospacedDigit().frame(maxWidth: .infinity, alignment: .trailing)
				}
				.width(100)
				TableColumn("Favorite") { payee in
					Toggle("Favorite", isOn: Binding(get: { payee.favorite }, set: { value in Task { await model.setFavorite(payee.id, value) } }))
						.labelsHidden()
						.toggleStyle(.checkbox).veritasToggle()
						.disabled(payee.transferAccountId != nil || model.isReadOnly)
				}
				.width(70)
				TableColumn("Learns envelope") { payee in
					Toggle("Learns envelope", isOn: Binding(get: { payee.learnCategories }, set: { value in Task { await model.setLearnCategories(payee.id, value) } }))
						.labelsHidden()
						.toggleStyle(.checkbox).veritasToggle()
						.disabled(payee.transferAccountId != nil || model.isReadOnly)
				}
				.width(110)
			}
			.contextMenu(forSelectionType: String.self) { ids in
				if ids.count == 1, let id = ids.first, let payee = model.payees.first(where: { $0.id == id }), payee.transferAccountId == nil {
					Button("Rename…") { renaming = payee }
				}
				if model.mergeable.count > 1 {
					Button("Merge \(model.mergeable.count) Payees…") { merging = true }
				}
			}
			.frame(minHeight: 360)
			.accessibilityIdentifier("payees.table")
		}
	}
}
