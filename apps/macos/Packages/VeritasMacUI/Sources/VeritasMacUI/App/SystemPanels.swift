import AppKit
import UniformTypeIdentifiers
import VeritasKit

extension UTType {
	/// Declared in the app's Info.plist, so Finder knows `.veritas` files are Veritas's.
	static let veritasBudget = UTType(exportedAs: "app.veritas.budget", conformingTo: .database)
}

/// The save and open panels, as sheets on the key window.
@MainActor
final class SystemPanels: DocumentPanels {
	func saveLocation(suggesting fileName: String) async -> URL? {
		let panel = NSSavePanel()
		panel.title = "Save new budget"
		panel.prompt = "Save"
		panel.nameFieldStringValue = fileName
		panel.allowedContentTypes = [.veritasBudget]
		panel.canCreateDirectories = true
		panel.directoryURL = Self.documents
		guard await panel.beginOnKeyWindow() == .OK else { return nil }
		return panel.url
	}

	func documentToOpen() async -> URL? {
		let panel = NSOpenPanel()
		panel.allowedContentTypes = [.veritasBudget]
		panel.allowsMultipleSelection = false
		panel.canChooseDirectories = false
		panel.prompt = "Open"
		guard await panel.beginOnKeyWindow() == .OK else { return nil }
		return panel.url
	}

	func saveElsewhere(suggesting fileName: String) async -> URL? {
		let panel = NSSavePanel()
		panel.title = "Save budget"
		panel.prompt = "Save"
		panel.nameFieldStringValue = fileName
		panel.allowedContentTypes = [.veritasBudget]
		panel.canCreateDirectories = true
		panel.directoryURL = Self.documents
		guard await panel.beginOnKeyWindow() == .OK else { return nil }
		return panel.url
	}

	func setAsideLocation(suggesting fileName: String, in folder: URL) async -> URL? {
		let panel = NSSavePanel()
		panel.title = "Save the version you don't keep"
		panel.prompt = "Save"
		panel.nameFieldStringValue = fileName
		panel.allowedContentTypes = [.veritasBudget]
		panel.canCreateDirectories = true
		panel.directoryURL = folder
		guard await panel.beginOnKeyWindow() == .OK else { return nil }
		return panel.url
	}

	/// Already on the document's folder, so Allow is one click.
	func folderToWatch(startingAt folder: URL) async -> URL? {
		let panel = NSOpenPanel()
		panel.title = "Watch a folder"
		panel.prompt = DocumentWords.folderAllow
		panel.canChooseFiles = false
		panel.canChooseDirectories = true
		panel.canCreateDirectories = false
		panel.allowsMultipleSelection = false
		panel.directoryURL = folder
		guard await panel.beginOnKeyWindow() == .OK else { return nil }
		return panel.url
	}

	/// The person's own Documents folder. In the sandbox, `URL.documentsDirectory`
	/// is the container's.
	private static var documents: URL? {
		guard let home = getpwuid(getuid())?.pointee.pw_dir else { return nil }
		return URL(filePath: String(cString: home), directoryHint: .isDirectory).appending(path: "Documents", directoryHint: .isDirectory)
	}
}
