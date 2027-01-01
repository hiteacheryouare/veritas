import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// The switch that lets AI apps on this Mac read this budget. Turning it on
/// always asks first (docs/finance/proposals.md PROP-10.1), whoever shows it.
/// Settings › Magic Money shows it as a grouped row; Magic Money already has
/// it in a card, so there it is a plain row.
struct AIAppAccessToggle: View {
	let workspace: WorkspaceModel
	@Bindable var bridge: BridgeModel
	var isInCard = false
	@State private var isAskingConsent = false
	@State private var isConfirmingOff = false

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			if isInCard {
				HStack(spacing: Spacing.s4) {
					Text(MagicMoneyWords.accessToggle)
						.fixedSize(horizontal: false, vertical: true)
					Spacer(minLength: 0)
					toggle
				}
				.font(.text(.body))
				.frame(minHeight: Size.row)
				.reportsFrame("bridge.row")
			} else {
				GroupedRows {
					LabeledRow(MagicMoneyWords.accessToggle) { toggle }
						.settingsTarget("magicMoney.access")
				}
			}
			if let reason = bridge.unavailableReason {
				Text(reason)
					.font(.text(.caption))
					.foregroundStyle(.textSecondary)
					.accessibilityIdentifier("settings.bridge.unavailable")
			}
			if let problem = bridge.problem {
				ProblemNote(text: problem)
					.accessibilityIdentifier("settings.bridge.problem")
			}
		}
		.takeover(isPresented: $isAskingConsent, size: .medium) {
			AIAccessConsent(workspace: workspace, bridge: bridge)
		}
		.takeoverConfirm(MagicMoneyWords.turnOffQuestion, isPresented: $isConfirmingOff, message: MagicMoneyWords.turnOffLine) {
			ConfirmButton(MagicMoneyWords.turnOff) { Task { await bridge.turnOff() } }
				.accessibilityIdentifier("settings.bridge.confirmOff")
		}
	}

	private var toggle: some View {
		HStack(spacing: Spacing.s2) {
			WhenBusy(bridge.isTurningOn) { WorkingMark("Turning on AI access") }
			accessSwitch
		}
	}

	private var accessSwitch: some View {
		Toggle(MagicMoneyWords.accessToggle, isOn: Binding(
			get: { bridge.isOn },
			set: { isOn in
				if isOn { isAskingConsent = true } else { isConfirmingOff = true }
			}
		))
		.toggleStyle(.switch).veritasToggle()
		.labelsHidden()
		.disabled(!bridge.isOn && !bridge.canTurnOn)
		.accessibilityIdentifier("settings.bridge")
	}
}

/// What someone is told before an AI app can read their budget (PROP-10). It
/// is the only place that turns the connection on, and what they choose to
/// hide here is in force before anything can be read.
struct AIAccessConsent: View {
	let workspace: WorkspaceModel
	let bridge: BridgeModel
	@State private var choices: SnapshotChoices
	@State private var names = BudgetNames.empty
	@State private var showsEverything = false
	@State private var isChoosing: Bool
	@Environment(\.dismissTakeover) private var dismiss

	init(workspace: WorkspaceModel, bridge: BridgeModel, isChoosing: Bool = false) {
		self.workspace = workspace
		self.bridge = bridge
		_choices = State(initialValue: bridge.choices)
		_isChoosing = State(initialValue: isChoosing)
	}

	var body: some View {
		TakeoverDialog(MagicMoneyWords.Consent.title, tone: .warning) {
			Group {
				if isChoosing { chooser } else { question }
			}
			.containerIdentifier("bridge.consent")
		} footer: {
			if isChoosing {
				Button(MagicMoneyWords.Consent.back) { isChoosing = false }
					.buttonStyle(.secondary)
					.keyboardShortcut(.defaultAction)
					.accessibilityIdentifier("bridge.consent.back")
			} else {
				Button("Cancel", role: .cancel) { dismiss() }
					.buttonStyle(.secondary)
					.keyboardShortcut(.defaultAction)
					.accessibilityIdentifier("bridge.consent.cancel")
				Button(MagicMoneyWords.Consent.allow) {
					bridge.choices = choices
					Task { await bridge.turnOn() }
					dismiss()
				}
				.buttonStyle(.primary)
				.accessibilityIdentifier("bridge.consent.allow")
			}
		}
		.tracksUnsavedEdits(choices)
		.task { names = await workspace.budgetNames() }
	}

