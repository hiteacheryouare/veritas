import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// Move budget between envelopes, or to and from To Budget (R-BUD-4). It's a
/// budget move, never a transaction.
struct MoveBudgetSheet: View {
	let screen: BudgetScreenModel
	@State private var from: String?
	@State private var to: String?
	@State private var field: AmountFieldModel
	@State private var isMoving = false
	@Environment(\.dismissTakeover) private var dismiss

	init(screen: BudgetScreenModel, from: String?) {
		self.screen = screen
		let start = from.flatMap { id in screen.spendingEnvelopes.first { $0.id == id } }
		_from = State(initialValue: start?.id)
		_field = State(initialValue: AmountFieldModel(amount: max(start?.available ?? 0, 0), style: screen.numberStyle, reader: screen.reader))
	}

	var body: some View {
		TakeoverDialog("Move budget") {
			VStack(alignment: .leading, spacing: Spacing.s4) {
			GroupedRows {
				LabeledRow("From") { EnvelopePicker(title: "From", selection: $from, envelopes: screen.spendingEnvelopes, format: screen.format) }
				Divider().padding(.leading, Spacing.s4)
				LabeledRow("To") { EnvelopePicker(title: "To", selection: $to, envelopes: screen.spendingEnvelopes, format: screen.format) }
				Divider().padding(.leading, Spacing.s4)
				LabeledRow("Amount") {
					AmountTextField(field: field) { exit in
						switch exit {
						case .cancel: dismiss()
						default: move()
						}
					}
					.frame(width: 140)
				}
			}
			if let problem = field.problem ?? sameEnvelope {
				ProblemNote(text: problem)
			}
			}
		} footer: {
			Button("Cancel", role: .cancel) { dismiss() }
				.buttonStyle(.secondary)
			Button("Move Budget", action: move)
				.buttonStyle(.primary)
				.keyboardShortcut(.defaultAction)
				.disabled(sameEnvelope != nil)
				.accessibilityIdentifier("moveBudget.move")
		}
		.tracksUnsavedEdits([from, to, field.text])
		.containerIdentifier("sheet.moveBudget")
	}

	private var sameEnvelope: String? {
		from == to ? "From and To can't be the same." : nil
	}

	private func move() {
		guard sameEnvelope == nil, !isMoving, !NSEvent.isRepeatClick(NSApp.currentEvent) else { return }
		isMoving = true
		Task {
			if let amount = await field.commit(), await screen.moveBudget(amount: amount, from: from, to: to) {
				dismiss()
			} else {
				isMoving = false
			}
		}
	}
}

/// To Budget, then every envelope with what it has available.
struct EnvelopePicker: View {
	let title: String
	@Binding var selection: String?
	let envelopes: [EnvelopeRow]
	let format: MoneyFormat

	var body: some View {
		Picker(title, selection: $selection) {
			Text("To Budget").tag(String?.none)
			Divider()
			ForEach(envelopes, id: \.id) { envelope in
				Text("\(envelope.name)  \(format.amount(envelope.available))").tag(String?.some(envelope.id))
			}
		}
		.formPicker()
		.help(envelopes.first { $0.id == selection }?.name ?? "")
		.accessibilityIdentifier("moveBudget.\(title.lowercased())")
	}
}

/// Cover overspending from To Budget or an envelope with money left (R-BUD-4).
struct CoverPopover: View {
	static let width: CGFloat = 300
	static let arrowEdge = Edge.leading
	let screen: BudgetScreenModel
	let envelope: EnvelopeRow
	@State private var from: String?
	@State private var isCovering = false
	let split: (BudgetSplitModel) -> Void
	let close: () -> Void

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s3) {
			Text("Cover \(screen.format.amount(-envelope.available)) overspent")
				.font(.text(.heading, weight: .semibold))
			EnvelopePicker(title: "From", selection: $from, envelopes: screen.sources.filter { $0.id != envelope.id }, format: screen.format)
			HStack {
				Button(SplitWords.splitItem) {
					close()
					split(screen.coverSplitter(for: envelope, from: from))
				}
				.buttonStyle(.ghost)
				.accessibilityIdentifier("cover.split")
				Spacer()
				Button("Cover") {
					guard !isCovering, !NSEvent.isRepeatClick(NSApp.currentEvent) else { return }
					isCovering = true
					Task {
						if await screen.coverOverspending(envelope.id, from: from) { close() } else { isCovering = false }
					}
				}
				.buttonStyle(.primary)
				.keyboardShortcut(.defaultAction)
				.accessibilityIdentifier("cover.cover")
			}
		}
		.padding(Spacing.s4)
		.frame(width: Self.width)
		.containerIdentifier("popover.cover")
	}
}

