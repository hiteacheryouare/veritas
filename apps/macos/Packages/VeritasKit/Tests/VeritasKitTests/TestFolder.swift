import Foundation
import VeritasKit

/// A folder for one test, removed when the test lets go of it. A window left
/// open keeps its model alive, so a folder the model owned would never go.
final class TestFolder: Sendable {
	let url: URL

	init(_ name: String) {
		url = URL.temporaryDirectory.appending(path: "veritas-\(name)-\(UUID().uuidString)", directoryHint: .isDirectory)
	}

	deinit {
		try? FileManager.default.removeItem(at: url)
	}

	@MainActor var panels: ScratchPanels { ScratchPanels(folder: url) }
}
