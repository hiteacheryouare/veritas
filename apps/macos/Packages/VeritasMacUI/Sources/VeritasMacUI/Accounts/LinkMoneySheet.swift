import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// Mark as Move Money, when the money comes into the budget: both rows and where it's from (LN-17).
struct LinkMoneySheet: View {
	let model: LinkMoneyModel
	@State private var isConfirming = false
	@State private var press = SavePress()
	@Environment(\.dismissTakeover) private var dismiss

	var body: some View {
		TakeoverDialog("Mark as move money") {
			VStack(alignment: .leading, spacing: Spacing.s4) {
				GroupedRows {
					LabeledRow("From") { Text(model.from.accountName) }
					Divider()
					LabeledRow("To") { Text(model.to.accountName) }
					Divider()
					LabeledRow("Amount") {
						VStack(alignment: .trailing, spacing: Spacing.s0) {
							Text(model.format.amount(model.to.amount)).font(.figures(.body))
							Text(BillWords.day(model.to.date))
								.font(.text(.caption))
								.foregroundStyle(.textSecondary)
						}
						.padding(.vertical, Spacing.s1)
						.accessibilityElement(children: .combine)
					}
				}
				if let failure = model.failure {
					LoadFailureView(failure: failure, place: .card, identifier: "linkMoney.failure") { await model.load() }
				} else {
					TransferPurposeSection(purpose: model.purpose)
				}
				if let problem = model.problem {
					ProblemNote(text: problem)
						.accessibilityIdentifier("linkMoney.problem")
						.revealsInDialog("linkMoney.problem")
				}
			}
		} footer: {
			Button("Cancel", role: .cancel) { dismiss() }
				.buttonStyle(.secondary)
			SaveButton(VeritasCommands.markAsMoveMoney, press: press) {
				if NSEvent.isRepeatClick() || press.isBusy { return }
				if model.purpose.confirmation != nil { isConfirming = true } else { save() }
			}
			.buttonStyle(.primary)
			.keyboardShortcut(.defaultAction)
			.disabled(!model.canSave)
			.accessibilityIdentifier("linkMoney.save")
		}
		.purposeConfirmation(model.purpose.confirmation, isPresented: $isConfirming) { save() }
		.readsBeforeSaving(model.purpose.linesToRead, $press)
		.task { await model.load() }
		.containerIdentifier("sheet.linkMoney")
	}

	private func save() {
		$press.save(VeritasCommands.markAsMoveMoney, lines: { model.purpose.linesToRead }, why: { model.problem }, by: { await model.save(having: $0) }) { _ in dismiss() }
	}
}
