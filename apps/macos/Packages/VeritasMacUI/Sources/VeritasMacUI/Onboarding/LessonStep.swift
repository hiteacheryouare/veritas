import SwiftUI
import VeritasDesign
import VeritasKit

/// The budgeting lesson as an onboarding step (design/layouts.md §20). The
/// board is in the preview pane, or above the words when that's hidden.
struct LessonStep: View {
	let flow: OnboardingFlow
	let advance: () -> Void
	@Environment(\.onboardingBack) private var leave

	var body: some View {
		LessonView(lesson: flow.lesson, isReplay: false, finish: advance)
			.environment(\.onboardingBack, back)
	}

	/// Back walks the story first, then leaves it for the question before.
	private var back: OnboardingBack? {
		flow.lesson.isFirstStep ? leave : OnboardingBack(isEnabled: true) { Task { await flow.lesson.back() } }
	}
}

/// One step of the story: what happened, where that leaves things, a choice,
/// what the choice did, and the idea to keep.
struct LessonView: View {
	let lesson: BudgetLesson
	let isReplay: Bool
	let finish: () -> Void
	@Environment(\.showsOnePane) private var showsOnePane
	@State private var isPointing = false

	private static let money = LessonBoardView.money
	/// What the choice did, scrolled into view in a short window.
	private static let outcomeAnchor = "outcome"

	var body: some View {
		VStack(spacing: 0) {
			if showsOnePane {
				LessonBoardView(lesson: lesson, isCompact: true)
					.padding(.horizontal, Spacing.s7)
					.padding(.top, Spacing.s4)
			}
			ScrollViewReader { proxy in
				words
					.onChange(of: lesson.choice) { _, choice in
						guard choice != nil else { return }
						Motion.perform(.fast) { proxy.scrollTo(Self.outcomeAnchor, anchor: .bottom) }
					}
			}
			.id(lesson.step)
			.motionTransition(.fade)
		}
		.motion(.fast, value: lesson.step)
		.onChange(of: lesson.step) { isPointing = false }
		.task { await lesson.begin() }
		.onChange(of: Moment(step: lesson.step, scene: lesson.scene)) { old, new in
			guard let spoken = Self.spoken(lesson, isNewStep: old.step != new.step) else { return }
			AccessibilityNotification.Announcement(spoken).post()
		}
	}

	private var words: some View {
		StepScroll {
			if lesson.isUnavailable {
				SaysLine(LessonWords.unavailable)
			} else if let start = lesson.start {
				StepHeading(title: LessonWords.headline(lesson.step), line: LessonWords.situation(lesson.step, start: start, money: Self.money))
				choices
				outcome
					.id(Self.outcomeAnchor)
			}
		} actions: {
			if lesson.isLastStep, let article = LearnArticle.zeroSumBudgeting {
				Link(LessonWords.readMore, destination: article)
					.buttonStyle(.ghost)
					.controlSize(.regular)
					.accessibilityIdentifier("onboarding.lesson.learn")
			} else if !lesson.isUnavailable {
				Button(LessonWords.skip, action: finish)
					.buttonStyle(.ghost)
					.controlSize(.regular)
					.accessibilityIdentifier("onboarding.lesson.skip")
			}
			Button(nextTitle, action: goOn)
				.primaryAction(takesReturn: !isPointing)
				.disabled(lesson.choice == nil && !lesson.isUnavailable)
				.accessibilityIdentifier("onboarding.continue")
		}
	}

	private var choices: some View {
		AnswerGroup(
			LessonWords.headline(lesson.step), answers: lesson.options, chosen: lesson.choice, columns: 1, asksToConfirm: true, isPointing: $isPointing,
			choose: { choice in Task { await lesson.pick(choice) } }
		) { choice, pick in
			AnswerTile(
				LessonWords.title(choice), line: LessonWords.line(choice), isSelected: lesson.choice == choice,
				identifier: "onboarding.lesson.choice.\(choice.rawValue)", height: OnboardingLayout.choiceHeight, action: pick
			)
		}
	}

	@ViewBuilder private var outcome: some View {
		if let choice = lesson.choice, let scene = lesson.scene {
			VStack(alignment: .leading, spacing: Spacing.s2) {
				Text(LessonWords.consequence(choice, scene: scene, money: Self.money))
					.foregroundStyle(.textPrimary)
					.accessibilityIdentifier("onboarding.lesson.consequence")
				Text(LessonWords.idea(lesson.step))
					.fontWeight(.semibold)
					.foregroundStyle(.textPrimary)
					.accessibilityIdentifier("onboarding.lesson.idea")
				if lesson.isLastStep {
					LookBack(choices: lesson.choices)
						.padding(.top, Spacing.s4)
				}
			}
			.font(.text(.body))
			.lineSpacing(Spacing.s0)
			.fixedSize(horizontal: false, vertical: true)
			.id(choice)
			.motionTransition(.fade)
		} else if lesson.step == .payday {
			Text(LessonWords.dragHint)
				.font(.text(.body))
				.foregroundStyle(.textSecondary)
				.fixedSize(horizontal: false, vertical: true)
		}
	}

	private var nextTitle: String {
		guard lesson.isLastStep || lesson.isUnavailable else { return LessonWords.next }
		return isReplay ? OnboardingWords.Chrome.close : OnboardingWords.Chrome.continue
	}

	private func goOn() {
		if lesson.isLastStep || lesson.isUnavailable { return finish() }
		Task { await lesson.next() }
	}

	private struct Moment: Equatable {
		let step: BudgetLesson.Step
		let scene: LessonScene?
	}

	/// What VoiceOver says when the story moves: the new step's words, then what the choice did if one is made.
	static func spoken(_ lesson: BudgetLesson, isNewStep: Bool) -> String? {
		guard let start = lesson.start else { return nil }
		let arrival = isNewStep ? [LessonWords.headline(lesson.step), LessonWords.situation(lesson.step, start: start, money: money)] : []
		let words = arrival + outcome(of: lesson)
		return words.isEmpty ? nil : words.map { $0.hasSuffix(".") ? $0 : "\($0)." }.joined(separator: " ")
	}

	private static func outcome(of lesson: BudgetLesson) -> [String] {
		guard let scene = lesson.scene, let choice = lesson.choice else { return [] }
		let figures = LessonEnvelope.allCases.filter(lesson.changed.contains).map { envelope in
			"\(LessonWords.name(envelope)) \(money.currency(scene.end.available(envelope)))"
		}
		return [LessonWords.consequence(choice, scene: scene, money: money)] + figures
	}
}

/// What the person chose along the way.
private struct LookBack: View {
	let choices: [BudgetLesson.Step: BudgetLesson.Choice]

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			Text(LessonWords.lookBackTitle)
				.font(.text(.caption, weight: .semibold))
				.foregroundStyle(.textSecondary)
			ForEach(BudgetLesson.Step.allCases.dropLast(), id: \.self) { step in
				if let choice = choices[step] {
					HStack(alignment: .firstTextBaseline, spacing: Spacing.s3) {
						Text(BudgetLesson.date(of: step), format: .dateTime.month(.abbreviated).day())
							.foregroundStyle(.textSecondary)
							.frame(width: Spacing.s7, alignment: .leading)
						Text(LessonWords.title(choice))
							.foregroundStyle(.textPrimary)
					}
				}
			}
		}
		.accessibilityElement(children: .combine)
		.accessibilityIdentifier("onboarding.lesson.lookBack")
	}
}
