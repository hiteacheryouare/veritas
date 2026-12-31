import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// One line of a split, in the transaction sheet and the bill editor (design/components.md).
struct SplitLineRow<Amount: View, Notes: View>: View {
	@Binding var target: SplitTarget
	/// The envelope under an account outside the budget.
	@Binding var envelope: String?
	let groups: [EnvelopeGroup]
	let accounts: [PayeeDetail]
	/// Which way a transfer's arrow points. Nil shows the account's plain name.
	let receives: Bool?
	let asksEnvelope: Bool
	var emptyTitle = EnvelopeWords.choose
	let identifier: String
	/// What VoiceOver says after where the line goes.
	let spokenAmount: String
	var takeRest: (() -> Void)?
	let remove: () -> Void
	@ViewBuilder let amount: Amount
	@ViewBuilder let notes: Notes

	private static var menuWidth: CGFloat { 248 }

	private var hasNotes: Bool { Notes.self != EmptyView.self }

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			HStack(spacing: Spacing.s3) {
				destination(width: hasNotes && !asksEnvelope ? 180 : Self.menuWidth)
				if !asksEnvelope { notes }
				Spacer(minLength: 0)
				amount.environment(\.amountFieldLabel, name)
				MoreMenu("More for \(name)", identifier: "\(identifier).more") { actions }
			}
			if asksEnvelope {
				EnvelopeMenu(groups: groups, selection: $envelope, limit: Self.menuWidth, none: EnvelopeWords.choose)
					.accessibilityIdentifier("\(identifier).envelope")
					.reportsFrame("\(identifier).envelope")
				if hasNotes { notes }
			}
		}
		.font(.text(.body))
		.padding(.horizontal, Spacing.s4)
		.padding(.vertical, Spacing.s2)
		.frame(minHeight: Size.row)
		.accessibilityElement(children: .contain)
		.accessibilityLabel(BillWords.splitLine([name, asksEnvelope ? envelopeName(envelope) : nil, spokenAmount]))
		.accessibilityActions { actions }
		.accessibilityIdentifier(identifier)
	}

	@ViewBuilder private var actions: some View {
		if let takeRest { Button(BillWords.makeThisTheRest, action: takeRest) }
		Button(BillWords.removeLine, action: remove)
	}

	private func destination(width: CGFloat) -> some View {
		Picker("Envelope", selection: $target) {
			Text(emptyTitle).tag(SplitTarget.envelope(nil))
			ForEach(groups, id: \.id) { group in
				Section(group.name) {
					ForEach(group.envelopes.filter { !$0.hidden }, id: \.id) { Text($0.name).tag(SplitTarget.envelope($0.id)) }
				}
			}
			if !accounts.isEmpty {
				Section(Screen.accounts.title) {
					ForEach(accounts, id: \.id) { Text(label($0)).tag(SplitTarget.account(payeeID: $0.id)) }
				}
			}
		}
		.formPicker(upTo: width)
		.accessibilityIdentifier("\(identifier).target")
		.reportsFrame("\(identifier).\(asksEnvelope ? "account" : "target")")
		.layoutPriority(1)
	}

	private func label(_ account: PayeeDetail) -> String {
		receives.map { PayeeText(payee: account.name, amount: $0 ? 1 : -1, isTransfer: true).label } ?? account.name
	}

	private func envelopeName(_ id: String?) -> String? {
		groups.lazy.flatMap(\.envelopes).first { $0.id == id }?.name
	}

	private var name: String {
		switch target {
		case .envelope(let id): envelopeName(id) ?? emptyTitle
		case .account(let payee): accounts.first { $0.id == payee }?.name ?? ""
		}
	}
}
