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
		.focusOnAppear($isNameFocused)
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
