import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// One suggested change as the table shows it: a line for each envelope or goal it touches, then the AI's reason.
struct SuggestionChange: Identifiable {
	struct Figure: Identifiable {
		let id: Int
		let subject: String
		let label: String
		let before: String?
		let after: String
		let tone: VeritasDesign.MoneyTone?

		var spoken: String { MagicMoneyWords.spokenFigure(subject: subject, label: label, before: before, after: after) }
	}

	struct Line: Identifiable {
		let id: Int
		let name: String
		let figures: [Figure]
	}

	let suggestion: Suggestion
	let figures: [Figure]
	let reason: String?

	var id: Suggestion.ID { suggestion.id }

	init(_ suggestion: Suggestion, format: MoneyFormat) {
		self.suggestion = suggestion
		let card = suggestion.card
		// A new goal has no figures before it, only the ones it starts with.
		let isNew = card.figures.allSatisfy { $0.before == .nothing }
		figures = card.figures.enumerated().map { index, figure in
			Figure(
				id: index, subject: figure.subject, label: figure.label, before: isNew ? nil : ProposalWords.value(figure.before, format: format),
				after: ProposalWords.value(figure.after, format: format), tone: figure.afterTone?.design
			)
		}
		reason = card.hasReason ? card.reason : nil
	}

	var isGoal: Bool { suggestion.card.op.hasPrefix("goal.") }

	/// Two figures of one envelope share a line. One alone, as an income category has, names itself.
	var lines: [Line] {
		var lines: [Line] = []
		for figure in figures {
			if let last = lines.last, last.figures.count == 1, last.figures[0].subject == figure.subject {
				lines[lines.count - 1] = Line(id: last.id, name: figure.subject, figures: last.figures + [figure])
			} else {
				lines.append(Line(id: figure.id, name: MagicMoneyWords.received(figure.label, in: figure.subject), figures: [figure]))
			}
		}
		return lines
	}

	var spoken: String {
		([suggestion.card.summary] + figures.map { "\($0.spoken)." } + [reason.map(MagicMoneyWords.spokenReason)].compactMap(\.self)).joined(separator: " ")
	}
}

/// The check boxes of a group's changes.
struct SuggestionChecks {
	let isChecked: (Suggestion) -> Bool
	let isEnabled: Bool
	let current: Suggestion.ID?
	let set: (Bool, Suggestion) -> Void
}

/// What approving a card would change (design/layouts.md §4). It tries the reason under its name, then across the card,
/// then every figure on a line of its own, so one card never mixes them.
struct SuggestionTable: View {
	let changes: [SuggestionChange]
	let toBudget: [ProposalToBudget]
	let format: MoneyFormat
	var checks: SuggestionChecks?

	static let wideName: CGFloat = 240
	static let narrowName: CGFloat = 120

	private var hasReason: Bool { changes.contains { $0.reason != nil } }

	var body: some View {
		if changes.allSatisfy(\.figures.isEmpty), toBudget.isEmpty {
			if let reason = changes.first?.reason { LabeledReason(text: reason) }
		} else {
			Group {
				if let goal = changes.first, goal.isGoal {
					ViewThatFits(in: .horizontal) {
						GoalTable(goal: goal, nameWidth: Self.wideName, reasonIsWide: false)
						GoalTable(goal: goal, nameWidth: Self.narrowName, reasonIsWide: true)
						stacked
					}
				} else {
					ViewThatFits(in: .horizontal) {
						EnvelopeTable(table: self, nameWidth: Self.wideName, reasonIsWide: false)
						EnvelopeTable(table: self, nameWidth: Self.narrowName, reasonIsWide: true)
						stacked
					}
				}
			}
			.font(.text(.body))
			.foregroundStyle(.textPrimary)
		}
	}

