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
}
