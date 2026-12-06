import Foundation
import VeritasCore

/// The words and figures beside and under the To Budget figure (docs/finance/to-budget.md TB-11).
/// Every amount is a field the core sent; this only formats them and picks which to show.
public struct ToBudgetHero: Equatable, Sendable {
	public struct Stat: Equatable, Sendable, Identifiable {
		public let id: String
		public let title: String
		public let value: String
		public let help: String?
	}

	public struct Entry: Equatable, Sendable, Identifiable {
		public let id: String
		public let kind: AllocationKind
		public let label: String
		public let amount: String
		/// The core's amount, for the width the entry takes in the bar.
		public let weight: Int64

		public var spoken: String { "\(label) \(amount)" }
	}

	public static let availableFunds = "Available funds"
	public static let budgeted = "Budgeted"
	public static let heldForNextMonth = "Held for next month"
	public static let allocationLabel = "Budget allocation"

	public let stats: [Stat]
	public let entries: [Entry]

	/// What the bar draws: everything but the amount over, which is a legend line.
	public var barEntries: [Entry] { entries.filter { $0.kind != .over } }

	/// The bar and legend as one sentence for VoiceOver.
	public var spoken: String { entries.map(\.spoken).joined(separator: ", ") }

	public init(sheet: BudgetMonth, format: MoneyFormat) {
		var stats = [
			Stat(
				id: "availableFunds", title: Self.availableFunds, value: format.currency(sheet.availableFunds),
				help: "Income \(format.currency(sheet.income)), From last month \(format.currency(sheet.fromLastMonth))"
			)
		]
		if sheet.overspentLastMonth != 0 {
			stats.append(Stat(id: "overspentLastMonth", title: "Overspent in \(Self.monthName(BudgetScreenModel.shift(sheet.month, by: -1)))", value: format.currency(sheet.overspentLastMonth), help: nil))
		}
		stats.append(Stat(id: "budgeted", title: Self.budgeted, value: format.currency(sheet.budgetedTotal), help: nil))
		if sheet.forNextMonth > 0 {
			stats.append(Stat(id: "held", title: Self.heldForNextMonth, value: format.currency(sheet.forNextMonth), help: nil))
		}
		self.stats = stats
		entries = sheet.allocation.map { segment in
			Entry(
				id: segment.groupId ?? "\(segment.kind)", kind: segment.kind, label: segment.label,
				amount: format.currency(segment.amount), weight: segment.amount
			)
		}
	}

	private static func monthName(_ month: Month) -> String {
		let names = Calendar.current.monthSymbols
		return names.indices.contains(Int(month.month) - 1) ? names[Int(month.month) - 1] : "\(month.month)"
	}
}
