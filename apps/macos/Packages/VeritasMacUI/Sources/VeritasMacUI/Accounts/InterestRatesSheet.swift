import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// A typed rate with its unit after it.
struct RateField: View {
	let title: String
	@Binding var text: String
	/// For a field whose row doesn't name it.
	var prompt = ""
	var unit = "%"
	let identifier: String
	@FocusState.Binding var isFocused: Bool

	var body: some View {
		HStack(spacing: Spacing.s1) {
			TextField(title, text: $text, prompt: Text(prompt))
				.labelsHidden()
				.multilineTextAlignment(.trailing)
				.font(.figures(.body))
				.focused($isFocused)
				.veritasField()
				.frame(width: 80)
				.accessibilityIdentifier(identifier)
			Text(unit)
				.foregroundStyle(.textSecondary)
				.fixedSize()
				.accessibilityHidden(true)
		}
	}
}

/// A form row whose label has a line under it.
struct CaptionedRow<Control: View>: View {
	let title: String
	let caption: String?
	@ViewBuilder let control: Control

	init(_ title: String, caption: String?, @ViewBuilder control: () -> Control) {
		self.title = title
		self.caption = caption
		self.control = control()
	}

	var body: some View {
		HStack(spacing: Spacing.s4) {
			VStack(alignment: .leading, spacing: Spacing.s0) {
				Text(title)
				if let caption {
					Text(caption)
						.font(.text(.caption))
						.foregroundStyle(.textSecondary)
				}
			}
			.fixedSize(horizontal: false, vertical: true)
			.frame(maxWidth: .infinity, alignment: .leading)
			control
				.environment(\.amountFieldLabel, title)
				.accessibilityHint(caption ?? "")
		}
		.font(.text(.body))
		.padding(.horizontal, Spacing.s4)
		.padding(.vertical, Spacing.s1)
		.frame(minHeight: Size.row)
	}
}

/// One rate, changed in a step: it opens on today's with the figure selected, and Return saves it.
struct RatePopover: View {
	@Bindable var model: RateEditorModel
	/// Leads the footer when there's an All Rates to go to.
	var allRates: (() -> Void)?
	let close: () -> Void
	@State private var date: Date?
	@State private var showsMore = false
	@State private var press = SavePress()
	@FocusState private var isRateFocused: Bool

	init(model: RateEditorModel, allRates: (() -> Void)? = nil, close: @escaping () -> Void) {
		self.model = model
		self.allRates = allRates
		self.close = close
		_date = State(initialValue: model.startsToday ? nil : model.from)
	}

	private var today: Date { CivilDate.date(WorkspaceModel.today()) ?? AppClock.shared.now }
	private var tomorrow: Date { Calendar.current.civil.date(byAdding: .day, value: 1, to: today) ?? today }

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s3) {
			Text(InterestWords.interestRate)
				.font(.text(.heading, weight: .semibold))
			Grid(alignment: .leading, horizontalSpacing: Spacing.s2, verticalSpacing: Spacing.s2) {
				GridRow {
					PopoverLabel(InterestWords.rate)
					RateField(title: InterestWords.rate, text: $model.rateText, unit: model.basis == .apy ? "% APY" : "%", identifier: "rate.value", isFocused: $isRateFocused)
						.onSubmit(save)
				}
				if model.hasDate {
					GridRow(alignment: .firstTextBaseline) {
						PopoverLabel(InterestWords.from)
						if model.editing == nil {
							DateChoice(title: InterestWords.from, other: model.words.todayChoice, date: $date, start: tomorrow, stacks: true, identifier: "rate.from")
						} else {
							DatePicker(InterestWords.from, selection: $model.from, displayedComponents: .date)
								.veritasDatePicker()
								.labelsHidden()
								.fixedSize()
								.accessibilityIdentifier("rate.from.date")
						}
					}
				}
			}
			if model.isLoan {
				Text(InterestWords.notTheApr)
					.font(.text(.caption))
					.foregroundStyle(.textSecondary)
			}
			if let warning = model.rateWarning {
				WarningLine(warning)
					.accessibilityIdentifier("rate.warning")
			}
			if model.canForgive == true {
				MoreOptions(identifier: "rate.more", isExpanded: $showsMore) {
					Toggle(InterestWords.forgives, isOn: $model.forgives)
						.toggleStyle(.checkbox).veritasToggle()
						.fixedSize(horizontal: false, vertical: true)
						.accessibilityIdentifier("rate.forgives")
				}
			}
			if let problem = model.problem {
				ProblemNote(text: problem)
					.accessibilityIdentifier("rate.problem")
			}
			SaveStopLine(press: press)
			PopoverButtons("Save", identifier: "rate", press: press, cancel: { if press.mayLeave() { close() } }, run: save) {
				if let allRates {
					Button(InterestWords.allRates, action: allRates)
						.buttonStyle(.ghost)
						.fixedSize()
						.padding(.leading, -Spacing.s2)
						.accessibilityIdentifier("rate.all")
				}
			}
		}
		.font(.text(.body))
		.padding(Spacing.s4)
		.frame(width: Size.popover)
		.motion(.settle, value: model.rateWarning != nil)
		.onChange(of: date) { _, chosen in model.from = chosen ?? today }
		.readsBeforeSaving(model.linesToRead, $press)
		.focusOnAppear($isRateFocused)
		.containerIdentifier("popover.rate")
	}

	private func save() {
		$press.save("Save", lines: { model.linesToRead }, why: { model.problem }, by: { await model.save(having: $0) }) { _ in close() }
	}
}

