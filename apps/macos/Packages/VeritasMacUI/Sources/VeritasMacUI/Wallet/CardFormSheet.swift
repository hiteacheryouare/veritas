import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// Add a card, Edit Card, and making an account a card (design/layouts.md §22, Adding a card).
struct CardFormSheet: View {
	@State private var model: CardFormModel
	/// Opens the account's rename, for a name with a card number in it.
	let renameAccount: ((String) -> Void)?
	@State private var picking: DesignPicking?
	@State private var accounts: AccountsModel
	@State private var isAddingAccount = false
	@State private var showsMore = false
	@State private var erasing: CardDetailField?
	@FocusState private var isNameFocused: Bool
	@FocusState private var focusedDetail: CardDetailField?
	@Environment(\.dismissTakeover) private var dismiss
	@Environment(\.identities) private var identities
	@Environment(ToastCenter.self) private var toasts: ToastCenter?

	private struct DesignPicking: Identifiable {
		let id = UUID()
	}

	private static let cardWidth: CGFloat = 240
	private static let fieldWidth: CGFloat = 240
	private static let amountWidth: CGFloat = 120

	init(model: CardFormModel, renameAccount: ((String) -> Void)? = nil) {
		_model = State(initialValue: model)
		_accounts = State(initialValue: AccountsModel(workspace: model.workspace))
		self.renameAccount = renameAccount
	}

	init(workspace: WorkspaceModel, purpose: CardFormModel.Purpose = .add, kind: CardKind = .gift, renameAccount: ((String) -> Void)? = nil) {
		self.init(model: CardFormModel(workspace: workspace, purpose: purpose, kind: kind) { CardCatalog.suggestion(from: $0.designs, besides: $1).id }, renameAccount: renameAccount)
	}

	var body: some View {
		TakeoverDialog(model.title) {
			content
		} footer: {
			Button("Cancel", role: .cancel) { dismiss() }
				.buttonStyle(.secondary)
				.accessibilityIdentifier("cardForm.cancel")
			Button(model.saveTitle, action: save)
				.buttonStyle(.primary)
				.keyboardShortcut(.defaultAction)
				.disabled(!model.canSave)
				.accessibilityIdentifier("cardForm.save")
		}
		.task(id: model.kind) { await model.load() }
		.task(id: model.budgetKey) { await model.refreshBudget() }
		.focusOnAppear($isNameFocused)
		.takeover(item: $picking, size: .large) { _ in
			CardDesignPicker(kind: model.kind, words: model.previewWords.strip, look: model.look) { model.pick($0) }
		}
		.takeover(isPresented: $isAddingAccount, size: .small, onDismiss: { Task { await model.pickNewAccount() } }) {
			NewAccountSheet(model: accounts, kind: model.kind == .credit ? .creditCard : .checking)
		}
		.tracksUnsavedEdits([
			model.kind, model.name, model.look, model.counting, model.balance.text, model.source, model.paidFromID, model.fee.text, model.envelope,
			model.followsPurchases, model.number, model.pin, model.accountID, model.lastFour, model.nameOnCard, model.expiryKind, model.expiryDate
		] as [AnyHashable], isReady: model.isLoaded)
		.takeoverConfirm(
			item: $erasing,
			title: { WalletFormWords.eraseTitle(number: $0 == .number, pin: $0 == .pin) },
			message: { _ in WalletFormWords.eraseMessage }
		) { field in
			ConfirmButton(WalletFormWords.erase, role: .destructive) { model[detail: field].erase() }
				.accessibilityIdentifier("cardForm.erase.confirm")
		}
		.containerIdentifier("sheet.cardForm")
	}

	private func save() {
		if NSEvent.isRepeatClick(NSApp.currentEvent) { return }
		Task {
			guard let name = await model.save() else { return }
			toasts?.offerUndo(model.isEditing ? WalletFormWords.saved(name) : WalletFormWords.added(name), in: model.workspace)
			dismiss()
		}
	}

