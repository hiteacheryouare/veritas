import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// Every account with its balance (R-ACC-1): on budget, off budget, then closed. What's
/// cleared in each is under Details.
struct AccountsScreen: View {
	@Bindable var workspace: WorkspaceModel
	@State private var model: AccountsModel
	@State private var isCreating = false
	@State private var isManagingPayees = false
	@State private var renaming: AccountDetail?
	@State private var noting: AccountDetail?
	@State private var closing: AccountDetail?
	@State private var makingCard: CardFormModel?
	@State private var choosingPicture: AccountDetail?
	@State private var interestSheet: InterestSheet?
	@State private var answers: InterestAnswers
	@State private var typing: AccountTypeModel?
	@State private var valued: ValuedAccountsModel
	@State private var valueEditor: AssetValueEditorModel?
	@State private var updatingAll: UpdateAllValuesModel?

	init(workspace: WorkspaceModel, model: AccountsModel? = nil) {
		self.workspace = workspace
		_model = State(initialValue: model ?? AccountsModel(workspace: workspace))
		_valued = State(initialValue: ValuedAccountsModel(workspace: workspace))
		_answers = State(initialValue: InterestAnswers(workspace: workspace))
	}

	/// The value's or the rate's reminder. An account never has both.
	private func badge(_ account: AccountDetail) -> String? {
		valued.badge(account.id) ?? workspace.interest?.accounts.first { $0.accountId == account.id }?.rateCheck.flatMap(answers.words.rateCheck)
	}

