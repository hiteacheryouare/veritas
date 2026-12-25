import SwiftUI

extension View {
	/// An identifier set on a plain container is stamped onto every element
	/// inside it, replacing theirs, so the container becomes its own element first.
	func containerIdentifier(_ identifier: String) -> some View {
		accessibilityElement(children: .contain)
			.accessibilityIdentifier(identifier)
	}

	/// For a container whose only child is already one, as a screen around a page
	/// that names itself: SwiftUI would merge the two and keep only the outer
	/// identifier. A hidden sibling keeps them apart.
	func outerContainerIdentifier(_ identifier: String) -> some View {
		background { Color.clear.accessibilityHidden(true) }
			.containerIdentifier(identifier)
	}
}
