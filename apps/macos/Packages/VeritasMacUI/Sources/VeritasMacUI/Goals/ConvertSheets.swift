import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// GOAL-11: an envelope's right-click "Turn into Goal". The core fills in the
/// target and date and says when it can't be done.
struct TurnIntoGoalSheet: View {
	@Bindable var model: TurnIntoGoalModel
	let name: String
	@Environment(\.dismiss) private var dismiss

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s4) {
			Text("Turn \(name) into a Goal")
				.font(.text(.title, weight: .semibold))
			if let offer = model.offer {
				if let refusal = offer.refusal {
					Text(refusal).fixedSize(horizontal: false, vertical: true)
				} else {
					form(offer)
				}
			} else {
				ProgressView().frame(maxWidth: .infinity)
			}
			HStack {
				Spacer()
				Button("Cancel", role: .cancel) { dismiss() }
					.buttonStyle(.secondary)
					.keyboardShortcut(.cancelAction)
				Button("Turn into Goal") {
					Task { if await model.create() { dismiss() } }
				}
				.buttonStyle(.primary)
				.keyboardShortcut(.defaultAction)
				.disabled(!model.canCreate)
				.accessibilityIdentifier("turnIntoGoal.create")
			}
		}
		.padding(Spacing.s5)
		.frame(width: 500)
		.task { await model.load() }
		.containerIdentifier("sheet.turnIntoGoal")
	}

	private func form(_ offer: GoalOffer) -> some View {
		VStack(alignment: .leading, spacing: Spacing.s3) {
			GroupedRows {
				LabeledRow("Target") {
					AmountTextField(field: model.target, takesFocus: true) { _ in }
						.frame(width: 140, height: 26)
						.accessibilityIdentifier("turnIntoGoal.target")
				}
				Divider().padding(.leading, Spacing.s4)
				LabeledRow("Target date") {
					HStack {
						Toggle("Target date", isOn: $model.hasDate).labelsHidden()
						DatePicker("Target date", selection: $model.date, displayedComponents: .date)
							.veritasDatePicker()
							.labelsHidden()
							.disabled(!model.hasDate)
					}
				}
			}
			if let problem = model.target.problem ?? model.problem {
				ProblemNote(text: problem)
			}
			if !offer.otherSources.isEmpty {
				VStack(alignment: .leading, spacing: Spacing.s1) {
					Text("Other sources in this envelope's settings and note")
						.font(.text(.caption))
						.foregroundStyle(.textSecondary)
					ForEach(Array(offer.otherSources.enumerated()), id: \.offset) { _, source in
						Text("\(source.words): \(model.format.currency(source.amount))\(source.date.map { " by \(UpgradeWords.day($0))" } ?? "")")
					}
				}
			}
			VStack(alignment: .leading, spacing: Spacing.s1) {
				Text("Holds \(model.format.currency(offer.available)) now.")
				if offer.movedOffBudget != 0 {
					Text("Money moved from this envelope to off-budget accounts (\(model.format.currency(offer.movedOffBudget)) in the last 12 months) counts as Expenses while it is a Goal.")
						.foregroundStyle(.textSecondary)
				}
				if let preview = offer.preview {
					ForEach(UpgradeWords.goalLines(preview, format: model.format), id: \.self) { line in
						Text(line)
					}
				}
			}
			.fixedSize(horizontal: false, vertical: true)
			if offer.makesGoalsGroup {
				Text("A Goals group is added after the others.").foregroundStyle(.textSecondary)
			}
			if offer.hiddenGoalsGroup != nil {
				Toggle("Show the Goals group again", isOn: $model.consentShowGoalsGroup)
					.toggleStyle(.checkbox)
					.accessibilityIdentifier("turnIntoGoal.showGoalsGroup")
			}
			if !offer.targetInActual {
				Toggle("Keep this target in exports", isOn: $model.writesNoteInActual)
					.toggleStyle(.checkbox)
					.accessibilityIdentifier("turnIntoGoal.noteInActual")
			}
		}
	}
}

/// GOAL-12.4: what turning a goal back into an envelope removes and keeps.
struct TurnIntoEnvelopeSheet: View {
	@Bindable var model: TurnIntoEnvelopeModel
	let name: String
	@Environment(\.dismiss) private var dismiss

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s4) {
			Text("Turn \(name) into an Envelope")
				.font(.text(.title, weight: .semibold))
			if let offer = model.offer {
				if let refusal = offer.refusal {
					Text(refusal).fixedSize(horizontal: false, vertical: true)
				} else {
					lines(offer)
				}
			} else {
				ProgressView().frame(maxWidth: .infinity)
			}
			if let message = model.chooseGroupMessage {
				Text(message).fixedSize(horizontal: false, vertical: true)
				Picker("Group", selection: $model.groupID) {
					Text("Choose a group").tag(String?.none)
					ForEach(model.groups, id: \.id) { group in Text(group.name).tag(String?.some(group.id)) }
				}
				.accessibilityIdentifier("turnIntoEnvelope.chooseGroup")
			}
			if let problem = model.problem {
				ProblemNote(text: problem)
			}
			HStack {
				Spacer()
				Button("Cancel", role: .cancel) { dismiss() }
					.buttonStyle(.secondary)
					.keyboardShortcut(.cancelAction)
				Button("Turn into Envelope") {
					Task { if await model.confirm() { dismiss() } }
				}
				.buttonStyle(.primary)
				.keyboardShortcut(.defaultAction)
				.disabled(!model.canConfirm)
				.accessibilityIdentifier("turnIntoEnvelope.confirm")
			}
		}
		.padding(Spacing.s5)
		.frame(width: 460)
		.task { await model.load() }
		.containerIdentifier("sheet.turnIntoEnvelope")
	}

	private func lines(_ offer: EnvelopeOffer) -> some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			Text("\(offer.name) stops being a Goal. Its target of \(model.format.currency(offer.target)) and its monthly suggestion are removed.")
			if let group = offer.groupName {
				Text("It moves back to \(group).")
			}
			if let year = offer.reachedYear {
				Text("Wrapped no longer counts it as reached in \(String(year)).")
			}
			if offer.noteRemoved {
				Text("The #goal line is removed from its note.")
			} else if offer.noteStays {
				Text("The #goal line stays in its note.")
			}
		}
		.fixedSize(horizontal: false, vertical: true)
	}
}
