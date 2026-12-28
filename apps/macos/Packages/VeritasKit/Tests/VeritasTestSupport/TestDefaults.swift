import Foundation

/// Names for the defaults suites tests make. macOS writes an empty file back
/// to ~/Library/Preferences after a suite there is removed, so these are kept
/// in a temporary folder, which goes when the test process ends.
public enum TestDefaults {
	private static let folder: URL = {
		let folder = FileManager.default.temporaryDirectory.appending(path: "veritas-test-defaults-\(getpid())", directoryHint: .isDirectory)
		try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
		atexit { try? FileManager.default.removeItem(at: TestDefaults.folder) }
		return folder
	}()

	/// A new name each time, for `UserDefaults(suiteName:)`.
	public static func suite(_ name: String) -> String {
		folder.appending(path: "\(name)-\(UUID().uuidString)").path(percentEncoded: false)
	}
}
