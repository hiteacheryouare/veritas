import SwiftUI
import VeritasDesign
import VeritasKit

/// Choosing the Actual or YNAB export. Once it's read, the flow goes on by itself.
struct ImportStep: View {
	let flow: OnboardingFlow
	let chooseZip: () -> Void
	@State private var isTargeted = false
	@State private var isSlow = false

	var body: some View {
		StepScroll {
			StepHeading(title: isYnab ? OnboardingWords.Import.ynabTitle : OnboardingWords.Import.title, line: isYnab ? OnboardingWords.Import.ynabLine : OnboardingWords.Import.line)
			dropZone
		} actions: {
			EmptyView()
		}
		.busyGate(flow.isReading, shows: $isSlow)
		.onChange(of: flow.readFailure) { _, failure in failure?.announce() }
	}

	private var isYnab: Bool { flow.source == .ynab }
	private var isWaiting: Bool { flow.isReading && isSlow }

	private var dropZone: some View {
		VStack(spacing: Spacing.s3) {
			if let failure = flow.readFailure {
				VStack(spacing: Spacing.s1) {
					Text(failure.title)
						.font(.text(.heading, weight: .semibold))
					if let message = failure.message {
						Text(message)
							.font(.text(.body))
							.foregroundStyle(.textSecondary)
					}
				}
				.multilineTextAlignment(.center)
				.fixedSize(horizontal: false, vertical: true)
				.accessibilityElement(children: .combine)
				.accessibilityIdentifier("onboarding.import.problem")
			} else {
				Text(isYnab ? OnboardingWords.Import.ynabDropTitle : OnboardingWords.Import.dropTitle)
					.font(.text(.heading, weight: .semibold))
					.multilineTextAlignment(.center)
			}
			Button(isYnab ? OnboardingWords.Import.ynabChoose : OnboardingWords.Import.choose, action: isYnab ? flow.chooseYnabFiles : chooseZip)
				.primaryAction()
				.disabled(flow.isReading)
				.accessibilityIdentifier("onboarding.import.choose")
			if let details = flow.readFailure?.details {
				CopyDetailsButton(details: details)
			}
		}
		.opacity(isWaiting ? 0 : 1)
		.accessibilityHidden(isWaiting)
		.overlay {
			if isWaiting { ReadingLine(meter: flow.meter) }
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
}
