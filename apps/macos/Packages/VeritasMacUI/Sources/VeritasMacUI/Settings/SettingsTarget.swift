import SwiftUI
import VeritasDesign

private struct SettingsHighlightKey: EnvironmentKey {
	static let defaultValue: String? = nil
}

extension EnvironmentValues {
	/// The control a search result just opened, until its highlight fades.
	var settingsHighlight: String? {
		get { self[SettingsHighlightKey.self] }
		set { self[SettingsHighlightKey.self] = newValue }
	}
}

private struct SettingsRevealKey: EnvironmentKey {
	static let defaultValue: @MainActor @Sendable (String) -> Void = { _ in }
}

extension EnvironmentValues {
	/// Scrolls a Settings page just far enough to show the view with this id.
	var settingsReveal: @MainActor @Sendable (String) -> Void {
		get { self[SettingsRevealKey.self] }
		set { self[SettingsRevealKey.self] = newValue }
	}
}

private struct SettingsTarget: ViewModifier {
	let id: String
	@Environment(\.settingsHighlight) private var highlighted

	func body(content: Content) -> some View {
		content
			.background(Color.accentSoft.opacity(highlighted == id ? 1 : 0), in: .rect(cornerRadius: Radius.control))
			.selectionOutline(highlighted == id, cornerRadius: Radius.control)
			.motion(.fast, value: highlighted == id)
			.id(id)
	}
}

extension View {
	/// Marks a settings control so a search result can scroll to it and flash it.
	func settingsTarget(_ id: String) -> some View {
		modifier(SettingsTarget(id: id))
	}
}
