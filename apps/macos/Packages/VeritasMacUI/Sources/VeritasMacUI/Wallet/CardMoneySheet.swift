import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// A card's money dialogs (design/layouts.md §22): the card in the first row, and last a sentence
/// that says what will be written.
struct CardMoneySheet: View {
	@State private var model: CardMoneyModel
	@State private var press = SavePress()
	/// Opens Add Money or Reload in this one's place.
	let load: () -> Void
	@FocusState private var isPayeeFocused: Bool
	@Environment(\.dismissTakeover) private var dismiss

	init(model: CardMoneyModel, load: @escaping () -> Void = {}) {
		_model = State(initialValue: model)
		self.load = load
	}

	var body: some View {
		TakeoverDialog(model.title) {
			content
		} footer: {
			Button("Cancel", role: .cancel) { dismiss() }
				.buttonStyle(.secondary)
				.accessibilityIdentifier("cardMoney.cancel")
			SaveButton(WalletFormWords.saveButton, press: press, action: save)
				.buttonStyle(.primary)
				.keyboardShortcut(.defaultAction)
				.disabled(!model.canSave && !model.linesToRead.asksForMissing)
				.accessibilityIdentifier("cardMoney.save")
		}
		.task {
			await model.load()
			if model.action == .spend { isPayeeFocused = true }
		}
		.readsBeforeSaving(model.linesToRead, $press)
		.task(id: model.previewKey) { await model.refreshPreview() }
		.tracksUnsavedEdits([
			model.amount.text, model.date, model.categoryID, model.payee.text, model.notes, model.restAccountID, model.source.kind, model.source.incomeEnvelopeID,
			model.source.paidFromID, model.source.fee.text, model.source.feeEnvelopeID, model.source.refundEnvelopeID, model.source.rewardsEnvelopeID, model.source.chosenBudget
		] as [AnyHashable], isReady: model.isLoaded)
		.containerIdentifier("sheet.cardMoney")
	}

	private func save() {
		$press.save(WalletFormWords.saveButton, lines: { model.linesToRead }, why: { model.problem ?? model.restChanged }, by: { await model.save(having: $0) }) { _ in dismiss() }
	}

	private var content: some View {
		VStack(alignment: .leading, spacing: Spacing.s4) {
			GroupedRows {
				LabeledRow(WalletFormWords.card) {
					Text(model.card.name)
						.foregroundStyle(.textSecondary)
						.lineLimit(1)
						.help(model.card.name)
						.accessibilityIdentifier("cardMoney.card")
				}
				Divider()
				switch model.action {
				case .spend: spending
				case .load: loading
				case .updateBalance: updating
				}
			}
			if let failure = model.failure { ProblemNote(text: failure.message) }
			summary
		}
		.environment(\.formColumn, model.action == .spend ? 320 : 240)
	}

	// MARK: Rows

	@ViewBuilder private var spending: some View {
		LabeledRow(WalletFormWords.payee) {
			TextField(WalletFormWords.payee, text: Binding(get: { model.payee.text }, set: model.payee.type), prompt: Text(WalletFormWords.optional))
				.labelsHidden()
				.multilineTextAlignment(.trailing)
				.textFieldStyle(.plain)
				.focused($isPayeeFocused)
				.frame(width: 260)
				.accessibilityIdentifier("cardMoney.payee")
		}
		if !model.payee.suggestions.isEmpty {
			Divider()
			ForEach(model.payee.suggestions) { payee in
				Button {
					Task { await model.choose(payee) }
				} label: {
					PayeeSuggestion(name: payee.name, isFavorite: payee.favorite)
				}
				.buttonStyle(.plain)
				.accessibilityIdentifier("cardMoney.suggestion.\(payee.id)")
			}
		}
		Divider()
		AmountRow(WalletFormWords.amount, field: model.amount, refusal: model.amountRefusal, identifier: "cardMoney.amount")
		if let short = model.shortText {
			WarningLine(short)
				.frame(maxWidth: .infinity, alignment: .leading)
				.padding(.horizontal, Spacing.s4)
				.padding(.bottom, Spacing.s2)
				.accessibilityIdentifier("cardMoney.short")
				.revealsInDialog("cardMoney.short")
		}
		if model.offersRest {
			Divider()
			PayingAccountRow(
				WalletFormWords.payTheRest(model.format.amount(model.shortBy)), accounts: model.payingAccounts, selection: $model.restAccountID, none: WalletFormWords.none,
				identifier: "cardMoney.rest"
			)
		}
		Divider()
		LabeledRow(WalletFormWords.envelope) {
			EnvelopeChoice(groups: model.envelopes, selection: $model.categoryID, empty: EnvelopeWords.uncategorized)
				.accessibilityIdentifier("cardMoney.envelope")
		}
		Divider()
		date
		Divider()
		LabeledRow(WalletFormWords.notes) {
			TagNotesField(text: $model.notes, prompt: WalletFormWords.optional, completion: model.tags, identifier: "cardMoney.notes")
				.frame(width: 300)
		}
	}

