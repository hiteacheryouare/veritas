import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

struct HelloStep: View {
	let flow: OnboardingFlow
	let advance: () -> Void
	let isCovered: Bool
	let lockupMoved: (CGRect) -> Void

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s4) {
			VeritasLockup(capHeight: EmptyStateView.lockupCapHeight)
				.foregroundStyle(.textOnBrand)
				.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { lockupMoved($0) }
				.padding(.bottom, Spacing.s5)
			VStack(alignment: .leading, spacing: Spacing.s4) {
				Text(OnboardingWords.Hello.title)
					.font(.text(.showcase, weight: .bold))
					.foregroundStyle(.textOnBrand)
					.accessibilityAddTraits(.isHeader)
				Text(OnboardingWords.Hello.line)
					.font(.text(.title))
					.foregroundStyle(.textOnBrandSecondary)
				HStack(spacing: Spacing.s3) {
					Button(OnboardingWords.Hello.start, action: advance)
						.buttonStyle(SplashButtonStyle())
						.keyboardShortcut(.defaultAction)
						.accessibilityIdentifier("onboarding.continue")
					Text(OnboardingWords.Hello.returnHint)
						.font(.text(.body))
						.foregroundStyle(.textOnBrandSecondary)
				}
				.padding(.top, Spacing.s2)
			}
			.offset(y: isCovered ? Spacing.s3 : 0)
			.opacity(isCovered ? 0 : 1)
			.accessibilityHidden(isCovered)
			.motion(.sheet, value: isCovered)
		}
		.frame(maxWidth: 640, alignment: .leading)
		.padding(.horizontal, Spacing.s7)
		.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
		.padding(.bottom, Spacing.s7)
	}
}

struct SourceStep: View {
	let flow: OnboardingFlow
	let advance: () -> Void

	var body: some View {
		StepScroll {
			SaysText(OnboardingWords.Source.title)
			SaysLine(OnboardingWords.Source.line)
			VStack(spacing: Spacing.s2) {
				ForEach(flow.sources, id: \.self) { source in
					AnswerTile(title(source), line: line(source), isSelected: flow.source == source, identifier: "onboarding.source.\(String(describing: source))") {
						flow.choose(source: source)
					}
				}
			}
			.frame(maxWidth: 480)
			Button(OnboardingWords.Chrome.continue, action: advance)
				.primaryAction()
				.padding(.top, Spacing.s2)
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

	private func line(_ source: OnboardingFlow.Source) -> String? {
		switch source {
		case .actual: OnboardingWords.Source.actualLine
		case .ynab: OnboardingWords.Source.ynabLine
		case .bankFile: OnboardingWords.Source.bankFileLine
		case .fresh: nil
		}
	}
}

struct ExperienceStep: View {
	let flow: OnboardingFlow
	let advance: () -> Void

	var body: some View {
		StepScroll {
			SaysText(OnboardingWords.Experience.title)
			SaysLine(OnboardingWords.Experience.line)
			VStack(spacing: Spacing.s2) {
				tile(.experienced, OnboardingWords.Experience.experiencedTitle, OnboardingWords.Experience.experiencedLine)
				tile(.some, OnboardingWords.Experience.someTitle, OnboardingWords.Experience.someLine)
				tile(.new, OnboardingWords.Experience.newTitle, OnboardingWords.Experience.newLine)
			}
			.frame(maxWidth: 480)
			Button(OnboardingWords.Chrome.continue, action: advance)
				.primaryAction()
				.padding(.top, Spacing.s2)
				.accessibilityIdentifier("onboarding.continue")
		}
	}

	private func tile(_ experience: OnboardingFlow.Experience, _ title: String, _ line: String) -> some View {
		AnswerTile(title, line: line, isSelected: flow.experience == experience, identifier: "onboarding.experience.\(String(describing: experience))") {
			flow.choose(experience: experience)
		}
	}
}

struct ReadyStep: View {
	let flow: OnboardingFlow
	let advance: () -> Void

	var body: some View {
		StepScroll {
			SaysText(OnboardingWords.Ready.title)
			if let line = flow.readyLine {
				SaysLine(line)
					.accessibilityIdentifier("onboarding.readyLine")
			}
			Button(OnboardingWords.Ready.open, action: advance)
				.primaryAction()
				.padding(.top, Spacing.s2)
				.accessibilityIdentifier("onboarding.continue")
		}
	}
}

struct BankFileStep: View {
	let flow: OnboardingFlow
	let advance: () -> Void

	var body: some View {
		StepScroll {
			SaysText(OnboardingWords.BankFile.title)
			SaysLine(OnboardingWords.BankFile.line)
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
			HStack(spacing: Spacing.s3) {
				Button(flow.bankFileResult == nil ? OnboardingWords.BankFile.choose : OnboardingWords.BankFile.chooseAnother) { flow.chooseBankFile() }
					.buttonStyle(.secondary)
					.controlSize(.large)
					.accessibilityIdentifier("onboarding.bankFile.choose")
				Button(OnboardingWords.Chrome.continue, action: advance)
					.primaryAction()
					.accessibilityIdentifier("onboarding.continue")
			}
		}
	}
}
