import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// A figure we worked out: "about" leads it, in quieter ink than a recorded one.
struct EstimateFigure: View {
	let text: String
	@Environment(\.colorSchemeContrast) private var contrast

	var body: some View {
		HStack(alignment: .firstTextBaseline, spacing: Spacing.s1) {
			Text(InterestWords.about)
				.font(.text(.body))
				.foregroundStyle(.textSecondary)
			Text(text)
				.font(.figures(.heading, weight: .semibold))
				.foregroundStyle(contrast == .increased ? Color.textPrimary : Color.textSecondary)
		}
		.fixedSize()
	}
}

/// One thing to answer in Needs you: what it is, a line about it, its amount, then the answers.
struct NeedsRow<Actions: View>: View {
	let title: String
	let line: String
	let identifier: String
	var tile: AnyView?
	var amount: String?
	var isEstimate = true
	var spoken: String?
	var problem: String?
	var insets = true
	/// ⋯ has its own margin. A text button's label ends at the card's margin only when its padding runs past it.
	var endsInMenu = false
	/// The room from the first row's amount to the card's margin, for the rows under it.
	var answersWidth: Binding<CGFloat>?
	var hasAnswers = true
	/// The answers VoiceOver offers on the row itself.
	var spokenActions: AnyView?
	@ViewBuilder let actions: Actions

	var body: some View {
		HStack(spacing: Spacing.s3) {
			HStack(spacing: Spacing.s3) {
				if let tile { tile.accessibilityHidden(true) }
				VStack(alignment: .leading, spacing: Spacing.s0) {
					Text(title)
						.font(.text(.body, weight: .medium))
						.fixedSize(horizontal: false, vertical: true)
					if !line.isEmpty {
						Text(line)
							.font(.text(.caption))
							.foregroundStyle(.textSecondary)
							.fixedSize(horizontal: false, vertical: true)
					}
					if let problem {
						ProblemNote(text: problem)
							.accessibilityIdentifier("\(identifier).problem")
					}
				}
				.frame(maxWidth: .infinity, alignment: .leading)
				if let amount {
					if isEstimate {
						EstimateFigure(text: amount)
					} else {
						Text(amount)
							.font(.figures(.heading, weight: .semibold))
							.fixedSize()
					}
				}
			}
			.accessibilityElement(children: .ignore)
			.accessibilityLabel([spoken ?? [title, line].filter { !$0.isEmpty }.joined(separator: ", "), problem].compactMap(\.self).joined(separator: ", "))
			.accessibilityIdentifier("\(identifier).facts")
			.accessibilityActions { spokenActions }
			HStack(spacing: Spacing.s1) { actions }
				.buttonStyle(.ghost)
				.controlSize(.small)
				.fixedSize()
				.reportsFrame("\(identifier).actions")
				.onGeometryChange(for: CGFloat.self, of: \.size.width) { if hasAnswers { answersWidth?.wrappedValue = $0 - runsPast } }
				.frame(minWidth: hasAnswers ? nil : answersWidth.map { $0.wrappedValue + runsPast }, alignment: .trailing)
				.padding(.trailing, -runsPast)
		}
		.padding(.horizontal, insets ? Spacing.s4 : 0)
		.padding(.vertical, Spacing.s2)
		.frame(minHeight: Size.row)
		.fixedSize(horizontal: false, vertical: true)
		.containerIdentifier(identifier)
		.revealsWhenFocused(identifier)
	}

	private var runsPast: CGFloat { endsInMenu ? 0 : Spacing.s2 }
}

extension AnyView {
	/// A failed read's symbol, as LoadFailureView's card has it.
	static var failed: AnyView {
		AnyView(Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.tone(.danger, .ink)))
	}
}

/// Interest that waits. It is this one row on the account, on Accounts, while reconciling and before closing.
struct InterestEntryRow: View {
	enum Place {
		case page
		case accounts(tile: AnyView, name: String, count: Int, show: () -> Void)
		case reconciling
		case closing
	}