	@ViewBuilder private var loading: some View {
		AmountRow(WalletFormWords.amount, field: model.amount, takesFocus: true, refusal: model.amountRefusal, identifier: "cardMoney.amount")
		Divider()
		if model.isCounted {
			PayingAccountRow(accounts: model.payingAccounts, selection: Bindable(model.source).paidFromID, identifier: "cardMoney.paidFrom")
			Divider()
			envelope
		} else {
			CardSourceRows(
				source: model.source, kinds: CardMoneySource.Kind.forAnExistingCard, envelopes: model.envelopes, incomeEnvelopes: model.incomeEnvelopes,
				accounts: model.payingAccounts, asksBudget: model.asksBudgetSource, cardEnvelope: model.cardEnvelopeName, feeRefusal: model.feeRefusal, identifier: "cardMoney", suggestIncome: model.suggestIncome
			)
		}
		Divider()
		date
	}

	@ViewBuilder private var updating: some View {
		LabeledRow(WalletFormWords.recorded) {
			Text(model.format.amount(model.balance))
				.font(.figures(.body))
				.foregroundStyle(.textSecondary)
				.accessibilityIdentifier("cardMoney.balance")
		}
		Divider()
		AmountRow(WalletFormWords.cardSays, field: model.amount, takesFocus: true, refusal: model.amountRefusal, identifier: "cardMoney.amount")
		if model.asksEnvelope {
			Divider()
			envelope
		}
	}

	private var envelope: some View {
		EnvelopeRowPicker(WalletFormWords.envelope, groups: model.envelopes, selection: $model.categoryID, identifier: "cardMoney.envelope")
	}

	private var date: some View {
		LabeledRow(WalletFormWords.date) {
			DatePicker(WalletFormWords.date, selection: $model.date, displayedComponents: .date)
				.veritasDatePicker()
				.labelsHidden()
				.accessibilityIdentifier("cardMoney.date")
		}
	}

	// MARK: What saving does

	@ViewBuilder private var summary: some View {
		if let changed = model.restChanged {
			ProblemNote(text: changed)
				.accessibilityIdentifier("cardMoney.restChanged")
				.revealsInDialog("cardMoney.restChanged")
		}
		if let problem = model.refusal {
			if model.amountRefusal == nil, model.feeRefusal == nil, model.amount.problem == nil, model.source.fee.problem == nil {
				ProblemNote(text: problem)
					.accessibilityIdentifier("cardMoney.problem")
					.revealsInDialog("cardMoney.problem")
			}
		} else if let sentence = model.sentence {
			VStack(alignment: .leading, spacing: Spacing.s2) {
				if let text = sentence.text {
					Text(text)
						.font(.text(.body))
						.foregroundStyle(.textPrimary)
						.fixedSize(horizontal: false, vertical: true)
						.accessibilityIdentifier("cardMoney.summary")
				}
				if let warning = sentence.warning {
					WarningLine(warning)
						.accessibilityIdentifier("cardMoney.warning")
						.revealsInDialog("cardMoney.warning")
				}
			}
		}
		if model.mayBeALoad {
			VStack(alignment: .leading, spacing: Spacing.s1) {
				Text(WalletFormWords.loadedInstead)
					.font(.text(.caption))
					.foregroundStyle(.textSecondary)
					.fixedSize(horizontal: false, vertical: true)
				Button(model.card.kind == .transit ? WalletWords.reload : WalletWords.addMoney, action: load)
					.buttonStyle(.accentLink)
					.accessibilityIdentifier("cardMoney.load")
			}
		}
	}
}

/// One name under a payee field.
struct PayeeSuggestion: View {
	let name: String
	var balance: String?
	let isFavorite: Bool

	var body: some View {
		HStack {
			Text(name)
			Spacer()
			if let balance {
				Text(balance)
					.font(.figures(.body))
					.foregroundStyle(.textSecondary)
			}
			if isFavorite { Image(systemName: "star.fill").foregroundStyle(.textTertiary).accessibilityLabel("Favorite") }
		}
		.padding(.horizontal, Spacing.s4)
		.frame(height: 28)
		.contentShape(.rect)
	}
}