/// All Rates: every rate and the days it covers, newest first, and for a loan the days it wasn't being paid.
struct InterestRatesSheet: View {
	@Bindable var model: InterestRatesModel
	@State private var adding: RateEditorModel?
	@State private var editing: (rate: InterestRate, model: RateEditorModel)?
	@State private var stretch: InterestRatesModel.StretchEditor?
	@State private var deletingLast: InterestRate?
	@State private var opening = OpeningPress()
	@Environment(\.dismissTakeover) private var dismiss

	private var words: InterestWords { model.words }
	private func current(of found: InterestRates) -> InterestRate? { found.rates.first { $0.from ?? "" <= WorkspaceModel.today() } }

	var body: some View {
		TakeoverDialog(InterestWords.ratesTitle, onClose: close) {
			VStack(alignment: .leading, spacing: Spacing.s4) {
				if let found = model.rates {
					if !found.rates.isEmpty {
						GroupedRows {
							Divided {
								ForEach(found.rates, id: \.from) { rate in
									row(rate, caption: rate == current(of: found) ? found.lastChecked.map(words.lastChecked) : nil)
								}
							}
						}
					}
					if !found.stretches.isEmpty {
						VStack(alignment: .leading, spacing: Spacing.s2) {
							SectionTitle(InterestWords.stretchesHeading)
							GroupedRows {
								Divided { ForEach(found.stretches, id: \.from) { row($0) } }
							}
						}
						.containerIdentifier("rates.stretches")
					}
				}
				if let problem = model.problem {
					ProblemNote(text: problem)
						.accessibilityIdentifier("rates.problem")
				}
			}
		} footer: {
			Button(InterestWords.addRate) { adding = model.editor() }
				.buttonStyle(.secondary)
				.disabled(model.isReadOnly || model.rates == nil)
				.accessibilityIdentifier("rates.add")
				.veritasPopover(item: $adding, arrowEdge: .top) { editor in
					RatePopover(model: editor) { closed { adding = nil } }
				}
			Spacer()
			Button("Done", action: close)
				.buttonStyle(.primary)
				.keyboardShortcut(.defaultAction)
				.accessibilityIdentifier("rates.done")
		}
		.takeoverConfirm(item: $deletingLast, title: { _ in InterestWords.deleteLastTitle }, message: { _ in InterestWords.deleteLastBody(model.accountName) }) { rate in
			ConfirmButton(InterestWords.deleteRate, role: .destructive) { Task { await model.delete(rate) } }
		}
		.takeover(item: $model.review, size: .medium, onDismiss: reopened) { review in
			InterestChangesSheet(review: review) {
				model.forgetReviewed()
				Task { await model.load() }
			}
		}
		.task { await model.load() }
		.containerIdentifier("sheet.interestRates")
	}

