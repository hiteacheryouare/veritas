import SwiftUI
import VeritasDesign
import VeritasKit

/// Help, Replay the Budgeting Lesson: the same story over the window, in onboarding's frame.
struct LessonReplayView: View {
	let lesson: BudgetLesson
	let close: () -> Void

	var body: some View {
		SplitQuestion {
			VStack(spacing: 0) {
				StartHeader(progress: 1, steps: lesson.progressSteps, showsLockup: false)
				LessonView(lesson: lesson, isReplay: true, finish: close)
			}
		} preview: {
			LessonBoardView(lesson: lesson)
				.previewInset()
		}
		.background(Color.surfaceWindow.ignoresSafeArea())
		.closes(action: close)
		.environment(\.onboardingBack, OnboardingBack(isEnabled: !lesson.isFirstStep) { Task { await lesson.back() } })
		.navigationTitle("Veritas")
		.toolbar(removing: .title)
		.toolbar(.hidden, for: .windowToolbar)
		.containerIdentifier("onboarding.lessonReplay")
	}
}

extension BudgetLesson {
	var progressSteps: StartHeader.Steps { StartHeader.Steps(done: step.rawValue + 1, count: Step.allCases.count) }
}
