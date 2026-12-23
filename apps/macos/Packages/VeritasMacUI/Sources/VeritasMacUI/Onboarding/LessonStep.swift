import SwiftUI
import VeritasDesign
import VeritasKit

/// The sample paycheck: drag it into envelopes until To Budget is $0. It
/// only ever reads the lesson's own made-up figures, never a budget.
struct LessonStep: View {
	let flow: OnboardingFlow
	let advance: () -> Void
	var showsBoard = true
	@AppStorage(ToBudgetCelebration.storageKey) private var celebrates = true

	private var lesson: PaycheckLesson { flow.lesson }

	var body: some View {
		LessonView(lesson: lesson, celebrates: celebrates, isReplay: false, showsBoard: showsBoard, finish: advance)
	}
}

/// The lesson's words and buttons. Beside the two-pane onboarding the board
/// sits in the preview pane; everywhere else it sits under the words.
struct LessonView: View {
	let lesson: PaycheckLesson
	let celebrates: Bool
	let isReplay: Bool
	var showsBoard = true
	let finish: () -> Void

	var body: some View {
		StepScroll {
			StepHeading(title: lesson.isComplete ? OnboardingWords.Lesson.doneTitle : OnboardingWords.Lesson.title, line: lesson.isComplete ? OnboardingWords.Lesson.doneLine : OnboardingWords.Lesson.line)
			if lesson.isComplete {
				SaysLine(OnboardingWords.Lesson.overspendLine)
			}
			if showsBoard {
				LessonBoard(lesson: lesson, celebrates: celebrates)
			}
		} actions: {
			if lesson.isComplete, let url = LearnArticle.zeroSumBudgeting {
				Link(LearnArticle.linkTitle, destination: url)
					.buttonStyle(.accentLink)
					.accessibilityIdentifier("onboarding.lesson.learn")
			}
			Button(buttonTitle, action: finish)
				.primaryAction()
				.accessibilityIdentifier("onboarding.continue")
		}
	}

	private var buttonTitle: String {
		if isReplay { return lesson.isComplete ? OnboardingWords.Chrome.close : OnboardingWords.Lesson.skip }
		return lesson.isComplete ? OnboardingWords.Lesson.next : OnboardingWords.Lesson.skip
	}
}

