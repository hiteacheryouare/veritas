#if DEBUG
import Foundation
import VeritasKit

/// `-VeritasRealCore YES` runs the real core with its working copies and its
/// `.veritas` files in scratch folders inside the app's temporary directory,
/// emptied at each such launch, so UI tests can create real budgets without
/// touching the user's own. `-VeritasKeepDocuments YES` keeps the last run's,
/// for a journey that relaunches.
enum RealCoreLaunch {
	static let isOn = UserDefaults.standard.bool(forKey: "VeritasRealCore")
	static let keepsDocuments = UserDefaults.standard.bool(forKey: "VeritasKeepDocuments")

	/// Nested so the library's folder grants and device ID, kept beside the
	/// working copies, are emptied with them.
	static let workingCopiesDirectory = scratch("ui-test-library").appending(path: "WorkingCopies", directoryHint: .isDirectory)
	static let documentsDirectory = scratch("ui-test-documents")
	static let backupsDirectory = scratch("ui-test-backups", creating: true)
	/// Named `bridge` because the core only removes a folder inside one of that name.
	static let bridgeDirectory = scratch("ui-test-bridge").appending(path: "bridge", directoryHint: .isDirectory)

	private static func scratch(_ name: String, creating: Bool = false) -> URL {
		let folder = FileManager.default.temporaryDirectory.appending(path: name, directoryHint: .isDirectory)
		if !keepsDocuments {
			try? FileManager.default.removeItem(at: folder)
		}
		if creating {
			try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
		}
		return folder
	}
}
#endif
