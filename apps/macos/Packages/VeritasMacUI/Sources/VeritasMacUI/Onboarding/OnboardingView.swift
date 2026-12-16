import SwiftUI
import VeritasDesign
import VeritasKit

/// The conversation that sets a budget up. It fills the window: Veritas asks
/// one thing per screen, every screen has its answer filled in, and Return continues.
struct OnboardingView: View {
	@Bindable var flow: OnboardingFlow
	let chooseZip: () -> Void
	/// The launch logo still covers the window.
	var isCovered = false
	/// Where the hello screen's lockup draws, for the launch logo to land on.
	var lockupMoved: (CGRect) -> Void = { _ in }
	@State private var isGoingBack = false
	@Environment(\.colorScheme) private var colorScheme

	private var onBrand: Bool { flow.step == .hello }

	var body: some View {
		VStack(spacing: 0) {
			topBar
			ZStack {
				stage
					.id(flow.step)
					.motionTransition(isGoingBack ? .pop : .push)
			}
			.frame(maxWidth: .infinity, maxHeight: .infinity)
			if let problem = flow.problem {
				ProblemNote(text: problem)
					.padding(.horizontal, Spacing.s7)
					.padding(.bottom, Spacing.s5)
					.accessibilityIdentifier("onboarding.problem")
			}
		}
		.background {
			ZStack {
				Color.surfaceWindow
				if onBrand {
					LinearGradient(colors: [.brand, .brandDeep], startPoint: .top, endPoint: .bottom)
						.motionTransition(.fade)
				}
			}
			.ignoresSafeArea()
		}
		.environment(\.colorScheme, onBrand ? .dark : colorScheme)
		.navigationTitle("Veritas")
		.toolbar(removing: .title)
		.frame(maxWidth: .infinity, maxHeight: .infinity)
		.containerIdentifier("onboarding.\(String(describing: flow.step))")
		.onChange(of: flow.step) { _, step in
			AccessibilityNotification.Announcement(Self.spokenTitle(step, source: flow.source)).post()
		}
	}

	private static func spokenTitle(_ step: OnboardingFlow.Step, source: OnboardingFlow.Source) -> String {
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

	private var topBar: some View {
		HStack(spacing: Spacing.s4) {
			Button {
				isGoingBack = true
				Task { await flow.goBack() }
			} label: {
				Label("Back", systemImage: "chevron.left")
			}
			.buttonStyle(.borderless)
			.foregroundStyle(onBrand ? Color.textOnBrand : Color.textSecondary)
			.opacity(flow.canGoBack ? 1 : 0)
			.disabled(!flow.canGoBack)
			.accessibilityHidden(!flow.canGoBack)
			.accessibilityIdentifier("onboarding.back")
			ProgressLine(value: flow.progress, onBrand: onBrand)
				.frame(maxWidth: 360)
				.frame(maxWidth: .infinity)
			Button(OnboardingWords.Chrome.close, action: flow.close)
				.buttonStyle(.borderless)
				.foregroundStyle(onBrand ? Color.textOnBrand : Color.textSecondary)
				.keyboardShortcut(.cancelAction)
				.disabled(flow.isBusy)
				.accessibilityIdentifier("onboarding.close")
		}
		.font(.text(.body))
		.padding(.horizontal, Spacing.s5)
		.padding(.top, Spacing.s4)
		.padding(.bottom, Spacing.s2)
	}

	@ViewBuilder private var stage: some View {
		switch flow.step {
		case .hello: HelloStep(flow: flow, advance: advance, isCovered: isCovered, lockupMoved: lockupMoved)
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
		isGoingBack = false
		let shown = flow.step
		Task { await flow.advance(from: shown) }
	}
}

/// The thin line that shows how far along the conversation is.
private struct ProgressLine: View {
	let value: Double
	let onBrand: Bool

	var body: some View {
		GeometryReader { proxy in
			ZStack(alignment: .leading) {
				Capsule().fill(onBrand ? Color.textOnBrand.opacity(0.2) : Color.surfaceControl)
				Capsule()
					.fill(onBrand ? Color.textOnBrand : Color.accentFill)
					.frame(width: max(proxy.size.width * value, 4))
					.motion(.sheet, value: value)
			}
		}
		.frame(height: 4)
		.accessibilityElement(children: .ignore)
		.accessibilityLabel("Progress")
		.accessibilityValue("\(Int(value * 100)) percent")
		.accessibilityIdentifier("onboarding.progress")
	}
}