	private var content: some View {
		VStack(alignment: .leading, spacing: Spacing.s4) {
			if model.isNew {
				Picker(WalletFormWords.card, selection: Binding(get: { model.kind }, set: { kind in Motion.perform(.fast) { model.choose(kind) } })) {
					ForEach(WalletModel.sectionOrder, id: \.self) { Text(WalletFormWords.kindChoice($0)).tag($0) }
				}
				.segmentedChoice()
				.accessibilityIdentifier("cardForm.kind")
			}
			preview
			if model.isSwitching {
				counting
				switching
			} else if model.isFace {
				face
			} else {
				if model.kind == .transit, !model.isMakingCard { counting }
				storedValue
				more
			}
			if let failure = model.failure { ProblemNote(text: failure.message) }
			if let problem = model.problem, model.balance.problem == nil, model.fee.problem == nil {
				ProblemNote(text: problem)
					.accessibilityIdentifier("cardForm.problem")
				if model.offersRename, let renameAccount, case .makeCard(let id, _) = model.purpose {
					Button(WalletFormWords.renameAccount) {
						dismiss()
						renameAccount(id)
					}
					.buttonStyle(.accentLink)
					.accessibilityIdentifier("cardForm.rename")
				}
			}
		}
	}

	private var preview: some View {
		HStack(alignment: .center, spacing: Spacing.s4) {
			CardFace(CardArt(model.look), strip: .shown(model.previewWords.strip))
				.frame(width: Self.cardWidth)
				.accessibilityElement(children: .ignore)
				.accessibilityLabel(model.previewWords.spoken)
			VStack(alignment: .leading, spacing: Spacing.s2) {
				Text(model.look.picture == nil ? CardArt.design(model.look.design).name : WalletFormWords.yourPicture)
					.font(.text(.body, weight: .semibold))
					.foregroundStyle(.textPrimary)
					.accessibilityIdentifier("cardForm.design")
				if !model.isSwitching {
					Button(WalletWords.changeDesign) { picking = DesignPicking() }
						.buttonStyle(.secondary)
						.accessibilityIdentifier("cardForm.changeDesign")
				}
			}
		}
	}

	// MARK: Rows

	private var nameRow: some View {
		LabeledRow(WalletFormWords.name) {
			field(WalletFormWords.name, prompt: WalletFormWords.namePlaceholder(model.kind), text: $model.name)
				.focused($isNameFocused)
				.accessibilityIdentifier("cardForm.name")
		}
	}

	private func field(_ title: String, prompt: String = "", text: Binding<String>) -> some View {
		TextField(title, text: text, prompt: Text(prompt))
			.labelsHidden()
			.textFieldStyle(.plain)
			.multilineTextAlignment(.trailing)
			.frame(width: Self.fieldWidth)
	}

	private func amount(_ title: String, _ amount: AmountFieldModel, id: String) -> some View {
		VStack(alignment: .leading, spacing: 0) {
			LabeledRow(title) {
				AmountTextField(field: amount, takesFocus: false) { _ in }
					.frame(width: Self.amountWidth)
					.accessibilityIdentifier(id)
			}
			if let problem = amount.problem {
				ProblemNote(text: problem)
					.padding(.horizontal, Spacing.s4)
					.padding(.bottom, Spacing.s2)
			}
		}
	}

	private var storedValue: some View {
		GroupedRows {
			if !model.isMakingCard { nameRow }
			if model.isNew, model.holdsMoney {
				Divider()
				amount(WalletFormWords.balance, model.balance, id: "cardForm.balance")
				Divider()
				source
			}
			if !model.isMakingCard { Divider() }
			setAside
			Divider()
			detail(.number, WalletWords.number)
			Divider()
			detail(.pin, WalletWords.pin)
			Divider()
			expires
		}
	}

	@ViewBuilder private var source: some View {
		LabeledRow(WalletFormWords.whereItCameFrom) {
			Picker(WalletFormWords.whereItCameFrom, selection: Binding(get: { model.source }, set: { source in
				Motion.perform(.fast) { model.source = source }
				model.suggestIncome()
			})) {
				ForEach(CardFormModel.Source.allCases, id: \.self) { Text($0.title).tag($0) }
			}
			.formPicker()
			.accessibilityIdentifier("cardForm.source")
		}
		switch model.source {
		case .alreadyHad:
			EmptyView()
		case .gift, .employer, .promotion:
			Divider()
			envelopeRow(WalletFormWords.incomeEnvelope, groups: model.incomeEnvelopes, selection: $model.incomeEnvelopeID, id: "cardForm.incomeEnvelope")
		case .refund:
			Divider()
			envelopeRow(WalletFormWords.purchaseEnvelope, groups: model.envelopes, selection: $model.refundEnvelopeID, id: "cardForm.refundEnvelope")
		case .rewards:
			Divider()
			LabeledRow(WalletFormWords.envelope) {
				EnvelopeChoice(groups: model.envelopes, selection: $model.rewardsEnvelopeID, empty: model.cardEnvelopeName)
					.accessibilityIdentifier("cardForm.rewardsEnvelope")
			}
		case .bought:
			Divider()
			LabeledRow(WalletFormWords.paidFrom) {
				Picker(WalletFormWords.paidFrom, selection: $model.paidFromID) {
					if model.paidFromID == nil { Text("Choose an account").tag(String?.none) }
					ForEach(model.payingAccounts) { account in
						AccountMenuLabel(name: account.name, shown: identities.shown(forAccount: account.id, name: account.name), account: account.id).tag(String?.some(account.id))
					}
				}
				.formPicker()
				.accessibilityIdentifier("cardForm.paidFrom")
			}
			Divider()
			amount(WalletFormWords.fee, model.fee, id: "cardForm.fee")
			if model.hasFee {
				Divider()
				envelopeRow(WalletFormWords.feeEnvelope, groups: model.envelopes, selection: $model.feeEnvelopeID, id: "cardForm.feeEnvelope")
			}
			if model.asksBudgetSource {
				Divider()
				LabeledRow(WalletFormWords.budgetFrom) {
					BudgetSourceChoice(groups: model.envelopes, selection: Binding(get: { model.budgetSource }, set: { model.chosenBudgetSource = $0 }))
						.accessibilityIdentifier("cardForm.budgetFrom")
				}
			}
		}
	}

