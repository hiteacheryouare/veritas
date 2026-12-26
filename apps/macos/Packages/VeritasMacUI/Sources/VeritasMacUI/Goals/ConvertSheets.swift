import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// GOAL-11: an envelope's right-click "Turn into Goal". The core fills in the
/// target and date and says when it can't be done.
struct TurnIntoGoalSheet: View {
	@Bindable var model: TurnIntoGoalModel
	let name: String
	@Environment(\.dismissTakeover) private var dismiss

	var body: some View {
		TakeoverDialog("Turn \(name) into a goal") {
			if let offer = model.offer {
				if let refusal = offer.refusal {
					Text(refusal).fixedSize(horizontal: false, vertical: true)
				} else {
					form(offer)
				}
			} else if let failure = model.failure {
				LoadFailureView(failure: failure, place: .card) { await model.load() }
			} else {
				ScreenState(kind: .loading)
					.frame(height: 120)
			}
		} footer: {
			Button("Cancel", role: .cancel) { dismiss() }
				.buttonStyle(.secondary)
			Button("Turn into Goal") {
				Task { if await model.create() { dismiss() } }
			}
			.buttonStyle(.primary)
			.keyboardShortcut(.defaultAction)
			.disabled(!model.canCreate)
			.accessibilityIdentifier("turnIntoGoal.create")
		}
		.task { await model.load() }
		.tracksUnsavedEdits([model.target.text, model.hasDate, model.date, model.consentShowGoalsGroup, model.writesNoteInActual], isReady: model.offer != nil)
		.containerIdentifier("sheet.turnIntoGoal")
	}

	private func form(_ offer: GoalOffer) -> some View {
		VStack(alignment: .leading, spacing: Spacing.s3) {
			GroupedRows {
				LabeledRow("Target") {
					AmountTextField(field: model.target, takesFocus: true) { _ in }
						.frame(width: 140, height: Size.control)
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
					Text("Other targets in this envelope's settings and note")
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
					Text("While it's a goal, money moved from this envelope to off-budget accounts counts as Expenses, and that came to \(model.format.currency(offer.movedOffBudget)) over the last 12 months.")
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
				Text("We'll add a Goals group after your other groups.").foregroundStyle(.textSecondary)
			}
			if offer.hiddenGoalsGroup != nil {
				Toggle("Show the Goals group again", isOn: $model.consentShowGoalsGroup)
					.toggleStyle(.checkbox).veritasToggle()
					.accessibilityIdentifier("turnIntoGoal.showGoalsGroup")
			}
			if !offer.targetInActual {
				Toggle("Also show this target in Actual", isOn: $model.writesNoteInActual)
					.toggleStyle(.checkbox).veritasToggle()
					.accessibilityIdentifier("turnIntoGoal.noteInActual")
			}
		}
	}
}

/// GOAL-12.4: what turning a goal back into an envelope removes and keeps.
struct TurnIntoEnvelopeSheet: View {
	@Bindable var model: TurnIntoEnvelopeModel
	let name: String
	@Environment(\.dismissTakeover) private var dismiss

	var body: some View {
		TakeoverDialog("Turn \(name) into an envelope") {
			VStack(alignment: .leading, spacing: Spacing.s4) {
			if let offer = model.offer {
				if let refusal = offer.refusal {
					Text(refusal).fixedSize(horizontal: false, vertical: true)
				} else {
					lines(offer)
				}
			} else if let failure = model.failure {
				LoadFailureView(failure: failure, place: .card) { await model.load() }
			} else {
				ScreenState(kind: .loading)
					.frame(height: 120)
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
			}
		} footer: {
			Button("Cancel", role: .cancel) { dismiss() }
				.buttonStyle(.secondary)
			Button("Turn into Envelope") {
				Task { if await model.confirm() { dismiss() } }
			}
			.buttonStyle(.primary)
			.keyboardShortcut(.defaultAction)
			.disabled(!model.canConfirm)
			.accessibilityIdentifier("turnIntoEnvelope.confirm")
		}
		.task { await model.load() }
		.tracksUnsavedEdits([model.groupID], isReady: model.offer != nil)
		.containerIdentifier("sheet.turnIntoEnvelope")
	}

	private func lines(_ offer: EnvelopeOffer) -> some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			ForEach(Self.lines(offer, target: model.format.currency(offer.target)), id: \.self) { Text($0) }
		}
		.fixedSize(horizontal: false, vertical: true)
	}

	/// GOAL-12.4's lines, joined so the confirm reads as two sentences at most.
	static func lines(_ offer: EnvelopeOffer, target: String) -> [String] {
		let first = offer.groupName.map {
			"\(offer.name) moves back to \($0) as an envelope, without its \(target) target or its monthly suggestion."
		} ?? "\(offer.name) stops being a goal and loses its \(target) target and its monthly suggestion."
		var rest: [String] = []
		if let year = offer.reachedYear {
			rest.append("Wrapped no longer counts it as reached in \(String(year))")
		}
		if offer.noteRemoved {
			rest.append("its note loses the #goal line")
		} else if offer.noteStays {
			rest.append("its note keeps the #goal line")
		}
		guard !rest.isEmpty else { return [first] }
		let second = rest.joined(separator: ", and ")
		return [first, second.prefix(1).uppercased() + second.dropFirst() + "."]
	}
}
