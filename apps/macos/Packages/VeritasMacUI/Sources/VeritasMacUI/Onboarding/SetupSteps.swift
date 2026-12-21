import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

struct BasicsStep: View {
	@Bindable var flow: OnboardingFlow
	let advance: () -> Void
	@FocusState private var isNameFocused: Bool

	var body: some View {
		@Bindable var setup = flow.setup
		StepScroll {
			SaysText(OnboardingWords.Basics.title)
			TextField(OnboardingWords.Basics.namePlaceholder, text: $setup.name)
				.textFieldStyle(.plain)
				.font(.text(.display, weight: .bold))
				.foregroundStyle(.accent)
				.frame(maxWidth: 480)
				.padding(.bottom, Spacing.s1)
				.overlay(alignment: .bottom) { Rectangle().fill(Color.accent).frame(height: 3) }
				.focused($isNameFocused)
				.onSubmit(advance)
				.accessibilityLabel(OnboardingWords.Basics.namePlaceholder)
				.accessibilityIdentifier("onboarding.name")
			HStack(spacing: Spacing.s3) {
				Text(OnboardingWords.Basics.currency)
					.font(.text(.body))
					.foregroundStyle(.textSecondary)
				Picker(OnboardingWords.Basics.currency, selection: Binding(get: { flow.setup.currencyCode }, set: flow.setup.choose(currency:))) {
					ForEach(flow.setup.currencies) { currency in
						Text("\(currency.name) (\(currency.code))").tag(currency.code)
					}
				}
				.labelsHidden()
				.fixedSize()
				.disabled(flow.setup.currencies.isEmpty)
				.accessibilityIdentifier("onboarding.currency")
			}
			.padding(.top, Spacing.s2)
			if let problem = flow.setup.problem {
				ProblemNote(text: problem)
					.accessibilityIdentifier("onboarding.currency.problem")
			}
		} actions: {
			Button(OnboardingWords.Chrome.continue, action: advance)
				.primaryAction()
				.disabled(!flow.canContinue)
				.accessibilityIdentifier("onboarding.continue")
		}
		.onAppear { isNameFocused = true }
	}
}

struct IncomeStep: View {
	@Bindable var flow: OnboardingFlow
	let advance: () -> Void
	@FocusState private var isAmountFocused: Bool

	private var symbol: String {
		flow.setup.currencies.first { $0.code == flow.setup.currencyCode }?.symbol ?? "$"
	}

	var body: some View {
		StepScroll {
			SaysText(OnboardingWords.Income.title)
			SaysLine(OnboardingWords.Income.line)
			HStack(alignment: .firstTextBaseline, spacing: Spacing.s2) {
				Text(symbol)
					.font(.figures(.display, weight: .bold))
					.foregroundStyle(.textSecondary)
				TextField("0.00", text: $flow.paycheckText)
					.textFieldStyle(.plain)
					.font(.figures(.display, weight: .bold))
					.foregroundStyle(.accent)
					.focused($isAmountFocused)
					.onSubmit(advance)
					.accessibilityLabel(OnboardingWords.Income.amountLabel)
					.accessibilityIdentifier("onboarding.paycheck")
			}
			.frame(maxWidth: 360)
			.padding(.bottom, Spacing.s1)
			.overlay(alignment: .bottom) { Rectangle().fill(Color.accent).frame(height: 3) }
			if let problem = flow.paycheckProblem {
				ProblemNote(text: problem)
			}
			Text(OnboardingWords.Income.cadence)
				.font(.text(.heading, weight: .semibold))
				.padding(.top, Spacing.s4)
			LazyVGrid(columns: answerColumns, alignment: .leading, spacing: Spacing.s2) {
				ForEach(DepositCadence.allCases, id: \.self) { cadence in
					AnswerTile(cadence.title, isSelected: flow.cadence == cadence, identifier: "onboarding.cadence.\(String(describing: cadence))") {
						flow.cadence = cadence
					}
				}
			}
		} actions: {
			Button(OnboardingWords.Chrome.continue, action: advance)
				.primaryAction()
				.accessibilityIdentifier("onboarding.continue")
		}
		.onAppear { isAmountFocused = true }
	}
}

struct PaycheckSavingsStep: View {
	@Bindable var flow: OnboardingFlow
	let advance: () -> Void

	var body: some View {
		StepScroll {
			SaysText(OnboardingWords.PaycheckSavings.title)
			VStack(spacing: Spacing.s2) {
				AnswerTile(OnboardingWords.PaycheckSavings.retirementTitle, isSelected: flow.setup.hasRetirementPlan, identifier: "onboarding.retirement") {
					flow.setup.hasRetirementPlan.toggle()
				}
				AnswerTile(OnboardingWords.PaycheckSavings.healthSavingsTitle, isSelected: flow.setup.hasHealthSavingsAccount, identifier: "onboarding.hsa") {
					flow.setup.hasHealthSavingsAccount.toggle()
				}
			}
			.frame(maxWidth: 480)
		} actions: {
			Button(OnboardingWords.Chrome.continue, action: advance)
				.primaryAction()
				.accessibilityIdentifier("onboarding.continue")
		}
	}
}