	let entry: InterestEntry
	/// The month before it that isn't answered yet, which goes first.
	var earlier: InterestEntry?
	let answers: InterestAnswers
	var place = Place.page
	/// The row's Add is the entry's own ID, and its other buttons are named after it.
	var focus: FocusState<String?>.Binding?
	/// Its account already adds interest by itself.
	var addsItself = false
	/// Shared by an account's rows, so their amounts line up.
	var answersWidth: Binding<CGFloat>?
	/// The strip's Cancel stands in place of ⋯.
	var cancel: (() -> Void)?
	/// Whether it was answered from the keyboard.
	var answered: (Bool) -> Void = { _ in }
	@State private var isEditing = false
	@State private var rate: RateEditorModel?
	@Environment(ToastCenter.self) private var toasts: ToastCenter?

	private var words: InterestWords { answers.words }
	private var id: String { "interest.\(entry.id)" }
	private var isOldest: Bool { earlier == nil }

	private var title: String {
		switch place {
		case .page, .closing: words.title(entry)
		case .accounts(_, let name, _, _): name
		case .reconciling: words.firstInterest(entry)
		}
	}

	private var line: String {
		guard case .accounts(_, _, let count, _) = place else { return words.line(entry) }
		if entry.candidate != nil { return "\(words.title(entry)) \(words.line(entry))" }
		let first = words.first(entry, of: count)
		return !entry.hasNote ? first : "\(first). \(words.line(entry))"
	}

	private var spoken: String {
		guard case .accounts(_, let name, let count, _) = place else { return words.spoken(entry, after: earlier) }
		return [name, words.spoken(entry, after: nil), count > 1 ? words.first(entry, of: count) : nil].compactMap(\.self).joined(separator: ", ")
	}

	var body: some View {
		NeedsRow(
			title: title, line: line, identifier: id, tile: tile, amount: answers.workspace.format.amount(entry.amount), isEstimate: entry.isEstimate,
			spoken: spoken, problem: isOldest && !isEditing ? answers.problems[entry.accountId] : nil, insets: cancel == nil,
			endsInMenu: cancel == nil && endsInMenu, answersWidth: answersWidth, hasAnswers: isOldest,
			spokenActions: isOldest && answers.canAnswer ? AnyView(spokenActions) : nil
		) {
			if isOldest {
				Group {
					if entry.candidate == nil { plain } else { candidate }
				}
				.disabled(!answers.canAnswer)
			}
			if let cancel {
				Button("Cancel", role: .cancel, action: cancel)
					.accessibilityIdentifier("\(id).cancel")
			} else if hasMenu {
				MoreMenu("More for \(words.title(entry))", identifier: "\(id).more") { menu }
					.labelStyle(.iconOnly)
					.veritasPopover(item: $rate, arrowEdge: .bottom) { RatePopover(model: $0) { rate = nil } }
			}
		}
	}

	@ViewBuilder private var spokenActions: some View {
		if entry.candidate == nil {
			Button(InterestWords.add, action: add)
			Button(InterestWords.skip, action: skip)
			Button(InterestWords.edit) { isEditing = true }
		}
		if offersAlways { Button(InterestWords.alwaysAdd, action: always) }
		if hasMenu, namesRate { Button(InterestWords.changeRate, action: changeRate) }
	}

	private var tile: AnyView? {
		if case .accounts(let tile, _, _, _) = place { tile } else { nil }
	}

	private var offersAlways: Bool { isOldest && couldAlways }

	private var couldAlways: Bool { !entry.isLoan && !addsItself && isOnAPage }
	private var namesRate: Bool { !entry.rates.isEmpty }

	private var isOnAPage: Bool {
		switch place {
		case .page, .accounts: true
		case .reconciling, .closing: false
		}
	}

	private var hasMenu: Bool { isOldest && endsInMenu }

	/// The rows under the oldest end where it does.
	private var endsInMenu: Bool {
		if case .accounts = place { return true }
		return isOnAPage && (couldAlways || namesRate)
	}

	@ViewBuilder private var menu: some View {
		if offersAlways {
			Button(InterestWords.alwaysAdd, action: always)
				.disabled(!answers.canAnswer)
		}
		if namesRate {
			Button(InterestWords.changeRate, action: changeRate)
				.disabled(!answers.canAnswer)
		}
		if case .accounts(_, _, _, let show) = place {
			Button(InterestWords.showAccount, action: show)
		}
	}

