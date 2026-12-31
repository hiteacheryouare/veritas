import Foundation
import VeritasCore

/// How often something repeats, or how many times, typed as a whole number.
public struct CountReader: AmountReader {
	private let least: UInt32

	public init(least: UInt32 = 1) {
		self.least = least
	}

	public func editText(_ amount: Int64, style: NumberStyle) -> String { String(amount) }
	public func fieldText(original: String, typed: String) -> String { typed }

	public func evaluate(_ text: String, style: NumberStyle) async throws -> Int64 {
		let digits = text.trimmingCharacters(in: .whitespaces)
		guard digits.allSatisfy({ $0.isASCII && $0.isNumber }), let count = UInt32(digits), count >= least else {
			throw FfiError.Invalid(message: text)
		}
		return Int64(count)
	}
}

/// A percent, read by the core at its scale for rates, where 1% is 1,000,000.
public struct PercentReader: AmountReader {
	private static let onePercent = 1_000_000.0
	private let opening: String

	/// `opening` is the percent as the field shows it before anyone types.
	public init(opening: String) {
		self.opening = opening
	}

	public static func percent(_ read: Int64) -> Double { Double(read) / onePercent }
	public static func fraction(_ read: Int64) -> Double { Double(read) / (onePercent * 100) }

	public func editText(_ amount: Int64, style: NumberStyle) -> String { opening }
	public func fieldText(original: String, typed: String) -> String { typed }

	/// A rate takes either separator for its decimals, so it only counts where an amount typed the same way means the same number.
	public func evaluate(_ text: String, style: NumberStyle) async throws -> Int64 {
		let hundredths = try evaluateRate(text: text, style: style)
		guard case .rate(let read) = readLoanRate(text: text), abs(read - hundredths * 10_000) <= 5_000 else { throw FfiError.Invalid(message: text) }
		return read
	}
}

public extension AmountFieldModel {
	/// 25 is 25%, and the field opens on 25.
	static func percent(_ percent: Double, style: NumberStyle) -> AmountFieldModel {
		rate(percent.formatted(plain), style: style)
	}

	/// 0.25 is 25%, and the field opens on 25%.
	static func fraction(_ fraction: Double, style: NumberStyle) -> AmountFieldModel {
		rate(fraction.formatted(.percent.precision(.fractionLength(0...2)).grouping(.never).locale(posix)), style: style)
	}

	static func count(_ count: UInt32, least: UInt32 = 1, unreadable: String) -> AmountFieldModel {
		AmountFieldModel(amount: Int64(count), style: .commaDot, reader: CountReader(least: least), unreadable: unreadable)
	}

	private static var posix: Locale { Locale(identifier: "en_US_POSIX") }
	private static var plain: FloatingPointFormatStyle<Double> { .number.precision(.fractionLength(0...6)).grouping(.never).locale(posix) }

	private static func rate(_ text: String, style: NumberStyle) -> AmountFieldModel {
		let point = style == .dotComma || style == .spaceComma ? "," : "."
		return AmountFieldModel(amount: 0, style: style, reader: PercentReader(opening: text.replacing(".", with: point)), unreadable: ScenarioDraft.percentMissing)
	}
}