struct AccountsStep: View {
	@Bindable var flow: OnboardingFlow
	let advance: () -> Void

	var body: some View {
		@Bindable var setup = flow.setup
		StepScroll(width: 760) {
			SaysText(OnboardingWords.Accounts.title)
			SaysLine(OnboardingWords.Accounts.line)
			GroupedRows {
				ForEach($setup.accounts) { $account in
					AccountDraftRow(account: $account) {
						flow.setup.removeAccount(account.id)
					}
					if account.id != flow.setup.accounts.last?.id {
						Divider().padding(.leading, Spacing.s4)
					}
				}
			}
			Button {
				flow.setup.addAccount()
			} label: {
				Label(OnboardingWords.Accounts.add, systemImage: "plus")
			}
			.buttonStyle(.secondary)
			.accessibilityIdentifier("onboarding.addAccount")
		} actions: {
			HStack(spacing: Spacing.s3) {
				Button(OnboardingWords.Chrome.continue, action: advance)
					.primaryAction()
					.disabled(!flow.canContinue)
					.accessibilityIdentifier("onboarding.continue")
				if flow.isBusy {
					ProgressView().controlSize(.small)
				}
			}
		}
	}
}

private struct AccountDraftRow: View {
	@Binding var account: NewBudgetSetup.AccountDraft
	let remove: () -> Void

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s1) {
			HStack(spacing: Spacing.s3) {
				Toggle("Use \(account.name)", isOn: $account.isOn)
					.toggleStyle(.checkbox).veritasToggle()
					.labelsHidden()
					.accessibilityIdentifier("onboarding.account.use")
				TextField("Name", text: $account.name)
					.veritasField()
					.accessibilityIdentifier("onboarding.account.name")
				TextField(account.type.isOwed ? OnboardingWords.Accounts.owedPlaceholder : OnboardingWords.Accounts.balancePlaceholder, text: $account.balance)
					.font(.figures(.body))
					.multilineTextAlignment(.trailing)
					.veritasField()
					.frame(width: 150)
					.overlay {
						if account.problem != nil {
							RoundedRectangle(cornerRadius: Radius.field).strokeBorder(Color.danger)
						}
					}
					.accessibilityIdentifier("onboarding.account.balance")
				AccountTypePicker(type: $account.type)
				Button(action: remove) {
					Image(systemName: "minus.circle")
				}
				.buttonStyle(.icon)
				.help("Remove account")
				.accessibilityLabel("Remove account")
			}
			.opacity(account.isOn ? 1 : 0.55)
			if let problem = account.problem {
				ProblemNote(text: problem)
			}
		}
		.padding(.horizontal, Spacing.s4)
		.padding(.vertical, Spacing.s2)
	}
}

struct EnvelopesStep: View {
	@Bindable var flow: OnboardingFlow
	let advance: () -> Void

	var body: some View {
		StepScroll(width: 760) {
			SaysText(OnboardingWords.Envelopes.title)
			SaysLine(OnboardingWords.Envelopes.line)
			ForEach(flow.picks.groups) { group in
				VStack(alignment: .leading, spacing: Spacing.s2) {
					Text(group.name)
						.font(.text(.body, weight: .semibold))
						.foregroundStyle(.textSecondary)
					LazyVGrid(columns: answerColumns, alignment: .leading, spacing: Spacing.s2) {
						ForEach(group.envelopes) { envelope in
							AnswerTile(envelope.name, isSelected: envelope.isPicked, identifier: "onboarding.envelope.\(envelope.name)") {
								flow.picks.toggle(envelope.id)
							}
						}
					}
				}
			}
			HStack(spacing: Spacing.s2) {
				TextField(OnboardingWords.Envelopes.ownPlaceholder, text: $flow.customEnvelopeName)
					.veritasField()
					.frame(width: 220)
					.onSubmit { Task { await flow.addCustomEnvelope() } }
					.accessibilityIdentifier("onboarding.envelope.new")
				Button(OnboardingWords.Envelopes.addOwn) { Task { await flow.addCustomEnvelope() } }
					.buttonStyle(.secondary)
					.disabled(flow.customEnvelopeName.trimmingCharacters(in: .whitespaces).isEmpty)
					.accessibilityIdentifier("onboarding.envelope.add")
			}
			.padding(.top, Spacing.s2)
		} actions: {
			HStack(spacing: Spacing.s3) {
				Button(OnboardingWords.Chrome.continue, action: advance)
					.primaryAction()
					.disabled(!flow.canContinue)
					.accessibilityIdentifier("onboarding.continue")
				if flow.isBusy {
					ProgressView().controlSize(.small)
				}
			}
		}
	}
}
