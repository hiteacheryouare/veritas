import SwiftUI
import VeritasDesign
import VeritasKit

/// Choosing the Actual or YNAB export, then what was found in it, to confirm.
struct ImportStep: View {
	let flow: OnboardingFlow
	let advance: () -> Void
	let chooseZip: () -> Void
	@State private var isTargeted = false

	var body: some View {
		StepScroll {
			if let found = flow.found {
				StepHeading(title: OnboardingWords.Import.foundTitle, line: OnboardingWords.Import.foundLine)
				HStack(spacing: Spacing.s3) {
					count(found.accounts, OnboardingWords.Import.accounts, id: "accounts")
					count(found.envelopes, OnboardingWords.Import.envelopes, id: "envelopes")
					count(found.bills, OnboardingWords.Import.bills, id: "bills")
				}
			} else {
				StepHeading(title: isYnab ? OnboardingWords.Import.ynabTitle : OnboardingWords.Import.title, line: isYnab ? OnboardingWords.Import.ynabLine : OnboardingWords.Import.line)
				dropZone
			}
		} actions: {
			if flow.found != nil {
				Button(OnboardingWords.Import.another) {
					Task { await flow.discardImport() }
				}
				.secondaryAction()
				.accessibilityIdentifier("onboarding.import.another")
				Button(OnboardingWords.Import.confirm, action: advance)
					.primaryAction()
					.accessibilityIdentifier("onboarding.continue")
			}
		}
	}

	private var isYnab: Bool { flow.source == .ynab }

	private var dropZone: some View {
		VStack(spacing: Spacing.s3) {
			if flow.isBusy {
				ProgressView()
					.controlSize(.small)
				Text(OnboardingWords.Import.working)
					.font(.text(.body))
					.foregroundStyle(.textSecondary)
			} else {
				Text(isYnab ? OnboardingWords.Import.ynabDropTitle : OnboardingWords.Import.dropTitle)
					.font(.text(.heading, weight: .semibold))
					.multilineTextAlignment(.center)
				Button(isYnab ? OnboardingWords.Import.ynabChoose : OnboardingWords.Import.choose, action: isYnab ? flow.chooseYnabFiles : chooseZip)
					.primaryAction()
					.accessibilityIdentifier("onboarding.import.choose")
			}
		}
		.frame(maxWidth: .infinity, minHeight: 200)
		.padding(Spacing.s5)
		.background(isTargeted ? Color.accentSoft : Color.surfaceGrouped, in: .rect(cornerRadius: Radius.dialog))
		.overlay {
			RoundedRectangle(cornerRadius: Radius.dialog)
				.strokeBorder(isTargeted ? Color.accent : Color.edgeControl, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
		}
		.motion(.fast, value: isTargeted)
		.dropDestination(for: URL.self) { urls, _ in
			if isYnab {
				let files = urls.filter { ["zip", "csv", "tsv", "txt"].contains($0.pathExtension.lowercased()) }
				guard !files.isEmpty else { return false }
				flow.dropYnabFiles(files)
				return true
			}
			guard let zip = urls.first(where: { $0.pathExtension.lowercased() == "zip" }) else { return false }
			Task { await flow.importActualZip(zip) }
			return true
		} isTargeted: { isTargeted = $0 }
	}

	private func count(_ number: Int, _ label: String, id: String) -> some View {
		VStack(alignment: .leading, spacing: Spacing.s1) {
			Text("\(number)")
				.font(.figures(.display, weight: .bold))
				.foregroundStyle(.accent)
			Text(label)
				.font(.text(.body))
				.foregroundStyle(.textSecondary)
		}
		.padding(Spacing.s4)
		.frame(maxWidth: .infinity, alignment: .leading)
		.cardSurface()
		.accessibilityElement(children: .ignore)
		.accessibilityLabel("\(number) \(label)")
		.accessibilityIdentifier("onboarding.found.\(id)")
	}
}
