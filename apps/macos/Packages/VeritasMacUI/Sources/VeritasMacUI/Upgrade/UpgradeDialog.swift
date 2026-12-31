import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// Budget › Upgrade to Veritas Features… (docs/finance/migration.md MIG-1.1): onboarding's list, for any budget at any time.
struct UpgradeDialog: View {
	@Bindable var model: UpgradeModel
	let format: MoneyFormat
	@State private var isLong = false
	@Environment(\.dismissTakeover) private var dismiss

	var body: some View {
		TakeoverDialog(UpgradeWords.dialogTitle) {
			if let failure = model.failure {
				LoadFailureView(failure: failure, place: .card, identifier: "upgrade.failure") { await model.load() }
			} else if model.suggestions == nil {
				if isLong {
					ScreenState(kind: .loading)
				} else {
					Color.clear.frame(height: Size.row)
				}
			} else {
				UpgradeList(model: model, format: format, isDialog: true)
				UpgradeProblem(problem: model.problem)
					.padding(.top, Spacing.s4)
			}
		} footer: {
			Button("Cancel", role: .cancel) { dismiss() }
				.buttonStyle(.secondary)
			UpgradeButton(title: UpgradeWords.setUp, model: model, isLong: isLong) {
				Task { if await model.setUp() { dismiss() } }
			}
			.buttonStyle(.primary)
			.keyboardShortcut(.defaultAction)
		}
		.task { await model.load() }
		.noticesWait(model.isApplying || (model.suggestions == nil && model.failure == nil), isLong: $isLong)
		.takeover(item: $model.question, size: .small) { question in
			UpgradeQuestionSheet(model: model, question: question, format: format)
		}
		.tracksUnsavedEdits(unsavedDraft, isReady: model.suggestions != nil)
		.containerIdentifier("sheet.upgrade")
	}

	private var unsavedDraft: [AnyHashable] {
		[
			model.decided, model.writesNoteInActual, model.kinds, model.displayNames, model.icons,
			model.pendingLabels, model.targets.mapValues(\.text), model.dates,
		]
	}
}

/// The one button that sets everything checked up. It's never off for a missing target (MIG-1.3).
struct UpgradeButton: View {
	let title: String
	let model: UpgradeModel
	let isLong: Bool
	let action: () -> Void

	var body: some View {
		let isSlow = model.isApplying && isLong
		Button(action: action) { Text(title).opacity(isSlow ? 0 : 1) }
			.accessibilityLabel(title)
			.disabled(model.isApplying)
			.overlay {
				if isSlow { ProgressView().controlSize(.small).accessibilityHidden(true) }
			}
			.accessibilityIdentifier("upgrade.apply")
	}
}

struct UpgradeProblem: View {
	let problem: String?

	var body: some View {
		if let problem {
			ProblemNote(text: problem)
				.accessibilityIdentifier("upgrade.problem")
				.revealsInDialog("upgrade.problem")
				.onAppear { AccessibilityNotification.Announcement(problem).post() }
		}
	}
}

/// What a Revert asks before it writes: MIG-5.6's reversed confirm, or
/// MIG-4.7's group picker.
struct UpgradeQuestionSheet: View {
	let model: UpgradeModel
	let question: UpgradeModel.Question
	let format: MoneyFormat
	@State private var groups: [EnvelopeGroup] = []
	@State private var group: String?
	@Environment(\.dismissTakeover) private var dismiss

	var body: some View {
		TakeoverDialog(title) {
			VStack(alignment: .leading, spacing: Spacing.s4) {
				switch question {
				case .kind(_, let change, let effects, let replaces):
					if let replaces {
						Text("You've changed it to \(UpgradeWords.kindName(replaces)) since, and reverting replaces that.")
					}
					Text(UpgradeWords.kindRevert(change, format: format))
						.fixedSize(horizontal: false, vertical: true)
					ForEach(effects, id: \.report) { effect in
						Text(UpgradeWords.effect(effect, format: format)).foregroundStyle(.textSecondary)
					}
				case .group(_, let message):
					Text(message).fixedSize(horizontal: false, vertical: true)
					Picker("Group", selection: $group) {
						Text("Choose a group").tag(String?.none)
						ForEach(groups, id: \.id) { group in
							Text(group.name).tag(String?.some(group.id))
						}
					}
					.accessibilityIdentifier("upgrade.chooseGroup")
				}
			}
		} footer: {
			Button("Cancel", role: .cancel) { model.question = nil }
				.buttonStyle(.secondary)
			switch question {
			case .kind(let key, _, _, _):
				Button("Revert") { Task { await model.revert(key, confirmed: true) } }
					.buttonStyle(.primary)
					.keyboardShortcut(.defaultAction)
					.accessibilityIdentifier("upgrade.confirmRevert")
			case .group(let key, _):
				Button("Move It There") {
					guard let group else { return }
					Task { await model.revert(key, groupID: group) }
				}
				.buttonStyle(.primary)
				.keyboardShortcut(.defaultAction)
				.disabled(group == nil)
			}
		}
		.task {
			if case .group = question {
				groups = await model.liveGroups()
			}
		}
		.tracksUnsavedEdits([group])
	}

	private var title: String {
		switch question {
		case .kind: "Count this envelope as spending again?"
		case .group: "Which group should it go in?"
		}
	}
}