/// The sample paycheck and its envelopes, with the note that follows each drop.
struct LessonBoard: View {
	let lesson: PaycheckLesson
	let celebrates: Bool
	@State private var note: String?
	@State private var targeted: String?
	private let format = MoneyFormat(locale: Locale(identifier: "en_US"))

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s5) {
			paycheckCard
			LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: Spacing.s3)], spacing: Spacing.s3) {
				ForEach(lesson.envelopes) { envelope in
					envelopeTile(envelope)
				}
			}
			Text(lesson.isComplete ? "" : note ?? "")
				.font(.text(.body))
				.foregroundStyle(.textSecondary)
				.frame(minHeight: 20, alignment: .leading)
				.accessibilityIdentifier("onboarding.lesson.note")
			Text(OnboardingWords.Lesson.sample)
				.font(.text(.caption))
				.foregroundStyle(.textTertiary)
		}
		.overlay { ConfettiBurstView(trigger: celebrates ? lesson.completions : 0, originY: 120) }
		.onChange(of: lesson.lastPlaced) { _, placed in
			guard let placed else { return }
			if lesson.isComplete {
				note = nil
				AccessibilityNotification.Announcement("\(OnboardingWords.Lesson.doneTitle) \(ToBudgetWords.allAssigned)").post()
			} else {
				note = OnboardingWords.Lesson.note(placedInto: placed) ?? (lesson.envelopesLeft == 1 ? OnboardingWords.Lesson.oneLeft : nil)
				AccessibilityNotification.Announcement("\(note ?? "") \(OnboardingWords.Lesson.toBudget) \(format.currency(lesson.toBudget))").post()
			}
		}
	}

	private var paycheckCard: some View {
		let done = lesson.isComplete
		return ZStack {
			RoundedRectangle(cornerRadius: Radius.panel).fill(done ? Color.toBudgetDone : Color.accentFill)
			HStack(spacing: Spacing.s4) {
				VStack(alignment: .leading, spacing: Spacing.s1) {
					Text(OnboardingWords.Lesson.toBudget)
						.font(.text(.heading, weight: .semibold))
					if done {
						HStack(spacing: Spacing.s3) {
							CheckPop(size: 40, symbol: 22, fill: Color.textOnToBudgetDone, mark: .toBudgetDone)
							Text(ToBudgetWords.allAssigned)
								.font(.text(.display, weight: .bold))
								.motionTransition(.fade)
						}
					} else {
						Text(format.currency(lesson.toBudget))
							.font(.figures(.display, weight: .bold))
							.valueChange(lesson.toBudget)
							.motionTransition(.fade)
					}
				}
				Spacer(minLength: Spacing.s4)
				if !done {
					coin
				}
			}
			.foregroundStyle(done ? Color.textOnToBudgetDone : Color.textOnAccent)
			.padding(Spacing.s5)
		}
		.fixedSize(horizontal: false, vertical: true)
		.motion(.sheet, value: done)
		.accessibilityElement(children: .contain)
		.accessibilityLabel("\(OnboardingWords.Lesson.toBudget) \(format.currency(lesson.toBudget))")
		.accessibilityIdentifier("onboarding.lesson.toBudget")
	}

	private var coin: some View {
		PaycheckCoin(amount: format.wholeCurrency(lesson.toBudget))
			.shadow(color: .shadow, radius: 8, y: 3)
			.draggable(LessonDrag.paycheck) {
				PaycheckCoin(amount: format.wholeCurrency(lesson.toBudget))
			}
			.accessibilityLabel("Paycheck, \(format.currency(lesson.toBudget))")
			.accessibilityHint("Drag onto an envelope, or click an envelope")
			.accessibilityIdentifier("onboarding.lesson.paycheck")
	}

	private func envelopeTile(_ envelope: PaycheckLesson.Envelope) -> some View {
		let accepting = lesson.isAccepting(envelope.id)
		return Button {
			place(envelope)
		} label: {
			VStack(alignment: .leading, spacing: Spacing.s2) {
				Text(envelope.name)
					.font(.text(.heading, weight: .semibold))
				DrainFill(isFull: envelope.isFull)
				Text(amountLine(envelope))
					.font(.figures(.body, weight: envelope.isFull ? .semibold : .medium))
					.foregroundStyle(envelope.isFull ? Color.moneyAvailable : Color.textSecondary)
			}
			.frame(maxWidth: .infinity, alignment: .leading)
			.padding(Spacing.s3)
			.background(.surfaceGrouped, in: .rect(cornerRadius: Radius.section))
			.overlay {
				RoundedRectangle(cornerRadius: Radius.section)
					.strokeBorder(targeted == envelope.id && accepting ? Color.accent : Color.edgeGrouped, lineWidth: targeted == envelope.id && accepting ? 2 : 1)
			}
			.contentShape(.rect(cornerRadius: Radius.section))
			.motion(.fast, value: targeted)
		}
		.buttonStyle(.plain)
		.dropDestination(for: String.self) { items, _ in
			guard items.contains(LessonDrag.paycheck) else { return false }
			return place(envelope)
		} isTargeted: { isOver in
			targeted = isOver ? envelope.id : (targeted == envelope.id ? nil : targeted)
		}
		.accessibilityLabel("\(envelope.name), \(amountLine(envelope))")
		.accessibilityIdentifier("onboarding.lesson.envelope.\(envelope.id)")
	}

	@discardableResult
	private func place(_ envelope: PaycheckLesson.Envelope) -> Bool {
		if lesson.place(into: envelope.id) { return true }
		if envelope.need == nil, lesson.holdsOpenEnvelope { note = OnboardingWords.Lesson.openEnvelopeNote }
		return false
	}

	private func amountLine(_ envelope: PaycheckLesson.Envelope) -> String {
		if envelope.isFull { return format.wholeCurrency(envelope.filled) }
		return envelope.need.map { OnboardingWords.Lesson.need(format.wholeCurrency($0)) } ?? OnboardingWords.Lesson.leftover
	}
}

private enum LessonDrag {
	static let paycheck = "veritas.lesson.paycheck"
}

private struct DrainFill: View {
	let isFull: Bool

	var body: some View {
		Capsule()
			.fill(Color.surfaceControl)
			.frame(height: Size.bar)
			.overlay(alignment: .leading) {
				GeometryReader { proxy in
					Capsule()
						.fill(Color.moneyAvailableFill)
						.frame(width: isFull ? proxy.size.width : 0)
						.motion(.fast, value: isFull)
				}
			}
			.accessibilityHidden(true)
	}
}

/// The To Budget card's pairing turned over: its on-fill as the coin and its
/// fill as the figures, so the coin reads at the card's own contrast in every accent.
struct PaycheckCoin: View {
	let amount: String

	var body: some View {
		Text(amount)
			.font(.figures(.heading, weight: .bold))
			.padding(.horizontal, Spacing.s4)
			.frame(height: Size.control + Spacing.s2)
			.foregroundStyle(Color.accentFill)
			.background(Color.textOnAccent, in: .capsule)
	}
}
