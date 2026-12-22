import AppKit
import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// R-GOAL-1: a name, a target, an optional date, and an optional icon and color.
struct NewGoalSheet: View {
	let goals: GoalsScreenModel
	@State private var name = ""
	@State private var target: AmountFieldModel
	@State private var hasDate = true
	@State private var date = Calendar.current.date(byAdding: .month, value: 6, to: AppClock.shared.now) ?? AppClock.shared.now
	@State private var icon: String?
	@State private var color = Color(ColorToken.moneyIncomeFill)
	@State private var usesColor = false
	@State private var showsMore = false
	@FocusState private var isNameFocused: Bool
	@Environment(\.dismissTakeover) private var dismiss

	static let icons = Array(GoalIcon.drawableSymbols.prefix(8))

	init(goals: GoalsScreenModel) {
		self.goals = goals
		_target = State(initialValue: AmountFieldModel(amount: 0, style: goals.numberStyle, reader: goals.reader))
	}

	var body: some View {
		TakeoverDialog("New goal") {
			VStack(alignment: .leading, spacing: Spacing.s4) {
			GroupedRows {
				LabeledRow("Name") {
					TextField("Name", text: $name)
						.veritasField()
						.labelsHidden()
						.frame(width: 240)
						.focused($isNameFocused)
						.accessibilityIdentifier("newGoal.name")
				}
				Divider().padding(.leading, Spacing.s4)
				LabeledRow("Target") {
					AmountTextField(field: target, takesFocus: false) { exit in
						if exit == .cancel { dismiss() }
					}
					.frame(width: 140, height: Size.control)
				}
				Divider().padding(.leading, Spacing.s4)
				LabeledRow("Target date") {
					HStack {
						Toggle("Target date", isOn: $hasDate).labelsHidden()
						DatePicker("Target date", selection: $date, in: AppClock.shared.now..., displayedComponents: .date)
							.veritasDatePicker()
							.labelsHidden()
							.disabled(!hasDate)
					}
				}
			}
			MoreOptions(identifier: "newGoal.more", isExpanded: $showsMore) {
				GroupedRows {
					LabeledRow("Icon") {
						Picker("Icon", selection: $icon) {
							Text("None").tag(String?.none)
							ForEach(Self.icons, id: \.self) { symbol in
								Image(systemName: symbol).tag(String?.some(symbol))
							}
						}
						.labelsHidden()
						.fixedSize()
					}
					Divider().padding(.leading, Spacing.s4)
					LabeledRow("Color") {
						HStack {
							Toggle("Color", isOn: $usesColor).labelsHidden()
							ColorPicker("Color", selection: $color, supportsOpacity: false)
								.labelsHidden()
								.disabled(!usesColor)
						}
					}
				}
			}
			if let problem = target.problem {
				ProblemNote(text: problem)
			}
			}
		} footer: {
			Button("Cancel", role: .cancel) { dismiss() }
				.buttonStyle(.secondary)
			Button("Create Goal", action: create)
				.buttonStyle(.primary)
				.keyboardShortcut(.defaultAction)
				.disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
				.accessibilityIdentifier("newGoal.create")
		}
		.defaultFocus($isNameFocused, true)
		.onAppear { isNameFocused = true }
		.tracksUnsavedEdits([name, target.text, hasDate, date, icon, usesColor, usesColor ? Self.hex(color) : nil])
		.containerIdentifier("sheet.newGoal")
	}

	private func create() {
		Task {
			guard let amount = await target.commit() else { return }
			let hex = usesColor ? Self.hex(color) : nil
			if await goals.create(name: name.trimmingCharacters(in: .whitespaces), target: amount, date: hasDate ? date : nil, icon: icon, color: hex) {
				dismiss()
			}
		}
	}

	/// `#rrggbb`, as Actual stores colors.
	static func hex(_ color: Color) -> String? {
		guard let rgb = NSColor(color).usingColorSpace(.sRGB) else { return nil }
		let parts = [rgb.redComponent, rgb.greenComponent, rgb.blueComponent].map { Int(($0 * 255).rounded()) }
		return String(format: "#%02x%02x%02x", parts[0], parts[1], parts[2])
	}
}

/// R-GOAL-4 and D66: release the leftover to an envelope as a budget move,
/// optionally move later months' budget too, then hide the goal.
struct CloseGoalSheet: View {
	let goals: GoalsScreenModel
	let goal: GoalSummary
	@State private var destinations: GoalsScreenModel.CloseDestinations?
	@State private var destination: String?
	@State private var preview: GoalClosePreview?
	@State private var alsoMoveLater = false
	@Environment(\.dismissTakeover) private var dismiss
	@Environment(ToastCenter.self) private var toasts: ToastCenter?

	init(goals: GoalsScreenModel, goal: GoalSummary, destinations: GoalsScreenModel.CloseDestinations? = nil, preview: GoalClosePreview? = nil) {
		self.goals = goals
		self.goal = goal
		_destinations = State(initialValue: destinations)
		_preview = State(initialValue: preview)
	}

	private var destinationName: String {
		destinations?.envelopes.first { $0.id == destination }?.name ?? "To Budget"
	}

