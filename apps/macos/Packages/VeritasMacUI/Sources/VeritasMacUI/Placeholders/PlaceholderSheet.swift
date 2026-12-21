import SwiftUI
import VeritasDesign
import VeritasKit

struct PlaceholderSheet: View {
	let sheet: WorkspaceSheet
	@Environment(\.dismissTakeover) private var dismiss

	var body: some View {
		TakeoverDialog(sheet.title) {
			EmptyView()
		} footer: {
			Button(sheet == .integrityReport ? "Close" : "Cancel", role: .cancel) { dismiss() }
				.buttonStyle(.secondary)
		}
		.containerIdentifier("sheet.\(sheet.rawValue)")
	}
}
