import SwiftUI
import VeritasDesign
import VeritasKit

/// The conversation that sets a budget up (design/layouts.md §2). It fills the
/// window: the question on the left, and on the right a live preview of the
/// budget the answers are building. Below 1100 wide the preview hides and the
/// question centers.
struct OnboardingView: View {
	@Bindable var flow: OnboardingFlow
	let chooseZip: () -> Void
	/// The launch logo still covers the window.
	var isCovered = false
	/// Where the lockup draws, for the launch logo to land on.
	var lockupMoved: (CGRect) -> Void = { _ in }
	@State private var titleBarHeight: CGFloat = 0
	@State private var isWide = false
	@Environment(\.colorScheme) private var colorScheme

	var body: some View {
		SplitQuestion {
			questionPane
		} preview: {
			OnboardingPreviewPane(flow: flow, isCovered: isCovered)
		}
		.background(Color.surfaceWindow.ignoresSafeArea())
		.onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top } action: { titleBarHeight = $0 }
		.onGeometryChange(for: Bool.self) { $0.size.width >= OnboardingLayout.twoPaneMinimum } action: { isWide = $0 }
		.overlay(alignment: .topTrailing) {
			closeButton
				.environment(\.colorScheme, flow.step == .hello && isWide ? .dark : colorScheme)
				.padding(.top, titleBarHeight >= Size.control ? (titleBarHeight - Size.control) / 2 : Spacing.s4)
				.padding(.trailing, Spacing.s4)
				.ignoresSafeArea(edges: .top)
		}
		.environment(\.onboardingBack, OnboardingBack(isEnabled: flow.canGoBack) {
			Task { await flow.goBack() }
		})
		.navigationTitle("Veritas")
		.toolbar(removing: .title)
		.toolbar(.hidden, for: .windowToolbar)
		.frame(maxWidth: .infinity, maxHeight: .infinity)
		.containerIdentifier("onboarding.\(String(describing: flow.step))")
		.onChange(of: flow.step) { _, step in
			AccessibilityNotification.Announcement(Self.spokenTitle(step, source: flow.source)).post()
		}
	}

	private var questionPane: some View {
		VStack(spacing: 0) {
			StartHeader(
				progress: flow.step == .hello || flow.path.count == 1 ? nil : flow.progress,
				steps: flow.step == .lesson ? flow.lesson.progressSteps : nil,
				showsLockup: flow.step == .hello || flow.step == .source || flow.entry == .bringing,
				isCovered: isCovered,
				lockupMoved: lockupMoved
			)
			ZStack {
				stage
					.id(flow.step)
					.motionTransition(.fade)
			}
			.frame(maxWidth: .infinity, maxHeight: .infinity)
			.arrives(isCovered: isCovered)
			if let problem = flow.problem {
				ProblemNote(text: problem)
					.padding(.horizontal, Spacing.s7)
					.padding(.bottom, Spacing.s5)
					.accessibilityIdentifier("onboarding.problem")
			}
		}
	}

	private var closeButton: some View {
		CloseButton(action: flow.close)
			.disabled(flow.isBusy && flow.entry != .bringing)
	}

	static func spokenTitle(_ step: OnboardingFlow.Step, source: OnboardingFlow.Source) -> String {
		switch step {
		case .hello: OnboardingWords.Hello.title
		case .source: OnboardingWords.Source.title
		case .importFile: source == .ynab ? OnboardingWords.Import.ynabTitle : OnboardingWords.Import.title
		case .backups: OnboardingWords.Backups.title
		case .ready: OnboardingWords.Ready.title
		case .experience: OnboardingWords.Experience.title
		case .lesson: LessonWords.headline(.payday)
		case .basics: OnboardingWords.Basics.title
		case .income: OnboardingWords.Income.title
		case .paycheckSavings: OnboardingWords.PaycheckSavings.title
		case .accounts: OnboardingWords.Accounts.title
		case .envelopes: OnboardingWords.Envelopes.title
		case .bankFile: OnboardingWords.BankFile.title
		case .assign: OnboardingWords.Assign.title
		}
	}

	@ViewBuilder private var stage: some View {
		switch flow.step {
		case .hello: HelloStep(flow: flow, advance: advance)
		case .source: SourceStep(flow: flow, advance: advance)
		case .importFile: ImportStep(flow: flow, advance: advance, chooseZip: chooseZip)
		case .backups: BackupsStep(flow: flow, advance: advance)
		case .ready: ReadyStep(flow: flow, advance: advance)
		case .experience: ExperienceStep(flow: flow, advance: advance)
		case .lesson: LessonStep(flow: flow, advance: advance)
		case .basics: BasicsStep(flow: flow, advance: advance)
		case .income: IncomeStep(flow: flow, advance: advance)
		case .paycheckSavings: PaycheckSavingsStep(flow: flow, advance: advance)
		case .accounts: AccountsStep(flow: flow, advance: advance)
		case .envelopes: EnvelopesStep(flow: flow, advance: advance)
		case .bankFile: BankFileStep(flow: flow, advance: advance)
		case .assign: AssignStep(flow: flow, advance: advance)
		}
	}

	private func advance() {
		let shown = flow.step
		Task { await flow.advance(from: shown) }
	}
}

/// The × over onboarding and the lesson. Esc does the same.
struct CloseButton: View {
	let action: () -> Void

	var body: some View {
		Button(action: action) {
			Image(systemName: "xmark")
		}
		.buttonStyle(.secondary)
		.controlSize(.regular)
		.keyboardShortcut(.cancelAction)
		.help(OnboardingWords.Chrome.close)
		.accessibilityLabel(OnboardingWords.Chrome.close)
		.accessibilityIdentifier("onboarding.close")
	}
}
