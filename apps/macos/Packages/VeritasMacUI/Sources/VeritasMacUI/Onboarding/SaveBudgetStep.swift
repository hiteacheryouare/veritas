import SwiftUI
import VeritasDesign
import VeritasKit

/// Where the budget's file goes (design/layouts.md §2). Nothing is made before it.
struct SaveBudgetStep: View {
	let flow: OnboardingFlow
	let advance: () -> Void
	@State private var isSlow = false

	var body: some View {
		StepScroll {
			StepHeading(title: OnboardingWords.Save.title, line: OnboardingWords.Save.line(flow.source))
			VStack(alignment: .leading, spacing: Spacing.s4) {
				if !flow.isReading {
					BudgetFileCard(name: flow.budgetName, found: found)
				} else if isSlow {
					ReadingLine()
				}
				if let failure = flow.saveFailure {
					SaveFailureNote(failure: failure) { Task { await flow.retrySave() } }
						.disabled(flow.isBusy)
				}
			}
		} actions: {
			Button(action: advance) { Text(OnboardingWords.Save.save).opacity(isSaveSlow ? 0 : 1) }
				.primaryAction()
				.accessibilityLabel(OnboardingWords.Save.save)
				.disabled(!flow.canContinue)
				.overlay {
					if isSaveSlow { ProgressView().controlSize(.small).accessibilityHidden(true) }
				}
				.accessibilityIdentifier("onboarding.save")
		}
		.noticesWait(flow.isReading || flow.isBusy, isLong: $isSlow)
		.onChange(of: flow.saveFailure) { _, failure in failure?.announce() }
	}

	private var isSaveSlow: Bool { flow.isBusy && isSlow }

	private var found: String? {
		guard let found = flow.found else { return OnboardingWords.Save.found(accounts: flow.accountCount) }
		return OnboardingWords.Save.found(accounts: found.accounts, envelopes: found.envelopes, bills: found.bills, paychecks: found.paychecks)
	}
}

private struct BudgetFileCard: View {
	let name: String
	let found: String?

	var body: some View {
		HStack(spacing: Spacing.s4) {
			Image(systemName: "doc")
				.resizable()
				.scaledToFit()
				.fontWeight(.light)
				.frame(width: Size.iconTileLarge, height: Size.iconTileLarge)
				.foregroundStyle(.accent)
			VStack(alignment: .leading, spacing: Spacing.s0) {
				Text(name)
					.font(.text(.heading, weight: .semibold))
					.foregroundStyle(.textPrimary)
				if let found {
					Text(found)
						.font(.text(.body))
						.foregroundStyle(.textSecondary)
				}
			}
			.fixedSize(horizontal: false, vertical: true)
		}
		.padding(Spacing.s4)
		.frame(maxWidth: .infinity, alignment: .leading)
		.cardSurface()
		.accessibilityElement(children: .ignore)
		.accessibilityLabel([name, found].compactMap(\.self).joined(separator: ", "))
		.accessibilityIdentifier("onboarding.save.file")
	}
}

private struct SaveFailureNote: View {
	let failure: ErrorAlert
	let tryAgain: () -> Void

	/// A failure with only a title is a sentence about the place they chose, unless trying again could fix it.
	private var hasTitle: Bool { failure.message != nil || failure.offersRetry }

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			ProblemNote(text: hasTitle ? failure.message : failure.title, title: hasTitle ? failure.title : nil)
				.accessibilityIdentifier("onboarding.save.problem")
			if failure.offersRetry {
				Button(OnboardingWords.Save.tryAgain, action: tryAgain)
					.buttonStyle(.ghost)
					.accessibilityIdentifier("onboarding.save.tryAgain")
			} else if let details = failure.details {
				CopyDetailsButton(details: details)
			}
		}
	}
}

struct ReadingLine: View {
	var body: some View {
		HStack(spacing: Spacing.s2) {
			ProgressView()
				.controlSize(.small)
			Text(OnboardingWords.Import.working)
				.font(.text(.body))
				.foregroundStyle(.textSecondary)
		}
	}
}

/// What a bug report needs, where a failure shows in the page and not in an alert.
struct CopyDetailsButton: View {
	let details: String

	var body: some View {
		Button(ErrorAlertWords.copyDetails) { ErrorAlertWords.copy(details) }
			.buttonStyle(.ghost)
	}
}

extension ErrorAlert {
	@MainActor func announce() {
		AccessibilityNotification.Announcement([title, message].compactMap(\.self).joined(separator: ". ")).post()
	}
}

extension View {
	/// Turns `isLong` on once a wait has gone on long enough to notice.
	func noticesWait(_ isWaiting: Bool, isLong: Binding<Bool>) -> some View {
		task(id: isWaiting) {
			isLong.wrappedValue = false
			guard isWaiting, (try? await Task.sleep(for: .seconds(Motion.Duration.readyGate))) != nil else { return }
			isLong.wrappedValue = true
		}
	}
}