	private var stacked: some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			if hasReason {
				Attribution(isPlural: checks != nil)
				CardRule()
			}
			ForEach(changes) { change in
				if change.id != changes.first?.id { CardRule() }
				HStack(alignment: .firstTextBaseline, spacing: Spacing.s2) {
					if let checks { CheckBox(change: change, checks: checks) }
					VStack(alignment: .leading, spacing: Spacing.s2) {
						ForEach(change.figures) { figure in
							VStack(alignment: .leading, spacing: Spacing.s0) {
								Text("\(figure.subject), \(figure.label)")
									.foregroundStyle(.textSecondary)
									.fixedSize(horizontal: false, vertical: true)
								FigurePair(before: figure.before, after: figure.after, tone: figure.tone, isQuiet: isQuiet(change))
							}
							.accessibilityElement(children: .ignore)
							.accessibilityLabel(figure.spoken)
							.accessibilityHidden(checks != nil)
						}
						if let reason = change.reason { ReasonText(text: reason).accessibilityHidden(checks != nil) }
					}
				}
			}
			if !toBudget.isEmpty { CardRule() }
			ForEach(toBudget, id: \.month) { pair in
				VStack(alignment: .leading, spacing: Spacing.s0) {
					Text(MagicMoneyWords.toBudget(in: pair.month))
						.foregroundStyle(.textSecondary)
					FigurePair(before: format.currency(pair.before), after: format.currency(pair.after), tone: pair.afterTone.design)
						.valueChange(pair)
				}
				.accessibilityElement(children: .ignore)
				.accessibilityLabel(spoken(pair))
			}
		}
	}

	fileprivate func isQuiet(_ change: SuggestionChange) -> Bool { checks.map { !$0.isChecked(change.suggestion) } ?? false }

	fileprivate func spoken(_ pair: ProposalToBudget) -> String {
		MagicMoneyWords.spokenFigure(
			subject: MagicMoneyWords.toBudget, label: ProposalWords.month(pair.month), before: format.currency(pair.before), after: format.currency(pair.after)
		)
	}
}

/// A row for each envelope, with Budgeted and Available in columns that line up from row to row.
private struct EnvelopeTable: View {
	let table: SuggestionTable
	let nameWidth: CGFloat
	let reasonIsWide: Bool

	private var checks: SuggestionChecks? { table.checks }
	private var hasReason: Bool { table.changes.contains { $0.reason != nil } }
	private var titles: [String] {
		table.changes.lazy.flatMap(\.lines).first { $0.figures.count == 2 }?.figures.map(\.label) ?? []
	}

	var body: some View {
		let titles = titles
		let hasHeader = hasReason || !titles.isEmpty
		Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: Spacing.s2, verticalSpacing: 0) {
			if hasHeader { header(titles) }
			ForEach(table.changes) { change in
				if hasHeader || change.id != table.changes.first?.id { rule }
				rows(of: change)
			}
			if !table.toBudget.isEmpty { rule }
			ForEach(table.toBudget, id: \.month) { pair in
				GridRow {
					if checks != nil { blank }
					name(MagicMoneyWords.toBudget(in: pair.month))
						.accessibilityLabel(table.spoken(pair))
						.padding(.top, Spacing.s2)
					blanks(3)
					figures(before: table.format.currency(pair.before), after: table.format.currency(pair.after), tone: pair.afterTone.design)
				}
				.valueChange(pair)
			}
		}
		.backgroundPreferenceValue(ChangeBounds.self) { bounds in
			GeometryReader { space in
				if let current = checks?.current, let rect = bounds.filter({ $0.id == current }).map({ space[$0.bounds] }).reduce(nil, { $0?.union($1) ?? $1 }) {
					RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
						.fill(Color.surfaceSelected)
						.frame(width: space.size.width + Spacing.s4, height: rect.height + Spacing.s2)
						.offset(x: -Spacing.s2, y: rect.minY - Spacing.s1)
				}
			}
		}
	}

	private var blank: some View { Color.clear.frame(width: 0, height: 0) }

	private func blanks(_ count: Int) -> some View { ForEach(0..<count, id: \.self) { _ in blank } }

	private var rule: some View {
		CardRule()
			.gridCellUnsizedAxes(.horizontal)
			.padding(.top, Spacing.s2)
	}

	private func header(_ titles: [String]) -> some View {
		GridRow(alignment: .lastTextBaseline) {
			if checks != nil { blank }
			Group {
				if hasReason { Attribution(isPlural: checks != nil) } else { Text(verbatim: " ").accessibilityHidden(true) }
			}
			.frame(minWidth: nameWidth, idealWidth: nameWidth, maxWidth: .infinity, alignment: .leading)
			ForEach(titles, id: \.self) { title in
				blanks(2)
				Text(title)
					.fontWeight(.semibold)
					.fixedSize()
					.frame(width: 0, alignment: .trailing)
					.accessibilityHidden(true)
			}
		}
		.font(.text(.caption))
		.foregroundStyle(.textSecondary)
	}

	@ViewBuilder private func rows(of change: SuggestionChange) -> some View {
		let lines = change.lines
		let isQuiet = table.isQuiet(change)
		ForEach(lines) { line in
			GridRow {
				if let checks {
					if line.id == lines.first?.id { CheckBox(change: change, checks: checks) } else { blank }
				}
				name(line.name)
					.foregroundStyle(isQuiet ? .textSecondary : .textPrimary)
					.accessibilityLabel(line.figures.map(\.spoken).joined(separator: ". "))
					.accessibilityHidden(checks != nil)
					.contentShape(.rect)
					.onTapGesture { if let checks, checks.isEnabled { checks.set(isQuiet, change.suggestion) } }
					.allowsHitTesting(checks != nil)
					.marksBounds(of: change.id)
					.padding(.top, Spacing.s2)
				if line.figures.count == 1 { blanks(3) }
				ForEach(line.figures) { figure in
					figures(before: figure.before, after: figure.after, tone: figure.tone, isQuiet: isQuiet, isSecond: figure.id == line.figures.last?.id)
				}
			}
		}
		if let reason = change.reason {
			if reasonIsWide {
				ReasonText(text: reason)
					.accessibilityHidden(checks != nil)
					.padding(.leading, checks == nil ? 0 : Spacing.s5)
					.frame(maxWidth: .infinity, alignment: .leading)
					.gridCellUnsizedAxes(.horizontal)
					.marksBounds(of: change.id)
					.padding(.top, Spacing.s1)
			} else {
				GridRow {
					if checks != nil { blank }
					ReasonText(text: reason)
						.accessibilityHidden(checks != nil)
						.frame(minWidth: nameWidth, idealWidth: nameWidth, maxWidth: .infinity, alignment: .leading)
						.marksBounds(of: change.id)
						.padding(.top, Spacing.s1)
				}
			}
		}
	}

	private func name(_ text: String) -> some View {
		Text(text)
			.frame(minWidth: nameWidth, idealWidth: nameWidth, maxWidth: .infinity, alignment: .leading)
			.fixedSize(horizontal: false, vertical: true)
	}

	@ViewBuilder private func figures(before: String?, after: String, tone: VeritasDesign.MoneyTone?, isQuiet: Bool = false, isSecond: Bool = true) -> some View {
		Group {
			if let before { BeforeFigure(before) } else { blank }
		}
		.padding(.leading, isSecond ? Spacing.s4 : 0)
		.gridColumnAlignment(.trailing)
		.accessibilityHidden(true)
		Group {
			if before != nil { ChangeArrow() } else { blank }
		}
		AfterAmount(text: after, tone: tone, isQuiet: isQuiet)
			.gridColumnAlignment(.trailing)
			.accessibilityHidden(true)
	}
}