	private var question: some View {
		VStack(alignment: .leading, spacing: Spacing.s5) {
			Text(MagicMoneyWords.Consent.line)
				.font(.text(.body))
				.foregroundStyle(.textPrimary)
				.fixedSize(horizontal: false, vertical: true)
			VStack(alignment: .leading, spacing: Spacing.s3) {
				VStack(alignment: .leading, spacing: Spacing.s0) {
					TakeoverFact(MagicMoneyWords.Consent.canRead(choices), symbol: "eye")
					MoreOptions(MagicMoneyWords.Consent.everything, identifier: "bridge.consent.everything", isExpanded: $showsEverything) {
						VStack(alignment: .leading, spacing: Spacing.s1) {
							ForEach(MagicMoneyWords.Consent.everythingItReads(choices), id: \.self) { line in
								Text(line)
									.fixedSize(horizontal: false, vertical: true)
							}
						}
						.font(.text(.body))
						.foregroundStyle(.textSecondary)
					}
					.padding(.leading, Size.symbol + Spacing.s3)
				}
				TakeoverFact(MagicMoneyWords.Consent.company, symbol: "building.2")
				TakeoverFact(MagicMoneyWords.Consent.approval, symbol: "checkmark")
			}
			VStack(alignment: .leading, spacing: Spacing.s2) {
				SectionTitle(MagicMoneyWords.Consent.share)
				GroupedRows {
					LabeledRow(SnapshotChoicesForm.hidePayees) {
						Toggle(SnapshotChoicesForm.hidePayees, isOn: $choices.hidePayees)
							.toggleStyle(.switch).veritasToggle()
							.labelsHidden()
							.accessibilityIdentifier("bridge.consent.hidePayees")
					}
					LabeledRow(SnapshotChoicesForm.amounts) {
						SnapshotAmountsPicker(amounts: $choices.amounts)
							.labelsHidden()
							.accessibilityIdentifier("bridge.consent.amounts")
					}
					LabeledRow(MagicMoneyWords.Consent.accountsAndEnvelopes) {
						HStack(spacing: Spacing.s3) {
							Text(MagicMoneyWords.Consent.leftOut(choices.leftOutAccountIds.count + choices.leftOutCategoryIds.count))
								.foregroundStyle(.textSecondary)
							Button(MagicMoneyWords.Consent.choose) { isChoosing = true }
								.buttonStyle(.secondary)
								.accessibilityIdentifier("bridge.consent.choose")
						}
					}
				}
				Group {
					Text(SnapshotChoicesForm.leftOutNote)
					if choices.amounts == .percent { Text(SnapshotChoicesForm.percentNote) }
					Text(MagicMoneyWords.Consent.turnedOff)
				}
				.font(.text(.caption))
				.foregroundStyle(.textSecondary)
				.fixedSize(horizontal: false, vertical: true)
				.padding(.leading, Spacing.s1)
			}
		}
	}

	private var chooser: some View {
		VStack(alignment: .leading, spacing: Spacing.s4) {
			Text(MagicMoneyWords.Consent.chooseLine)
				.font(.text(.body))
				.foregroundStyle(.textPrimary)
				.fixedSize(horizontal: false, vertical: true)
			VStack(alignment: .leading, spacing: Spacing.s2) {
				SectionTitle(MagicMoneyWords.Consent.accounts)
				SharedItems(groups: SharedItemGroup.accounts(names), leftOut: $choices.leftOutAccountIds)
					.padding(.leading, Spacing.s1)
			}
			VStack(alignment: .leading, spacing: Spacing.s2) {
				SectionTitle(MagicMoneyWords.Consent.envelopes)
				SharedItems(groups: SharedItemGroup.envelopes(names), leftOut: $choices.leftOutCategoryIds)
					.padding(.leading, Spacing.s1)
			}
		}
	}
}

/// Settings › Magic Money: the switch, and the way to Connect, where the setup lives.
struct MagicMoneySettingsView: View {
	let model: WorkspaceModel

	var body: some View {
		if let bridge = model.bridge {
			VStack(alignment: .leading, spacing: Spacing.s3) {
				AIAppAccessToggle(workspace: model, bridge: bridge)
				Button(MagicMoneyWords.settingsLink) {
					model.openMagicMoney(.connection)
				}
				.buttonStyle(.ghost)
				.accessibilityIdentifier("settings.bridge.setUp")
			}
			.padding(Spacing.s5)
			.frame(maxWidth: 640, alignment: .leading)
			.frame(maxWidth: .infinity, alignment: .leading)
		}
	}
}
