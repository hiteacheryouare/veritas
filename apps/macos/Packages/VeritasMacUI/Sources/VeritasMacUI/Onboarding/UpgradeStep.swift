import SwiftUI
import VeritasDesign
import VeritasKit

/// The last page of an import: what it can set up, already chosen (design/layouts.md §2).
struct UpgradeStep: View {
	let flow: OnboardingFlow
	let model: UpgradeModel
	let advance: () -> Void
	@State private var isLong = false

	var body: some View {
		StepScroll {
			StepHeading(title: UpgradeWords.title, line: model.startsWithSome ? UpgradeWords.line : UpgradeWords.lineWithNoneSelected)
			if let failure = model.failure {
				LoadFailureView(failure: failure, place: .card, identifier: "upgrade.failure") { await model.load() }
			} else {
				UpgradeList(model: model, format: model.format)
			}
		} accessory: {
			UpgradeProblem(problem: model.problem)
		} actions: {
			Button(UpgradeWords.skip, action: flow.skipUpgrade)
				.secondaryAction()
				.disabled(flow.isBusy)
				.accessibilityIdentifier("upgrade.skip")
			UpgradeButton(title: UpgradeWords.setUpBudget, model: model, isLong: isLong, action: advance)
				.primaryAction()
		}
		.noticesWait(model.isApplying, isLong: $isLong)
	}
}
