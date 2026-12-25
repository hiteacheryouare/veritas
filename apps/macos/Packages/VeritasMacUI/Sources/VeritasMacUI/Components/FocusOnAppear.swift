import SwiftUI

extension View {
	/// Puts the keys in `focus` as this view appears. Asked for in the same turn, SwiftUI drops
	/// the request while the field is still joining the window, as in a takeover card or the
	/// sidebar, and first responder stays with the view that had it; a turn later it lands.
	func focusOnAppear(_ focus: FocusState<Bool>.Binding, when condition: Bool = true) -> some View {
		onAppear {
			guard condition else { return }
			Task { @MainActor in focus.wrappedValue = true }
		}
	}
}
