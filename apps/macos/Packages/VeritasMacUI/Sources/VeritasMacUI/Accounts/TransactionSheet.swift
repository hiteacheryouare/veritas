import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// Quick entry (⌘N) and the transaction editor (R-ACC-2, R-ACC-4,
/// design/mockups/quick-entry.html). Choosing a known payee fills its last
/// envelope and amount when those are still empty (D38).
struct TransactionSheet: View {
	@State private var model: TransactionEditorModel
	@State private var isConfirmingPurpose = false
	@State private var showsMore = false
	@FocusState private var payeeFocused: Bool
	@Environment(\.dismissTakeover) private var dismiss
	@Environment(\.identities) private var identities

	init(model: TransactionEditorModel) {
		_model = State(initialValue: model)
	}

	/// A new transaction. `accountID` is `nil` where no one account is on screen.
	init(workspace: WorkspaceModel, accountID: String?) {
		self.init(model: TransactionEditorModel(workspace: workspace, accountID: accountID))
	}

	var body: some View {
		TakeoverDialog(model.isNew ? "Add transaction" : "Edit transaction") {
			content
		} footer: {
			if !model.choseTransfer {
				Button(model.isSplit ? "Add Split Line" : "Split") { model.addSplitLine() }
					.buttonStyle(.secondary)
					.accessibilityIdentifier("transaction.split")
				Spacer()
			}
			Button("Cancel", role: .cancel) { dismiss() }
				.buttonStyle(.secondary)
			Button(model.isNew ? "Add" : "Save") {
				if model.transferAsks, model.choseTransfer, model.transferPurpose.confirmation != nil {
					isConfirmingPurpose = true
				} else {
					Task { if await model.save() { dismiss() } }
				}
			}
			.buttonStyle(.primary)
			.keyboardShortcut(.defaultAction)
			.accessibilityIdentifier("transaction.save")
		}
		.task {
			await model.load()
			if model.isNew { payeeFocused = true }
			if model.isLocked { showsMore = true }
		}
		.task(id: model.transferKey) { await model.refreshTransfer() }
		.tracksUnsavedEdits([
			model.payeeText, model.amount.text, model.isDeposit, model.categoryID, model.date, model.notes, model.cleared,
			model.splits.map { [$0.amount.text, $0.categoryID, $0.notes] as [AnyHashable] },
		])
		.purposeConfirmation(model.transferPurpose.confirmation, isPresented: $isConfirmingPurpose) {
			Task { if await model.save() { dismiss() } }
		}
		.containerIdentifier("sheet.transaction")
	}