struct HoldPopover: View {
	let screen: BudgetScreenModel
	@State private var field: AmountFieldModel
	@State private var press = OpeningPress()
	@State private var isHolding = false
	let close: () -> Void

	init(screen: BudgetScreenModel, toBudget: Int64, close: @escaping () -> Void) {
		self.screen = screen
		self.close = close
		_field = State(initialValue: AmountFieldModel(amount: toBudget, style: screen.numberStyle, reader: screen.reader))
	}

	var body: some View {
		if let preview = screen.holdConfirming?.preview {
			confirmation(preview)
		} else {
			entry
		}
	}

	private func confirmation(_ preview: HoldPreview) -> some View {
		VStack(alignment: .leading, spacing: Spacing.s3) {
			Text("Hold for next month")
				.font(.text(.heading, weight: .semibold))
			ForEach(ToBudgetWords.holdPlan(preview, format: screen.format), id: \.self) { line in
				Text(line)
			}
			Text(ToBudgetWords.oldScalePlanNote)
				.font(.text(.caption))
				.foregroundStyle(.textSecondary)
				.fixedSize(horizontal: false, vertical: true)
				.accessibilityIdentifier("toBudget.confirm.note")
			HStack {
				Spacer()
				Button("Back") { screen.cancelConfirmation() }
					.buttonStyle(.secondary)
					.accessibilityIdentifier("toBudget.confirm.back")
				Button("Hold", action: confirm)
				.buttonStyle(.primary)
				.keyboardShortcut(.defaultAction)
				.accessibilityIdentifier("toBudget.confirm")
			}
		}
		.padding(Spacing.s4)
		.frame(width: 260)
		.onAppear { press.shownAgain() }
	}

	private func confirm() {
		guard !press.isStillArriving(), let shown = screen.holdConfirming?.preview else { return }
		Task {
			if await screen.confirmHold() { return close() }
			press.shownAgain()
			if let now = screen.holdConfirming?.preview, now != shown {
				AccessibilityNotification.Announcement(ToBudgetWords.holdPlan(now, format: screen.format).joined(separator: ". ")).post()
			}
		}
	}

	private var entry: some View {
		VStack(alignment: .leading, spacing: Spacing.s3) {
			Text("Hold for next month")
				.font(.text(.heading, weight: .semibold))
			AmountTextField(field: field) { exit in
				if exit == .cancel { close() } else { hold() }
			}
			.frame(width: 160)
			if let problem = field.problem {
				ProblemNote(text: problem)
			}
			HStack {
				Spacer()
				Button("Hold", action: hold)
					.buttonStyle(.primary)
					.keyboardShortcut(.defaultAction)
			}
		}
		.padding(Spacing.s4)
		.frame(width: 260)
	}

	private func hold() {
		guard !isHolding else { return }
		isHolding = true
		Task {
			defer { isHolding = false }
			guard let amount = await field.commit() else { return }
			if await screen.startHold(amount) { close() }
		}
	}
}

/// A category's note (R-BUD-6). Clearing it removes the note.
struct NotePopover: View {
	let screen: BudgetScreenModel
	let envelope: EnvelopeRow
	let close: () -> Void

	var body: some View {
		NoteEditor(title: envelope.name, note: envelope.note, close: close) { text in
			await screen.setNote(envelope.id, text)
		}
	}
}

/// A category group's note. Clearing it removes the note.
struct GroupNotePopover: View {
	let screen: BudgetScreenModel
	let group: EnvelopeGroup
	let close: () -> Void

	var body: some View {
		NoteEditor(title: group.name, note: group.note, close: close) { text in
			await screen.setGroupNote(group.id, text)
		}
	}
}

struct NoteEditor: View {
	let title: String
	let save: (String) async -> Void
	let close: () -> Void
	@State private var text: String

	init(title: String, note: String?, close: @escaping () -> Void, save: @escaping (String) async -> Void) {
		self.title = title
		self.close = close
		self.save = save
		_text = State(initialValue: note ?? "")
	}

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s3) {
			Text(title)
				.font(.text(.heading, weight: .semibold))
			TextEditor(text: $text)
				.font(.text(.body))
				.frame(width: 280, height: 100)
				.accessibilityIdentifier("note.text")
			HStack {
				Spacer()
				Button("Cancel", role: .cancel, action: close)
					.buttonStyle(.secondary)
					.keyboardShortcut(.cancelAction)
				Button("Save Note") {
					Task {
						await save(text)
						close()
					}
				}
				.buttonStyle(.primary)
				.accessibilityIdentifier("note.save")
			}
		}
		.padding(Spacing.s4)
	}
}
