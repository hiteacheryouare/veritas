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
	/// Where the hello screen's lockup draws, for the launch logo to land on.
	var lockupMoved: (CGRect) -> Void = { _ in }
	@State private var titleBarHeight: CGFloat = 0

	var body: some View {
		GeometryReader { proxy in
			let isWide = proxy.size.width >= OnboardingLayout.twoPaneMinimum
			HStack(spacing: 0) {
				questionPane(isWide: isWide)
					.frame(width: isWide ? Size.onboardingPane : nil)
					.frame(maxWidth: isWide ? nil : OnboardingLayout.narrowColumn)
					.frame(maxWidth: isWide ? nil : .infinity)
				if isWide {
					OnboardingPreviewPane(flow: flow, isCovered: isCovered, lockupMoved: lockupMoved)
						.frame(maxWidth: .infinity, maxHeight: .infinity)
				}
			}
			.environment(\.onboardingLockupInQuestion, !isWide)
		}
		.background(Color.surfaceWindow.ignoresSafeArea())
		.onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top } action: { titleBarHeight = $0 }
		.overlay(alignment: .topTrailing) {
			closeButton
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

	private func questionPane(isWide: Bool) -> some View {
		VStack(spacing: 0) {
			ProgressLine(value: flow.progress)
				.padding(.horizontal, Spacing.s7)
				.padding(.top, Spacing.s7)
				.opacity(flow.step == .hello ? 0 : 1)
			ZStack {
				stage(isWide: isWide)
					.id(flow.step)
					.motionTransition(.fade)
			}
			.frame(maxWidth: .infinity, maxHeight: .infinity)
			if let problem = flow.problem {
				ProblemNote(text: problem)
					.padding(.horizontal, Spacing.s7)
					.padding(.bottom, Spacing.s5)
					.accessibilityIdentifier("onboarding.problem")
			}
		}
		.background(Color.surfaceWindow)
	}

	private var closeButton: some View {
		Button(action: flow.close) {
			Image(systemName: "xmark")
		}
		.buttonStyle(.secondary)
		.controlSize(.regular)
		.keyboardShortcut(.cancelAction)
		.disabled(flow.isBusy)
		.help(OnboardingWords.Chrome.close)
		.accessibilityLabel(OnboardingWords.Chrome.close)
		.accessibilityIdentifier("onboarding.close")
	}

	static func spokenTitle(_ step: OnboardingFlow.Step, source: OnboardingFlow.Source) -> String {
		switch step {
		case .hello: OnboardingWords.Hello.title
		case .source: OnboardingWords.Source.title
		case .importFile: source == .ynab ? OnboardingWords.Import.ynabTitle : OnboardingWords.Import.title
		case .backups: OnboardingWords.Backups.title
		case .ready: OnboardingWords.Ready.title
		case .experience: OnboardingWords.Experience.title
		case .lesson: OnboardingWords.Lesson.title
		case .basics: OnboardingWords.Basics.title
		case .income: OnboardingWords.Income.title
		case .paycheckSavings: OnboardingWords.PaycheckSavings.title
		case .accounts: OnboardingWords.Accounts.title
		case .envelopes: OnboardingWords.Envelopes.title
		case .bankFile: OnboardingWords.BankFile.title
		case .assign: OnboardingWords.Assign.title
		}
	}

	@ViewBuilder private func stage(isWide: Bool) -> some View {
		switch flow.step {
		case .hello: HelloStep(flow: flow, advance: advance, isCovered: isCovered, lockupMoved: lockupMoved)
		case .source: SourceStep(flow: flow, advance: advance)
		case .importFile: ImportStep(flow: flow, advance: advance, chooseZip: chooseZip)
		case .backups: BackupsStep(flow: flow, advance: advance)
		case .ready: ReadyStep(flow: flow, advance: advance)
		case .experience: ExperienceStep(flow: flow, advance: advance)
		case .lesson: LessonStep(flow: flow, advance: advance, showsBoard: !isWide)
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

extension EnvironmentValues {
	/// The preview is hidden, so the hello step draws the lockup itself.
	@Entry var onboardingLockupInQuestion = false
}

/// How far along the conversation is: 3 tall, the question pane's width.
private struct ProgressLine: View {
	let value: Double

	var body: some View {
		GeometryReader { proxy in
			ZStack(alignment: .leading) {
				Capsule().fill(Color.track)
				Capsule()
					.fill(Color.accentFill)
					.frame(width: max(proxy.size.width * value, Size.bar))
					.motion(.settle, value: value)
			}
		}
		.frame(height: 3)
		.accessibilityElement(children: .ignore)
		.accessibilityLabel("Progress")
		.accessibilityValue("\(Int(value * 100)) percent")
		.accessibilityIdentifier("onboarding.progress")
	}
}