/// A goal's name and reason, with each of its figures beside its label.
private struct GoalTable: View {
	let goal: SuggestionChange
	let nameWidth: CGFloat
	let reasonIsWide: Bool

	private var hasBefore: Bool { goal.figures.contains { $0.before != nil } }

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			if goal.reason != nil || hasBefore {
				header
				CardRule()
			}
			HStack(alignment: .firstTextBaseline, spacing: Spacing.s6) {
				VStack(alignment: .leading, spacing: Spacing.s1) {
					Text(goal.figures.first?.subject ?? "")
						.accessibilityHidden(true)
					if let reason = goal.reason, !reasonIsWide { ReasonText(text: reason) }
				}
				.frame(minWidth: nameWidth, idealWidth: nameWidth, maxWidth: .infinity, alignment: .leading)
				.fixedSize(horizontal: false, vertical: true)
				figures
			}
			if let reason = goal.reason, reasonIsWide { ReasonText(text: reason) }
		}
	}

	private var header: some View {
		HStack(alignment: .lastTextBaseline, spacing: Spacing.s2) {
			Group {
				if goal.reason != nil { Attribution(isPlural: false) } else { Color.clear.frame(height: 0) }
			}
			.frame(maxWidth: .infinity, alignment: .leading)
			if hasBefore {
				Text(MagicMoneyWords.before).fontWeight(.semibold)
				ChangeArrow().font(.text(.body)).hidden()
				ZStack(alignment: .trailingFirstTextBaseline) {
					ForEach(goal.figures) { AfterAmount(text: $0.after, tone: $0.tone).font(.text(.body)).hidden() }
					Text(MagicMoneyWords.after).fontWeight(.semibold)
				}
			}
		}
		.font(.text(.caption))
		.foregroundStyle(.textSecondary)
	}

	private var figures: some View {
		Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: Spacing.s2, verticalSpacing: Spacing.s2) {
			ForEach(goal.figures) { figure in
				GridRow {
					Text(figure.label)
						.foregroundStyle(.textSecondary)
						.fixedSize()
						.padding(.trailing, Spacing.s2)
					if hasBefore {
						BeforeFigure(figure.before ?? "")
							.gridColumnAlignment(.trailing)
						ChangeArrow()
					}
					AfterAmount(text: figure.after, tone: figure.tone)
						.gridColumnAlignment(.trailing)
				}
				.accessibilityElement(children: .ignore)
				.accessibilityLabel(figure.spoken)
			}
		}
	}
}

