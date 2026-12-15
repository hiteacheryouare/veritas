import AppKit
import VeritasKit

/// The folder panel for the Mac's backup folder, used by onboarding, the banner and Settings.
@MainActor
enum BackupFolderPicker {
	static func choose(prompt: String = "Choose", message: String? = nil) async -> URL? {
		if let folder = LaunchEnvironment.backupFolderWithoutPanel { return folder }
		let panel = NSOpenPanel()
		panel.canChooseDirectories = true
		panel.canChooseFiles = false
		panel.canCreateDirectories = true
		panel.prompt = prompt
		if let message { panel.message = message }
		panel.directoryURL = suggestedStart
		guard await panel.beginOnKeyWindow() == .OK else { return nil }
		return panel.url
	}

	/// Veritas Backups in Documents when it exists; a panel can only open at a folder that's there.
	private static var suggestedStart: URL? {
		guard let home = getpwuid(getuid()).map({ String(cString: $0.pointee.pw_dir) }) else { return nil }
		let documents = URL(filePath: home, directoryHint: .isDirectory).appending(path: "Documents", directoryHint: .isDirectory)
		let suggested = documents.appending(path: BackupWords.defaultFolderName, directoryHint: .isDirectory)
		return FileManager.default.fileExists(atPath: suggested.path(percentEncoded: false)) ? suggested : documents
	}
}
