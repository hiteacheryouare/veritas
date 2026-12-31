#if DEBUG
import Foundation
import VeritasCore
import VeritasKit

/// The failures a stub launch can start with, so each can be looked at without breaking a real
/// budget. `-VeritasStubTrouble saveFailed|inTrash|deleted|missing|replaced|changedOnDisk|diverged` fills the
/// window (Put Back and Save Somewhere Else fix it, Try Again doesn't), `renamed` raises a notice, `-VeritasStubScheduleProblem YES`,
/// `-VeritasStubInterestProblem failed|account` and `-VeritasStubSnapshotProblem YES` raise their notices, and `-VeritasStubFailedPages 2` fails
/// every page's first two reads.
final class StubTroubles: @unchecked Sendable {
	private let lock = NSLock()
	private var notice: DocumentNotice?
	private var readsLeft: Int
	private var reads: [String: Int] = [:]
	let scheduleProblem: String?
	let interestProblem: InterestProblem?
	let snapshotProblem: String?

	init(defaults: UserDefaults = .standard) {
		notice = switch defaults.string(forKey: "VeritasStubTrouble") {
		case "saveFailed": .saveFailed(name: "Household", problem: "The disk is full. Free some space, then try again.")
		case "inTrash": .inTrash(name: "Household")
		case "deleted": .deleted(name: "Household")
		case "missing": .missing(name: "Household")
		case "replaced": .replaced(name: "Household")
		case "changedOnDisk": .changedOnDisk(name: "Household")
		case "diverged": .diverged(copy: "Household (from Studio)", name: "Household")
		case "writtenAgain": .writtenAgain(name: "Household", folder: "Documents", generation: "1")
		case "renamed": .renamed(old: "Household", new: "Household (1)", service: "OneDrive")
		default: nil
		}
		readsLeft = defaults.integer(forKey: "VeritasStubFailedPages")
		scheduleProblem = defaults.bool(forKey: "VeritasStubScheduleProblem") ? "disk I/O error" : nil
		interestProblem = switch defaults.string(forKey: "VeritasStubInterestProblem") {
		case "failed": .failed(message: "disk I/O error")
		case "account": .skipped(accountId: "carloan", accountName: "Car loan")
		default: nil
		}
		snapshotProblem = defaults.bool(forKey: "VeritasStubSnapshotProblem") ? "There isn't enough space on this Mac." : nil
	}

	var documentNotice: DocumentNotice? { lock.withLock { notice } }

	var saveState: SaveState? {
		documentNotice.map { SaveState(lastSaved: AppClock.shared.now.addingTimeInterval(-2_400), unsavedChanges: 3, canPutBack: $0 == .inTrash(name: "Household")) }
	}

	func solve() {
		lock.withLock { notice = nil }
	}

	/// Each page counts its own reads.
	func read(_ page: String) throws {
		let fails = lock.withLock {
			reads[page, default: 0] += 1
			return reads[page, default: 0] <= readsLeft
		}
		if fails { throw FfiError.Storage(message: "disk I/O error") }
	}
}
#endif
