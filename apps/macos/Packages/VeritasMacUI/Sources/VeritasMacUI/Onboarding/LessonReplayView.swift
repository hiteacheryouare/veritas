import SwiftUI
import VeritasDesign
import VeritasKit

/// Help, Replay the budgeting lesson: the sample paycheck again over the window.
struct LessonReplayView: View {
	let lesson: PaycheckLesson
	let close: () -> Void
	@AppStorage(ToBudgetCelebration.storageKey) private var celebrates = true

	var body: some View {
		VStack(spacing: 0) {
			HStack {
				Spacer()
				Button(OnboardingWords.Chrome.close, action: close)
					.buttonStyle(.ghost)
					.foregroundStyle(.textSecondary)
					.keyboardShortcut(.cancelAction)
					.accessibilityIdentifier("onboarding.close")
			}
			.font(.text(.body))
			.padding(.horizontal, Spacing.s5)
			.padding(.top, Spacing.s4)
			LessonView(lesson: lesson, celebrates: celebrates, isReplay: true, finish: close)
				.frame(maxWidth: OnboardingLayout.narrowColumn)
		}
		.frame(maxWidth: .infinity, maxHeight: .infinity)
		.background(.surfaceWindow)
		.navigationTitle("Veritas")
		.toolbar(removing: .title)
		.containerIdentifier("onboarding.lessonReplay")
	}
}
