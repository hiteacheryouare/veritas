import Foundation
import VeritasCore

/// The redaction choices of a snapshot, shared by the snapshot and the AI app connection on Magic Money.
public struct SnapshotChoices: Codable, Equatable, Sendable {
	public var hidePayees: Bool
	public var hideNotes: Bool
	public var includesTransactions: Bool
	public var transactionMonths: UInt32
	public var leftOutAccountIds: [String]
	public var leftOutCategoryIds: [String]
	private var amountsName: String

	public init(defaults: AiSnapshotOptions = aiSnapshotDefaults()) {
		hidePayees = defaults.hidePayees
		hideNotes = defaults.hideNotes
		includesTransactions = defaults.transactionMonths != nil
		transactionMonths = defaults.transactionMonths ?? 3
		leftOutAccountIds = defaults.leftOutAccountIds
		leftOutCategoryIds = defaults.leftOutCategoryIds
		amountsName = Self.name(of: defaults.amounts)
	}

	public var amounts: AiSnapshotAmounts {
		get { Self.amounts(named: amountsName) }
		set { amountsName = Self.name(of: newValue) }
	}

	public func options(appendingInstructions: Bool = false) -> AiSnapshotOptions {
		var options = aiSnapshotDefaults()
		options.hidePayees = hidePayees
		options.hideNotes = hideNotes
		options.amounts = amounts
		options.transactionMonths = includesTransactions ? transactionMonths : nil
		options.leftOutAccountIds = leftOutAccountIds
		options.leftOutCategoryIds = leftOutCategoryIds
		options.appendInstructions = appendingInstructions
		return options
	}

	/// How many of the choices keep something from the reader, each left-out
	/// account and envelope counted.
	public var hiddenCount: Int {
		[hidePayees, hideNotes, !includesTransactions, amounts != .exact].count(where: \.self) + leftOutAccountIds.count + leftOutCategoryIds.count
	}

	public func leavesOut(account id: String) -> Bool { leftOutAccountIds.contains(id) }
	public func leavesOut(category id: String) -> Bool { leftOutCategoryIds.contains(id) }

	public mutating func setLeftOut(account id: String, _ leftOut: Bool) {
		Self.set(&leftOutAccountIds, id, leftOut)
	}

	public mutating func setLeftOut(category id: String, _ leftOut: Bool) {
		Self.set(&leftOutCategoryIds, id, leftOut)
	}

	private static func set(_ ids: inout [String], _ id: String, _ present: Bool) {
		ids.removeAll { $0 == id }
		if present { ids.append(id) }
		ids.sort()
	}

	private static func name(of amounts: AiSnapshotAmounts) -> String {
		switch amounts {
		case .exact: "exact"
		case .roundTo10: "roundTo10"
		case .roundTo100: "roundTo100"
		case .percent: "percent"
		}
	}

	private static func amounts(named name: String) -> AiSnapshotAmounts {
		switch name {
		case "roundTo10": .roundTo10
		case "roundTo100": .roundTo100
		case "percent": .percent
		default: .exact
		}
	}
}
