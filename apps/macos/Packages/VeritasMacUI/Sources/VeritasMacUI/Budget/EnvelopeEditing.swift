import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// A name for a new or renamed envelope or group.
struct NamePrompt: View {
	let title: String
	let action: String
	let commit: (String) async -> Bool
	let close: () -> Void
	@State private var name: String
	@State private var isSaving = false

	init(title: String, action: String, name: String = "", close: @escaping () -> Void, commit: @escaping (String) async -> Bool) {
		self.title = title
		self.action = action
		self.close = close
		self.commit = commit
		_name = State(initialValue: name)
	}

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s3) {
			Text(title)
				.font(.text(.heading, weight: .semibold))
			TextField("Name", text: $name)
				.veritasField()
				.frame(width: 240)
				.onSubmit(save)
				.accessibilityIdentifier("namePrompt.name")
			HStack {
				Spacer()
				Button("Cancel", role: .cancel, action: close)
					.buttonStyle(.secondary)
					.keyboardShortcut(.cancelAction)
				BusyButton(action, isBusy: isSaving, action: save)
					.buttonStyle(.primary)
					.keyboardShortcut(.defaultAction)
					.disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
					.accessibilityIdentifier("namePrompt.save")
			}
		}
		.padding(Spacing.s4)
		.containerIdentifier("popover.name")
	}

	private func save() {
		let trimmed = name.trimmingCharacters(in: .whitespaces)
		guard !trimmed.isEmpty, !isSaving else { return }
		isSaving = true
		Task {
			if await commit(trimmed) { close() } else { isSaving = false }
		}
	}
}

/// R-BUD-5's explicit confirmation: deleting an envelope with history moves
/// that history to another envelope, which Actual can't take back.
struct DeleteMovingHistorySheet: View {
	@State private var model: DeleteMovingModel
	let transactions: UInt64
	let budgetedMonths: UInt64
	@State private var understood = false
	@State private var closedWarning: String?
	@State private var press = SavePress()
	@Environment(\.dismissTakeover) private var dismiss

	init(model: DeleteMovingModel, transactions: UInt64, budgetedMonths: UInt64) {
		_model = State(initialValue: model)
		self.transactions = transactions
		self.budgetedMonths = budgetedMonths
	}

	private var envelope: EnvelopeRow { model.envelope }

	var body: some View {
		TakeoverDialog("Delete \(envelope.name) and move its history?") {
			VStack(alignment: .leading, spacing: Spacing.s4) {
			Text("Its \(Self.count(transactions, "transaction")) and its budget in \(Self.count(budgetedMonths, "month")) move to the envelope you choose.")
				.fixedSize(horizontal: false, vertical: true)
			GroupedRows {
				LabeledRow("Move to") {
					Picker("Move to", selection: $model.destination) {
						Text("Choose an envelope").tag(String?.none)
						ForEach(model.destinations, id: \.id) { row in
							Text(row.name).tag(String?.some(row.id))
						}
					}
					.formPicker(upTo: 240)
					.help(model.destinations.first { $0.id == model.destination }?.name ?? "")
					.accessibilityIdentifier("deleteMoving.destination")
				}
			}
			if let warning = model.taxWarning, warning != closedWarning {
				Notice(.warning, warning) { closedWarning = warning }
					.accessibilityIdentifier("deleteMoving.taxWarning")
					.revealsInDialog("deleteMoving.taxWarning")
			}
			Toggle("Delete \(envelope.name) for good", isOn: $understood)
				.toggleStyle(.checkbox).veritasToggle()
				.accessibilityIdentifier("deleteMoving.understood")
			}
		} footer: {
			Button("Cancel", role: .cancel) { dismiss() }
				.buttonStyle(.secondary)
			SaveButton("Delete and Move History", role: .destructive, press: press) {
				$press.save("Delete and Move History", lines: { model.linesToRead }, by: { await model.delete(having: $0) }) { _ in dismiss() }
			}
			.buttonStyle(.destructiveProminent)
			.disabled(model.destination == nil || !understood)
			.accessibilityIdentifier("deleteMoving.delete")
		}
		.tracksUnsavedEdits([model.destination, understood])
		.containerIdentifier("sheet.deleteMoving")
		.readsBeforeSaving(model.linesToRead, $press)
		.task(id: model.destination) { await model.refresh() }
	}

	static func count(_ value: UInt64, _ noun: String) -> String {
		"\(value) \(noun)\(value == 1 ? "" : "s")"
	}
}

/// What dragging carries: an envelope or a group, by id.
enum BudgetDrag {
	static func envelope(_ id: String) -> String { "envelope:\(id)" }
	static func group(_ id: String) -> String { "group:\(id)" }

	static func parse(_ item: String) -> (isGroup: Bool, id: String)? {
		if item.hasPrefix("envelope:") { return (false, String(item.dropFirst(9))) }
		if item.hasPrefix("group:") { return (true, String(item.dropFirst(6))) }
		return nil
	}
}
