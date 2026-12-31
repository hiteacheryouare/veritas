import SwiftUI

extension View {
	/// An identifier set on a plain container is stamped onto every element
	/// inside it, replacing theirs, so the container becomes its own element first.
	/// When its only child is a container too, SwiftUI merges the two and keeps only
	/// this identifier; a hidden sibling keeps them apart. Put labels and traits after it.
	func containerIdentifier(_ identifier: String) -> some View {
		background { Color.clear.accessibilityHidden(true) }
			.accessibilityElement(children: .contain)
			.accessibilityIdentifier(identifier)
	}

	/// The same, with a context menu. VoiceOver opens a menu with VO-Shift-M only when it is set on the element itself.
	func containerIdentifier(_ identifier: String, @ViewBuilder menu: () -> some View) -> some View {
		containerIdentifier(identifier).contextMenu(menuItems: menu)
	}

	/// A container element with a context menu VoiceOver can open with VO-Shift-M. Put labels and traits after it.
	func containerMenu(@ViewBuilder _ menu: () -> some View) -> some View {
		accessibilityElement(children: .contain).contextMenu(menuItems: menu)
	}
}
