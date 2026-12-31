#if DEBUG
import Foundation
import VeritasCore

/// Every error the app can draw, for the Debug menu, so each can be looked at in both appearances
/// without breaking a budget.
public enum ErrorSample: String, CaseIterable, Sendable {
	case pages, saveFailed, inTrash, deleted, missing, replaced, savingWorksAgain
	case change, open, creating, importing, export, maintaining
	case olderActual, notActual, file, bug, refused, damagedImport

	public static let troubles: [ErrorSample] = [.saveFailed, .inTrash, .deleted, .missing, .replaced, .savingWorksAgain]
	public static let alerts: [ErrorSample] = [.change, .open, .creating, .importing, .export, .maintaining, .olderActual, .notActual, .file, .bug, .refused, .damagedImport]

	public var title: String {
		switch self {
		case .pages: "Fail Every Page"
		case .saveFailed: "Save Failed"
		case .inTrash: "File in the Trash"
		case .deleted: "File Deleted"
		case .missing: "File Missing"
		case .replaced: "File Replaced"
		case .savingWorksAgain: "Saving Works Again"
		case .change: "Change Not Saved"
		case .open: "Budget Not Opened"
		case .creating: "Budget Not Created"
		case .importing: "Budget Not Imported"
		case .export: "Budget Not Exported"
		case .maintaining: "Entries Not Added"
		case .olderActual: "Older Actual File"
		case .notActual: "Not an Actual File"
		case .file: "File Not Readable"
		case .bug: "Bug"
		case .refused: "Budget Refused"
		case .damagedImport: "Damaged Import"
		}
	}
}

extension WorkspaceModel {
	public func show(_ sample: ErrorSample) {
		let storage = FfiError.Storage(message: "disk I/O error")
		let retry: @MainActor () async -> Void = {}
		func trouble(_ notice: DocumentNotice, canPutBack: Bool = false) -> DocumentTrouble {
			DocumentTrouble(notice: notice, state: SaveState(lastSaved: AppClock.shared.now.addingTimeInterval(-2_400), unsavedChanges: 3, canPutBack: canPutBack))
		}
		switch sample {
		case .pages:
			sampleReadFailure = sampleReadFailure == nil ? storage : nil
			Task { await readAgain() }
		case .saveFailed: self.trouble = trouble(.saveFailed(name: "Household", problem: "The disk is full. Free some space, then try again."))
		case .inTrash: self.trouble = trouble(.inTrash(name: "Household"), canPutBack: true)
		case .deleted: self.trouble = trouble(.deleted(name: "Household"))
		case .missing: self.trouble = trouble(.missing(name: "Household"))
		case .replaced: self.trouble = trouble(.replaced(name: "Household"))
		case .savingWorksAgain:
			self.trouble = trouble(.missing(name: "Household"))
			self.trouble?.isCleared = true
		case .change: present(storage, retry: retry)
		case .open: present(storage, during: .open, retry: retry)
		case .creating: present(storage, during: .creating, retry: retry)
		case .importing: present(storage, during: .importing, retry: retry)
		case .export: present(storage, during: .export, retry: retry)
		case .maintaining: present(storage, during: .maintaining)
		case .olderActual: present(FfiError.UpgradeInActualFirst(required: "26.12.0"), during: .importing)
		case .notActual: present(FfiError.NotAnActualBudget(message: "The zip has no db.sqlite."), during: .importing)
		case .file: present(FfiError.Io(message: "Can't read Household.zip. Check that the file still exists."))
		case .bug: present(FfiError.Internal(message: "sample bug"), saved: false)
		case .refused: present(DocumentError.refused(DocumentNotice.inTrash(name: "Household").message))
		case .damagedImport: present(FfiError.AuditFailed(violations: 2), during: .importing)
		}
	}
}
#endif