	var body: some View {
		PageScaffold {
			if let list = model.list, !list.accounts.isEmpty {
				PageSummary("Accounts", .even([
					figure("On budget", model.totals?.onBudget, id: "accounts.summary.onBudget"),
					figure("Off budget", model.totals?.offBudget, id: "accounts.summary.offBudget", help: ("Off budget", "Accounts you keep track of but don't budget from, like a mortgage or investments, so their money stays out of your envelopes.")),
					figure("Net worth", model.totals?.netWorth, id: "accounts.summary.netWorth")
				])) {
					if let gap = model.totals?.gap {
						VStack(alignment: .leading, spacing: Spacing.s0) {
							ForEach(AccountWords.gap(gap, format: model.format), id: \.self) { Text($0).fixedSize(horizontal: false, vertical: true) }
						}
						.font(.text(.body))
						.foregroundStyle(.textSecondary)
						.accessibilityElement(children: .combine)
						.accessibilityIdentifier("accounts.summary.gap")
					}
				}
			}
		} sections: {
			AccountsNeedsYou(answers: answers, accounts: model.open, adding: Set(model.savingsInterest.filter { $0.value == .addIt }.keys)) { account in
				Task { interestSheet = await InterestSheet.findRate(for: account, in: workspace) }
			}
			section("On budget", model.onBudget)
			section("Off budget", model.offBudget)
			if !model.closed.isEmpty {
				CollapsedLane(title: "Closed", count: model.closed.count, identifier: "accounts.closed") {
					card(model.closed, clearingID: nil)
				}
			}
		}
		.loads(model.list == nil, failure: model.failure, in: workspace) { await model.load() }
		.overlay {
			if model.list != nil, model.failure == nil, model.onBudget.isEmpty, model.offBudget.isEmpty, model.closed.isEmpty {
				EmptyState(titles: DelightWords.Empty.accountsTitles, symbol: "building.columns", message: DelightWords.Empty.accountsMessage) {
					Button("New Account") { isCreating = true }
						.buttonStyle(.primary)
						.disabled(model.isReadOnly)
						.accessibilityIdentifier("accounts.empty.action")
				}
				.accessibilityIdentifier("accounts.empty")
			}
		}
		.toolbar {
			ToolbarItemGroup(placement: .primaryAction) {
				if !valued.overdue.isEmpty || !workspace.ratesToCheck.isEmpty, !model.isReadOnly {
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
		.newAccountSheet(isPresented: $isCreating, model: model)
		.takeover(isPresented: $isManagingPayees, size: .large) { PayeesSheet(model: PayeesModel(workspace: workspace)) }
		.takeover(item: $closing, size: .small) { account in
			CloseAccountSheet(model: model, account: account, workspace: workspace)
		}
		.takeover(item: $makingCard, size: .medium) { form in
			CardFormSheet(model: form) { id in renaming = model.account(id) }
		}
		.takeover(item: $valueEditor, size: .medium) { UpdateValueSheet(model: $0, delete: nil) }
		.takeover(item: $updatingAll, size: .medium) { UpdateAllValuesSheet(model: $0) }
		.takeover(item: Binding(get: { model.flipConfirm }, set: { if $0 == nil { model.cancelFlip() } }), size: .medium) { OffBudgetFlipSheet(model: model, confirm: $0) }
		.takeover(item: $typing, size: .medium, onDismiss: { Task { await model.load() } }) { AccountTypeSheet(model: $0) }
		.takeover(item: $choosingPicture, size: .medium) { account in
			AccountIdentitySheet(model: AccountIdentityPickerModel(workspace: workspace, accountID: account.id), name: account.name)
		}
		.interestSheets($interestSheet, in: workspace)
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

	private func figure(_ label: String, _ amount: Int64?, id: String, help: (term: String, text: String)? = nil) -> SummaryFigure {
		SummaryFigure(id: id, label: label, value: amount.map { .figure(model.format.currency($0)) } ?? .loading, help: help)
	}

	@ViewBuilder private func section(_ title: String, _ accounts: [AccountDetail]) -> some View {
		if !accounts.isEmpty {
			VStack(alignment: .leading, spacing: Spacing.s2) {
				SectionTitle(title)
				card(accounts, clearingID: "accounts.clearing.\(title)")
			}
		}
	}

	private func card(_ accounts: [AccountDetail], clearingID: String?) -> some View {
		GroupedRows {
			ForEach(accounts) { account in
				if account.id != accounts.first?.id { Divider().padding(.leading, Spacing.s4) }
				HStack(spacing: 0) {
					AccountRow(
						account: account, format: model.format, shown: workspace.identities.shown(forAccount: account.id, name: account.name),
						badge: badge(account),
						editNote: { if !model.isReadOnly { noting = account } }
					) {
						workspace.go(to: .account(id: account.id), arrival: .drill)
					}
					MoreMenu("More for \(account.name)", identifier: "account.\(account.id).more") { menu(account) }
						.padding(.trailing, Spacing.s3)
				}
				.contextMenu { menu(account) }
			}
			if let clearingID {
				Divider().padding(.leading, Spacing.s4)
				Details(.clearing, identifier: clearingID) { clearing(accounts, in: clearingID) }
					.padding(.horizontal, Spacing.s2)
					.padding(.vertical, Spacing.s2)
					.frame(maxWidth: .infinity, alignment: .leading)
			}
		}
	}

	/// What's cleared and uncleared in each account.
	private func clearing(_ accounts: [AccountDetail], in id: String) -> some View {
		Grid(alignment: .trailing, horizontalSpacing: Spacing.s5, verticalSpacing: Spacing.s2) {
			GridRow {
				Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
				heading("Cleared", in: id)
				heading("Uncleared", in: id)
			}
			ForEach(accounts) { account in
				Divider().gridCellUnsizedAxes(.horizontal)
				GridRow {
					Text(account.name)
						.foregroundStyle(.textSecondary)
						.lineLimit(1)
						.frame(maxWidth: .infinity, alignment: .leading)
					cleared(account, account.cleared, slot: "Cleared")
					cleared(account, account.uncleared, slot: "Uncleared")
				}
				.accessibilityElement(children: .ignore)
				.accessibilityLabel(account.name)
				.accessibilityValue("cleared \(model.format.amount(account.cleared)), uncleared \(model.format.amount(account.uncleared))")
				.accessibilityAddTraits(.isStaticText)
			}
		}
		.font(.text(.body))
		.padding(.horizontal, Spacing.s2)
		.padding(.bottom, Spacing.s1)
	}

	private func heading(_ text: String, in id: String) -> some View {
		Text(text)
			.font(.text(.caption))
			.foregroundStyle(.textTertiary)
			.reportsFrame("\(id).\(text)")
	}

	private func cleared(_ account: AccountDetail, _ amount: Int64, slot: String) -> some View {
		Text(model.format.amount(amount))
			.font(.figures(.body))
			.lineLimit(1)
			.fixedSize()
			.reportsFrame("account.\(account.id).\(slot)")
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

	private func cardForm(_ account: AccountDetail, _ kind: CardKind) -> CardFormModel {
		CardFormModel(workspace: workspace, purpose: .makeCard(accountID: account.id, name: account.name), kind: kind) { CardCatalog.suggestion(from: $0.designs, besides: $1).id }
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
			if model.loans[account.id] != nil {
				Button(InterestWords.loanDetailsMenu) { interestSheet = .loanDetails(LoanDetailsModel(workspace: workspace, accountID: account.id, accountName: account.name)) }
			}
			if model.savingsInterest[account.id] != nil {
				Button(InterestWords.settings) {
					Task { if let sheet = await InterestSheet.settings(for: account, in: workspace) { interestSheet = sheet } }
				}
			}
			if valued.canUpdate(account.id) {
				Button("Update Value…") {
					valueEditor = AssetValueEditorModel(workspace: workspace, accountID: account.id, accountName: account.name, editing: nil, today: WorkspaceModel.today())
				}
			}
			if model.canBecomeCard.contains(account.id) {
				Button(WalletFormWords.makeGiftCard) { makingCard = cardForm(account, .gift) }
				Button(WalletFormWords.makeTransitCard) { makingCard = cardForm(account, .transit) }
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
				Text(format.amount(account.total))
					.font(.figures(.body, weight: .semibold))
					.lineLimit(1)
					.fixedSize()
					.reportsFrame("account.\(account.id).Balance")
			}
			.padding(.horizontal, Spacing.s4)
			.frame(minHeight: Size.row)
			.contentShape(.rect)
		}
		.buttonStyle(.plain)
		.foregroundStyle(account.closed ? Color.textSecondary : Color.textPrimary)
		.accessibilityElement(children: .ignore)
		.accessibilityLabel("\(account.name), balance \(format.amount(account.total))\(badge.map { ", " + $0 } ?? "")\(account.note.map { ", note: " + $0 } ?? "")")
		.accessibilityAddTraits(.isButton)
		.accessibilityIdentifier("account.\(account.id)")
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

extension View {
	/// New Account, then Loan details for a loan that was added with a rate.
	func newAccountSheet(isPresented: Binding<Bool>, model: AccountsModel, kind: NewAccountKind = .checking, onDismiss: (() -> Void)? = nil) -> some View {
		modifier(NewAccountSheets(isPresented: isPresented, model: model, kind: kind, onDismiss: onDismiss))
	}
}

private struct NewAccountSheets: ViewModifier {
	@Binding var isPresented: Bool
	let model: AccountsModel
	let kind: NewAccountKind
	let onDismiss: (() -> Void)?
	@State private var next: InterestSheet?

	func body(content: Content) -> some View {
		content
			.takeover(isPresented: $isPresented, size: .small, onDismiss: onDismiss) {
				NewAccountSheet(model: model, kind: kind) { id, name in
					next = .loanDetails(LoanDetailsModel(workspace: model.workspace, accountID: id, accountName: name))
				}
			}
			.interestSheets($next, in: model.workspace)
	}
}

/// A new account: name, kind, and what's in it today (or owed, for debt).
struct NewAccountSheet: View {
	let model: AccountsModel
	/// The id and name of a loan that was added with a rate.
	let addedLoanWithRate: (String, String) -> Void
	@State private var name = ""
	@State private var kind: NewAccountKind
	@State private var balance = AmountFieldModel(amount: 0, style: .commaDot, reader: CoreAmountReader())
	@State private var loan: LoanTermsModel?
	@State private var savings: NewSavingsRateModel
	@State private var press = SavePress()
	@State private var addedLoan: (id: String, name: String)?
	@FocusState private var isNameFocused: Bool
	@FocusState private var isRateFocused: Bool

	private var isLoan: Bool { model.canSetLoanTerms && kind.isLoan }
	@Environment(\.dismissTakeover) private var dismiss

	init(model: AccountsModel, kind: NewAccountKind = .checking, loan: LoanTermsModel? = nil, addedLoanWithRate: @escaping (String, String) -> Void = { _, _ in }) {
		self.model = model
		self.addedLoanWithRate = addedLoanWithRate
		_kind = State(initialValue: kind)
		_loan = State(initialValue: loan)
		_savings = State(initialValue: NewSavingsRateModel(workspace: model.workspace))
	}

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
						AmountTextField(field: balance, takesFocus: false)
							.frame(width: 120)
					}
				}
				if isLoan, let loan {
					LoanTermsRows(terms: loan)
				}
				if kind == .savings {
					GroupedRows { SavingsRateRow(rateText: $savings.rateText, basis: $savings.basis, caption: savings.apyCaption, isFocused: $isRateFocused) }
				}
				if let problem {
					ProblemNote(text: problem)
						.accessibilityIdentifier("newAccount.problem")
						.revealsInDialog("newAccount.problem")
				}
			}
		} footer: {
			Button("Cancel", role: .cancel) { dismiss() }
				.buttonStyle(.secondary)
			SaveButton("Add Account", press: press) {
				$press.save("Add Account", lines: { linesToRead }, why: { problem }, by: add) { _ in close() }
			}
			.buttonStyle(.primary)
			.keyboardShortcut(.defaultAction)
			.disabled(typedName.isEmpty)
			.accessibilityIdentifier("newAccount.add")
		}
		.task { loan = loan ?? model.loanTermsEditor() }
		.readsBeforeSaving(linesToRead, $press)
		.focusOnAppear($isNameFocused)
		.tracksUnsavedEdits(form)
		.containerIdentifier("sheet.newAccount")
	}

	private var typedName: String { name.trimmingCharacters(in: .whitespaces) }

	private var form: [AnyHashable?] {
		[name, kind, balance.text, loan?.rateText, loan?.payment.text, loan?.paymentDay, loan?.lender, savings.rateText, savings.basis]
	}

	private var linesToRead: LinesToRead { (isLoan ? loan?.linesToRead ?? LinesToRead() : LinesToRead()).typed(form) }

	private var problem: String? { balance.problem ?? (isLoan ? loan?.problem : kind == .savings ? savings.problem : nil) }

	private func close() {
		dismiss()
		if let addedLoan, !press.triedToLeave { addedLoanWithRate(addedLoan.id, addedLoan.name) }
	}

	private func add(having read: LinesToRead) async -> Bool {
		let name = typedName, kind = kind
		guard let amount = await balance.commit() else { return false }
		if isLoan, let loan {
			guard let terms = await loan.typedTerms(), !linesToRead.stops(read),
				let id = await model.createLoan(NewAccount(name: name, kind: kind, startingBalance: amount), terms: terms) else { return false }
			if terms.rateE8 != nil { addedLoan = (id, name) }
			return true
		}
		var rate: InterestRateDraft?
		if kind == .savings, !savings.isEmpty {
			guard let typed = savings.draft() else { return false }
			rate = typed
		}
		guard !linesToRead.stops(read) else { return false }
		return await model.create(name: name, kind: kind, startingBalance: amount, savingsRate: rate)
	}
}

/// Actual's close: a balance moves to another account as a "Closing account"
/// transfer, with an envelope when it leaves the budget.
struct CloseAccountSheet: View {
	let model: AccountsModel
	private let opened: AccountDetail
	@State private var values: AssetValuesModel
	@State private var destination: String?
	@State private var closingDate = CivilDate.date(WorkspaceModel.today()) ?? AppClock.shared.now
	@State private var closingValue = AmountFieldModel(amount: 0, style: .commaDot, reader: CoreAmountReader())
	@State private var problem: String?

