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
			StepHeading(title: OnboardingWords.Basics.title, line: OnboardingWords.Basics.line)
			VStack(alignment: .leading, spacing: Spacing.s4) {
				TextField(OnboardingWords.Basics.namePlaceholder, text: $setup.name)
					.veritasField()
					.font(.text(.heading))
					.controlSize(.large)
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
				if let problem = flow.setup.problem {
					ProblemNote(text: problem)
						.accessibilityIdentifier("onboarding.currency.problem")
				}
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
			StepHeading(title: OnboardingWords.Income.title, line: OnboardingWords.Income.line)
			VStack(alignment: .leading, spacing: Spacing.s2) {
				HStack(alignment: .firstTextBaseline, spacing: Spacing.s2) {
					Text(symbol)
						.font(.figures(.headline, weight: .semibold))
						.foregroundStyle(.textSecondary)
					TextField("0.00", text: $flow.paycheckText)
						.textFieldStyle(.plain)
						.font(.figures(.headline, weight: .semibold))
						.foregroundStyle(.textPrimary)
						.focused($isAmountFocused)
						.onSubmit(advance)
						.accessibilityLabel(OnboardingWords.Income.amountLabel)
						.accessibilityIdentifier("onboarding.paycheck")
				}
				.padding(.horizontal, Spacing.s3)
				.padding(.vertical, Spacing.s2)
				.background(Color.surfaceField, in: .rect(cornerRadius: Radius.field))
				.overlay {
					RoundedRectangle(cornerRadius: Radius.field)
						.strokeBorder(isAmountFocused ? Color.focusRing : flow.paycheckProblem == nil ? Color.edgeControl : Color.danger, lineWidth: isAmountFocused ? 2 : 1)
				}
				if let problem = flow.paycheckProblem {
					ProblemNote(text: problem)
						.accessibilityIdentifier("onboarding.paycheck.problem")
				}
			}
			VStack(alignment: .leading, spacing: Spacing.s3) {
				Text(OnboardingWords.Income.cadence)
					.font(.text(.heading, weight: .semibold))
				LazyVGrid(columns: answerColumns, alignment: .leading, spacing: Spacing.s3) {
					ForEach(DepositCadence.allCases, id: \.self) { cadence in
						AnswerTile(cadence.title, isSelected: flow.cadence == cadence, identifier: "onboarding.cadence.\(String(describing: cadence))", isCompact: true) {
							flow.cadence = cadence
						}
					}
				}
				if flow.cadence == .varies {
					SaysLine(OnboardingWords.Income.variesLine)
						.motionTransition(.fade)
				}
			}
			if flow.cadence != .varies {
				NextPaydayQuestion(flow: flow)
					.motionTransition(.fade)
			}
		} actions: {
			Button(OnboardingWords.Chrome.continue, action: advance)
				.primaryAction()
				.accessibilityIdentifier("onboarding.continue")
		}
		.onAppear { isAmountFocused = true }
	}
}

/// BL-5 rule 17: optional, and off until turned on, so no date reads as an
/// answer. The core checks the date as it changes and the line under it reads
/// back when the bill is first due, or why the date won't do.
private struct NextPaydayQuestion: View {
	@Bindable var flow: OnboardingFlow

	private var answer: String? {
		guard flow.picksNextPayday else { return nil }
		return flow.paydayProblem ?? flow.payday.map { OnboardingWords.Income.payday($0, cadence: flow.cadence) }
	}

	var body: some View {
		ScrollViewReader { proxy in
			question
				.id(Self.end)
				.onChange(of: answer) { _, answer in
					guard answer != nil else { return }
					Motion.perform(.sheet) { proxy.scrollTo(Self.end, anchor: .bottom) }
				}
		}
	}

	private static let end = "onboarding.payday.question"

	private var question: some View {
		VStack(alignment: .leading, spacing: Spacing.s3) {
			VStack(alignment: .leading, spacing: Spacing.s1) {
				Text(OnboardingWords.Income.nextPayday)
					.font(.text(.heading, weight: .semibold))
				SaysLine(OnboardingWords.Income.nextPaydayLine)
			}
			HStack(spacing: Spacing.s3) {
				Toggle(OnboardingWords.Income.picksNextPayday, isOn: $flow.picksNextPayday)
					.toggleStyle(.switch).veritasToggle()
					.accessibilityIdentifier("onboarding.payday.picks")
				if flow.picksNextPayday {
					DatePicker(OnboardingWords.Income.nextPayday, selection: $flow.nextPayday, displayedComponents: .date)
						.veritasDatePicker()
						.labelsHidden()
						.fixedSize()
						.accessibilityIdentifier("onboarding.payday")
				}
			}
			if let problem = flow.paydayProblem {
				ProblemNote(text: problem)
					.accessibilityIdentifier("onboarding.payday.problem")
			} else if let payday = flow.payday {
				SaysLine(OnboardingWords.Income.payday(payday, cadence: flow.cadence))
					.accessibilityIdentifier("onboarding.payday.readBack")
			}
		}
	}
}

