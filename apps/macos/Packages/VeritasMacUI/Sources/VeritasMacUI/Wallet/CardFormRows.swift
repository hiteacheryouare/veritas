import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// An amount, with what's wrong with it under it.
struct AmountRow: View {
	private static let width: CGFloat = 140
	let title: String
	let field: AmountFieldModel
	let takesFocus: Bool
	/// Why the core won't take an amount the field can read.
	let refusal: String?
	let identifier: String

	init(_ title: String, field: AmountFieldModel, takesFocus: Bool = false, refusal: String? = nil, identifier: String) {
		self.title = title
		self.field = field
		self.takesFocus = takesFocus
		self.refusal = refusal
		self.identifier = identifier
	}

	var body: some View {
		VStack(alignment: .leading, spacing: 0) {
			LabeledRow(title) {
				AmountTextField(field: field, takesFocus: takesFocus, hasProblem: refusal != nil) { _ in }
					.frame(width: Self.width)
					.accessibilityIdentifier(identifier)
			}
			if let problem = field.problem ?? refusal {
				ProblemNote(text: problem)
					.padding(.horizontal, Spacing.s4)
					.padding(.bottom, Spacing.s2)
			}
		}
	}
}

/// An envelope that has to be picked.
struct EnvelopeRowPicker: View {
	let title: String
	let groups: [EnvelopeGroup]
	@Binding var selection: String?
	let identifier: String

	init(_ title: String, groups: [EnvelopeGroup], selection: Binding<String?>, identifier: String) {
		self.title = title
		self.groups = groups
		_selection = selection
		self.identifier = identifier
	}

	var body: some View {
		LabeledRow(title) {
			EnvelopeChoice(groups: groups, selection: $selection, empty: selection == nil ? SplitWords.choosePlace : nil)
				.accessibilityIdentifier(identifier)
		}
	}
}

/// The account that pays. `none` is what paying nothing says, where that's a choice.
struct PayingAccountRow: View {
	let title: String
	let accounts: [AccountDetail]
	@Binding var selection: String?
	let none: String?
	let identifier: String
	@Environment(\.identities) private var identities

	init(_ title: String = WalletFormWords.paidFrom, accounts: [AccountDetail], selection: Binding<String?>, none: String? = nil, identifier: String) {
		self.title = title
		self.accounts = accounts
		_selection = selection
		self.none = none
		self.identifier = identifier
	}

	var body: some View {
		LabeledRow(title) {
			Picker(title, selection: $selection) {
				if let none { Text(none).tag(String?.none) } else if selection == nil { Text(CsvWords.chooseAccount).tag(String?.none) }
				ForEach(accounts) { account in
					AccountMenuLabel(name: account.name, shown: identities.shown(forAccount: account.id, name: account.name), account: account.id).tag(String?.some(account.id))
				}
			}
			.formPicker()
			.accessibilityIdentifier(identifier)
		}
	}
}

/// Where the money going on a card came from, and what that answer needs (GC-3).
struct CardSourceRows: View {
	@Bindable var source: CardMoneySource
	let kinds: [CardMoneySource.Kind]
	let envelopes: [EnvelopeGroup]
	let incomeEnvelopes: [EnvelopeGroup]
	let accounts: [AccountDetail]
	let asksBudget: Bool
	let cardEnvelope: String
	var feeRefusal: String?
	let identifier: String
	let suggestIncome: () -> Void

	var body: some View {
		LabeledRow(WalletFormWords.whereItCameFrom) {
			Picker(WalletFormWords.whereItCameFrom, selection: Binding(get: { source.kind }, set: { kind in
				Motion.perform(.fast) { source.kind = kind }
				suggestIncome()
			})) {
				if source.kind == nil { Text(WalletFormWords.chooseSource).tag(CardMoneySource.Kind?.none) }
				ForEach(kinds, id: \.self) { Text($0.title).tag(CardMoneySource.Kind?.some($0)) }
			}
			.formPicker()
			.accessibilityIdentifier("\(identifier).source")
		}
		switch source.kind {
		case nil, .alreadyHad:
			EmptyView()
		case .gift, .employer, .promotion:
			Divider()
			EnvelopeRowPicker(WalletFormWords.incomeEnvelope, groups: incomeEnvelopes, selection: $source.incomeEnvelopeID, identifier: "\(identifier).incomeEnvelope")
		case .refund:
			Divider()
			EnvelopeRowPicker(WalletFormWords.purchaseEnvelope, groups: envelopes, selection: $source.refundEnvelopeID, identifier: "\(identifier).refundEnvelope")
		case .rewards:
			Divider()
			LabeledRow(WalletFormWords.envelope) {
				EnvelopeChoice(groups: envelopes, selection: $source.rewardsEnvelopeID, empty: cardEnvelope)
					.accessibilityIdentifier("\(identifier).rewardsEnvelope")
			}
		case .bought:
			Divider()
			PayingAccountRow(accounts: accounts, selection: $source.paidFromID, identifier: "\(identifier).paidFrom")
			Divider()
			AmountRow(WalletFormWords.fee, field: source.fee, refusal: feeRefusal, identifier: "\(identifier).fee")
			if source.hasFee {
				Divider()
				EnvelopeRowPicker(WalletFormWords.feeEnvelope, groups: envelopes, selection: $source.feeEnvelopeID, identifier: "\(identifier).feeEnvelope")
			}
			if asksBudget {
				Divider()
				LabeledRow(WalletFormWords.budgetFrom) {
					BudgetSourceChoice(groups: envelopes, selection: Binding(get: { source.budget }, set: { source.chosenBudget = $0 }))
						.accessibilityIdentifier("\(identifier).budgetFrom")
				}
			}
		}
	}
}

/// One line under a row's control.
struct RowCaption: View {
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
			if selection == nil { Text(SplitWords.choosePlace).tag(BudgetPlace?.none) }
			Text(SplitWords.toBudget).tag(BudgetPlace?.some(BudgetPlace(categoryId: nil)))
			EnvelopeSections(groups: groups) { BudgetPlace?.some(BudgetPlace(categoryId: $0)) }
		}
		.formPicker()
	}
}

/// Envelopes under their groups' names, for a picker.
struct EnvelopeSections<Tag: Hashable>: View {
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