	/// VAL-2.6: a valued account with a balance closes on a stated value instead of a transfer.
	private var needsValue: Bool { values.hasValues && account.total != 0 }
	private var account: AccountDetail { model.account(opened.id) ?? opened }
	private var waiting: InterestEntry? { model.waitingInterest(opened.id) }
	/// A final figure makes a balance to move even when there was none.
	private var movesBalance: Bool { account.total != 0 || hasFinalInterest }
	private var hasFinalInterest: Bool { !finalInterest.text.trimmingCharacters(in: .whitespaces).isEmpty }
	@State private var interest: AccountInterestModel
	@State private var finalInterest: AmountFieldModel
	@State private var category: String?
	@State private var envelopes: [EnvelopeGroup] = []
	@Environment(\.dismissTakeover) private var dismiss
	@Environment(\.identities) private var identities
	@Environment(ToastCenter.self) private var toasts: ToastCenter?

	init(model: AccountsModel, account: AccountDetail, workspace: WorkspaceModel, destination: String? = nil) {
		self.model = model
		opened = account
		_interest = State(initialValue: AccountInterestModel(workspace: workspace, accountID: account.id))
		let blank = AmountFieldModel(amount: 0, style: workspace.numberStyle, reader: CoreAmountReader())
		blank.type("")
		_finalInterest = State(initialValue: blank)
		_destination = State(initialValue: destination)
		_values = State(initialValue: AssetValuesModel(workspace: workspace, accountID: account.id))
	}