struct PaycheckSavingsStep: View {
	@Bindable var flow: OnboardingFlow
	let advance: () -> Void

	var body: some View {
		StepScroll {
			StepHeading(title: OnboardingWords.PaycheckSavings.title, line: OnboardingWords.PaycheckSavings.line)
			LazyVGrid(columns: answerColumns, alignment: .leading, spacing: Spacing.s3) {
				AnswerTile(OnboardingWords.PaycheckSavings.retirementTitle, line: OnboardingWords.PaycheckSavings.retirementLine, isSelected: flow.setup.hasRetirementPlan, identifier: "onboarding.retirement") {
					flow.setup.hasRetirementPlan.toggle()
				}
				AnswerTile(OnboardingWords.PaycheckSavings.healthSavingsTitle, line: OnboardingWords.PaycheckSavings.healthSavingsLine, isSelected: flow.setup.hasHealthSavingsAccount, identifier: "onboarding.hsa") {
					flow.setup.hasHealthSavingsAccount.toggle()
				}
			}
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
		StepScroll {
			StepHeading(title: OnboardingWords.Accounts.title, line: OnboardingWords.Accounts.line)
			VStack(alignment: .leading, spacing: Spacing.s3) {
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
				.buttonStyle(.ghost)
				.accessibilityIdentifier("onboarding.addAccount")
			}
		} actions: {
			if flow.isBusy {
				ProgressView().controlSize(.small)
			}
			Button(OnboardingWords.Chrome.continue, action: advance)
				.primaryAction()
				.disabled(!flow.canContinue)
				.accessibilityIdentifier("onboarding.continue")
		}
	}
}

/// One account: whether it's used and its name on the first line, its kind
/// and balance on the second, so the row fits the question pane.
private struct AccountDraftRow: View {
	@Binding var account: NewBudgetSetup.AccountDraft
	let remove: () -> Void

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			HStack(spacing: Spacing.s3) {
				Toggle("Use \(account.name)", isOn: $account.isOn)
					.toggleStyle(.checkbox).veritasToggle()
					.labelsHidden()
					.accessibilityIdentifier("onboarding.account.use")
				TextField("Name", text: $account.name)
					.veritasField()
					.accessibilityIdentifier("onboarding.account.name")
				Button(action: remove) {
					Image(systemName: "minus.circle")
				}
				.buttonStyle(.icon)
				.help("Remove account")
				.accessibilityLabel("Remove account")
			}
			HStack(spacing: Spacing.s3) {
				AccountTypePicker(type: $account.type)
				Spacer(minLength: 0)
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
			}
			.padding(.leading, Spacing.s6)
			.opacity(account.isOn ? 1 : 0.55)
			if let problem = account.problem {
				ProblemNote(text: problem)
			}
		}
		.padding(.horizontal, Spacing.s4)
		.padding(.vertical, Spacing.s3)
	}
}

struct EnvelopesStep: View {
	@Bindable var flow: OnboardingFlow
	let advance: () -> Void

	var body: some View {
		StepScroll {
			StepHeading(title: OnboardingWords.Envelopes.title, line: OnboardingWords.Envelopes.line)
			VStack(alignment: .leading, spacing: Spacing.s5) {
				ForEach(flow.picks.groups) { group in
					VStack(alignment: .leading, spacing: Spacing.s2) {
						Text(group.name)
							.font(.text(.body, weight: .semibold))
							.foregroundStyle(.textSecondary)
						LazyVGrid(columns: answerColumns, alignment: .leading, spacing: Spacing.s2) {
							ForEach(group.envelopes) { envelope in
								AnswerTile(envelope.name, isSelected: envelope.isPicked, identifier: "onboarding.envelope.\(envelope.name)", isCompact: true) {
									flow.picks.toggle(envelope.id)
								}
							}
						}
					}
				}
				HStack(spacing: Spacing.s2) {
					TextField(OnboardingWords.Envelopes.ownPlaceholder, text: $flow.customEnvelopeName)
						.veritasField()
						.onSubmit { Task { await flow.addCustomEnvelope() } }
						.accessibilityIdentifier("onboarding.envelope.new")
					Button(OnboardingWords.Envelopes.addOwn) { Task { await flow.addCustomEnvelope() } }
						.buttonStyle(.secondary)
						.disabled(flow.customEnvelopeName.trimmingCharacters(in: .whitespaces).isEmpty)
						.accessibilityIdentifier("onboarding.envelope.add")
				}
			}
		} actions: {
			if flow.isBusy {
				ProgressView().controlSize(.small)
			}
			Button(OnboardingWords.Chrome.continue, action: advance)
				.primaryAction()
				.disabled(!flow.canContinue)
				.accessibilityIdentifier("onboarding.continue")
		}
	}
}