	private func envelopeRow(_ title: String, groups: [EnvelopeGroup], selection: Binding<String?>, id: String) -> some View {
		LabeledRow(title) {
			EnvelopeChoice(groups: groups, selection: selection, empty: selection.wrappedValue == nil ? "Choose an envelope" : nil)
				.accessibilityIdentifier(id)
		}
	}

	private var setAside: some View {
		let isCounted = model.kind == .transit && !model.holdsMoney
		return VStack(alignment: .leading, spacing: 0) {
			LabeledRow(isCounted ? WalletFormWords.reloadEnvelope : WalletFormWords.setAsideIn) {
				CardEnvelopeChoice(model: model)
					.accessibilityIdentifier("cardForm.envelope")
			}
			RowCaption(isCounted ? WalletFormWords.reloadEnvelopeCaption : model.envelopeCaption)
			if let change = model.envelopeChange {
				RowCaption(change)
					.accessibilityIdentifier("cardForm.envelopeChange")
			}
		}
	}

	/// Typed in the open so a typo is seen, and only dots once it's saved.
	private func detail(_ field: CardDetailField, _ title: String) -> some View {
		VStack(alignment: .leading, spacing: 0) {
			LabeledRow(title) {
				if model[detail: field].showsField {
					self.field(title, text: Binding(get: { model[detail: field].text }, set: { model[detail: field].text = $0 }))
						.monospacedDigit()
						.autocorrectionDisabled()
						.focused($focusedDetail, equals: field)
						.accessibilityIdentifier("cardForm.\(field)")
				} else {
					HStack(spacing: Spacing.s2) {
						PrivateDots(title: title)
						HStack(spacing: 0) {
							Button(WalletFormWords.replace) {
								model[detail: field].replace()
								Task { @MainActor in focusedDetail = field }
							}
							.accessibilityIdentifier("cardForm.\(field).replace")
							Button(WalletFormWords.erase) { erasing = field }
								.accessibilityIdentifier("cardForm.\(field).erase")
						}
						.buttonStyle(.ghost)
						.controlSize(.small)
					}
				}
			}
			if let card = model.card, model.workspace.cardSecrets.isDamaged(field, on: card.id), !model[detail: field].showsField {
				ProblemNote(text: WalletFormWords.detailDamaged)
					.padding(.horizontal, Spacing.s4)
					.padding(.bottom, Spacing.s2)
			}
		}
	}

	private var expires: some View {
		LabeledRow(WalletWords.expires) {
			HStack(spacing: Spacing.s2) {
				switch model.expiryKind {
				case .none: EmptyView()
				case .month: MonthYearChoice(date: $model.expiryDate)
				case .day:
					DatePicker(WalletWords.expires, selection: $model.expiryDate, displayedComponents: .date)
						.veritasDatePicker()
						.labelsHidden()
						.accessibilityIdentifier("cardForm.expiryDate")
				}
				Picker(WalletWords.expires, selection: $model.expiryKind) {
					Text(WalletFormWords.noDate).tag(CardFormModel.ExpiryKind.none)
					Text(WalletFormWords.expiresMonth).tag(CardFormModel.ExpiryKind.month)
					Text(WalletFormWords.expiresDay).tag(CardFormModel.ExpiryKind.day)
				}
				.formPicker()
				.accessibilityIdentifier("cardForm.expiryKind")
			}
		}
	}