	@ViewBuilder private var plain: some View {
		Button(InterestWords.skip, action: skip)
			.takesKeys(focus, as: "\(entry.id).skip")
			.accessibilityIdentifier("\(id).skip")
		Button(InterestWords.edit) { isEditing = true }
			.takesKeys(focus, as: "\(entry.id).edit")
			.accessibilityIdentifier("\(id).edit")
			.veritasPopover(isPresented: $isEditing, arrowEdge: .bottom) {
				InterestAmountPopover(entry: entry, answers: answers, close: { isEditing = false }, added: said)
			}
		addButton(InterestWords.add)
	}

	@ViewBuilder private var candidate: some View {
		addButton(words.noAdd(entry))
		Button(InterestWords.thatsIt) { answer { await answers.confirm(entry) } }
			.takesKeys(focus, as: "\(entry.id).confirm")
			.accessibilityIdentifier("\(id).confirm")
	}

	private func addButton(_ title: String) -> some View {
		Button(title, action: add)
			.takesKeys(focus, as: entry.id)
			.accessibilityIdentifier("\(id).add")
	}

	private func add() {
		answer {
			guard let added = await answers.add(entry) else { return false }
			said(added)
			return true
		}
	}

	private func skip() { answer { await answers.skip(entry) } }
	private func changeRate() { Task { rate = await answers.rateEditor(for: entry.accountId) } }
	private func always() { answer { await answers.alwaysAdd(entry.accountId) } }

	private func said(_ added: InterestAnswers.Added) {
		toasts?.offerUndo(added, in: answers.workspace)
		if isEditing {
			isEditing = false
			answered(true)
		}
	}

	private func answer(_ run: @escaping () async -> Bool) {
		guard answers.canAnswer, !NSEvent.isRepeatClick() else { return }
		// The buttons dim while it is recorded, which takes the keys from them.
		let hadKeys = focus?.wrappedValue != nil
		Task { if await run() { answered(hadKeys) } }
	}
}

extension View {
	@ViewBuilder func takesKeys(_ focus: FocusState<String?>.Binding?, as value: String) -> some View {
		if let focus { focused(focus, equals: value) } else { self }
	}
}

extension ToastCenter {
	func offerUndo(_ added: InterestAnswers.Added, in model: WorkspaceModel) {
		offerUndo(added.message, icon: .added, in: model, step: added.step, spoken: added.spoken)
	}
}

/// Edit…'s popover: the real figure and the day it came, for someone who knows them.
/// It opens on ours. Return adds it and Esc closes it.
struct InterestAmountPopover: View {
	let entry: InterestEntry
	let answers: InterestAnswers
	let close: () -> Void
	let added: (InterestAnswers.Added) -> Void
	@State private var date: Date
	@State private var amount: AmountFieldModel
	@State private var typed: Int64?
	/// What `typed` was read from, so a zero on the way to an amount doesn't turn Return away.
	@State private var readText: String?
	@State private var isAdding = false

	init(entry: InterestEntry, answers: InterestAnswers, close: @escaping () -> Void, added: @escaping (InterestAnswers.Added) -> Void) {
		self.entry = entry
		self.answers = answers
		self.close = close
		self.added = added
		_date = State(initialValue: CivilDate.date(entry.end) ?? AppClock.shared.now)
		_amount = State(initialValue: AmountFieldModel(amount: entry.amount, style: answers.workspace.numberStyle, reader: CoreAmountReader()))
		_typed = State(initialValue: entry.amount)
	}

