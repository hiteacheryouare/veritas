import SwiftUI
import VeritasDesign
import VeritasKit

/// The first real assignment, against the budget just made. Amounts go through
/// the core; To Budget is the core's figure, and the celebration waits for it to say $0.
struct AssignStep: View {
	let flow: OnboardingFlow
	let advance: () -> Void
	@AppStorage(ToBudgetCelebration.storageKey) private var celebrates = true

	var body: some View {
		if let assign = flow.assign {
			AssignContent(assign: assign, flow: flow, celebrates: celebrates, advance: advance)
		} else {
			ScreenState(kind: .loading)
		}
	}
}

private struct AssignContent: View {
	let assign: AssignModel
	let flow: OnboardingFlow
	let celebrates: Bool
	let advance: () -> Void
	@State private var weaving: Date?

	private var monthName: String {
		assign.month.date()?.formatted(.dateTime.month(.wide)) ?? ""
	}

	private var line: String {
		if assign.isAllAssigned { return OnboardingWords.Assign.nextPaycheck }
		return assign.isOver ? OnboardingWords.Assign.overLine : OnboardingWords.Assign.line(zero: assign.format.currency(0))
	}

	var body: some View {
		StepScroll {
			StepHeading(title: assign.isAllAssigned ? OnboardingWords.Assign.assigned(monthName) : OnboardingWords.Assign.title, line: line)
			if let failure = assign.failure {
				LoadFailureView(failure: failure, place: .card, identifier: "onboarding.assign.failure") { await assign.load() }
			} else if assign.sheet == nil {
				ScreenState(kind: .loading)
			} else {
				card
				GroupedRows {
					ForEach(assign.rows) { row in
						AssignRow(assign: assign, rowID: row.id)
						if row.id != assign.rows.last?.id {
							Divider().padding(.leading, Spacing.s4)
						}
					}
				}
			}
		} actions: {
			if flow.entry != .finishSetup, !assign.isAllAssigned {
				Button(OnboardingWords.Assign.later) { Task { await flow.skipAssignment() } }
					.secondaryAction()
					.accessibilityIdentifier("onboarding.later")
			}
			Button(OnboardingWords.Assign.open, action: advance)
				.primaryAction()
				.accessibilityIdentifier("onboarding.continue")
		}
		.onChange(of: assign.completions) {
			if celebrates { weaving = .now }
		}
	}

	private var card: some View {
		let done = assign.isAllAssigned
		let over = assign.isOver
		let ink = done ? Color.textOnToBudgetDone : Color.textOnAccent
		return ZStack {
			RoundedRectangle(cornerRadius: Radius.panel)
				.fill(over ? Color.toBudgetOver : done ? Color.toBudgetDone : Color.accentFill)
			VStack(alignment: .leading, spacing: Spacing.s4) {
				VStack(alignment: .leading, spacing: Spacing.s1) {
					Text(ToBudgetWords.label(over ? .overbudgeted : .positive))
						.font(.text(.heading, weight: .semibold))
					if done {
						HStack(spacing: Spacing.s3) {
							PlayedOnce(from: weaving, length: WovenCheck.length) {
								WovenCheck(size: Size.wovenCheck, ink: .textOnToBudgetDone, time: $0)
							}
							Text(ToBudgetWords.allAssigned)
								.font(.text(.display, weight: .bold))
						}
						.motionTransition(.fade)
					} else {
						Text(assign.format.currency(assign.toBudget))
							.font(.figures(.display, weight: .bold))
							.valueChange(assign.toBudget)
							.motionTransition(.fade)
					}
				}
				if !done, assign.toBudget > 0, let target = assign.restTarget {
					Button(OnboardingWords.Assign.fillRest(into: target.name)) {
						Task { await assign.putRest(into: target.id) }
					}
					.buttonStyle(.plain)
					.font(.text(.heading, weight: .medium))
					.padding(.horizontal, Spacing.s4)
					.frame(height: Size.control + 4)
					.background(Color.textOnAccent.opacity(0.2), in: .rect(cornerRadius: Radius.control))
					.accessibilityIdentifier("onboarding.assign.rest")
				}
			}
			.frame(maxWidth: .infinity, alignment: .leading)
			.foregroundStyle(ink)
			.padding(Spacing.s5)
		}
		.fixedSize(horizontal: false, vertical: true)
		.motion(.sheet, value: done)
		.accessibilityElement(children: .contain)
		.accessibilityLabel("\(ToBudgetWords.label(assign.isOver ? .overbudgeted : .positive)) \(assign.format.currency(assign.toBudget))")
		.accessibilityIdentifier("onboarding.assign.toBudget")
	}
}

private struct AssignRow: View {
	let assign: AssignModel
	let rowID: String
	@FocusState private var isFocused: Bool

	private var row: AssignModel.Row? { assign.rows.first { $0.id == rowID } }

	var body: some View {
		if let row {
			VStack(alignment: .leading, spacing: Spacing.s1) {
				HStack(spacing: Spacing.s3) {
					VStack(alignment: .leading, spacing: 0) {
						Text(row.name)
							.font(.text(.body))
						Text(row.groupName)
							.font(.text(.caption))
							.foregroundStyle(.textTertiary)
					}
					Spacer(minLength: Spacing.s3)
					TextField("Amount", text: Binding(get: { row.text }, set: { assign.edit(rowID, text: $0) }))
						.veritasField()
						.font(.figures(.body))
						.multilineTextAlignment(.trailing)
						.frame(width: 130)
						.focused($isFocused)
						.onSubmit { Task { await assign.commit(rowID) } }
						.onChange(of: isFocused) { _, focused in
							if !focused { Task { await assign.commit(rowID) } }
						}
						.accessibilityLabel("Assign to \(row.name)")
						.accessibilityIdentifier("onboarding.assign.\(row.name)")
				}
				if let problem = row.problem {
					ProblemNote(text: problem)
				}
			}
			.padding(.horizontal, Spacing.s4)
			.padding(.vertical, Spacing.s2)
		}
	}
}