	var body: some View {
		TakeoverDialog("Close \(goal.name)?") {
			VStack(alignment: .leading, spacing: Spacing.s4) {
			VStack(alignment: .leading, spacing: Spacing.s3) {
				if let preview {
					Label {
						Text(preview.leftover >= 0
							? "\(goals.format.currency(preview.leftover)) is left in this goal."
							: "This goal is \(goals.format.currency(-preview.leftover)) over.")
					} icon: {
						Image(systemName: preview.leftover >= 0 ? "checkmark.circle" : "exclamationmark.triangle")
					}
					.font(.text(.body, weight: .semibold))
					.foregroundStyle(preview.leftover >= 0 ? Color.textPrimary : Color(ColorToken.moneyOverspent))
				}
				HStack {
					Text(preview.map { $0.leftover >= 0 ? "Move it to" : "Cover it from" } ?? "Move it to")
						.foregroundStyle(.textSecondary)
					EnvelopePicker(title: "Destination", selection: $destination, envelopes: destinations?.envelopes ?? [], format: goals.format)
				}
				if let preview, let before = destinations?.available(destination) {
					HStack(spacing: Spacing.s2) {
						Text("\(destinationName) available")
						Spacer()
						Text(goals.format.amount(before)).font(.figures(.body, weight: .semibold))
						Image(systemName: "arrow.right").imageScale(.small)
						Text(goals.format.amount(preview.destinationAvailableAfter)).font(.figures(.body, weight: .semibold))
					}
					.foregroundStyle(.textSecondary)
				}
				if let preview, preview.destinationAvailableAfter < 0 {
					ProblemNote(text: "\(destinationName) will be \(goals.format.currency(-preview.destinationAvailableAfter)) over.")
						.accessibilityIdentifier("closeGoal.warning")
				}
			}
			.padding(Spacing.s4)
			.frame(maxWidth: .infinity, alignment: .leading)
			.background(.surfaceHover, in: .rect(cornerRadius: Radius.section))
			if let later = preview?.laterBudget, !later.isEmpty {
				Toggle(isOn: $alsoMoveLater) {
					VStack(alignment: .leading, spacing: Spacing.s0) {
						Text("Also move budget from later months to \(destinationName)")
						Text(later.map { "\(GoalWords.monthYear($0.month)) \(goals.format.amount($0.amount))" }.joined(separator: ", "))
							.font(.text(.caption))
							.foregroundStyle(.textSecondary)
					}
				}
				.toggleStyle(.checkbox).veritasToggle()
				.accessibilityIdentifier("closeGoal.alsoMoveLater")
			}
			}
		} footer: {
			Button("Cancel", role: .cancel) { dismiss() }
				.buttonStyle(.secondary)
			Button("Close Goal") {
				Task {
					if await goals.close(goal, releaseTo: destination, alsoMoveLater: alsoMoveLater) {
						dismiss()
						toasts?.offerUndo("Closed \(goal.name)", in: goals.workspace)
					}
				}
			}
			.buttonStyle(.primary)
			.keyboardShortcut(.defaultAction)
			.accessibilityIdentifier("closeGoal.close")
		}
		.task {
			destinations = await goals.destinations()
		}
		// A new destination cancels the previous preview, so a slow one can't
		// overwrite the warning for the envelope now chosen.
		.task(id: destination) {
			let latest = await goals.preview(close: goal, releaseTo: destination)
			guard !Task.isCancelled else { return }
			preview = latest
		}
		.tracksUnsavedEdits([destination, alsoMoveLater], isReady: destinations != nil)
		.containerIdentifier("sheet.closeGoal")
	}
}

/// A new target or date on an open goal; a closed one is reopened first.
struct RetargetGoalSheet: View {
	let goals: GoalsScreenModel
	let goal: GoalSummary
	@State private var target: AmountFieldModel
	@State private var hasDate: Bool
	@State private var date: Date
	@Environment(\.dismissTakeover) private var dismiss

	init(goals: GoalsScreenModel, goal: GoalSummary) {
		self.goals = goals
		self.goal = goal
		_target = State(initialValue: AmountFieldModel(amount: goal.target, style: goals.numberStyle, reader: goals.reader))
		_hasDate = State(initialValue: goal.targetMonth != nil)
		_date = State(initialValue: goal.targetMonth.flatMap(GoalWords.date) ?? AppClock.shared.now)
	}

	var body: some View {
		TakeoverDialog("Change target for \(goal.name)") {
			VStack(alignment: .leading, spacing: Spacing.s4) {
			GroupedRows {
				LabeledRow("Target") {
					AmountTextField(field: target) { exit in
						if exit == .cancel { dismiss() } else { save() }
					}
					.frame(width: 140, height: Size.control)
				}
				Divider().padding(.leading, Spacing.s4)
				LabeledRow("Target date") {
					HStack {
						Toggle("Target date", isOn: $hasDate).labelsHidden()
						DatePicker("Target date", selection: $date, displayedComponents: .date)
							.veritasDatePicker()
							.labelsHidden()
							.disabled(!hasDate)
					}
				}
			}
			if let problem = target.problem {
				ProblemNote(text: problem)
			}
			}
		} footer: {
			Button("Cancel", role: .cancel) { dismiss() }
				.buttonStyle(.secondary)
			Button("Save Target", action: save)
				.buttonStyle(.primary)
				.keyboardShortcut(.defaultAction)
		}
		.tracksUnsavedEdits([target.text, hasDate, date])
		.containerIdentifier("sheet.retargetGoal")
	}

	private func save() {
		Task {
			guard let amount = await target.commit() else { return }
			if await goals.retarget(goal, target: amount, date: hasDate ? date : nil) { dismiss() }
		}
	}
}
