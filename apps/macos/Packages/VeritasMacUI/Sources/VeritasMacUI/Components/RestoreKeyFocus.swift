import SwiftUI

private struct FocusRequestKey: EnvironmentKey {
	static let defaultValue = 0
}

extension EnvironmentValues {
	/// Counts up each time the workspace asks the page to take keyboard focus back,
	/// as when the Settings popup closes.
	var focusRequest: Int {
		get { self[FocusRequestKey.self] }
		set { self[FocusRequestKey.self] = newValue }
	}
}

private struct RestoreKeyFocus: ViewModifier {
	let focus: FocusState<Bool>.Binding
	@Environment(\.focusRequest) private var request

	func body(content: Content) -> some View {
		content.onChange(of: request) {
			focus.wrappedValue = false
			Task { @MainActor in focus.wrappedValue = true }
		}
	}
}

extension View {
	/// Takes keyboard focus back when the workspace asks, so arrows and digits work without a click.
	func restoresKeyFocus(_ focus: FocusState<Bool>.Binding) -> some View {
		modifier(RestoreKeyFocus(focus: focus))
	}
}
