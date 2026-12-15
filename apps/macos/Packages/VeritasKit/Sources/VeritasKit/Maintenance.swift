import Foundation
import VeritasCore

public struct BackupStatus: Hashable, Sendable {
	public let folder: URL?
	public let lastAt: Date?
	public let lastFile: String?
	public let lastProblem: String?

	public init(folder: URL?, lastAt: Date?, lastFile: String?, lastProblem: String?) {
		self.folder = folder
		self.lastAt = lastAt
		self.lastFile = lastFile
		self.lastProblem = lastProblem
	}

	public static let none = BackupStatus(folder: nil, lastAt: nil, lastFile: nil, lastProblem: nil)
}

/// Whether the app writes a backup of each budget the first time it opens or
/// saves it on a day (R-REL-4). The app decides when; the core never does.
public enum BackupSchedule: String, CaseIterable, Hashable, Sendable {
	case off
	case daily

	public var title: String {
		switch self {
		case .off: "Off"
		case .daily: "Daily"
		}
	}
}

/// What the Mac keeps rather than the budget file. The backup folder and
/// schedule are the Mac's, one for every budget, each budget getting a
/// subfolder; the rest is per budget: which groups are folded, the pins.
public protocol LocalBudgetSettings: Sendable {
	/// Resolves the saved folder (a security-scoped, app-scope bookmark) and
	/// starts its sandbox access, or `nil`.
	func backupFolder() -> URL?
	func rememberBackupFolder(_ folder: URL?) throws
	/// Daily, until it's turned off.
	func backupSchedule() -> BackupSchedule
	func setBackupSchedule(_ schedule: BackupSchedule)
	/// The statement packet's layout and text for a statement year, kept here and not in the budget file.
	func statementPacket(for budget: URL, year: Int) -> StatementPacket?
	func setStatementPacket(_ packet: StatementPacket?, for budget: URL, year: Int)
	/// The category groups folded shut on the Budget screen. Actual keeps this
	/// per device too (`budget.collapsed`), never in the budget file.
	func collapsedGroups(for budget: URL) -> Set<String>
	func setCollapsedGroups(_ groups: Set<String>, for budget: URL)
	/// The sidebar's pinned reports, accounts and goals, in order.
	func pins(for budget: URL) -> [Pin]
	func setPins(_ pins: [Pin], for budget: URL)
	/// Onboarding ended before the first assignment, so the Budget screen offers to finish it.
	func isSetupPending(for budget: URL) -> Bool
	func setSetupPending(_ pending: Bool, for budget: URL)
	/// Drops everything kept here for a budget that was deleted.
	func forget(_ budget: URL)
}

public extension LocalBudgetSettings {
	func isSetupPending(for budget: URL) -> Bool { false }
	func setSetupPending(_ pending: Bool, for budget: URL) {}
}

public extension AuditCheck {
	var title: String {
		switch self {
		case .damage: "The file is damaged"
		case .unrepresentable: "Rows Veritas can't show"
		case .unpairedTransfer: "Transfer with no other side"
		case .strayTransferLink: "Transfer linked to a missing transaction"
		case .transferAmountMismatch: "Transfer sides don't match"
		case .splitSumMismatch: "Split parts don't add up"
		case .emptySplit: "Split with no parts"
		case .childOfNonParent: "Split part without its split"
		case .missingReference: "Points to a row that doesn't exist"
		case .deletedReference: "Points to a deleted row"
		case .mappingChain: "Merged item that points to another merge"
		case .mappingCycle: "Merged items that point to each other"
		case .duplicateBudgetCell: "Budget amount stored twice"
		case .unknownTaxBucket: "Unknown tax bucket"
		case .oldScaleAmounts: "Amounts saved at an older scale"
		}
	}
}

public extension SnapshotKind {
	var title: String {
		switch self {
		case .open: "Opened"
		case .import: "Imported"
		case .export: "Before export"
		case .versionChange: "Before a version change"
		case .bulkEdit: "Before a bulk edit"
		case .ruleApply: "Before applying rules"
		case .hourly: "Hourly"
		case .restore: "Before a restore"
		}
	}
}

/// The core's moments are UTC `YYYY-MM-DDTHH:MM:SSZ`.
enum CoreTime {
	static func date(_ text: String?) -> Date? {
		guard let text else { return nil }
		return try? Date(text, strategy: .iso8601)
	}
}