/// A line as light as the card's own.
struct CardRule: View {
	var body: some View {
		Rectangle()
			.fill(Color.separator)
			.frame(height: 1)
			.accessibilityHidden(true)
	}
}

private struct CheckBox: View {
	let change: SuggestionChange
	let checks: SuggestionChecks

	/// Half a capital letter, so the box is level with the name beside it.
	private static let capMiddle: CGFloat = 4.5

	var body: some View {
		Toggle(change.spoken, isOn: Binding(get: { checks.isChecked(change.suggestion) }, set: { checks.set($0, change.suggestion) }))
			.toggleStyle(.checkbox).veritasToggle()
			.labelsHidden()
			.disabled(!checks.isEnabled)
			.alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + Self.capMiddle }
			.accessibilityLabel(change.spoken)
			.accessibilityIdentifier("suggestion.check.\(change.suggestion.card.changeId)")
			.id(change.id)
	}
}

private struct FigurePair: View {
	let before: String?
	let after: String
	let tone: VeritasDesign.MoneyTone?
	var isQuiet = false

	var body: some View {
		HStack(alignment: .firstTextBaseline, spacing: Spacing.s2) {
			if let before {
				BeforeFigure(before)
				ChangeArrow()
			}
			AfterAmount(text: after, tone: tone, isQuiet: isQuiet)
		}
	}
}

/// A figure in its tone, or gray in a change that isn't checked.
private struct AfterAmount: View {
	let text: String
	let tone: VeritasDesign.MoneyTone?
	var isQuiet = false

	var body: some View {
		HStack(alignment: .firstTextBaseline, spacing: Spacing.s1) {
			if !isQuiet, let symbol = tone?.symbol {
				Image(systemName: symbol)
					.imageScale(.small)
			}
			AfterFigure(text, font: .figures(.body, weight: isQuiet ? .regular : .semibold))
		}
		.foregroundStyle(isQuiet ? .textSecondary : tone.map { Color($0.text) } ?? .textPrimary)
	}
}

/// The AI's own words, whole and in quotes (PROP-9.7).
private struct ReasonText: View {
	let text: String

	var body: some View {
		Text("\u{201C}\(text)\u{201D}")
			.font(.text(.body))
			.foregroundStyle(.textSecondary)
			.fixedSize(horizontal: false, vertical: true)
			.textSelection(.enabled)
			.accessibilityLabel(MagicMoneyWords.spokenReason(text))
			.accessibilityIdentifier("suggestion.reason")
	}
}

/// Whose words the quoted lines are, over the column they're in.
private struct Attribution: View {
	let isPlural: Bool

	var body: some View {
		HStack(alignment: .lastTextBaseline, spacing: Spacing.s1) {
			Text(isPlural ? MagicMoneyWords.quotedLines : MagicMoneyWords.quotedLine)
				.fixedSize(horizontal: false, vertical: true)
				.accessibilityHidden(true)
			WhatsThis(MagicMoneyWords.aiSays, MagicMoneyWords.columnsHelp)
		}
		.font(.text(.caption))
		.foregroundStyle(.textSecondary)
	}
}

/// A reason with no name above it to say whose it is, on a rule or a change we couldn't read.
private struct LabeledReason: View {
	let text: String

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s1) {
			HStack(alignment: .firstTextBaseline, spacing: Spacing.s1) {
				Text(MagicMoneyWords.aiSays)
					.accessibilityHidden(true)
				WhatsThis(MagicMoneyWords.aiSays, MagicMoneyWords.aiSaysHelp)
			}
			.font(.text(.caption))
			.foregroundStyle(.textSecondary)
			ReasonText(text: text)
		}
	}
}

/// Where a change's rows are, so the one the keys are on can be marked as a whole.
private struct ChangeBounds: PreferenceKey {
	struct Row {
		let id: Suggestion.ID
		let bounds: Anchor<CGRect>
	}

	static var defaultValue: [Row] { [] }
	static func reduce(value: inout [Row], nextValue: () -> [Row]) { value += nextValue() }
}

private extension View {
	func marksBounds(of id: Suggestion.ID) -> some View {
		anchorPreference(key: ChangeBounds.self, value: .bounds) { [ChangeBounds.Row(id: id, bounds: $0)] }
	}
}
