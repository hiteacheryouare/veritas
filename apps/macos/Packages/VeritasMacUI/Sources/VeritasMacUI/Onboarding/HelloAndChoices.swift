import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

struct HelloStep: View {
	let flow: OnboardingFlow
	let advance: () -> Void
	let isCovered: Bool
	let lockupMoved: (CGRect) -> Void
	@Environment(\.onboardingLockupInQuestion) private var drawsLockup

	var body: some View {
		VStack(alignment: .leading, spacing: 0) {
			Spacer(minLength: Spacing.s8)
			VStack(alignment: .leading, spacing: Spacing.s5) {
				if drawsLockup {
					VeritasLockup(capHeight: EmptyStateView.lockupCapHeight)
						.foregroundStyle(Color.accent)
						.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { lockupMoved($0) }
						.opacity(isCovered ? 0 : 1)
						.accessibilityHidden(true)
				}
				Text(OnboardingWords.Hello.title)
					.font(.text(.display, weight: .bold))
					.foregroundStyle(.textPrimary)
					.fixedSize(horizontal: false, vertical: true)
					.accessibilityAddTraits(.isHeader)
				Text(OnboardingWords.Hello.line)
					.font(.text(.heading))
					.foregroundStyle(.textSecondary)
					.lineSpacing(Spacing.s0)
					.fixedSize(horizontal: false, vertical: true)
			}
			Spacer(minLength: Spacing.s6)
			HStack(spacing: Spacing.s3) {
				Button(OnboardingWords.Hello.start, action: advance)
					.primaryAction()
					.accessibilityIdentifier("onboarding.continue")
				Text(OnboardingWords.Hello.returnHint)
					.font(.text(.body))
					.foregroundStyle(.textSecondary)
			}
		}
		.padding(.horizontal, Spacing.s7)
		.padding(.bottom, Spacing.s7)
		.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
		.offset(y: isCovered ? Spacing.s3 : 0)
		.opacity(isCovered ? 0 : 1)
		.accessibilityHidden(isCovered)
		.motion(.sheet, value: isCovered)
	}
}

struct SourceStep: View {
	let flow: OnboardingFlow
	let advance: () -> Void

	var body: some View {
		StepScroll {
			StepHeading(title: OnboardingWords.Source.title, line: OnboardingWords.Source.line)
			LazyVGrid(columns: answerColumns, alignment: .leading, spacing: Spacing.s3) {
				ForEach(flow.sources, id: \.self) { source in
					AnswerTile(title(source), line: line(source), isSelected: flow.source == source, identifier: "onboarding.source.\(String(describing: source))") {
						flow.choose(source: source)
					}
				}
			}
		} actions: {
			Button(OnboardingWords.Chrome.continue, action: advance)
				.primaryAction()
				.accessibilityIdentifier("onboarding.continue")
		}
	}

	private func title(_ source: OnboardingFlow.Source) -> String {
		switch source {
		case .actual: OnboardingWords.Source.actualTitle
		case .ynab: OnboardingWords.Source.ynabTitle
		case .bankFile: OnboardingWords.Source.bankFileTitle
		case .fresh: OnboardingWords.Source.freshTitle
		}
	}

	private func line(_ source: OnboardingFlow.Source) -> String {
		switch source {
		case .actual: OnboardingWords.Source.actualLine
		case .ynab: OnboardingWords.Source.ynabLine
		case .bankFile: OnboardingWords.Source.bankFileLine
		case .fresh: OnboardingWords.Source.freshLine
		}
	}
}

struct ExperienceStep: View {
	let flow: OnboardingFlow
	let advance: () -> Void

	var body: some View {
		StepScroll {
			StepHeading(title: OnboardingWords.Experience.title, line: OnboardingWords.Experience.line)
			LazyVGrid(columns: answerColumns, alignment: .leading, spacing: Spacing.s3) {
				tile(.experienced, OnboardingWords.Experience.experiencedTitle, OnboardingWords.Experience.experiencedLine)
				tile(.some, OnboardingWords.Experience.someTitle, OnboardingWords.Experience.someLine)
				tile(.new, OnboardingWords.Experience.newTitle, OnboardingWords.Experience.newLine)
			}
		} actions: {
			Button(OnboardingWords.Chrome.continue, action: advance)
				.primaryAction()
				.accessibilityIdentifier("onboarding.continue")
		}
	}

	private func tile(_ experience: OnboardingFlow.Experience, _ title: String, _ line: String) -> some View {
		AnswerTile(title, line: line, isSelected: flow.experience == experience, identifier: "onboarding.experience.\(String(describing: experience))") {
			flow.choose(experience: experience)
		}
	}
}

/// The last screen of an import, on the delight allow-list: the budget as it
/// will open sits in the preview, and this says what the month needs.
struct ReadyStep: View {
	let flow: OnboardingFlow
	let advance: () -> Void
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@State private var hasArrived = false

	var body: some View {
		StepScroll {
			VStack(alignment: .leading, spacing: Spacing.s3) {
				Image(systemName: "checkmark.circle.fill")
					.font(.text(.display))
					.foregroundStyle(Color.moneyAvailable)
					.scaleEffect(hasArrived || reduceMotion ? 1 : 0.6)
					.opacity(hasArrived ? 1 : 0)
					.motion(.sheet, value: hasArrived)
					.accessibilityHidden(true)
				SaysText(OnboardingWords.Ready.title)
				if let line = flow.readyLine {
					SaysLine(line)
						.accessibilityIdentifier("onboarding.readyLine")
				}
			}
		} actions: {
			Button(OnboardingWords.Ready.open, action: advance)
				.primaryAction()
				.accessibilityIdentifier("onboarding.continue")
		}
		.onAppear { hasArrived = true }
	}
}

struct BankFileStep: View {
	let flow: OnboardingFlow
	let advance: () -> Void

	var body: some View {
		StepScroll {
			StepHeading(title: OnboardingWords.BankFile.title, line: OnboardingWords.BankFile.line)
			if flow.bankFileAccounts.count > 1 {
				HStack(spacing: Spacing.s3) {
					Text(OnboardingWords.BankFile.account)
						.font(.text(.body))
						.foregroundStyle(.textSecondary)
					Picker(OnboardingWords.BankFile.account, selection: Binding(
						get: { flow.bankFileTarget?.id ?? "" },
						set: { flow.bankFileAccountID = $0 }
					)) {
						ForEach(flow.bankFileAccounts, id: \.id) { account in
							Text(account.name).tag(account.id)
						}
					}
					.labelsHidden()
					.fixedSize()
					.accessibilityIdentifier("onboarding.bankFile.account")
				}
			}
			if let result = flow.bankFileResult {
				Text(result)
					.font(.text(.heading, weight: .semibold))
					.accessibilityIdentifier("onboarding.bankFile.result")
			}
		} actions: {
			Button(flow.bankFileResult == nil ? OnboardingWords.BankFile.choose : OnboardingWords.BankFile.chooseAnother) { flow.chooseBankFile() }
				.secondaryAction()
				.accessibilityIdentifier("onboarding.bankFile.choose")
			Button(OnboardingWords.Chrome.continue, action: advance)
				.primaryAction()
				.accessibilityIdentifier("onboarding.continue")
		}
	}
}
