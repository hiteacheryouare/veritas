import Foundation
import VeritasCore

public struct BackupStatus: Hashable, Sendable {
	public let folder: URL?
	public let lastAt: Date?
	public let lastFile: String?
	public let lastProblem: String?
	/// About a run that went through, such as several folders holding the budget's backups.
	public let lastNote: String?

	public init(folder: URL?, lastAt: Date?, lastFile: String?, lastProblem: String?, lastNote: String? = nil) {
		self.folder = folder
		self.lastAt = lastAt
		self.lastFile = lastFile
		self.lastProblem = lastProblem
		self.lastNote = lastNote
	}

	public static let none = BackupStatus(folder: nil, lastAt: nil, lastFile: nil, lastProblem: nil)
}

/// How often the app writes a backup of a budget (R-REL-4): on its first
/// open or save each day, or each ISO week. The app decides when; the core
/// never does. Retention is the same whichever it is.
public enum BackupSchedule: String, CaseIterable, Hashable, Sendable {
	case off
	case daily
	case weekly

	public var title: String {
		switch self {
		case .off: "Off"
		case .daily: "Daily"
		case .weekly: "Weekly"
		}
	}
}

/// Where a budget's backups would go right now.
public enum BackupFolderState: Equatable, Sendable {
	/// Neither the budget nor the Mac has a folder.
	case none
	/// A folder was chosen but can't be reached, as when its drive is unplugged.
	case unavailable
	case folder(URL)

	public var url: URL? {
		if case .folder(let url) = self { url } else { nil }
	}
}

/// A budget's file went from one path to another.
public struct BudgetMove: Hashable, Sendable {
	public let from: URL
	public let to: URL

	public init(from: URL, to: URL) {
		self.from = from
		self.to = to
	}

	public var changesPath: Bool { RecentBudgets.key(from) != RecentBudgets.key(to) }
}

/// What the Mac keeps rather than the budget file. The backup folder
/// chosen in onboarding is the default for every budget, and a budget can
/// have its own; each budget also has its own schedule. Each budget gets a
/// subfolder in whichever folder is used. The rest is per budget too, such as
/// which groups are folded.
public protocol LocalBudgetSettings: Sendable {
	/// The Mac's default backup folder: resolves the saved (security-scoped,
	/// app-scope) bookmark and starts its sandbox access, or `nil`.
	func backupFolder() -> URL?
	func rememberBackupFolder(_ folder: URL?) throws
	/// Whether a default folder was chosen, even if it can't be reached now.
	func hasChosenBackupFolder() -> Bool
	/// A folder this budget uses instead of the default, resolved the same way.
	func ownBackupFolder(for budget: URL) -> URL?
	func rememberBackupFolder(_ folder: URL?, for budget: URL) throws
	func hasChosenOwnBackupFolder(for budget: URL) -> Bool
	/// Daily, until it's turned off or made weekly.
	func backupSchedule(for budget: URL) -> BackupSchedule
	func setBackupSchedule(_ schedule: BackupSchedule, for budget: URL)
	/// How long this budget's snapshots are kept. The core forgets it between
	/// opens; `nil` until the person changes it, and the core's default applies.
	func snapshotRetention(for budget: URL) -> Retention?
	func setSnapshotRetention(_ retention: Retention, for budget: URL)
	/// The statement packets an earlier Veritas kept here, by statement year,
	/// until the budget is opened and they move into it.
	func statementPackets(for budget: URL) -> [Int: StatementPacket]
	func setStatementPacket(_ packet: StatementPacket?, for budget: URL, year: Int)
	func hasStatementPackets(for budget: URL) -> Bool
	/// The category groups folded shut on the Budget screen. Actual keeps this
	/// per device too (`budget.collapsed`), never in the budget file.
	func collapsedGroups(for budget: URL) -> Set<String>
	func setCollapsedGroups(_ groups: Set<String>, for budget: URL)
	/// The sidebar's pins, kept here the same way until they move.
	func pins(for budget: URL) -> [Pin]
	func setPins(_ pins: [Pin], for budget: URL)
	/// What moved from here into the budget's file, until another version of the file is kept instead.
	func movedIntoFile(for budget: URL) -> MovedIntoFile?
	func setMovedIntoFile(_ moved: MovedIntoFile?, for budget: URL)
	/// The column widths a person dragged in a register, by `RegisterScope.settingsKey`.
	func registerColumnWidths(for budget: URL, register: String) -> RegisterColumnWidths
	func setRegisterColumnWidths(_ widths: RegisterColumnWidths, for budget: URL, register: String)
	/// Onboarding ended before the first assignment, so the Budget screen offers to finish it.
	func isSetupPending(for budget: URL) -> Bool
	func setSetupPending(_ pending: Bool, for budget: URL)
	/// The notices closed in this budget's window, as `NoticeDismissals` keeps them.
	func dismissedNotices(for budget: URL) -> [String: String]
	func setDismissedNotices(_ notices: [String: String], for budget: URL)
	/// Takes everything kept here for each budget to its file's new path,
	/// replacing whatever a budget that used to be there left behind.
	func moved(_ moves: [BudgetMove])
	/// Gives a copy that became its own budget the original's statement
	/// pages, pins and layout. Its backups and snapshots start from the defaults.
	func copied(from original: URL, to copy: URL)
	/// Drops everything kept here for a budget that was deleted.
	func forget(_ budget: URL)
}

public extension LocalBudgetSettings {
	func moved(from old: URL, to new: URL) { moved([BudgetMove(from: old, to: new)]) }
	func isSetupPending(for budget: URL) -> Bool { false }
	func setSetupPending(_ pending: Bool, for budget: URL) {}
	func dismissedNotices(for budget: URL) -> [String: String] { [:] }
	func setDismissedNotices(_ notices: [String: String], for budget: URL) {}
	func movedIntoFile(for budget: URL) -> MovedIntoFile? { nil }
	func setMovedIntoFile(_ moved: MovedIntoFile?, for budget: URL) {}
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
		case .missingReference: "Linked to something that isn't in the budget"
		case .deletedReference: "Linked to something that was deleted"
		case .mappingChain: "Merged item that points to another merge"
		case .mappingCycle: "Merged items that point to each other"
		case .duplicateBudgetCell: "Budget amount stored twice"
		case .unknownTaxBucket: "Unknown tax bucket"
		case .oldScaleAmounts: "Amounts saved at an older scale"
		case .valueNeedsReview: "Value set from the file"
		case .valuationNotApplied: "Value on an account that can't be valued"
		case .valuationNeedsAccountType: "Value on an account with no type"
		case .valueUpdateRecovered: "Value update recovered from a row"
		case .unrecognizedValueUpdate: "Row marked as a value update"
		case .cardNotApplied: "Card on an account that can't have it"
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

public extension LocalBudgetSettings {
	/// The budget's own folder if it has one, otherwise the Mac's default.
	func backupFolderState(for budget: URL) -> BackupFolderState {
		if hasChosenOwnBackupFolder(for: budget) {
			return ownBackupFolder(for: budget).map(BackupFolderState.folder) ?? .unavailable
		}
		guard hasChosenBackupFolder() else { return .none }
		return backupFolder().map(BackupFolderState.folder) ?? .unavailable
	}
}