	private var content: some View {
		@Bindable var model = model
		return VStack(alignment: .leading, spacing: Spacing.s4) {
			GroupedRows {
				LabeledRow("Payee") {
					TextField("Payee", text: Binding(get: { model.payeeText }, set: model.typePayee))
						.labelsHidden()
						.multilineTextAlignment(.trailing)
						.textFieldStyle(.plain)
						.focused($payeeFocused)
						.frame(width: 260)
						.accessibilityIdentifier("transaction.payee")
				}
				if !model.suggestions.isEmpty {
					Divider()
					ForEach(model.suggestions) { payee in
						Button {
							Task { await model.choose(payee) }
						} label: {
							HStack {
								Text(payee.transferAccountId == nil ? payee.name : "Move money to or from \(payee.name)")
								Spacer()
								if let balance = model.balance(of: payee) {
									Text(balance)
										.font(.figures(.body))
										.foregroundStyle(.textSecondary)
								}
								if payee.favorite { Image(systemName: "star.fill").foregroundStyle(.textTertiary).accessibilityLabel("Favorite") }
							}
							.padding(.horizontal, Spacing.s4)
							.frame(height: 28)
							.contentShape(.rect)
						}
						.buttonStyle(.plain)
						.accessibilityIdentifier("transaction.suggestion.\(payee.id)")
					}
				}
				Divider()
				LabeledRow("Amount") {
					Picker("Direction", selection: $model.isDeposit) {
						Text("Payment").tag(false)
						Text("Deposit").tag(true)
					}
					.segmentedChoice()
					.accessibilityIdentifier("transaction.direction")
					AmountTextField(field: model.amount, takesFocus: false) { _ in }
						.frame(width: 120)
				}
				if let problem = model.amount.problem {
					ProblemNote(text: problem)
						.padding(.horizontal, Spacing.s4)
						.padding(.bottom, Spacing.s2)
				}
				if !model.isSplit && !model.choseTransfer {
					Divider()
					LabeledRow("Envelope") {
						EnvelopeMenu(groups: model.envelopes, selection: $model.categoryID)
							.accessibilityIdentifier("transaction.envelope")
					}
				}
				Divider()
				LabeledRow("Account") {
					Picker("Account", selection: $model.accountID) {
						ForEach(model.accounts) { account in
							AccountMenuLabel(name: account.name, shown: identities.shown(forAccount: account.id, name: account.name), account: account.id).tag(account.id)
						}
					}
					.formPicker()
					.accessibilityIdentifier("transaction.account")
				}
				Divider()
				LabeledRow("Date") {
					DatePicker("Date", selection: $model.date, displayedComponents: .date)
						.veritasDatePicker()
						.labelsHidden()
						.accessibilityIdentifier("transaction.date")
				}
				Divider()
				LabeledRow("Notes") {
					TagNotesField(text: $model.notes, prompt: "#tags work here", completion: model.tags, identifier: "transaction.notes")
						.frame(width: 300)
				}
			}
			MoreOptions(identifier: "transaction.more", isExpanded: $showsMore) {
				GroupedRows {
					LabeledRow(model.isLocked ? "Reconciled" : "Cleared") {
						if model.isLocked {
							Button("Unlock") { Task { await model.unlock() } }
								.buttonStyle(.secondary)
								.accessibilityIdentifier("transaction.unlock")
						} else {
							Toggle("Cleared", isOn: $model.cleared)
								.labelsHidden()
								.toggleStyle(.switch).veritasToggle()
								.accessibilityIdentifier("transaction.cleared")
						}
					}
				}
			}
			if model.isSplit {
				SplitLines(model: model)
			}
			if model.transferAsks && model.choseTransfer {
				TransferPurposeSection(purpose: model.transferPurpose)
			}
			if let problem = model.problem, model.amount.problem == nil {
				ProblemNote(text: problem)
			}
		}
	}
}

/// Envelopes by group, income last, as the budget lists them.
struct EnvelopeMenu: View {
	let groups: [EnvelopeGroup]
	@Binding var selection: String?
	var limit: CGFloat = 300

	var body: some View {
		Picker("Envelope", selection: $selection) {
			Text(EnvelopeWords.uncategorized).tag(String?.none)
			ForEach(groups, id: \.id) { group in
				Section(group.name) {
					ForEach(group.envelopes.filter { !$0.hidden }, id: \.id) { Text($0.name).tag(String?.some($0.id)) }
				}
			}
		}
		.formPicker(upTo: limit)
	}
}

private struct SplitLines: View {
	let model: TransactionEditorModel

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			Text("Split")
				.font(.text(.heading, weight: .semibold))
			GroupedRows {
				ForEach(model.splits) { line in
					SplitLineRow(line: line, groups: model.envelopes, isDeposit: model.isDeposit, completion: model.tags) { model.removeSplitLine(line) }
					if line.id != model.splits.last?.id { Divider() }
				}
			}
		}
		.containerIdentifier("transaction.splits")
	}
}

private struct SplitLineRow: View {
	@Bindable var line: SplitLineEditor
	let groups: [EnvelopeGroup]
	let isDeposit: Bool
	let completion: TagCompletionModel
	let remove: () -> Void

	var body: some View {
		HStack(spacing: Spacing.s3) {
			if let transfer = line.transferName {
				Text(isDeposit ? "← From \(transfer)" : "→ To \(transfer)")
					.fontWeight(.medium)
					.lineLimit(1)
					.accessibilityIdentifier("transaction.line.transfer")
			}
			EnvelopeMenu(groups: groups, selection: $line.categoryID, limit: 200)
				.frame(width: 200, alignment: .leading)
			TagNotesField(text: $line.notes, prompt: "Notes", completion: completion, alignment: .left, identifier: "transaction.line.notes")
			AmountTextField(field: line.amount, takesFocus: false) { _ in }
				.frame(width: 110)
			Button(action: remove) { Image(systemName: "minus.circle") }
				.buttonStyle(.icon)
				.accessibilityLabel("Remove Line")
		}
		.padding(.horizontal, Spacing.s4)
		.frame(minHeight: Size.row)
	}
}
