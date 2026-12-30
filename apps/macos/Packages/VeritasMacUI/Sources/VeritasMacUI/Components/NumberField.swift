import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// A field whose text is read into `value` as it's typed, and once more when the dialog saves (`AmountSlots`).
struct ReadAsTyped<Value: Equatable, Field: View>: View {
	let value: Value
	let unreadable: String?
	let open: (Value) -> AmountFieldModel
	let convert: (Int64) -> Value
	let write: (Value) -> Void
	let content: (AmountFieldModel) -> Field
	@State private var field: AmountFieldModel
	@State private var opened: Value
	/// What this field last wrote, so its own write doesn't reset it.
	@State private var written: Value?
	@State private var key = UUID().uuidString
	@Environment(\.amountSlots) private var slots

	init(
		value: Value, unreadable: String? = nil, open: @escaping (Value) -> AmountFieldModel, convert: @escaping (Int64) -> Value,
		write: @escaping (Value) -> Void, @ViewBuilder content: @escaping (AmountFieldModel) -> Field
	) {
		(self.value, self.unreadable, self.open, self.convert, self.write, self.content) = (value, unreadable, open, convert, write, content)
		_field = State(initialValue: open(value))
		_opened = State(initialValue: value)
	}

	var body: some View {
		let _ = slots?.hold(field, as: key, write: save)
		content(field)
			.task(id: field.text) {
				guard !field.isUntouched || written != nil, let read = await field.peek(), !Task.isCancelled else { return }
				save(read)
			}
			.onChange(of: field.isUntouched) { slots?.type(key, !$1) }
			.onDisappear { slots?.drop(key) }
			.onChange(of: unreadable) { field.unreadable = unreadable }
			.onChange(of: value) {
				if value != written { reopen() }
			}
			.onChange(of: slots?.openings) { reopen() }
	}

	private func reopen() { (field, opened, written) = (open(value), value, nil) }

	/// The text a field opens with can be shorter than its value, so untouched text means the value itself.
	private func save(_ read: Int64) {
		let value = field.isUntouched ? opened : convert(read)
		written = value
		write(value)
	}
}

/// A percent or a count in a dialog.
struct NumberField<Value: Equatable>: View {
	private let title: String
	private let value: Value
	private let unreadable: String
	private let open: (Value) -> AmountFieldModel
	private let convert: (Int64) -> Value
	private let write: (Value) -> Void

	var body: some View {
		ReadAsTyped(value: value, unreadable: unreadable, open: open, convert: convert, write: write) { field in
			TextField(title, text: Binding(get: { field.text }, set: field.type))
				.veritasField(hasProblem: field.problem != nil)
				.labelsHidden()
				.multilineTextAlignment(.trailing)
		}
	}
}

extension NumberField where Value == Double {
	/// 25 is 25%.
	init(_ title: String, percent: Double, style: NumberStyle, write: @escaping (Double) -> Void) {
		self.init(
			title: title, value: percent, unreadable: ScenarioDraft.percentMissing,
			open: { .percent($0, style: style) }, convert: PercentReader.percent, write: write
		)
	}

	/// 0.25 is 25%.
	init(_ title: String, fraction: Double, style: NumberStyle, write: @escaping (Double) -> Void) {
		self.init(
			title: title, value: fraction, unreadable: ScenarioDraft.percentMissing,
			open: { .fraction($0, style: style) }, convert: PercentReader.fraction, write: write
		)
	}
}

extension NumberField where Value == UInt32 {
	/// `unreadable` is what a press of Save says about anything but a whole number from `least`.
	init(_ title: String, count: UInt32, least: UInt32 = 1, unreadable: String, write: @escaping (UInt32) -> Void) {
		self.init(
			title: title, value: count, unreadable: unreadable,
			open: { .count($0, least: least, unreadable: unreadable) },
			convert: { UInt32(clamping: $0) }, write: write
		)
	}
}