	private func close() {
		guard !opening.isStillArriving() else { return }
		dismiss()
	}

	/// Back goes on with the stretch as it was being changed. The press that chose it mustn't press something here too.
	private func reopened() {
		opening.shownAgain()
		guard let reviewed = model.takeReviewed() else { return }
		Task {
			// A popover opened while the dialog is still coming back slides after it.
			try? await Task.sleep(for: .seconds(Motion.Duration.overlay))
			if stretch == nil { stretch = reviewed }
		}
	}

	private func closed(_ close: () -> Void) {
		close()
		Task { await model.load() }
	}

	private func row(_ rate: InterestRate, caption: String?) -> some View {
		let id = "rate.\(rate.from ?? "first")"
		return HStack(spacing: Spacing.s3) {
			facts(words.covers(rate), caption: caption, figure: words.rate(rate.rateE8, rate.basis), spoken: words.spokenRate(rate.rateE8, rate.basis))
			MoreMenu("More for \(words.covers(rate))", identifier: "\(id).more") {
				Button(InterestWords.editRate) { editing = (rate, model.editor(rate)) }
				Button(InterestWords.deleteRateMenu, role: .destructive) {
					if model.rates?.deletingTurnsOff == true { deletingLast = rate } else { Task { await model.delete(rate) } }
				}
			}
			.disabled(model.isReadOnly)
			.veritasPopover(isPresented: Binding(get: { editing?.rate == rate }, set: { if !$0, editing?.rate == rate { editing = nil } }), arrowEdge: .bottom) {
				if let editor = editing?.model { RatePopover(model: editor) { closed { editing = nil } } }
			}
		}
		.modifier(RateRow(identifier: id))
	}

	private func row(_ stretch: LoanStretch) -> some View {
		let id = "stretch.\(stretch.from)", figure = model.workspace.format.amount(stretch.added)
		return HStack(spacing: Spacing.s3) {
			facts(words.covers(stretch), caption: InterestWords.caption(stretch), figure: figure, spoken: figure)
			MoreMenu("More for \(words.covers(stretch))", identifier: "\(id).more") {
				Button(InterestWords.editStretch) { self.stretch = model.edit(stretch) }
				Button(InterestWords.deleteStretch, role: .destructive) { Task { await model.delete(stretch) } }
			}
			.disabled(model.isReadOnly)
			.veritasPopover(isPresented: Binding(get: { self.stretch?.id == stretch.from }, set: { if !$0, self.stretch?.id == stretch.from { self.stretch = nil } }), arrowEdge: .bottom) {
				if let editor = self.stretch { StretchPopover(editor: editor, model: model) { closed { self.stretch = nil } } }
			}
		}
		.modifier(RateRow(identifier: id))
	}

	private func facts(_ title: String, caption: String?, figure: String, spoken: String) -> some View {
		HStack(spacing: Spacing.s3) {
			VStack(alignment: .leading, spacing: Spacing.s0) {
				Text(title)
				if let caption {
					Text(caption)
						.font(.text(.caption))
						.foregroundStyle(.textSecondary)
				}
			}
			.fixedSize(horizontal: false, vertical: true)
			.frame(maxWidth: .infinity, alignment: .leading)
			Text(figure)
				.font(.figures(.body, weight: .semibold))
				.fixedSize()
		}
		.accessibilityElement(children: .ignore)
		.accessibilityLabel([title, spoken, caption].compactMap(\.self).joined(separator: ", "))
	}

	private struct RateRow: ViewModifier {
		let identifier: String

		func body(content: Content) -> some View {
			content
				.font(.text(.body))
				.padding(.leading, Spacing.s4)
				.padding(.trailing, Spacing.s3)
				.padding(.vertical, Spacing.s1)
				.frame(minHeight: Size.row)
				.containerIdentifier(identifier)
		}
	}
}