	@ViewBuilder private var more: some View {
		if model.holdsMoney, model.envelope != WalletEnvelope.none {
			MoreOptions(WalletFormWords.moreOptions, identifier: "cardForm.more", isExpanded: $showsMore) {
				GroupedRows {
					VStack(alignment: .leading, spacing: 0) {
						LabeledRow(WalletWords.budgetFollows) {
							Toggle(WalletWords.budgetFollows, isOn: $model.followsPurchases)
								.labelsHidden()
								.toggleStyle(.switch).veritasToggle()
								.accessibilityIdentifier("cardForm.follows")
						}
						RowCaption(WalletFormWords.budgetFollowsHelp)
					}
				}
			}
		}
	}

	// MARK: Transit

	private var counting: some View {
		GroupedRows {
			VStack(alignment: .leading, spacing: 0) {
				LabeledRow(WalletFormWords.countTheMoney) {
					WhatsThis(WalletFormWords.countTheMoney, WalletFormWords.countTheMoneyHelp)
					Picker(WalletFormWords.countTheMoney, selection: Binding(get: { model.counting }, set: { counting in Motion.perform(.fast) { model.count(counting) } })) {
						Text(WalletFormWords.whenLoaded).tag(CardFormModel.Counting.whenLoaded)
						Text(WalletFormWords.asYouRide).tag(CardFormModel.Counting.asYouRide)
					}
					.segmentedChoice()
					.accessibilityIdentifier("cardForm.counting")
				}
				RowCaption(model.counting == .whenLoaded ? WalletFormWords.whenLoadedCaption : WalletFormWords.asYouRideCaption)
			}
		}
	}

	@ViewBuilder private var switching: some View {
		if model.counting == .asYouRide || model.card?.envelopeId == nil {
			GroupedRows {
				if model.counting == .asYouRide { amount(WalletFormWords.switchToRiding, model.balance, id: "cardForm.says") }
				if model.card?.envelopeId == nil {
					if model.counting == .asYouRide { Divider() }
					envelopeRow(WalletFormWords.envelope, groups: model.envelopes, selection: $model.switchEnvelopeID, id: "cardForm.switchEnvelope")
				}
			}
		}
		if let summary = model.switchSummary {
			Text(summary)
				.font(.text(.body))
				.foregroundStyle(.textPrimary)
				.fixedSize(horizontal: false, vertical: true)
				.accessibilityIdentifier("cardForm.summary")
		}
		if model.counting == .asYouRide, model.switchAmount > 0 {
			Text(WalletFormWords.switchToRidingOlderMoney)
				.font(.text(.caption))
				.foregroundStyle(.textSecondary)
				.fixedSize(horizontal: false, vertical: true)
		}
	}

	// MARK: Credit and debit

	private var face: some View {
		GroupedRows {
			if model.isNew {
				VStack(alignment: .leading, spacing: 0) {
					LabeledRow(WalletFormWords.account) { accountMenu }
					if let shared = model.sharedAccount { RowCaption(WalletFormWords.sharesBalance(shared)) }
				}
				Divider()
			}
			nameRow
			Divider()
			VStack(alignment: .leading, spacing: 0) {
				LabeledRow(WalletFormWords.lastFourDigits) {
					field(WalletFormWords.lastFourDigits, text: Binding(get: { model.lastFour }, set: { model.typeLastFour($0) }))
						.monospacedDigit()
						.accessibilityIdentifier("cardForm.lastFour")
				}
				if model.refusedPaste {
					ProblemNote(text: WalletFormWords.pasteRefused)
						.padding(.horizontal, Spacing.s4)
						.padding(.bottom, Spacing.s2)
				}
				RowCaption(WalletFormWords.onlyLastFour)
			}
			Divider()
			LabeledRow(WalletFormWords.nameOnCard) {
				field(WalletFormWords.nameOnCard, text: $model.nameOnCard)
					.accessibilityIdentifier("cardForm.nameOnCard")
			}
			Divider()
			expires
		}
	}

	/// An account that can't have the card is in the list with what to change under its name.
	private var accountMenu: some View {
		Menu {
			ForEach(model.accounts) { account in
				Button { model.choose(account: account) } label: {
					Text(account.name)
					if let refusal = account.refusal { Text(refusal) }
				}
				.disabled(account.refusal != nil)
				.accessibilityIdentifier("cardForm.account.\(account.id)")
			}
			Divider()
			Button(WalletFormWords.newAccount) { isAddingAccount = true }
				.accessibilityIdentifier("cardForm.newAccount")
		} label: {
			Text(model.accounts.first { $0.id == model.accountID }?.name ?? "Choose an account")
		}
		.formPicker()
		.accessibilityLabel(WalletFormWords.account)
		.accessibilityIdentifier("cardForm.account")
	}
}