	private var id: String { "interest.amount" }
	private var dateLabel: String { entry.isLoan ? InterestWords.chargedOn : InterestWords.receivedOn }
	private var days: ClosedRange<Date> {
		let last = CivilDate.date(WorkspaceModel.today()) ?? AppClock.shared.now
		return min(CivilDate.date(entry.start) ?? last, last)...last
	}

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s3) {
			Text(answers.words.name(entry))
				.font(.text(.heading, weight: .semibold))
			Grid(alignment: .leading, horizontalSpacing: Spacing.s2, verticalSpacing: Spacing.s2) {
				GridRow {
					PopoverLabel(dateLabel)
					DatePicker(dateLabel, selection: $date, in: days, displayedComponents: .date)
						.veritasDatePicker()
						.labelsHidden()
						.fixedSize()
						.accessibilityIdentifier("\(id).date")
				}
				GridRow {
					PopoverLabel(InterestWords.amountLabel)
					AmountTextField(field: amount)
						.frame(height: Size.controlSmall)
						.frame(maxWidth: .infinity)
				}
			}
			if typed == 0 {
				Text(InterestWords.skipInstead)
					.font(.text(.caption))
					.foregroundStyle(.textSecondary)
					.fixedSize(horizontal: false, vertical: true)
			}
			if let problem = amount.problem ?? answers.problems[entry.accountId] {
				ProblemNote(text: problem)
					.accessibilityIdentifier("\(id).problem")
			}
			PopoverButtons(InterestWords.add, identifier: id, isDisabled: (typed == 0 && readText == amount.text) || !answers.canAnswer, cancel: close, run: add)
		}
		.font(.text(.body))
		.padding(Spacing.s4)
		.frame(width: Size.popover)
		.task(id: amount.text) {
			let text = amount.text
			let figure = await amount.peek()
			if !Task.isCancelled { (typed, readText) = (figure, text) }
		}
		.containerIdentifier("popover.interestAmount")
	}

	private func add() {
		guard !isAdding, answers.canAnswer, !NSEvent.isRepeatClick() else { return }
		isAdding = true
		Task {
			defer { isAdding = false }
			guard let figure = await amount.commit(), figure != 0 else { return }
			if let done = await answers.add(entry, amount: figure, on: CivilDate.text(date)) { added(done) }
		}
	}
}

struct PopoverLabel: View {
	let text: String

	init(_ text: String) {
		self.text = text
	}

	var body: some View {
		Text(text)
			.foregroundStyle(.textSecondary)
			.fixedSize(horizontal: false, vertical: true)
			.frame(width: BillPayPopover.labelWidth, alignment: .leading)
	}
}

/// Cancel and the popover's own action, at its trailing edge.
struct PopoverButtons<Leading: View>: View {
	let title: String
	let identifier: String
	let isDisabled: Bool
	let press: SavePress
	let cancel: () -> Void
	let run: () -> Void
	@ViewBuilder let leading: Leading

	init(_ title: String, identifier: String, isDisabled: Bool = false, press: SavePress = SavePress(), cancel: @escaping () -> Void, run: @escaping () -> Void, @ViewBuilder leading: () -> Leading) {
		self.title = title
		self.identifier = identifier
		self.isDisabled = isDisabled
		self.press = press
		self.cancel = cancel
		self.run = run
		self.leading = leading()
	}

	var body: some View {
		HStack(spacing: Spacing.s2) {
			leading
			Spacer(minLength: 0)
			Button("Cancel", role: .cancel, action: cancel)
				.buttonStyle(.secondary)
				.keyboardShortcut(.cancelAction)
				.accessibilityIdentifier("\(identifier).cancel")
			SaveButton(title, press: press, action: run)
				.buttonStyle(.primary)
				.keyboardShortcut(.defaultAction)
				.disabled(isDisabled)
				.accessibilityIdentifier("\(identifier).confirm")
		}
	}
}

extension PopoverButtons where Leading == EmptyView {
	init(_ title: String, identifier: String, isDisabled: Bool = false, press: SavePress = SavePress(), cancel: @escaping () -> Void, run: @escaping () -> Void) {
		self.init(title, identifier: identifier, isDisabled: isDisabled, press: press, cancel: cancel, run: run) { EmptyView() }
	}
}

/// A date that can also be something else: "Not sure yet", "Still going", "Today".
struct DateChoice: View {
	let title: String
	let other: String
	@Binding var date: Date?
	/// What the picker opens on.
	let start: Date
	var earliest: Date?
	var latest: Date?
	/// The date goes under the choice where a row is too narrow for both.
	var stacks = false
	let identifier: String

	private var range: ClosedRange<Date> { (earliest ?? .distantPast)...max(latest ?? .distantFuture, earliest ?? .distantPast) }

	var body: some View {
		let layout = stacks ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.s2)) : AnyLayout(HStackLayout(spacing: Spacing.s2))
		layout {
			Picker(title, selection: Binding(get: { date != nil }, set: { date = $0 ? date ?? start : nil })) {
				Text(other).tag(false)
				Text(InterestWords.aDate).tag(true)
			}
			.formPicker()
			.accessibilityIdentifier(identifier)
			if let shown = date {
				DatePicker(title, selection: Binding(get: { shown }, set: { date = $0 }), in: range, displayedComponents: .date)
					.veritasDatePicker()
					.labelsHidden()
					.fixedSize()
					.accessibilityIdentifier("\(identifier).date")
			}
		}
	}
}
