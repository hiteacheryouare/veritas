import Foundation
import Observation
import VeritasCore

/// What every amount field asks the core: the text it opens with, the
/// single-operator rule per keystroke, and what the text evaluates to (R-BUD-3).
public protocol AmountReader: Sendable {
	func editText(_ amount: Int64, style: NumberStyle) -> String
	func fieldText(original: String, typed: String) -> String
	func evaluate(_ text: String, style: NumberStyle) async throws -> Int64
	/// Why refused text can't be read, when the core can say more (FIN-7).
	func formatHint(_ text: String, style: NumberStyle) -> String?
}

public extension AmountReader {
	func formatHint(_ text: String, style: NumberStyle) -> String? { nil }
}

/// Every amount has two implied decimals; the currency's places and the
/// hide-fraction preference only decide the text a field opens on (CLS-12.17).
/// Budget cells, holds and goal amounts open on the budget's currency.
public struct CoreAmountReader: AmountReader {
	public let isBudgetField: Bool
	public let currency: String?
	public let hideDecimals: Bool

	public init(isBudgetField: Bool = false, currency: String? = nil, hideDecimals: Bool = false) {
		self.isBudgetField = isBudgetField
		self.currency = currency
		self.hideDecimals = hideDecimals
	}

	public func editText(_ amount: Int64, style: NumberStyle) -> String {
		let text = isBudgetField
			? try? budgetAmountEditText(amount: amount, style: style, currency: currency, hideDecimals: hideDecimals)
			: try? amountEditText(amount: amount, style: style, hideDecimals: hideDecimals)
		return text ?? ""
	}

	public func fieldText(original: String, typed: String) -> String {
		(try? amountFieldText(original: original, typed: typed)) ?? typed
	}

	public func evaluate(_ text: String, style: NumberStyle) async throws -> Int64 {
		try await Core.run { try evaluateAmount(text: text, style: style) }
	}

	public func formatHint(_ text: String, style: NumberStyle) -> String? {
		(try? amountFormatHint(text: text, style: style)) ?? nil
	}
}

/// One editing session of an amount field: it opens on the current value as
/// text, previews an expression's result, and keeps the old value when the
/// text can't be read (D37).
@MainActor
@Observable
public final class AmountFieldModel {
	public private(set) var text: String
	/// What Return would set, while the text is an expression.
	public private(set) var preview: Int64?
	public private(set) var problem: String?
	public let original: Int64
	/// What to say about text it can't read, for a field that holds something other than an amount.
	public var unreadable: String? {
		didSet { if let oldValue, problem == oldValue { problem = unreadable } }
	}

	@ObservationIgnored private let originalText: String
	@ObservationIgnored private let reader: any AmountReader
	@ObservationIgnored private let style: NumberStyle
	@ObservationIgnored private var previewTask: Task<Void, Never>?

	public init(amount: Int64, style: NumberStyle, reader: any AmountReader, unreadable: String? = nil) {
		self.unreadable = unreadable
		self.original = amount
		self.style = style
		self.reader = reader
		originalText = reader.editText(amount, style: style)
		text = originalText
	}

	static let blank = "Enter an amount."
	var isBlank: Bool { text.trimmingCharacters(in: .whitespaces).isEmpty }

	/// Whether the text is still the value the field opened on.
	public var isUntouched: Bool { text == originalText }

	public func type(_ typed: String) {
		let shaped = reader.fieldText(original: originalText, typed: typed)
		guard shaped != text else { return }
		text = shaped
		problem = nil
		updatePreview()
	}

	/// The amount to save, or `nil` with `problem` set when the text can't be read.
	public func commit() async -> Int64? {
		if isUntouched {
			problem = nil
			return original
		}
		do {
			let amount = try await reader.evaluate(text, style: style)
			problem = nil
			return amount
		} catch where unreadable != nil {
			problem = unreadable
		} catch FfiError.Overflow {
			problem = "That amount is too large."
		} catch where text.trimmingCharacters(in: .whitespaces).isEmpty {
			problem = Self.blank
		} catch {
			let why = reader.formatHint(text, style: style).map { " \($0)" } ?? ""
			problem = "We can't read \(text) as an amount.\(why)"
		}
		return nil
	}

	/// What the text reads as right now, without flagging a half-typed amount.
	public func peek() async -> Int64? {
		try? await reader.evaluate(text, style: style)
	}

	private func updatePreview() {
		previewTask?.cancel()
		let text = text
		guard Self.isExpression(text) else {
			preview = nil
			return
		}
		previewTask = Task { [reader, style] in
			let value = try? await reader.evaluate(text, style: style)
			guard !Task.isCancelled else { return }
			preview = value
		}
	}

	/// An operator after the first character: `412.00+40`, not `-50`.
	static func isExpression(_ text: String) -> Bool {
		text.dropFirst().contains { "+-*/^()".contains($0) }
	}
}