	private func closed() {
		dismiss()
		toasts?.offerUndo("Closed \(account.name)", icon: .archived, in: model.workspace)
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
					} else {
						var last: Int64?
						if hasFinalInterest {
							guard let typed = await finalInterest.commit() else {
								problem = finalInterest.problem
								return
							}
							last = typed
						}
						if await model.close(account.id, transferTo: destination, category: category, finalInterest: last, inline: { problem = $0 }) { closed() }
					}
				}
			}
			.buttonStyle(.destructive)
			.keyboardShortcut(.defaultAction)
			.disabled(waiting != nil || !needsValue && movesBalance && destination == nil)
			.accessibilityIdentifier("closeAccount.close")
		}
		.task {
			await values.load()
			await interest.load()
			envelopes = await model.envelopes()
		}
		.tracksUnsavedEdits([destination, category, closingDate, closingValue.text, finalInterest.text])
		.containerIdentifier("sheet.closeAccount")
	}

	private var content: some View {
		VStack(alignment: .leading, spacing: Spacing.s4) {
			if let waiting {
				WaitingFirst(entry: waiting, answers: interest.answers) {
					await model.load()
					await interest.load()
				}
			}
			questions
				.disabled(waiting != nil)
				.foregroundStyle(waiting == nil ? Color.textPrimary : Color.textTertiary)
		}
	}

	private var questions: some View {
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
						AmountTextField(field: closingValue, takesFocus: true)
							.frame(width: 140)
							.accessibilityIdentifier("closeAccount.value")
					}
				}
			} else {
				if interest.interest?.savings != nil, interest.interest?.isOn == true {
					GroupedRows {
						LabeledRow(InterestWords.finalInterest) {
							AmountTextField(field: finalInterest, takesFocus: false)
								.frame(width: 140)
								.accessibilityIdentifier("closeAccount.finalInterest")
						}
					}
				}
				if movesBalance { destinationRows }
			}
			if let problem {
				ProblemNote(text: problem)
					.accessibilityIdentifier("closeAccount.problem")
			}
		}
	}

	private var movesLine: String {
		let balance = model.format.currency(account.total)
		if account.total == 0 { return InterestWords.closingOnlyInterest }
		return hasFinalInterest ? InterestWords.closing(balance) : "Before it closes, its balance of \(balance) moves to the account you choose."
	}

	@ViewBuilder private var destinationRows: some View {
		Text(movesLine)
			.fixedSize(horizontal: false, vertical: true)
			.accessibilityIdentifier("closeAccount.moves")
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

/// Interest that waits, at the top of a dialog that can't go on until it's answered.
private struct WaitingFirst: View {
	let entry: InterestEntry
	let answers: InterestAnswers
	let answered: () async -> Void

	var body: some View {
		GroupedRows {
			InterestEntryRow(entry: entry, answers: answers, place: .closing, answered: { _ in Task { await answered() } })
				.id(entry.id)
		}
	}
}

/// ST-11.6: what moving an account on or off budget does to history, shown
/// before anything is written.
struct OffBudgetFlipSheet: View {
	let model: AccountsModel
	let confirm: OffBudgetFlipConfirm
	@State private var press = SavePress()
	@State private var answers: InterestAnswers
	@State private var envelopes: [EnvelopeGroup] = []
	@Environment(\.dismissTakeover) private var dismiss

	init(model: AccountsModel, confirm: OffBudgetFlipConfirm) {
		self.model = model
		self.confirm = confirm
		_answers = State(initialValue: InterestAnswers(workspace: model.workspace))
	}

	private var waiting: InterestEntry? { model.waitingInterest(confirm.accountID) }

	var body: some View {
		TakeoverDialog(confirm.title) {
			VStack(alignment: .leading, spacing: Spacing.s4) {
				if let waiting {
					WaitingFirst(entry: waiting, answers: answers) {}
				}
				if let interest = confirm.interest { goesTo(interest) }
				if confirm.saysWhatChanges {
					effects
						.foregroundStyle(waiting == nil ? Color.textPrimary : Color.textTertiary)
				}
				if let problem = model.flipProblem {
					ProblemNote(text: problem)
						.accessibilityIdentifier("flip.problem")
						.revealsInDialog("flip.problem")
				}
			}
			.task(id: waiting == nil) { if waiting == nil { await model.refreshFlip() } }
			.task(id: confirm.interest != nil) { if confirm.interest != nil { envelopes = await model.envelopes(income: true) } }
		} footer: {
			Button("Cancel", role: .cancel) { dismiss() }
				.buttonStyle(.secondary)
				.accessibilityIdentifier("flip.cancel")
			SaveButton(confirm.action, press: press) {
				$press.save(confirm.action, lines: { model.flipConfirm?.linesToRead ?? confirm.linesToRead }, why: { model.flipProblem }) { read in
					await model.confirmFlip(having: read)
					return model.flipConfirm == nil
				} then: { _ in }
			}
			.buttonStyle(.primary)
			.keyboardShortcut(.defaultAction)
			.disabled(!model.canFlip)
			.accessibilityIdentifier("flip.confirm")
		}
		.readsBeforeSaving(confirm.linesToRead, $press)
		.containerIdentifier("sheet.offBudgetFlip")
	}

	private func goesTo(_ interest: OffBudgetFlipInterest) -> some View {
		@Bindable var model = model
		return VStack(alignment: .leading, spacing: Spacing.s2) {
			GroupedRows {
				LabeledRow(InterestWords.interestGoesTo) {
					EnvelopeMenu(groups: envelopes, selection: $model.flipCategoryID, limit: 200, none: EnvelopeWords.choose)
						.accessibilityIdentifier("flip.interestGoesTo")
				}
			}
			.foregroundStyle(waiting == nil ? Color.textPrimary : Color.textTertiary)
			Text(answers.words.becomeIncome(entries: interest.rows, amount: interest.amount))
				.font(.text(.caption))
				.foregroundStyle(.textSecondary)
				.fixedSize(horizontal: false, vertical: true)
				.padding(.horizontal, Spacing.s4)
				.accessibilityIdentifier("flip.interest")
		}
		.disabled(waiting != nil)
	}

	private var effects: some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			if let summary = confirm.summary {
				Text(summary).accessibilityIdentifier("flip.summary")
				ForEach(confirm.changes, id: \.self) { Text($0).padding(.leading, Spacing.s3) }
			}
			if let envelope = confirm.envelopeLine {
				Text(envelope).accessibilityIdentifier("flip.envelope")
			}
			if let heading = confirm.effectsHeading {
				Text(heading).accessibilityIdentifier("flip.effects")
				ForEach(confirm.effects, id: \.self) { Text($0).padding(.leading, Spacing.s3) }
			}
		}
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
				.frame(width: 260)
			Table(model.shown, selection: $model.selection) {
				TableColumn("Name") { payee in
					Text(payee.transferAccountId == nil ? payee.name : "\(payee.name) (account)")
						.foregroundStyle(payee.transferAccountId == nil ? Color.textPrimary : Color.textSecondary)
						.modifier(TableRowFill(isSelected: model.selection.contains(payee.id)))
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
			.alternatingRowBackgrounds(.disabled)
			.accessibilityIdentifier("payees.table")
		}
	}
}
