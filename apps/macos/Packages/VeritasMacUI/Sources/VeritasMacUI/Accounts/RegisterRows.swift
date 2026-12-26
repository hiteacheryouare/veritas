import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// The register's table, with a page that couldn't be read said where its rows would be
/// (design/components.md, "When figures can't load"). The rows around it stay.
struct RegisterRows: View {
	let model: RegisterModel
	let notes: RegisterNotesContext
	let open: (RegisterRow) -> Void
	let delete: ([RegisterRow]) -> Void
	@State private var gap: CGRect?

	var body: some View {
		RegisterTable(model: model, notes: notes, open: open, delete: delete) { gap = $0 }
			.overlay(alignment: .topLeading) {
				if let gap, let failure = model.pageFailures.min(by: { $0.key < $1.key })?.value {
					LoadFailureView(failure: failure, place: .card, identifier: "register.pageFailure") { await model.retryPages() }
						.frame(width: gap.width, height: Self.height)
						.background(.surfaceWindow)
						.frame(height: min(gap.height, Self.height))
						.clipped()
						.offset(x: gap.minX, y: gap.minY)
				}
			}
			.clipped()
	}

	/// Two rows of the table.
	private static let height: CGFloat = 64
}