/// One line under a row's control.
private struct RowCaption: View {
	let text: String

	init(_ text: String) {
		self.text = text
	}

	var body: some View {
		Text(text)
			.font(.text(.caption))
			.foregroundStyle(.textSecondary)
			.fixedSize(horizontal: false, vertical: true)
			.padding(.horizontal, Spacing.s4)
			.padding(.bottom, Spacing.s2)
	}
}

/// Envelopes to pick from. `empty` is what no choice says, and is gone when no choice isn't allowed.
struct EnvelopeChoice: View {
	let groups: [EnvelopeGroup]
	@Binding var selection: String?
	var empty: String?

	var body: some View {
		Picker(WalletFormWords.envelope, selection: $selection) {
			if let empty { Text(empty).tag(String?.none) }
			EnvelopeSections(groups: groups) { String?.some($0) }
		}
		.formPicker()
	}
}

/// To Budget, or an envelope.
struct BudgetSourceChoice: View {
	let groups: [EnvelopeGroup]
	@Binding var selection: BudgetPlace?

	var body: some View {
		Picker(WalletFormWords.budgetFrom, selection: $selection) {
			if selection == nil { Text("Choose an envelope").tag(BudgetPlace?.none) }
			Text(SplitWords.toBudget).tag(BudgetPlace?.some(BudgetPlace(categoryId: nil)))
			EnvelopeSections(groups: groups) { BudgetPlace?.some(BudgetPlace(categoryId: $0)) }
		}
		.formPicker()
	}
}

/// The envelope a card's budget is set aside in: none, one the budget has, or a Gift cards envelope made with the card.
private struct CardEnvelopeChoice: View {
	let model: CardFormModel

	var body: some View {
		Picker(WalletFormWords.setAsideIn, selection: Binding(get: { model.shownEnvelope }, set: { model.envelope = $0 })) {
			if model.envelope == nil { Text("Choose an envelope").tag(WalletEnvelope?.none) }
			Text(WalletFormWords.none).tag(WalletEnvelope?.some(.none))
			if case .missing = model.giftCards, model.kind == .gift { Text(WalletFormWords.giftCards).tag(WalletEnvelope?.some(.giftCards)) }
			if let gone = model.hiddenEnvelope { Text(gone.name).tag(WalletEnvelope?.some(.existing(categoryId: gone.id))) }
			EnvelopeSections(groups: model.envelopes) { WalletEnvelope?.some(.existing(categoryId: $0)) }
		}
		.formPicker()
	}
}

private struct EnvelopeSections<Tag: Hashable>: View {
	let groups: [EnvelopeGroup]
	let tag: (String) -> Tag

	var body: some View {
		ForEach(groups, id: \.id) { group in
			Section(group.name) {
				ForEach(group.envelopes.filter { !$0.hidden }, id: \.id) { Text($0.name).tag(tag($0.id)) }
			}
		}
	}
}

/// A month and a year, for a card that names no day.
private struct MonthYearChoice: View {
	@Binding var date: Date

	private var calendar: Calendar { Calendar.current.civil }
	private var month: Int { calendar.component(.month, from: date) }
	private var year: Int { calendar.component(.year, from: date) }

	private var years: [Int] {
		let now = calendar.component(.year, from: AppClock.shared.now)
		return Array(min(now - 5, year)...max(now + 20, year))
	}

	var body: some View {
		HStack(spacing: Spacing.s1) {
			Picker("Month", selection: Binding(get: { month }, set: { set(month: $0, year: year) })) {
				ForEach(1...12, id: \.self) { Text(calendar.shortMonthSymbols[$0 - 1]).tag($0) }
			}
			.formPicker()
			.accessibilityIdentifier("cardForm.expiryMonth")
			Picker("Year", selection: Binding(get: { year }, set: { set(month: month, year: $0) })) {
				ForEach(years, id: \.self) { Text(String($0)).tag($0) }
			}
			.formPicker()
			.accessibilityIdentifier("cardForm.expiryYear")
		}
	}

	private func set(month: Int, year: Int) {
		date = calendar.date(from: DateComponents(year: year, month: month, day: 1, hour: 12)) ?? date
	}
}
