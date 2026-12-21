import SwiftUI
import VeritasDesign

private struct TracksUnsavedEdits<Draft: Equatable>: ViewModifier {
	let draft: Draft
	let isReady: Bool
	@State private var opened: Draft?

	func body(content: Content) -> some View {
		content
			.takeoverHasUnsavedEdits(opened.map { $0 != draft } ?? false)
			.onAppear { settle() }
			.onChange(of: isReady) { settle() }
	}

	private func settle() {
		if opened == nil, isReady { opened = draft }
	}
}

extension View {
	/// Keeps a dialog open on a scrim click once `draft` differs from what it held when the dialog was ready.
	func tracksUnsavedEdits<Draft: Equatable>(_ draft: Draft, isReady: Bool = true) -> some View {
		modifier(TracksUnsavedEdits(draft: draft, isReady: isReady))
	}

	func tracksUnsavedEdits(_ draft: [AnyHashable], isReady: Bool = true) -> some View {
		modifier(TracksUnsavedEdits(draft: draft, isReady: isReady))
	}
}