/// One stretch's days. A later payment that already covers some of them asks what to do with its interest.
struct StretchPopover: View {
	@Bindable var editor: InterestRatesModel.StretchEditor
	let model: InterestRatesModel
	let close: () -> Void
	@State private var press = SavePress()
	/// Only the press that opened it. Escape has nothing to read first.
	@State private var opened = OpeningPress()

	private var words: InterestWords { model.words }

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s3) {
			Text(InterestWords.title(editor.stretch.reason))
				.font(.text(.heading, weight: .semibold))
			Grid(alignment: .leading, horizontalSpacing: Spacing.s2, verticalSpacing: Spacing.s2) {
				GridRow {
					PopoverLabel(InterestWords.from)
					DatePicker(InterestWords.from, selection: $editor.from, displayedComponents: .date)
						.veritasDatePicker()
						.labelsHidden()
						.fixedSize()
						.accessibilityIdentifier("stretch.from")
				}
				GridRow(alignment: .firstTextBaseline) {
					PopoverLabel(InterestWords.to)
					DateChoice(
						title: InterestWords.to, other: InterestWords.stillGoing,
						date: Binding(get: { editor.isStillGoing ? nil : editor.until }, set: { editor.isStillGoing = $0 == nil; if let until = $0 { editor.until = until } }),
						start: editor.until, earliest: editor.from, stacks: true, identifier: "stretch.to"
					)
				}
			}
			if let overlap = editor.overlap {
				WarningLine(words.overlaps(overlap))
					.accessibilityIdentifier("stretch.overlap")
			}
			if let adds = editor.adds {
				Text(words.savingAdds(adds))
					.foregroundStyle(.textSecondary)
					.fixedSize(horizontal: false, vertical: true)
					.accessibilityIdentifier("stretch.adds")
			}
			if let problem = editor.problem {
				ProblemNote(text: problem)
					.accessibilityIdentifier("stretch.problem")
			}
			SaveStopLine(press: press)
			if let overlap = editor.overlap {
				let keep = words.keep(overlap.interest), use = words.use(overlap.built)
				ReflowLines(spacing: Spacing.s2, lineSpacing: Spacing.s2) {
					Button("Cancel", role: .cancel, action: cancel)
						.buttonStyle(.secondary)
						.keyboardShortcut(.cancelAction)
						.accessibilityIdentifier("stretch.cancel")
					SaveButton(keep, press: press) { save(keep) { await model.save(editor, usingBuilt: false, having: $0) } }
						.buttonStyle(.secondary)
						.accessibilityIdentifier("stretch.keep")
					SaveButton(use, press: press) { save(use) { await model.save(editor, usingBuilt: true, having: $0) } }
						.buttonStyle(.primary)
						.keyboardShortcut(.defaultAction)
						.disabled(overlap.transactionId == nil)
						.accessibilityIdentifier("stretch.use")
				}
			} else {
				PopoverButtons("Save", identifier: "stretch", press: press, cancel: cancel) { save("Save") { await model.save(editor, having: $0) } }
			}
		}
		.font(.text(.body))
		.padding(Spacing.s4)
		.frame(width: Size.popover)
		.motion(.settle, value: editor.overlap)
		.onAppear {
			press.shown()
			opened.shown()
		}
		.task(id: editor.changed) { await model.refreshAdds(editor) }
		.onChange(of: editor.overlap) { old, overlap in
			if old == nil, overlap != nil { press.shownAgain() }
		}
		.readsBeforeSaving(editor.linesToRead, $press)
		.onChange(of: [editor.from, editor.until]) { editor.datesChanged() }
		.onChange(of: editor.isStillGoing) { editor.datesChanged() }
		.containerIdentifier("popover.stretch")
	}

	private func cancel() {
		guard !opened.isStillArriving(), press.mayLeave() else { return }
		close()
	}

	/// The overlap a stop shows brings other buttons, so the line doesn't name the one that was pressed.
	private func save(_ button: String, by write: @escaping @MainActor (LinesToRead) async -> Bool) {
		$press.save(button, isNamed: false, lines: { editor.linesToRead }, why: { editor.problem }, by: write) { _ in close() }
	}
}
