import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// The first launch's welcome. The brand art sits in the preview pane.
struct HelloStep: View {
	let flow: OnboardingFlow
	let advance: () -> Void

	var body: some View {
		VStack(spacing: 0) {
			StepHeading(title: OnboardingWords.Hello.title, line: OnboardingWords.Hello.line)
				.frame(maxWidth: .infinity, alignment: .leading)
				.padding(.horizontal, Spacing.s7)
				.padding(.top, Spacing.s6)
			Spacer(minLength: 0)
			StepFooter {
				Text(OnboardingWords.Hello.returnHint)
					.font(.text(.body))
					.foregroundStyle(.textSecondary)
				Button(OnboardingWords.Hello.start, action: advance)
					.primaryAction()
					.accessibilityIdentifier("onboarding.continue")
			}
		}
	}
}

struct SourceStep: View {
	let flow: OnboardingFlow
	let advance: () -> Void

	var body: some View {
		StepScroll {
			StepHeading(title: OnboardingWords.Source.title)
			SourceTiles(sources: flow.sources, chosen: flow.source, identifier: { "onboarding.source.\($0.rawValue)" }, choose: flow.choose(source:)) { source in
				flow.choose(source: source)
				advance()
			}
		} actions: {
			Button(OnboardingWords.Chrome.continue, action: advance)
				.primaryAction()
				.accessibilityIdentifier("onboarding.continue")
		}
	}
}

/// Asked on every way into Veritas once. A budget coming in from a file keeps
/// arriving in the preview while the person answers.
struct ExperienceStep: View {
	let flow: OnboardingFlow
	let advance: () -> Void

	var body: some View {
		StepScroll {
			StepHeading(title: OnboardingWords.Experience.title, line: flow.isImport ? OnboardingWords.Experience.importLine : OnboardingWords.Experience.line)
			AnswerGroup(OnboardingWords.Experience.title, answers: OnboardingFlow.Experience.allCases, chosen: flow.experience, columns: 2, choose: flow.choose(experience:)) { experience, pick in
				AnswerTile(
					OnboardingWords.Experience.title(experience), line: OnboardingWords.Experience.line(experience, isImport: flow.isImport),
					isSelected: flow.experience == experience, identifier: "onboarding.experience.\(String(describing: experience))", action: pick
				)
			}
			.disabled(flow.isWaitingForBudget)
		} actions: {
			WhenBusy(flow.isWaitingForBudget) {
				HStack(spacing: Spacing.s2) {
					WorkingMark()
					Text(OnboardingWords.Import.working)
						.font(.text(.body))
						.foregroundStyle(.textSecondary)
				}
			}
			Button(OnboardingWords.Chrome.continue, action: advance)
				.primaryAction()
				.disabled(flow.isWaitingForBudget)
				.accessibilityIdentifier("onboarding.continue")
		}
	}
}

struct BankFileStep: View {
	let flow: OnboardingFlow
	let advance: () -> Void

	var body: some View {
		StepScroll {
			StepHeading(title: OnboardingWords.BankFile.title, line: OnboardingWords.BankFile.line)
			if flow.bankFileAccounts.count > 1 {
				BankFileAccountMenu(accounts: flow.bankFileAccounts, selection: Binding(
					get: { flow.bankFileTarget?.id ?? "" },
					set: { flow.bankFileAccountID = $0 }
				))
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

/// Which account a bank file goes into. The menu keeps its natural width until a long
/// account name would push it past the step, then shrinks and cuts the name short.
struct BankFileAccountMenu: View {
	let accounts: [(id: String, name: String)]
	@Binding var selection: String

	var body: some View {
		HStack(spacing: Spacing.s3) {
			Text(OnboardingWords.BankFile.account)
				.font(.text(.body))
				.foregroundStyle(.textSecondary)
				.fixedSize()
			ViewThatFits(in: .horizontal) {
				menu.fixedSize()
				menu
			}
			.reportsFrame("onboarding.bankFile.account")
		}
	}

	private var menu: some View {
		Picker(OnboardingWords.BankFile.account, selection: $selection) {
			ForEach(accounts, id: \.id) { account in
				Text(account.name).tag(account.id)
			}
		}
		.labelsHidden()
		.accessibilityIdentifier("onboarding.bankFile.account")
	}
}
