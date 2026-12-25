import Foundation
import VeritasCore

/// The column widths a person dragged in one register, kept on this Mac per budget and
/// never in the budget file. Keyed by the register's column names.
public struct RegisterColumnWidths: Codable, Equatable, Sendable {
	/// Date and figure columns, in points.
	public var fixed: [String: Double]
	/// How the text columns split the room the others leave.
	public var shares: [String: Double]

	public init(fixed: [String: Double] = [:], shares: [String: Double] = [:]) {
		self.fixed = fixed
		self.shares = shares
	}

	public var isEmpty: Bool { fixed.isEmpty && shares.isEmpty }
}

public extension RegisterScope {
	/// Names the register in the settings kept on this Mac.
	var settingsKey: String {
		switch self {
		case .account(let id): "account:\(id)"
		case .onBudget: "onBudget"
		case .offBudget: "offBudget"
		case .all: "all"
		}
	}
}
